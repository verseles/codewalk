import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../../shared/voice/stt_model_catalog.dart';

/// The local model, loaded once in an isolate of its own so a decode never
/// holds the interface (#625, ADR-069).
final class LocalSttEngine {
  LocalSttEngine(this.directory, this.model);

  /// The installed model's folder.
  final String directory;
  final SttModel model;

  /// The longest one decode may take before it counts as failed.
  static const decodeLimit = Duration(minutes: 2);

  Future<SendPort>? _worker;
  Isolate? _isolate;
  Completer<void>? _exited;

  /// The current worker's decodes; each worker fails only its own.
  Set<Completer<Object?>> _pending = {};

  /// A worker was killed with the model still loaded: its memory, and on
  /// Windows the lock on its files, last until the app quits.
  bool _leaked = false;

  /// The text of 16 kHz mono [samples] from -1 to 1.
  Future<String> transcribe(Float32List samples) async {
    final worker = await (_worker ??= _spawn());
    final reply = ReceivePort();
    final done = Completer<Object?>();
    final pending = _pending..add(done);
    reply.listen((message) {
      if (!done.isCompleted) done.complete(message);
    });
    try {
      worker.send((samples, reply.sendPort));
      final Object? result;
      try {
        result = await done.future.timeout(decodeLimit);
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
  Future<void> warmUp() async {
    await (_worker ??= _spawn());
  }

  /// Frees the model and ends its isolate; a later decode loads it again.
  /// True when the worker freed it itself (Windows keeps a loaded model file
  /// locked); it waits for a decode in progress to end first.
  Future<bool> dispose() async {
    final worker = _worker;
    final exited = _exited;
    if (worker == null) return !_leaked;
    var freed = false;
    try {
      (await worker).send(null);
      await exited?.future.timeout(
        _pending.isEmpty
            ? const Duration(seconds: 3)
            : decodeLimit + const Duration(seconds: 3),
      );
      freed = true;
    } on Object {
      // A worker that failed to start, or will not stop, is killed below.
    }
    _kill(freed: freed);
    return freed && !_leaked;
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
        _serve,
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
    } catch (_) {
      _worker = null;
      _isolate?.kill(priority: Isolate.immediate);
      _isolate = null;
      rethrow;
    } finally {
      ready.close();
    }
  }
}

void _serve((SendPort, String, String, String, String) setup) {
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
    final (samples, reply) = message as (Float32List, SendPort);
    sherpa.OfflineStream? stream;
    try {
      stream = recognizer.createStream();
      stream.acceptWaveform(samples: samples, sampleRate: 16000);
      recognizer.decode(stream);
      reply.send(recognizer.getResult(stream).text);
    } on Object catch (error) {
      reply.send((false, '$error'));
    } finally {
      stream?.free();
    }
  });
}

/// Raw s16le samples as floats from -1 to 1.
Float32List pcm16ToFloat(Uint8List bytes) {
  final count = bytes.length ~/ 2;
  final data = ByteData.sublistView(bytes, 0, count * 2);
  final out = Float32List(count);
  for (var i = 0; i < count; i++) {
    out[i] = data.getInt16(i * 2, Endian.little) / 32768;
  }
  return out;
}
