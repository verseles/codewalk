import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:tinyasr/tinyasr.dart';

import '../../shared/voice/stt_model_catalog.dart';
import '../../shared/voice/tinyasr_transcript.dart';
import 'audio_resampler.dart';
import 'local_stt_engine_io.dart';
import 'stt_worker_io.dart';

/// tinyasr (#640, ADR-070): it writes while the user speaks, in the one
/// language chosen.
final class TinyAsrEngine implements LocalSttEngine {
  TinyAsrEngine(
    this.model,
    List<String> files, {
    Future<bool>? after,
    @visibleForTesting void Function(SttWorkerSetup setup) worker = _serve,
  }) : _worker = SttWorker(worker, files, after: after);

  @override
  final SttModel model;
  final SttWorker _worker;
  int _takes = 0;

  @visibleForTesting
  bool get loaded => _worker.loaded;

  @override
  Future<void> warmUp() => _worker.warmUp();

  @override
  SttTake take({
    String? language,
    required void Function(String words) onWords,
    required void Function() onError,
  }) => _TinyAsrTake(
    _worker,
    ++_takes,
    model.languages.contains(language) ? language! : model.languages.first,
    onWords,
    onError,
  );

  @override
  Future<bool> dispose() => _worker.dispose();
}

/// What the worker is asked: audio of a take (its first begins the take, in
/// [language]), its end, or dropping it.
typedef TinyAsrRequest = ({
  int take,
  String language,
  Float32List? audio,
  bool finish,
});

final class _TinyAsrTake implements SttTake {
  _TinyAsrTake(
    this._worker,
    this._id,
    this._language,
    this._onWords,
    this._onError,
  );

  final SttWorker _worker;
  final int _id;
  final String _language;
  final void Function(String words) _onWords;
  final void Function() _onError;
  final _transcript = TinyAsrTranscript();

  /// Heard and not sent yet: one request runs at a time, and audio that comes
  /// meanwhile joins the next, so a slow device falls behind without a queue.
  final _waiting = <Float32List>[];
  AudioResampler? _resampler;
  Future<void>? _sending;
  Object? _failure;
  bool _ended = false;

  /// Cancelled, also while it finishes: the worker is asked nothing more.
  bool _dropped = false;

  /// Whether the worker heard of this take.
  bool _sent = false;
  String _shown = '';

  static const _rate = 16000;

  @override
  void add(Uint8List pcm, {required int sampleRate, required int channels}) {
    if (_ended || _failure != null) return;
    var samples = pcm16ToFloat(pcm, channels: channels);
    if (sampleRate != _rate) {
      if (_resampler?.from != sampleRate) {
        _resampler = AudioResampler(from: sampleRate, to: _rate);
      }
      samples = _resampler!.add(samples);
    }
    if (samples.isEmpty) return;
    _waiting.add(samples);
    _sending ??= _send();
  }

  Future<void> _send() async {
    try {
      while (_waiting.isNotEmpty) {
        final events = await _ask(audio: _drain());
        // Once it ends, only its final text is written.
        if (!_transcript.add(events) || _ended) continue;
        final words = _transcript.text;
        if (words == _shown) continue;
        _shown = words;
        _onWords(words);
      }
    } on Object catch (error) {
      _failure = error;
      _waiting.clear();
      if (!_ended) _onError();
    } finally {
      _sending = null;
    }
  }

  Float32List _drain() {
    if (_waiting.length == 1) return _waiting.removeLast();
    final out = Float32List(
      _waiting.fold(0, (sum, chunk) => sum + chunk.length),
    );
    var at = 0;
    for (final chunk in _waiting) {
      out.setAll(at, chunk);
      at += chunk.length;
    }
    _waiting.clear();
    return out;
  }

  Future<List<Object?>> _ask({Float32List? audio, bool finish = false}) async {
    _sent = true;
    final request = (
      take: _id,
      language: _language,
      audio: audio,
      finish: finish,
    );
    return await _worker.ask(request) as List<Object?>;
  }

  @override
  Future<String> finish() async {
    _ended = true;
    await _sending;
    if (_dropped) return '';
    if (_failure case final failure?) throw failure;
    return _transcript.finish(await _ask(finish: true));
  }

  @override
  void cancel() {
    if (_dropped) return;
    _ended = _dropped = true;
    _waiting.clear();
    // No model is loaded just to drop a take it never heard.
    if (!_sent) return;
    unawaited(_ask().then<void>((_) {}, onError: (Object _) {}));
  }
}

void _serve(SttWorkerSetup setup) {
  final (ready, files) = setup;
  final [recognizer, voiceDetector] = files;
  final TinyAsrModels models;
  try {
    models = TinyAsrModels.load(
      recognizer: recognizer,
      voiceDetector: voiceDetector,
      threads: 2,
    );
  } on Object catch (error) {
    // Built without the library, a file it refuses, or one that is gone.
    ready.send('$error');
    return;
  }
  TinyAsrSession? session;
  var take = 0;
  void end() {
    session?.free();
    session = null;
  }

  serveStt(
    ready,
    (request) {
      final (take: id, :language, :audio, :finish) = request as TinyAsrRequest;
      if (id != take) {
        end();
        take = id;
      }
      if (audio == null && !finish) {
        end();
        return const <Object?>[];
      }
      final current = session ??= models.session(
        language,
        // Half the work of the default for the same errors (#640).
        lowCpu: Platform.isAndroid,
      );
      if (audio != null) return current.push(audio);
      try {
        return current.finish();
      } finally {
        end();
      }
    },
    () {
      end();
      models.free();
    },
  );
}
