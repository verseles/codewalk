import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../../shared/voice/stt_model_catalog.dart';
import 'stt_worker_io.dart';
import 'tinyasr_engine_io.dart';

/// An installed local model, loaded on demand (#625, #640).
abstract interface class LocalSttEngine {
  /// [model]'s engine, from its files in [directory]. It loads only after
  /// [after], the release of the engine before it.
  factory LocalSttEngine(
    String directory,
    SttModel model, {
    Future<bool>? after,
  }) {
    final files = [
      for (final name in model.files)
        '$directory${Platform.pathSeparator}$name',
    ];
    return switch (model.engine) {
      SttEngineKind.sherpa => SherpaSttEngine(model, files, after: after),
      SttEngineKind.tinyasr => TinyAsrEngine(model, files, after: after),
    };
  }

  SttModel get model;

  /// Loads the model ahead of the first words.
  Future<void> warmUp();

  /// Starts hearing one dictation, in [language] where the model asks for
  /// one. [onWords] gets the words so far from an engine that writes while
  /// the user speaks, and [onError] a failure before the take is finished.
  SttTake take({
    String? language,
    required void Function(String words) onWords,
    required void Function() onError,
  });

  /// Frees the model; a later take loads it again. False when its memory
  /// could not be freed.
  Future<bool> dispose();
}

/// One dictation's audio on its way to words.
abstract interface class SttTake {
  /// Adds raw s16le audio of [channels] interleaved channels.
  void add(Uint8List pcm, {required int sampleRate, required int channels});

  /// The final words; throws when the engine failed.
  Future<String> finish();

  /// Drops the take: nothing more is written.
  void cancel();
}

/// Parakeet through sherpa-onnx (ADR-069): it records, then writes the words
/// all at once.
final class SherpaSttEngine implements LocalSttEngine {
  SherpaSttEngine(
    this.model,
    List<String> files, {
    Future<bool>? after,
    @visibleForTesting void Function(SttWorkerSetup setup) worker = _serve,
  }) : _worker = SttWorker(worker, files, after: after);

  @override
  final SttModel model;
  final SttWorker _worker;

  /// A long take gets twice its own length to decode.
  static Duration limitFor(int samples, int sampleRate) {
    final length = Duration(seconds: 2 * samples ~/ math.max(1, sampleRate));
    return length > SttWorker.limit ? length : SttWorker.limit;
  }

  /// The text of mono [samples] from -1 to 1; the engine resamples a rate
  /// other than the model's 16 kHz.
  Future<String> transcribe(
    Float32List samples, {
    int sampleRate = 16000,
  }) async => (await _worker.ask((
    samples,
    sampleRate,
  ), limit: limitFor(samples.length, sampleRate))).toString().trim();

  @override
  Future<void> warmUp() => _worker.warmUp();

  @override
  SttTake take({
    String? language,
    required void Function(String words) onWords,
    required void Function() onError,
  }) => _SherpaTake(this);

  @override
  Future<bool> dispose() => _worker.dispose();
}

final class _SherpaTake implements SttTake {
  _SherpaTake(this._engine);

  final SherpaSttEngine _engine;
  final _bytes = BytesBuilder(copy: false);
  int _sampleRate = 16000;
  int _channels = 1;

  @override
  void add(Uint8List pcm, {required int sampleRate, required int channels}) {
    _sampleRate = sampleRate;
    _channels = channels;
    _bytes.add(pcm);
  }

  @override
  Future<String> finish() => _engine.transcribe(
    pcm16ToFloat(_bytes.takeBytes(), channels: _channels),
    sampleRate: _sampleRate,
  );

  @override
  void cancel() => _bytes.clear();
}

void _serve(SttWorkerSetup setup) {
  final (ready, files) = setup;
  final [encoder, decoder, joiner, tokens] = files;
  final sherpa.OfflineRecognizer recognizer;
  try {
    sherpa.initBindings();
    recognizer = sherpa.OfflineRecognizer(
      sherpa.OfflineRecognizerConfig(
        model: sherpa.OfflineModelConfig(
          transducer: sherpa.OfflineTransducerModelConfig(
            encoder: encoder,
            decoder: decoder,
            joiner: joiner,
          ),
          tokens: tokens,
          modelType: 'nemo_transducer',
          numThreads: 2,
          debug: false,
        ),
      ),
    );
  } on Object catch (error) {
    ready.send('$error');
    return;
  }
  serveStt(ready, (request) {
    final (samples, rate) = request as (Float32List, int);
    final stream = recognizer.createStream();
    try {
      stream.acceptWaveform(samples: samples, sampleRate: rate);
      recognizer.decode(stream);
      return recognizer.getResult(stream).text;
    } finally {
      stream.free();
    }
  }, recognizer.free);
}

/// Raw s16le samples as floats from -1 to 1, the interleaved [channels]
/// averaged into one.
Float32List pcm16ToFloat(Uint8List bytes, {int channels = 1}) {
  final count = bytes.length ~/ (2 * channels);
  final data = ByteData.sublistView(bytes, 0, count * 2 * channels);
  final out = Float32List(count);
  for (var i = 0; i < count; i++) {
    var sum = 0;
    for (var c = 0; c < channels; c++) {
      sum += data.getInt16((i * channels + c) * 2, Endian.little);
    }
    out[i] = sum / (32768 * channels);
  }
  return out;
}
