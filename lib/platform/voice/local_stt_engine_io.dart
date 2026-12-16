import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../../shared/voice/stt_model_catalog.dart';

/// The local model, loaded once in an isolate of its own so a decode never
/// holds the interface (#625, ADR-069).
final class LocalSttEngine {
  LocalSttEngine(
    this.directory,
    this.model, {
    @visibleForTesting void Function(LocalSttSetup setup) worker = _serve,
  }) : _entry = worker;

  final void Function(LocalSttSetup setup) _entry;

  /// The installed model's folder.
  final String directory;
  final SttModel model;

  /// The longest a load may take, and one decode of a short take, before it
  /// counts as failed; a longer take gets twice its own length.
  static const decodeLimit = Duration(minutes: 2);

  static Duration limitFor(int samples, int sampleRate) {
    final length = Duration(seconds: 2 * samples ~/ math.max(1, sampleRate));
    return length > decodeLimit ? length : decodeLimit;
  }

  /// The decodes asked for and not answered yet, and the last release: a
  /// release waits for the decodes asked before it, and a load for the
  /// release asked before it, so two copies of the model never overlap.
  final _decodes = <Future<void>>{};
  Future<bool>? _release;

  Future<SendPort>? _worker;
  Isolate? _isolate;
  Completer<void>? _exited;

  /// The current worker's decodes; each worker fails only its own.
  Set<Completer<Object?>> _pending = {};

  /// A worker was killed with the model still loaded: its memory, and on
  /// Windows the lock on its files, last until the app quits.
  bool _leaked = false;

  /// The text of mono [samples] from -1 to 1; the engine resamples a rate
  /// other than the model's 16 kHz.
  Future<String> transcribe(Float32List samples, {int sampleRate = 16000}) {
    final words = _transcribe(samples, sampleRate, [..._decodes], _release);
    late final Future<void> decode;
    decode = words
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => _decodes.remove(decode));
    _decodes.add(decode);
    return words;
  }

  Future<String> _transcribe(
    Float32List samples,
    int sampleRate,
    List<Future<void>> before,
    Future<bool>? release,
  ) async {
    // The worker takes one at a time: the limit counts from its own turn.
    await Future.wait(before);
    // Only the release asked before it: a later one waits for this decode.
    final worker = await _load(release);
    final reply = ReceivePort();
    final done = Completer<Object?>();
    final pending = _pending..add(done);
    reply.listen((message) {
      if (!done.isCompleted) done.complete(message);
    });
    try {
      worker.send((samples, sampleRate, reply.sendPort));
      final Object? result;
      try {
        result = await done.future.timeout(
          limitFor(samples.length, sampleRate),
        );
      } on TimeoutException {
        // A stuck worker would hold every later decode: the next one starts
        // a fresh isolate.
        _kill();
        rethrow;
      }
      if (result is String) return result.trim();
      // A failure comes as (false, why).
      throw StateError('$result');
    } finally {
      pending.remove(done);
      reply.close();
    }
  }

  /// Loads the model ahead of the first decode.
  Future<void> warmUp() async => _load(_release);

  Future<SendPort> _load(Future<bool>? release) async {
    await release;
    return await (_worker ??= _spawn());
  }

  /// Frees the model and ends its isolate, after the decodes asked for so
  /// far; a later decode loads it again. True when the worker freed it itself
  /// (Windows keeps a loaded model file locked).
  Future<bool> dispose() {
    final before = [..._decodes];
    final previous = _release;
    return _release = () async {
      await previous;
      // Each ends within its own limit.
      await Future.wait(before);
      return _free();
    }();
  }

  Future<bool> _free() async {
    final worker = _worker;
    if (worker == null) return !_leaked;
    var freed = false;
    try {
      (await worker).send(null);
      await _exited?.future.timeout(const Duration(seconds: 3));
      freed = true;
    } on Object {
      // A worker that failed to start, or will not stop, is killed below.
    }
    _kill(freed: freed);
    // A load that failed left nothing behind.
    return !_leaked;
  }

  void _kill({bool freed = false}) {
    final isolate = _isolate;
    if (isolate != null && !freed) _leaked = true;
    _worker = null;
    _isolate = null;
    _pending = {};
    isolate?.kill(priority: Isolate.immediate);
  }

  Future<SendPort> _spawn() async {
    final ready = ReceivePort();
    final exit = ReceivePort();
    final exited = _exited = Completer<void>();
    final pending = _pending = {};
    final sep = directory.contains('\\') ? '\\' : '/';
    String file(String name) => '$directory$sep$name';
    // An isolate that dies fails what it was asked, and the next decode
    // starts another.
    exit.listen((_) {
      exit.close();
      if (!exited.isCompleted) exited.complete();
      for (final decode in [...pending]) {
        if (!decode.isCompleted) {
          decode.complete((false, 'the recognizer stopped'));
        }
      }
      if (identical(_exited, exited)) {
        _worker = null;
        _isolate = null;
      }
    });
    try {
      _isolate = await Isolate.spawn(
        _entry,
        (
          ready.sendPort,
          file(model.encoder),
          file(model.decoder),
          file(model.joiner),
          file(model.tokens),
        ),
        debugName: 'local speech',
        onExit: exit.sendPort,
        onError: exit.sendPort,
      );
      // A worker that dies while it loads never answers, so its exit ends
      // the wait too.
      final first = await Future.any<Object?>([
        ready.first,
        exited.future.then((_) => 'the recognizer stopped while loading'),
      ]).timeout(decodeLimit);
      if (first is SendPort) return first;
      throw StateError('$first');
    } catch (error) {
      // Still loading when killed, it may hold the files until the app quits.
      if (error is TimeoutException) _leaked = true;
      _worker = null;
      _isolate?.kill(priority: Isolate.immediate);
      _isolate = null;
      rethrow;
    } finally {
      ready.close();
    }
  }
}

/// What a worker starts with: where to answer, then the encoder, decoder,
/// joiner and tokens files.
typedef LocalSttSetup = (SendPort, String, String, String, String);

void _serve(LocalSttSetup setup) {
  final (ready, encoder, decoder, joiner, tokens) = setup;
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
  final requests = ReceivePort();
  ready.send(requests.sendPort);
  requests.listen((message) {
    // Null asks the worker to free the model and end.
    if (message == null) {
      recognizer.free();
      requests.close();
      return;
    }
    final (samples, rate, reply) = message as (Float32List, int, SendPort);
    sherpa.OfflineStream? stream;
    try {
      stream = recognizer.createStream();
      stream.acceptWaveform(samples: samples, sampleRate: rate);
      recognizer.decode(stream);
      reply.send(recognizer.getResult(stream).text);
    } on Object catch (error) {
      reply.send((false, '$error'));
    } finally {
      stream?.free();
    }
  });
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
