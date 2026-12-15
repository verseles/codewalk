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

  Future<SendPort>? _worker;
  Isolate? _isolate;

  /// The text of 16 kHz mono [samples] from -1 to 1.
  Future<String> transcribe(Float32List samples) async {
    final worker = await (_worker ??= _spawn());
    final reply = ReceivePort();
    worker.send((samples, reply.sendPort));
    final result = await reply.first;
    reply.close();
    if (result is String) return result.trim();
    throw StateError('$result');
  }

  /// Loads the model ahead of the first decode.
  Future<void> warmUp() async {
    await (_worker ??= _spawn());
  }

  void dispose() {
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _worker = null;
  }

  Future<SendPort> _spawn() async {
    final ready = ReceivePort();
    final sep = directory.contains('\\') ? '\\' : '/';
    String file(String name) => '$directory$sep$name';
    try {
      _isolate = await Isolate.spawn(_serve, (
        ready.sendPort,
        file(model.encoder),
        file(model.decoder),
        file(model.joiner),
        file(model.tokens),
      ), debugName: 'local speech');
      final first = await ready.first;
      if (first is SendPort) return first;
      throw StateError('$first');
    } catch (_) {
      _worker = null;
      dispose();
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
    final (samples, reply) = message as (Float32List, SendPort);
    try {
      final stream = recognizer.createStream();
      stream.acceptWaveform(samples: samples, sampleRate: 16000);
      recognizer.decode(stream);
      final text = recognizer.getResult(stream).text;
      stream.free();
      reply.send(text);
    } on Object catch (error) {
      reply.send(error);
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
