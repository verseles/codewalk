//! Spoken language identification (tinylid, moved here from its own crate: the same model files, results and C API,
//! include/tinylid.h), beside the recognizer it picks the language for.
//!
//! Model: Whisper-tiny encoder (4 layers, d=384) + attention pooling + linear head over the
//! model's languages (now: 78 languages + `other`; v15: 58 + yue + `other`; v12: 15 + `other`; v7: 125 +
//! `nospeech`), weights
//! stored as 4-bit integers with one fp16 scale per 32 weights (~4.4 MB file).
//! Weights are dequantized to f32 on load (~31 MB RAM).
//!
//! `no_std` + `alloc` without the default `std` feature; no I/O, no internal threads unless the host
//! allows them (`Model::set_threads`, std only) and asks for them (`Model::predict_parallel`).
//!
//! ```no_run
//! let model = tinyasr::lid::Model::from_bytes(&std::fs::read("tinylid.bin").unwrap()).unwrap();
//! let audio_16k: Vec<f32> = vec![0.0; 16000];
//! let probs = model.predict(&audio_16k, tinyasr::lid::Mode::Fast);
//! for (lang, p) in model.top(&probs, 3) { println!("{lang} {p:.3}"); }
//! ```

#[cfg(feature = "c-api")]
mod ffi;
mod gemm;

use alloc::string::String;
use alloc::vec;
use alloc::vec::Vec;
use core::f64::consts::PI;

#[cfg(not(feature = "std"))]
use crate::compat::{F32Ext, F64Ext};
use crate::kernels::exp;
use gemm::{Packed, gemm};
use crate::par;

/// Sample rate `predict` expects.

pub const SAMPLE_RATE: u32 = 16_000;
const N_FFT: usize = 400;
const HOP: usize = 160;
const N_BINS: usize = N_FFT / 2 + 1;
const MAX_SAMPLES: usize = 30 * SAMPLE_RATE as usize;
const MAX_POS: usize = MAX_SAMPLES / HOP / 2; // 1500 encoder frames (50 per second)

/// How the clip is fed to the encoder.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mode {
    /// Only the real audio (rounded up to 20 ms). Cost grows with clip length; a 5 s clip is
    /// ~8x cheaper than `Exact`. Accuracy is 0-2.5 points lower because training padded to 30 s.
    Fast,
    /// Zero-pad to 30 s exactly as in training. Fixed cost (~18 GMAC).
    Exact,
}

struct Layer {
    ln1: (Vec<f32>, Vec<f32>),
    q: Packed,
    q_b: Vec<f32>,
    k: Packed,
    v: Packed,
    v_b: Vec<f32>,
    o: Packed,
    o_b: Vec<f32>,
    ln2: (Vec<f32>, Vec<f32>),
    fc1: Packed,
    fc1_b: Vec<f32>,
    fc2: Packed,
    fc2_b: Vec<f32>,
}

/// A loaded model. Immutable after loading, so one instance can serve concurrent `predict` calls.
pub struct Model {
    n_mels: usize,
    d: usize,
    heads: usize,
    langs: Vec<String>,
    sisters: Vec<Vec<usize>>, // per language: its close languages (see `restrict`)
    mel_filters: Packed, // n_mels x N_BINS
    dft: Packed,         // (2 * N_BINS) x N_FFT: Hann-windowed cos/sin rows
    pos: Vec<f32>,       // MAX_POS x d sinusoids
    conv1: Packed,
    conv1_b: Vec<f32>,
    conv2: Packed,
    conv2_b: Vec<f32>,
    layers: Vec<Layer>,
    ln_out: (Vec<f32>, Vec<f32>),
    pool: Vec<f32>,
    pool_b: Vec<f32>,
    norm: (Vec<f32>, Vec<f32>),
    head: Packed,
    head_b: Vec<f32>,
    #[cfg(feature = "std")]
    exec: Option<alloc::sync::Arc<par::Exec>>,
    vad: Option<crate::Vad>, // for `speech` (`set_vad`)
}

// `speech`: Silero VAD's speech probability per 512 samples (32 ms) → stretches of speech, as Silero's own
// get_speech_timestamps: one begins above VAD_ON and ends after VAD_MIN_SILENCE at or below VAD_OFF; shorter than
// VAD_MIN_SPEECH: dropped (a click, a cough); each kept with VAD_PAD around it (tinylid hears a word's edges).
const VAD_ON: f32 = 0.5;
const VAD_OFF: f32 = 0.35;
const VAD_MIN_SPEECH: usize = SAMPLE_RATE as usize / 4; // 250 ms
const VAD_MIN_SILENCE: usize = SAMPLE_RATE as usize / 10; // 100 ms
const VAD_PAD: usize = SAMPLE_RATE as usize / 5; // 200 ms

struct Reader<'a> {
    buf: &'a [u8],
    pos: usize,
}

impl<'a> Reader<'a> {
    fn take(&mut self, n: usize) -> Result<&'a [u8], &'static str> {
        let end = self.pos.checked_add(n).filter(|&e| e <= self.buf.len()).ok_or("model file truncated")?;
        let s = &self.buf[self.pos..end];
        self.pos = end;
        Ok(s)
    }

    fn u8(&mut self) -> Result<u8, &'static str> {
        Ok(self.take(1)?[0])
    }

    fn u32(&mut self) -> Result<usize, &'static str> {
        Ok(u32::from_le_bytes(self.take(4)?.try_into().unwrap()) as usize)
    }

    fn f32s(&mut self, n: usize) -> Result<Vec<f32>, &'static str> {
        Ok(self.take(n.checked_mul(4).ok_or("model file truncated")?)?.chunks_exact(4).map(|c| f32::from_le_bytes(c.try_into().unwrap())).collect())
    }

    /// A tensor as written by export_rust.py: f32, or 4-bit with an fp16 scale per `group` weights.
    fn mat(&mut self, rows: usize, cols: usize) -> Result<Vec<f32>, &'static str> {
        let kind = self.u8()?;
        if self.u32()? != rows || self.u32()? != cols {
            return Err("unexpected tensor shape");
        }
        let n = rows.checked_mul(cols).ok_or("unexpected tensor shape")?;
        let data = match kind {
            0 => self.f32s(n)?,
            1 => {
                let group = self.u32()?;
                if group == 0 || n % group != 0 || n % 2 != 0 {
                    return Err("bad quantization group");
                }
                let scales: Vec<f32> = self
                    .take(n / group * 2)?
                    .chunks_exact(2)
                    .map(|c| f16_to_f32(u16::from_le_bytes([c[0], c[1]])))
                    .collect();
                let packed = self.take(n / 2)?;
                (0..n).map(|i| (((packed[i / 2] >> (4 * (i % 2))) & 15) as f32 - 8.0) * scales[i / group]).collect()
            }
            _ => return Err("unknown tensor kind"),
        };
        Ok(data)
    }

    fn packed(&mut self, rows: usize, cols: usize) -> Result<Packed, &'static str> {
        Ok(Packed::from_rows(&self.mat(rows, cols)?, rows, cols))
    }

    fn vec(&mut self, n: usize) -> Result<Vec<f32>, &'static str> {
        self.mat(n, 1)
    }
}

fn f16_to_f32(h: u16) -> f32 {
    let sign = ((h >> 15) as u32) << 31;
    let exp = ((h >> 10) & 0x1f) as u32;
    let man = (h & 0x3ff) as u32;
    let bits = match exp {
        0 if man == 0 => sign,
        0 => {
            // subnormal: renormalize
            let (mut e, mut m) = (127 - 15 + 1, man);
            while m & 0x400 == 0 {
                m <<= 1;
                e -= 1;
            }
            sign | (e << 23) | ((m & 0x3ff) << 13)
        }
        31 => sign | 0x7f80_0000 | (man << 13),
        _ => sign | ((exp + 127 - 15) << 23) | (man << 13),
    };
    f32::from_bits(bits)
}

impl Model {
    /// Parse a model file produced by `export_rust.py`.
    pub fn from_bytes(buf: &[u8]) -> Result<Model, &'static str> {
        let mut r = Reader { buf, pos: 0 };
        if r.take(4)? != b"TLID" || r.u32()? != 1 {
            return Err("not a tinylid v1 model file");
        }
        let (n_mels, d, heads, n_layers, n_langs) = (r.u32()?, r.u32()?, r.u32()?, r.u32()?, r.u32()?);
        if heads == 0 || d % heads != 0 || d % 2 != 0 || n_layers > 64 || !(1..=1024).contains(&n_mels) || d > 8192 || n_langs > 4096 {
            return Err("bad model header");
        }
        let ffn = (0..n_layers).map(|_| r.u32()).collect::<Result<Vec<_>, _>>()?;
        if ffn.iter().any(|&f| f > 65536) {
            return Err("bad model header");
        }
        // A code may carry its close languages after a NUL ("uk\0ru"): older runtimes hand codes out NUL-terminated
        // (C ABI, wasm), so they still see "uk" and the file stays loadable everywhere.
        let mut langs = Vec::with_capacity(n_langs);
        let mut sister_names = Vec::with_capacity(n_langs);
        for _ in 0..n_langs {
            let len = r.u8()? as usize;
            let raw = String::from_utf8(r.take(len)?.to_vec()).map_err(|_| "bad language code")?;
            let (code, rest) = raw.split_once('\0').unwrap_or((&raw, ""));
            langs.push(String::from(renamed(code)));
            sister_names.push(rest.split(',').filter(|c| !c.is_empty()).map(|c| String::from(renamed(c))).collect::<Vec<_>>());
        }
        let sisters = resolve_sisters(&langs, &sister_names);
        let mel_filters = Packed::from_rows(&r.f32s(n_mels * N_BINS)?, n_mels, N_BINS); // n_mels <= 1024: no overflow
        let conv1 = r.packed(d, n_mels * 3)?;
        let conv1_b = r.vec(d)?;
        let conv2 = r.packed(d, d * 3)?;
        let conv2_b = r.vec(d)?;
        let mut layers = Vec::with_capacity(n_layers);
        for &f in &ffn {
            layers.push(Layer {
                ln1: (r.vec(d)?, r.vec(d)?),
                q: r.packed(d, d)?,
                q_b: r.vec(d)?,
                k: r.packed(d, d)?,
                v: r.packed(d, d)?,
                v_b: r.vec(d)?,
                o: r.packed(d, d)?,
                o_b: r.vec(d)?,
                ln2: (r.vec(d)?, r.vec(d)?),
                fc1: r.packed(f, d)?,
                fc1_b: r.vec(f)?,
                fc2: r.packed(d, f)?,
                fc2_b: r.vec(d)?,
            });
        }
        let ln_out = (r.vec(d)?, r.vec(d)?);
        let pool = r.mat(1, d)?;
        let pool_b = r.vec(1)?;
        let norm = (r.vec(d)?, r.vec(d)?);
        let head = r.packed(n_langs, d)?;
        let head_b = r.vec(n_langs)?;
        if r.pos != buf.len() {
            return Err("trailing bytes in model file");
        }
        Ok(Model {
            n_mels,
            d,
            heads,
            langs,
            sisters,
            mel_filters,
            dft: Packed::from_rows(&dft_basis(), 2 * N_BINS, N_FFT),
            pos: sinusoids(MAX_POS, d),
            conv1,
            conv1_b,
            conv2,
            conv2_b,
            layers,
            ln_out,
            pool,
            pool_b,
            norm,
            head,
            head_b,
            #[cfg(feature = "std")]
            exec: None,
            vad: None,
        })
    }

    /// Silero VAD (silero_vad.onnx, v5 or v6: the file tinyasr's recognizer takes) for `speech`. Call it before the
    /// model is shared.
    pub fn set_vad(&mut self, silero_onnx: &[u8]) -> Result<(), &'static str> {
        self.vad = Some(crate::Vad::from_onnx(silero_onnx)?);
        Ok(())
    }

    /// Whether `set_vad` gave the model a VAD: `speech` works.
    pub fn has_vad(&self) -> bool {
        self.vad.is_some()
    }

    /// The stretches of speech in mono 16 kHz audio, as Silero VAD hears it (sample ranges, in order, apart; see
    /// `VAD_ON` for how): music, noise and silence are not speech. None without `set_vad`. ~1.3 ms per second of
    /// audio on a phone's big core, on the calling thread.
    pub fn speech_ranges(&self, audio: &[f32]) -> Option<Vec<(usize, usize)>> {
        let vad = self.vad.as_ref()?;
        let chunk = crate::vad::CHUNK;
        let mut st = crate::VadState::new();
        let mut ranges: Vec<(usize, usize)> = Vec::new();
        let (mut start, mut quiet) = (None::<usize>, None::<usize>); // the stretch heard; where it went quiet
        let mut end = 0;
        for at in (0..audio.len() / chunk).map(|i| i * chunk) {
            let p = vad.chunk(&mut st, &audio[at..at + chunk]);
            end = at + chunk;
            match start {
                None if p > VAD_ON => (start, quiet) = (Some(at), None),
                None => {}
                Some(_) if p > VAD_OFF => quiet = None,
                Some(s) => {
                    let q = *quiet.get_or_insert(at);
                    if at + chunk - q >= VAD_MIN_SILENCE {
                        if q - s >= VAD_MIN_SPEECH {
                            ranges.push((s, q));
                        }
                        (start, quiet) = (None, None);
                    }
                }
            }
        }
        if let Some(s) = start {
            let e = quiet.unwrap_or(end);
            if e - s >= VAD_MIN_SPEECH {
                ranges.push((s, e));
            }
        }
        // padded, and joined where the padding meets
        let mut out: Vec<(usize, usize)> = Vec::with_capacity(ranges.len());
        for (s, e) in ranges {
            let (s, e) = (s.saturating_sub(VAD_PAD), (e + VAD_PAD).min(audio.len()));
            match out.last_mut() {
                Some(last) if s <= last.1 => last.1 = last.1.max(e),
                _ => out.push((s, e)),
            }
        }
        Some(out)
    }

    /// Only the speech in mono 16 kHz audio (`speech_ranges`, end to end): what to hand to `predict`, which then hears
    /// a language and not the music or the silence around it. None without `set_vad`.
    pub fn speech(&self, audio: &[f32]) -> Option<Vec<f32>> {
        let ranges = self.speech_ranges(audio)?;
        let mut out = Vec::with_capacity(ranges.iter().map(|(s, e)| e - s).sum());
        for (s, e) in ranges {
            out.extend_from_slice(&audio[s..e]);
        }
        Some(out)
    }

    /// Lets `predict_parallel` split its bigger steps over up to `threads` threads (1, the default: only the calling
    /// one). The extra threads start on the first parallel prediction, from the thread that calls it, and inherit its
    /// CPU affinity (Linux, Android): pin that thread to the cores you want them on. Results are the same for any
    /// number of threads. Call it before the model is shared.
    #[cfg(feature = "std")]
    pub fn set_threads(&mut self, threads: usize) {
        self.exec = (threads > 1).then(|| alloc::sync::Arc::new(par::Exec::Pool(par::Pool::new(threads))));
    }

    /// Runs `predict_parallel`'s steps through the host's parallel-for instead: `f(n, task)` must call `task(i)` for
    /// every i in 0..n, possibly at the same time, and return when all have finished. `threads`: how many it runs at
    /// once.
    #[cfg(feature = "std")]
    pub fn set_parallel_for(&mut self, threads: usize, f: impl Fn(usize, &(dyn Fn(usize) + Sync)) + Send + Sync + 'static) {
        self.exec = (threads > 1).then(|| alloc::sync::Arc::new(par::Exec::Host(alloc::boxed::Box::new(f), threads)));
    }

    /// `predict` on the threads `set_threads` allows (one at a time: a second parallel prediction while one runs
    /// runs on its own thread). The same result as `predict`.
    pub fn predict_parallel(&self, audio: &[f32], mode: Mode) -> Vec<f32> {
        #[cfg(feature = "std")]
        return par::enter(self.exec.as_ref(), || self.predict(audio, mode));
        #[cfg(not(feature = "std"))]
        self.predict(audio, mode)
    }

    /// `predict_resampled` on the threads `set_threads` allows (see `predict_parallel`).
    pub fn predict_resampled_parallel(&self, audio: &[f32], sample_rate: u32, mode: Mode) -> Vec<f32> {
        #[cfg(feature = "std")]
        return par::enter(self.exec.as_ref(), || self.predict_resampled(audio, sample_rate, mode));
        #[cfg(not(feature = "std"))]
        self.predict_resampled(audio, sample_rate, mode)
    }

    /// Language codes (ISO 639-1 where one exists), in the order of `predict`'s output.
    pub fn languages(&self) -> &[String] {
        &self.langs
    }

    /// Language probabilities for mono 16 kHz audio in [-1, 1]. Only the first 30 s are used.
    pub fn predict(&self, audio: &[f32], mode: Mode) -> Vec<f32> {
        let n = audio.len().min(MAX_SAMPLES);
        // Whole encoder frames (2 mel hops = 20 ms); at least one.
        let padded = match mode {
            Mode::Exact => MAX_SAMPLES,
            Mode::Fast => n.div_ceil(2 * HOP).max(1) * 2 * HOP,
        };
        let mut x = vec![0.0; padded];
        x[..n].copy_from_slice(&audio[..n]);
        let mel = self.log_mel(&x);
        let valid = (n / (2 * HOP)).clamp(1, padded / (2 * HOP));
        self.classify(&mel, padded / HOP, valid)
    }

    /// Like `predict` for audio at any sample rate in [`RATES`] (resampled to 16 kHz first); empty for another rate.
    pub fn predict_resampled(&self, audio: &[f32], sample_rate: u32, mode: Mode) -> Vec<f32> {
        if sample_rate == SAMPLE_RATE {
            self.predict(audio, mode)
        } else if RATES.contains(&sample_rate) {
            self.predict(&resample(first_30s(audio, sample_rate), sample_rate, SAMPLE_RATE), mode)
        } else {
            Vec::new()
        }
    }

    /// Log-mel of the first 30 s of 16 kHz audio, zero-padded, channel-major (n_mels x 3000):
    /// the input of Whisper-style models such as Ear.
    pub fn log_mel_30s(&self, audio: &[f32]) -> Vec<f32> {
        let n = audio.len().min(MAX_SAMPLES);
        let mut x = vec![0.0; MAX_SAMPLES];
        x[..n].copy_from_slice(&audio[..n]);
        let mel = self.log_mel(&x);
        let frames = MAX_SAMPLES / HOP;
        let mut out = vec![0.0; self.n_mels * frames];
        for (t, row) in mel.chunks_exact(self.n_mels).enumerate() {
            for (m, v) in row.iter().enumerate() {
                out[m * frames + t] = *v;
            }
        }
        out
    }

    /// The `n` most likely languages, best first.
    pub fn top<'a>(&'a self, probs: &[f32], n: usize) -> Vec<(&'a str, f32)> {
        let mut idx: Vec<usize> = (0..probs.len().min(self.langs.len())).collect();
        idx.sort_by(|&a, &b| probs[b].total_cmp(&probs[a]));
        idx.into_iter().take(n).map(|i| (self.langs[i].as_str(), probs[i])).collect()
    }

    /// The close languages of language `i` (indexes into `languages()`): what `restrict` hands its probability to.
    pub fn sisters(&self, i: usize) -> &[usize] {
        self.sisters.get(i).map_or(&[], |v| v.as_slice())
    }

    /// `probs` (from `predict`) limited to the languages the host can use, e.g. the user's keyboard languages.
    /// A language outside `allowed` gives its probability to its most likely allowed close language
    /// (Ukrainian speech with only "ru" allowed counts as Russian), else to `other` if the model has it, else
    /// it is dropped; the result sums to 1 over the allowed languages (and `other`). Codes match by their base
    /// subtag, case-insensitively ("uz-Cyrl" allows "uz", "ku" allows "ku-Sorani" and "ku-Kurmanji"); unknown codes
    /// are ignored. An empty `allowed` (or
    /// one naming no language of the model) returns `probs` unchanged.
    pub fn restrict(&self, probs: &[f32], allowed: &[&str]) -> Vec<f32> {
        restrict_probs(&self.langs, &self.sisters, probs, allowed)
    }

    /// Whisper log-mel: (frames x n_mels), frames = audio.len() / HOP.
    fn log_mel(&self, audio: &[f32]) -> Vec<f32> {
        let frames = audio.len() / HOP;
        let last = audio.len() as isize - 1;
        let mut windows = vec![0.0; frames * N_FFT];
        for (t, w) in windows.chunks_exact_mut(N_FFT).enumerate() {
            for (j, v) in w.iter_mut().enumerate() {
                // centered frames with reflect padding (torch.stft center=True)
                let mut i = (t * HOP + j) as isize - (N_FFT / 2) as isize;
                if i < 0 {
                    i = -i;
                }
                if i > last {
                    i = 2 * last - i;
                }
                *v = audio[i.clamp(0, last) as usize];
            }
        }
        let spec = gemm(&windows, frames, &self.dft, None);
        let power: Vec<f32> = spec.chunks_exact(2).map(|c| c[0] * c[0] + c[1] * c[1]).collect();
        let mut mel = gemm(&power, frames, &self.mel_filters, None);
        let mut max = f32::MIN;
        for v in mel.iter_mut() {
            *v = v.max(1e-10).log10();
            max = max.max(*v);
        }
        for v in mel.iter_mut() {
            *v = (v.max(max - 8.0) + 4.0) / 4.0;
        }
        mel
    }

    fn classify(&self, mel: &[f32], frames: usize, valid: usize) -> Vec<f32> {
        let d = self.d;
        // conv1 (k=3, pad 1) + GELU, as a matmul over [mel channel][tap] columns
        let col = im2col(mel, frames, self.n_mels, frames, 1);
        let mut h = gemm(&col, frames, &self.conv1, Some(&self.conv1_b));
        h.iter_mut().for_each(|v| *v = gelu(*v));
        // conv2 (k=3, stride 2, pad 1) + GELU + positions
        let t = frames / 2;
        let col = im2col(&h, frames, d, t, 2);
        let mut x = gemm(&col, t, &self.conv2, Some(&self.conv2_b));
        for (v, p) in x.iter_mut().zip(&self.pos) {
            *v = gelu(*v) + p;
        }
        for (i, layer) in self.layers.iter().enumerate() {
            // pooling reads only the first `valid` frames: the last layer computes just those rows
            let rows = if i + 1 == self.layers.len() { valid } else { t };
            x = self.layer(&x, t, rows, layer);
        }
        layer_norm(&mut x, d, &self.ln_out.0, &self.ln_out.1);

        // attention pooling over the frames that saw real audio
        let mut score: Vec<f32> =
            x.chunks_exact(d).take(valid).map(|r| dot(r, &self.pool) + self.pool_b[0]).collect();
        softmax(&mut score);
        let mut pooled = vec![0.0; d];
        for (r, w) in x.chunks_exact(d).zip(&score) {
            pooled.iter_mut().zip(r).for_each(|(p, v)| *p += w * v);
        }
        layer_norm(&mut pooled, d, &self.norm.0, &self.norm.1);
        let mut probs = gemm(&pooled, 1, &self.head, Some(&self.head_b));
        softmax(&mut probs);
        probs
    }

    /// Pre-LN transformer layer (Whisper encoder) over x (t x d). Returns the first `rows` output
    /// rows only (all t rows still serve as keys/values).
    fn layer(&self, x: &[f32], t: usize, rows: usize, l: &Layer) -> Vec<f32> {
        let (d, heads) = (self.d, self.heads);
        let dh = d / heads;
        let mut h = x.to_vec();
        layer_norm(&mut h, d, &l.ln1.0, &l.ln1.1);
        let mut q = gemm(&h, rows, &l.q, Some(&l.q_b));
        let scale = 1.0 / (dh as f32).sqrt();
        q.iter_mut().for_each(|v| *v *= scale);
        let k = gemm(&h, t, &l.k, None);
        let v = gemm(&h, t, &l.v, Some(&l.v_b));

        // the heads: independent, each on one thread
        let heads_out = par::map(heads, 2 * rows * t * dh * heads, |hd| {
            let cols = hd * dh..(hd + 1) * dh;
            let (mut qh, mut kh, mut vh) = (vec![0.0; rows * dh], vec![0.0; t * dh], vec![0.0; t * dh]);
            for i in 0..t {
                kh[i * dh..(i + 1) * dh].copy_from_slice(&k[i * d..][cols.clone()]);
                vh[i * dh..(i + 1) * dh].copy_from_slice(&v[i * d..][cols.clone()]);
            }
            for i in 0..rows {
                qh[i * dh..(i + 1) * dh].copy_from_slice(&q[i * d..][cols.clone()]);
            }
            let mut att = gemm(&qh, rows, &Packed::from_rows(&kh, t, dh), None);
            att.chunks_exact_mut(t).for_each(softmax);
            gemm(&att, rows, &Packed::from_cols(&vh, t, dh), None)
        });
        let mut ctx = vec![0.0; rows * d];
        for (hd, out) in heads_out.iter().enumerate() {
            let cols = hd * dh..(hd + 1) * dh;
            for i in 0..rows {
                ctx[i * d..][cols.clone()].copy_from_slice(&out[i * dh..(i + 1) * dh]);
            }
        }
        let mut x: Vec<f32> = x[..rows * d].to_vec();
        let o = gemm(&ctx, rows, &l.o, Some(&l.o_b));
        x.iter_mut().zip(&o).for_each(|(a, b)| *a += b);

        let mut h = x.clone();
        layer_norm(&mut h, d, &l.ln2.0, &l.ln2.1);
        let mut f = gemm(&h, rows, &l.fc1, Some(&l.fc1_b));
        f.iter_mut().for_each(|v| *v = gelu(*v));
        let o = gemm(&f, rows, &l.fc2, Some(&l.fc2_b));
        x.iter_mut().zip(&o).for_each(|(a, b)| *a += b);
        x
    }
}

/// Rows of [channel][tap] for a k=3, pad=1 convolution over time-major input (frames x ch).
fn im2col(x: &[f32], frames: usize, ch: usize, out_frames: usize, stride: usize) -> Vec<f32> {
    let mut col = vec![0.0; out_frames * ch * 3];
    for (t, row) in col.chunks_exact_mut(ch * 3).enumerate() {
        for j in 0..3 {
            let src = (t * stride + j) as isize - 1;
            if src < 0 || src as usize >= frames {
                continue;
            }
            let s = &x[src as usize * ch..(src as usize + 1) * ch];
            for (i, v) in s.iter().enumerate() {
                row[i * 3 + j] = *v;
            }
        }
    }
    col
}

/// Rows 2k / 2k+1: periodic-Hann-windowed cos / sin of frequency bin k.
fn dft_basis() -> Vec<f32> {
    let mut b = vec![0.0; 2 * N_BINS * N_FFT];
    for k in 0..N_BINS {
        for n in 0..N_FFT {
            let w = 0.5 - 0.5 * (2.0 * PI * n as f64 / N_FFT as f64).cos();
            let a = 2.0 * PI * ((k * n) % N_FFT) as f64 / N_FFT as f64;
            b[2 * k * N_FFT + n] = (w * a.cos()) as f32;
            b[(2 * k + 1) * N_FFT + n] = (w * a.sin()) as f32;
        }
    }
    b
}

/// Whisper's fixed sinusoidal positions: [sin | cos].
fn sinusoids(len: usize, d: usize) -> Vec<f32> {
    let half = d / 2;
    let inc = (10000f64).ln() / (half - 1) as f64;
    let mut p = vec![0.0; len * d];
    for t in 0..len {
        for i in 0..half {
            let a = t as f64 * (-inc * i as f64).exp();
            p[t * d + i] = a.sin() as f32;
            p[t * d + half + i] = a.cos() as f32;
        }
    }
    p
}

/// Sample rates `resample` and `predict_resampled` take (the filter length grows with the ratio of the rates).
pub const RATES: core::ops::RangeInclusive<u32> = 1_000..=768_000;

/// The input samples that the first 30 s of 16 kHz output (all `predict` uses) depend on, plus a margin beyond the
/// filter's reach (so the result is the same as resampling everything).
pub fn first_30s(audio: &[f32], rate: u32) -> &[f32] {
    let n = MAX_SAMPLES as u64 * rate as u64 / SAMPLE_RATE as u64 + 1024;
    &audio[..audio.len().min(n as usize)]
}

/// Windowed-sinc resampler (Hann window, 16 zero crossings), good enough for LID front ends. Empty if a rate is outside
/// [`RATES`].
/// Filter taps are precomputed per phase (rates reduced by their gcd, e.g. 48k -> 16k has one phase).
pub fn resample(input: &[f32], from: u32, to: u32) -> Vec<f32> {
    if from == to || input.is_empty() {
        return input.to_vec();
    }
    if !RATES.contains(&from) || !RATES.contains(&to) {
        return Vec::new();
    }
    let g = gcd(from as u64, to as u64);
    let (up, down) = ((to as u64 / g) as usize, (from as u64 / g) as usize);
    let cutoff = (to as f64 / from as f64).min(1.0); // relative to the input Nyquist
    let half = (16.0 / cutoff).ceil() as usize; // taps per side, in input samples
    let taps = 2 * half;
    // table[phase][j]: weight of input sample (c - half + 1 + j) for output position c + phase/up
    let phases = up.min(4096);
    let mut table = vec![0f32; phases * taps];
    for (ph, row) in table.chunks_exact_mut(taps).enumerate() {
        let frac = ph as f64 / phases as f64;
        let mut norm = 0.0;
        let mut w = vec![0f64; taps];
        for (j, w) in w.iter_mut().enumerate() {
            let dist = (j as f64 - half as f64 + 1.0) - frac;
            let x = dist * cutoff;
            let sinc = if x.abs() < 1e-9 { 1.0 } else { (PI * x).sin() / (PI * x) };
            let win = 0.5 + 0.5 * (PI * dist / half as f64).cos();
            *w = sinc * win.max(0.0);
            norm += *w;
        }
        for (r, w) in row.iter_mut().zip(&w) {
            *r = (w / norm) as f32;
        }
    }
    let out_len = (input.len() as u64 * up as u64 / down as u64) as usize;
    let mut out = Vec::with_capacity(out_len);
    for o in 0..out_len {
        let pos = o as u64 * down as u64; // in units of 1/up input samples
        let c = (pos / up as u64) as isize;
        let ph = ((pos % up as u64) as usize * phases) / up;
        let row = &table[ph * taps..(ph + 1) * taps];
        let start = c - half as isize + 1;
        let acc: f32 = if start >= 0 && (start as usize + taps) <= input.len() {
            dot(&input[start as usize..start as usize + taps], row)
        } else {
            // edges: drop taps outside the signal and renormalize
            let (mut acc, mut norm) = (0.0, 0.0);
            for (j, w) in row.iter().enumerate() {
                let i = start + j as isize;
                if i >= 0 && (i as usize) < input.len() {
                    acc += w * input[i as usize];
                    norm += w;
                }
            }
            if norm.abs() > 1e-9 { acc / norm } else { 0.0 }
        };
        out.push(acc);
    }
    out
}

fn gcd(a: u64, b: u64) -> u64 {
    if b == 0 { a } else { gcd(b, a % b) }
}

/// Close-language groups for model files that carry none (written before the groups were stored in the file).
const DEFAULT_GROUPS: &[&[&str]] = &[
    &["uk", "ru", "be"],
    &["id", "ms"],
    &["bs", "hr", "sr"],
    &["cs", "sk"],
    &["da", "no", "nb", "nn"],
    &["hi", "ur", "mr"],
    &["bg", "mk"],
    &["zh", "yue"],
    &["th", "lo"],
];

fn resolve_sisters(langs: &[String], names: &[Vec<String>]) -> Vec<Vec<usize>> {
    let index = |c: &str| langs.iter().position(|l| l.eq_ignore_ascii_case(c));
    if names.iter().any(|n| !n.is_empty()) {
        return names.iter().enumerate().map(|(i, n)| n.iter().filter_map(|c| index(c)).filter(|&j| j != i).collect()).collect();
    }
    let mut out = vec![Vec::new(); langs.len()];
    for g in DEFAULT_GROUPS {
        let members: Vec<usize> = g.iter().filter_map(|c| index(c)).collect();
        for &i in &members {
            out[i].extend(members.iter().copied().filter(|&j| j != i));
        }
    }
    out
}

fn base(code: &str) -> &str {
    code.split(['-', '_']).next().unwrap_or(code)
}

/// Codes model files carry that tinyasr's models name otherwise: Kurdish's two languages are variants of one
/// ("ku-Sorani", "ku-Kurmanji"), as in ku.tzf.
fn renamed(code: &str) -> &str {
    match code {
        "ckb" => "ku-Sorani",
        "kmr" => "ku-Kurmanji",
        c => c,
    }
}

/// `allowed` names model language `lang`: the same code, its base ("ku" allows "ku-Sorani"), or a variant of it
/// ("uz-Cyrl" allows "uz"); case-insensitively.
fn allows(allowed: &str, lang: &str) -> bool {
    allowed.eq_ignore_ascii_case(lang)
        || base(allowed).eq_ignore_ascii_case(lang)
        || (base(allowed).len() == allowed.len() && allowed.eq_ignore_ascii_case(base(lang)))
}

fn restrict_probs(langs: &[String], sisters: &[Vec<usize>], probs: &[f32], allowed: &[&str]) -> Vec<f32> {
    let n = probs.len().min(langs.len());
    let ok: Vec<bool> = (0..n).map(|i| allowed.iter().any(|a| allows(a, &langs[i]))).collect();
    if !ok.iter().any(|&b| b) {
        return probs.to_vec();
    }
    let other = langs.iter().position(|l| l == "other").filter(|&o| o < n);
    let mut out = vec![0.0f32; probs.len()];
    for i in 0..n {
        if ok[i] || Some(i) == other {
            out[i] += probs[i];
            continue;
        }
        let best = sisters.get(i).into_iter().flatten().copied().filter(|&j| j < n && ok[j]).max_by(|&a, &b| probs[a].total_cmp(&probs[b]));
        if let Some(j) = best.or(other) {
            out[j] += probs[i];
        }
    }
    let sum: f32 = out.iter().sum();
    if sum > 0.0 {
        out.iter_mut().for_each(|v| *v /= sum);
    }
    out
}

fn dot(a: &[f32], b: &[f32]) -> f32 {
    let k = a.len().min(b.len());
    let k8 = k / 8 * 8;
    let (x, y) = (&a[..k8], &b[..k8]);
    let mut acc = [0f32; 8];
    for c in 0..k8 / 8 {
        for l in 0..8 {
            acc[l] += x[c * 8 + l] * y[c * 8 + l];
        }
    }
    acc.iter().sum::<f32>() + (k8..k).map(|p| a[p] * b[p]).sum::<f32>()
}

/// Exact GELU, 0.5 x (1 + erf(x / sqrt 2)), with erf from Abramowitz-Stegun 7.1.26 (|err| < 1.5e-7).
fn gelu(x: f32) -> f32 {
    let z = x * core::f32::consts::FRAC_1_SQRT_2;
    let t = 1.0 / (1.0 + 0.327_591_1 * z.abs());
    let poly = t * (0.254_829_6 + t * (-0.284_496_74 + t * (1.421_413_7 + t * (-1.453_152 + t * 1.061_405_4))));
    let erf = 1.0 - poly * exp(-z * z);
    0.5 * x * (1.0 + if z < 0.0 { -erf } else { erf })
}

/// LayerNorm (eps 1e-5) over each row of length d, in place.
fn layer_norm(x: &mut [f32], d: usize, w: &[f32], b: &[f32]) {
    for r in x.chunks_exact_mut(d) {
        let mean = r.iter().sum::<f32>() / d as f32;
        let var = r.iter().map(|v| (v - mean) * (v - mean)).sum::<f32>() / d as f32;
        let inv = 1.0 / (var + 1e-5).sqrt();
        for ((v, w), b) in r.iter_mut().zip(w).zip(b) {
            *v = (*v - mean) * inv * w + b;
        }
    }
}

fn softmax(x: &mut [f32]) {
    // 8 independent lanes so the reductions vectorize (float max/sum are not reassociated otherwise)
    let mut m = [f32::MIN; 8];
    for c in x.chunks(8) {
        for (m, v) in m.iter_mut().zip(c) {
            *m = m.max(*v);
        }
    }
    let max = m.iter().copied().fold(f32::MIN, f32::max);
    x.iter_mut().for_each(|v| *v = exp(*v - max));
    let mut s = [0f32; 8];
    for c in x.chunks(8) {
        for (s, v) in s.iter_mut().zip(c) {
            *s += v;
        }
    }
    let inv = 1.0 / s.iter().sum::<f32>();
    x.iter_mut().for_each(|v| *v *= inv);
}

#[cfg(test)]
mod restrict_tests {
    use super::*;

    #[test]
    fn kurdish_codes() {
        assert_eq!(renamed("ckb"), "ku-Sorani");
        assert_eq!(renamed("kmr"), "ku-Kurmanji");
        let langs: Vec<String> = ["ku-Sorani", "ku-Kurmanji", "uz", "other"].iter().map(|s| s.to_string()).collect();
        let sisters = vec![Vec::new(); 4];
        let p = restrict_probs(&langs, &sisters, &[0.3, 0.3, 0.2, 0.2], &["ku"]);
        assert!(p[0] > 0.29 && p[1] > 0.29 && p[2] == 0.0); // uz: to "other"
        let p = restrict_probs(&langs, &sisters, &[0.3, 0.3, 0.2, 0.2], &["ku-Sorani", "uz-Cyrl"]);
        assert!(p[0] > 0.0 && p[1] == 0.0 && p[2] > 0.0);
    }

    fn langs(c: &[&str]) -> Vec<String> {
        c.iter().map(|s| String::from(*s)).collect()
    }

    #[test]
    fn sister_takes_the_mass() {
        let l = langs(&["en", "ru", "uk", "other"]);
        let s = resolve_sisters(&l, &vec![Vec::new(); 4]);
        let p = [0.1, 0.2, 0.6, 0.1];
        let r = restrict_probs(&l, &s, &p, &["ru", "en"]);
        assert!((r[1] - 0.8).abs() < 1e-6 && r[2] == 0.0, "{r:?}");
        let both = restrict_probs(&l, &s, &p, &["ru", "uk", "en"]);
        assert!((both[2] - 0.6).abs() < 1e-6);
    }

    #[test]
    fn unrelated_goes_to_other_and_empty_list_is_unchanged() {
        let l = langs(&["en", "fr", "de", "other"]);
        let s = resolve_sisters(&l, &vec![Vec::new(); 4]);
        let p = [0.2, 0.5, 0.2, 0.1];
        let r = restrict_probs(&l, &s, &p, &["en", "de"]);
        assert!((r[3] - 0.6).abs() < 1e-6 && r[1] == 0.0, "{r:?}");
        assert_eq!(restrict_probs(&l, &s, &p, &[]), p.to_vec());
        assert_eq!(restrict_probs(&l, &s, &p, &["xx"]), p.to_vec());
    }

    #[test]
    fn embedded_groups_and_subtags() {
        let l = langs(&["id", "ms", "uz"]);
        let names = vec![vec![String::from("ms")], vec![String::from("id")], Vec::new()];
        let s = resolve_sisters(&l, &names);
        let r = restrict_probs(&l, &s, &[0.3, 0.6, 0.1], &["ID", "uz-Cyrl"]);
        assert!((r[0] - 0.9).abs() < 1e-6 && (r[2] - 0.1).abs() < 1e-6, "{r:?}");
    }
}

#[cfg(all(test, feature = "std"))]
mod parallel_tests {
    use super::*;

    /// The same probabilities on any number of threads (the model file in $TINYLID_MODEL, else tinylid.bin next to
    /// the crate; skipped without one).
    #[test]
    fn parallel_matches_serial() {
        let path = std::env::var("TINYLID_MODEL").unwrap_or_else(|_| String::from(concat!(env!("CARGO_MANIFEST_DIR"), "/models/tinylid.bin")));
        let Ok(bytes) = std::fs::read(path) else { return };
        let mut model = Model::from_bytes(&bytes).unwrap();
        let audio: Vec<f32> = (0..12 * SAMPLE_RATE as usize).map(|i| (i as f32 * 0.013).sin() * (i as f32 * 0.0007).cos() * 0.4).collect();
        let serial = model.predict(&audio, Mode::Fast);
        for threads in [2, 3, 4] {
            model.set_threads(threads);
            assert_eq!(model.predict_parallel(&audio, Mode::Fast), serial, "{threads} threads");
        }
    }
}
