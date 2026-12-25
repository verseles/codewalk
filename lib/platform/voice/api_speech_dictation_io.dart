import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../shared/voice/api_stt.dart';
import '../../shared/voice/local_stt.dart';
import '../../shared/voice/read_aloud.dart';
import '../../shared/voice/speech_dictation.dart';
import 'audio_resampler.dart';
import 'cloud_speech_io.dart';
import 'gemini_voice_io.dart';
import 'local_speech_dictation_io.dart';
import 'local_stt_engine_io.dart';
import 'nvidia_asr_io.dart';
import 'openrouter_voice_io.dart';

/// Dictation through the speech-to-text service the user chose (#639,
/// ADR-071): it records until stopped, sends the recording once and writes
/// the words at once. Nothing leaves the device before the stop, and a cancel
/// drops the recording or the request.
final class ApiSpeechDictation extends RecordedSpeechDictation {
  ApiSpeechDictation(this.controller, {super.recorder, SttApiClient? client})
    : _client = client ?? SttApiClient();

  final LocalSttController controller;
  final SttApiClient _client;

  @override
  Future<SttTakeStart> prepare() async {
    await controller.ready;
    final settings = controller.api;
    final key = await controller.readApiKey();
    if (settings.uri == null || (key == null && settings.keyRequired)) {
      throw const SttCaptureException(SpeechDictationEnd.needsSetup);
    }
    return ({required onWords, required onError}) =>
        _ApiTake(_client, settings, key);
  }
}

final class _ApiTake implements SttTake {
  _ApiTake(this._client, this._settings, this._key);

  final SttApiClient _client;
  final SttApiSettings _settings;
  final String? _key;
  final _bytes = BytesBuilder(copy: false);
  final _cancel = SpeechCancel();
  int _sampleRate = 16000;
  int _channels = 1;

  @override
  void add(Uint8List pcm, {required int sampleRate, required int channels}) {
    _sampleRate = sampleRate;
    _channels = channels;
    _bytes.add(pcm);
  }

  @override
  Future<String> finish() async {
    final raw = _bytes.takeBytes();
    final rate = _sampleRate;
    final channels = _channels;
    final pcm = rate == 16000 && channels == 1
        ? raw
        // Minutes of audio would hold the interface.
        : await Isolate.run(() => speechPcm(raw, rate, channels));
    // Some models write words for silence, and every request costs.
    if (silentPcm(pcm)) {
      throw const SttCaptureException(SpeechDictationEnd.nothingHeard);
    }
    final String words;
    try {
      words = await _client.transcribe(pcm, _settings, _key, _cancel);
    } on SpeechException catch (error) {
      throw SttCaptureException(switch (error.failure) {
        SpeechFailure.unauthorized => SpeechDictationEnd.keyRefused,
        SpeechFailure.rateLimited => SpeechDictationEnd.rateLimited,
        SpeechFailure.offline => SpeechDictationEnd.offline,
        SpeechFailure.rejected ||
        SpeechFailure.notConfigured => SpeechDictationEnd.refused,
        SpeechFailure.tooLong => SpeechDictationEnd.tooLong,
        SpeechFailure.unavailable ||
        SpeechFailure.busy ||
        SpeechFailure.noAudio => SpeechDictationEnd.serviceDown,
      });
    }
    if (words.isEmpty) {
      throw const SttCaptureException(SpeechDictationEnd.nothingHeard);
    }
    return words;
  }

  @override
  void cancel() {
    _bytes.clear();
    _cancel.cancel();
  }
}

/// One recording to words, through each service's own route. Failures are
/// [SpeechException]s with a status at most, never the service's text.
class SttApiClient {
  SttApiClient({HttpClient Function()? http, NvidiaAsr? nvidia})
    : _http = http ?? HttpClient.new,
      _nvidia = nvidia ?? NvidiaAsr(),
      _gemini = GeminiVoice(http: http),
      _openRouter = OpenRouterVoice(http: http);

  final HttpClient Function() _http;
  final NvidiaAsr _nvidia;
  final GeminiVoice _gemini;
  final OpenRouterVoice _openRouter;

  static const _total = Duration(seconds: 90);

  /// The words of mono 16 kHz s16le [pcm].
  Future<String> transcribe(
    Uint8List pcm,
    SttApiSettings settings,
    String? key,
    SpeechCancel cancel,
  ) async {
    final address = settings.uri;
    if (address == null || (key == null && settings.keyRequired)) {
      throw const SpeechException(SpeechFailure.notConfigured);
    }
    if (settings.service == SttApiService.nvidia) {
      return _nvidia.transcribe(
        pcm,
        address: address,
        key: key!,
        model: settings.modelId,
        cancel: cancel,
      );
    }
    if (settings.service == SttApiService.gemini) {
      return _ownTrouble(
        () => _gemini.transcribe(
          pcm,
          key: key!,
          model: settings.modelId,
          cancel: cancel,
        ),
      );
    }
    final boundary = 'codewalk${math.Random().nextInt(1 << 30)}';
    final body = BytesBuilder(copy: false);
    void text(String value) => body.add(utf8.encode(value));
    for (final (name, value) in [
      ('model', settings.modelId),
      if (settings.service != SttApiService.openRouter)
        ('response_format', 'json'),
    ]) {
      text(
        '--$boundary\r\n'
        'Content-Disposition: form-data; name="$name"\r\n\r\n$value\r\n',
      );
    }
    text(
      '--$boundary\r\n'
      'Content-Disposition: form-data; name="file"; filename="speech.wav"\r\n'
      'Content-Type: audio/wav\r\n\r\n',
    );
    body
      ..add(wavHeader(pcm.length))
      ..add(pcm);
    text('\r\n--$boundary--\r\n');
    final answer = await _ownTrouble(
      () => CloudSpeech.send(
        _http(),
        'POST',
        CloudSpeech.endpoint(settings.address!, '/audio/transcriptions'),
        headers: {
          if (key != null) 'authorization': 'Bearer $key',
          'accept': 'application/json',
          'content-type': 'multipart/form-data; boundary=$boundary',
        },
        body: body.takeBytes(),
        cancel: cancel,
        total: _total,
      ),
    );
    try {
      if (jsonDecode(utf8.decode(answer)) case {'text': final String words}) {
        return words.trim();
      }
    } on FormatException {
      // An address that answers something else, as a web page.
    }
    throw const SpeechException(SpeechFailure.rejected, 'answer');
  }

  /// The models of [settings]' service that transcribe, for [key].
  Future<List<SttApiModel>> models(SttApiSettings settings, String? key) =>
      switch (settings.service) {
        SttApiService.openRouter => _openRouter.hearing(),
        SttApiService.gemini when key != null => _gemini.models(
          key,
          speech: false,
        ),
        _ => throw const SpeechException(SpeechFailure.notConfigured),
      };

  /// What [ask] gives; the server's own trouble is not a wrong address or
  /// model.
  static Future<T> _ownTrouble<T>(Future<T> Function() ask) async {
    try {
      return await ask();
    } on SpeechException catch (error) {
      if (error.failure == SpeechFailure.rejected &&
          ((error.status ?? 0) >= 500 || error.status == 408)) {
        throw SpeechException(
          SpeechFailure.unavailable,
          error.detail,
          error.status,
        );
      }
      rethrow;
    }
  }
}

/// [raw] interleaved s16le audio as mono 16 kHz.
Uint8List speechPcm(Uint8List raw, int sampleRate, int channels) {
  var samples = pcm16ToFloat(raw, channels: channels);
  if (sampleRate != 16000) {
    final resampler = AudioResampler(from: sampleRate, to: 16000);
    samples = Float32List.fromList([
      ...resampler.add(samples),
      // What the last window still held.
      ...resampler.add(Float32List(sampleRate ~/ 50)),
    ]);
  }
  final out = ByteData(samples.length * 2);
  for (var i = 0; i < samples.length; i++) {
    out.setInt16(
      i * 2,
      (samples[i] * 32768).round().clamp(-32768, 32767),
      Endian.little,
    );
  }
  return out.buffer.asUint8List();
}

/// Whether [pcm] never rises above a muted microphone's noise.
bool silentPcm(Uint8List pcm) {
  final data = ByteData.sublistView(pcm, 0, pcm.length & ~1);
  for (var i = 0; i < data.lengthInBytes; i += 2) {
    if (data.getInt16(i, Endian.little).abs() > 64) return false;
  }
  return true;
}

/// The header of a mono 16-bit WAV file with [bytes] of audio.
Uint8List wavHeader(int bytes, {int sampleRate = 16000}) {
  final out = ByteData(44);
  void tag(int at, String value) {
    for (var i = 0; i < 4; i++) {
      out.setUint8(at + i, value.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  out.setUint32(4, 36 + bytes, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  out
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, sampleRate, Endian.little)
    ..setUint32(28, sampleRate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  tag(36, 'data');
  out.setUint32(40, bytes, Endian.little);
  return out.buffer.asUint8List();
}
