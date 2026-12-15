import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../shared/voice/local_stt.dart';
import '../../shared/voice/speech_dictation.dart';
import 'local_stt_engine_io.dart';

/// Dictation with the local model where the platform has no recognizer
/// CodeWalk uses: Linux and Windows (#625, ADR-069). It records until
/// stopped, then writes the words heard all at once.
SpeechDictation? createLocalSpeechDictation() {
  final controller = LocalSttController.instance;
  return controller == null ? null : LocalSpeechDictation(controller);
}

final class LocalSpeechDictation implements SpeechDictation {
  LocalSpeechDictation(this.controller, {SttRecorder? recorder})
    : _recorder = recorder ?? SttRecorder.platform() {
    // A model being removed ends the dictation and leaves memory, and its
    // files unlocked, first.
    controller.addReleaser(_releaseModel);
  }

  final LocalSttController controller;
  final SttRecorder _recorder;
  LocalSttEngine? _engine;
  _Session? _session;

  /// The longest a dictation records before it stops by itself.
  static const maxLength = Duration(minutes: 3);

  /// Under this much audio (a quarter second) is a tap, not speech.
  static const minBytes = 8000;

  @override
  bool get supported => true;

  @override
  Future<bool> start({
    required void Function(String words, bool done) onWords,
    required void Function(double level) onLevel,
    required void Function(SpeechDictationEnd end) onEnd,
  }) async {
    // The session exists from the tap, so a stop or a cancel at any point
    // while it starts ends it.
    final previous = _session;
    final session = _session = _Session(onWords, onEnd);
    if (previous != null) {
      _end(previous, SpeechDictationEnd.finished);
      await _release(previous);
    }
    if (session.ended) return false;
    await controller.refresh();
    if (session.ended) return false;
    if (controller.removing || controller.state != LocalSttState.installed) {
      _end(session, SpeechDictationEnd.needsSetup);
      return false;
    }
    final SttCapture capture;
    try {
      capture = await _recorder.open(abandoned: () => session.ended);
    } on SttCaptureException catch (error) {
      _end(session, error.end);
      return false;
    } on Object {
      _end(session, SpeechDictationEnd.failed);
      return false;
    }
    session.capture = capture;
    if (session.ended) {
      await _release(session);
      return false;
    }
    final directory = controller.store.directory(controller.model);
    final engine = session.engine = _engine?.directory == directory
        ? _engine!
        : (_engine = LocalSttEngine(directory, controller.model));
    // The model loads while the user speaks.
    unawaited(engine.warmUp().catchError((Object _) {}));
    session.subscription = capture.audio.listen(
      (chunk) {
        session.bytes.add(chunk);
        onLevel(_level(chunk));
      },
      onError: (Object _) => _finish(session, broken: true),
      onDone: () => _finish(session, broken: true),
    );
    session.limit = Timer(maxLength, stop);
    return true;
  }

  @override
  Future<void> stop() async {
    final session = _session;
    if (session == null) return;
    // Still starting: nothing was heard, and whatever opens is closed.
    if (session.subscription == null) {
      _end(session, SpeechDictationEnd.finished);
      return;
    }
    await _finish(session);
  }

  @override
  Future<void> cancel() async {
    final session = _session;
    if (session == null) return;
    // Ends now; words a decode finds later are dropped.
    _end(session, SpeechDictationEnd.finished);
    await _release(session);
  }

  void _end(_Session session, SpeechDictationEnd end) {
    if (session.ended) return;
    session.ended = true;
    if (identical(_session, session)) _session = null;
    session.onEnd(end);
  }

  /// Stops [session]'s own capture, never another one's.
  Future<void> _release(_Session session) async {
    final capture = session.capture;
    if (session.released || capture == null) return;
    session.released = true;
    session.limit?.cancel();
    await session.subscription?.cancel();
    await capture.close();
  }

  /// Ends the recording and writes what it heard; [broken] when the audio
  /// stopped by itself rather than by a stop, which then ends as a failure
  /// after writing what was heard.
  Future<void> _finish(_Session session, {bool broken = false}) async {
    if (session.stopping || session.ended) return;
    session.stopping = true;
    await _release(session);
    if (session.ended) return;
    final bytes = session.bytes.takeBytes();
    final engine = session.engine;
    final end = broken
        ? SpeechDictationEnd.failed
        : SpeechDictationEnd.finished;
    if (bytes.length < minBytes || engine == null) {
      _end(session, end);
      return;
    }
    try {
      final words = await engine.transcribe(pcm16ToFloat(bytes));
      if (session.ended) return;
      if (words.isNotEmpty) session.onWords(words, true);
      _end(session, end);
    } on Object {
      _end(session, SpeechDictationEnd.failed);
    }
  }

  /// Before the model is removed: the dictation ends without writing, and
  /// the recognizer frees it. False when it would not let go in time.
  Future<bool> _releaseModel() async {
    await cancel();
    final engine = _engine;
    _engine = null;
    return engine?.dispose() ?? Future.value(true);
  }

  /// The chunk's loudness in decibels above a floor of -50 dB, so silence
  /// is 0 like any quiet room.
  static double _level(Uint8List chunk) {
    final data = ByteData.sublistView(chunk, 0, chunk.length & ~1);
    final count = data.lengthInBytes ~/ 2;
    if (count == 0) return 0;
    var sum = 0.0;
    for (var i = 0; i < count; i++) {
      final s = data.getInt16(i * 2, Endian.little) / 32768;
      sum += s * s;
    }
    final rms = math.sqrt(sum / count);
    if (rms <= 0) return 0;
    return math.max(-50, 20 * math.log(rms) / math.ln10) + 50;
  }
}

final class _Session {
  _Session(this.onWords, this.onEnd);

  final void Function(String words, bool done) onWords;
  final void Function(SpeechDictationEnd end) onEnd;
  final bytes = BytesBuilder(copy: false);
  LocalSttEngine? engine;
  SttCapture? capture;
  // Cancelled by LocalSpeechDictation._release, the one way a recording
  // ends.
  // ignore: cancel_subscriptions
  StreamSubscription<Uint8List>? subscription;
  Timer? limit;
  bool stopping = false;
  bool released = false;
  bool ended = false;
}

/// Why the microphone could not start.
final class SttCaptureException implements Exception {
  const SttCaptureException(this.end);
  final SpeechDictationEnd end;
}

/// One recording: its audio, and how to stop exactly it.
final class SttCapture {
  SttCapture(this.audio, this._close);

  final Stream<Uint8List> audio;
  final Future<void> Function() _close;
  bool _closed = false;

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _close();
  }
}

/// Raw 16 kHz mono s16le audio from the microphone. [open] returns once
/// audio flows, or throws [SttCaptureException]; it gives up early when
/// [abandoned] turns true.
abstract class SttRecorder {
  factory SttRecorder.platform() =>
      Platform.isWindows ? SttRecorder.windows() : SttRecorder.linux();

  /// The sound server's own recorder, on stdout.
  factory SttRecorder.linux() = _ProcessRecorder;

  /// The runner's WASAPI capture.
  factory SttRecorder.windows() = _WindowsRecorder;

  Future<SttCapture> open({required bool Function() abandoned});
}

/// [source]'s audio once its first chunk arrives, with that chunk first.
/// It throws when [source] ends, fails or stays silent for [wait] before
/// that; capture that started and gave nothing can be retried, so it fails
/// rather than counting as unavailable.
@visibleForTesting
Future<SttCapture> flowingCapture(
  Stream<Uint8List> source, {
  Future<void> Function()? onClose,
  bool Function()? abandoned,
  Duration wait = const Duration(seconds: 3),
  SpeechDictationEnd Function(Object error)? classify,
}) async {
  final out = StreamController<Uint8List>();
  final first = Completer<void>();
  final subscription = source.listen(
    (chunk) {
      out.add(chunk);
      if (!first.isCompleted) first.complete();
    },
    onError: (Object error) {
      if (first.isCompleted) {
        out.addError(error);
      } else {
        first.completeError(
          SttCaptureException(
            classify?.call(error) ?? SpeechDictationEnd.failed,
          ),
        );
      }
    },
    onDone: () {
      if (!first.isCompleted) {
        first.completeError(
          const SttCaptureException(SpeechDictationEnd.failed),
        );
      }
      unawaited(out.close());
    },
  );
  // The source stops when the capture closes, listened to or not.
  Future<void> close() async {
    await subscription.cancel();
    await onClose?.call();
  }

  // A dictation that ends while it waits stops waiting.
  final watch = abandoned == null
      ? null
      : Timer.periodic(const Duration(milliseconds: 100), (_) {
          if (abandoned() && !first.isCompleted) {
            first.completeError(
              const SttCaptureException(SpeechDictationEnd.finished),
            );
          }
        });
  try {
    await first.future.timeout(wait);
  } on Object catch (error) {
    await close();
    if (error is SttCaptureException) rethrow;
    throw const SttCaptureException(SpeechDictationEnd.failed);
  } finally {
    watch?.cancel();
  }
  return SttCapture(out.stream, close);
}

/// Linux: the first of the sound server's recorders that delivers audio;
/// one that cannot record gives way to the next.
final class _ProcessRecorder implements SttRecorder {
  static const _tools = <String, List<String>>{
    'pw-record': [
      '--raw',
      '--format',
      's16',
      '--rate',
      '16000',
      '--channels',
      '1',
      '-',
    ],
    'parecord': ['--raw', '--format=s16le', '--rate=16000', '--channels=1'],
    'arecord': [
      '-q',
      '-t',
      'raw',
      '-f',
      'S16_LE',
      '-r',
      '16000',
      '-c',
      '1',
      '-',
    ],
  };

  @override
  Future<SttCapture> open({required bool Function() abandoned}) async {
    var started = false;
    for (final MapEntry(key: tool, value: args) in _tools.entries) {
      if (abandoned()) break;
      final Process process;
      try {
        process = await Process.start(tool, args);
      } on ProcessException {
        continue;
      }
      started = true;
      unawaited(process.stderr.drain<void>());
      try {
        return await flowingCapture(
          process.stdout.map(Uint8List.fromList),
          onClose: () => _stop(process),
          abandoned: abandoned,
        );
      } on SttCaptureException {
        await _stop(process);
      }
    }
    // With no recorder installed, Settings > Voice input says which to
    // install; one that ran and gave nothing may work on the next try.
    throw SttCaptureException(
      started ? SpeechDictationEnd.failed : SpeechDictationEnd.needsSetup,
    );
  }

  static Future<void> _stop(Process process) async {
    process.kill(ProcessSignal.sigint);
    await process.exitCode.timeout(
      const Duration(seconds: 2),
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
  }
}

/// Windows: the runner's WASAPI capture kept from v1
/// (`windows/runner/windows_microphone_plugin.cpp`, #478), 16 kHz mono s16le
/// while its stream is listened to; untested on Windows hardware here
/// (ADR-069).
final class _WindowsRecorder implements SttRecorder {
  static const _control = MethodChannel('codewalk/windows_microphone');
  static const _audio = EventChannel('codewalk/windows_microphone_stream');

  /// A refusal is the user's to lift; anything else may pass, so the mic
  /// stays on to try again.
  static SpeechDictationEnd _endFor(String? status) => switch (status) {
    'denied' => SpeechDictationEnd.denied,
    _ => SpeechDictationEnd.failed,
  };

  /// The channel's listen and cancel are global, so one capture at a time:
  /// a new one starts only after the previous one stopped, or its cancel
  /// would stop the new one.
  static Future<void> _idle = Future.value();

  @override
  Future<SttCapture> open({required bool Function() abandoned}) async {
    final previous = _idle;
    final done = Completer<void>();
    _idle = done.future;
    await previous;
    var handedOver = false;
    try {
      // A refusal at listen time never reaches the stream, so ask first.
      final String? status;
      try {
        status = await _control.invokeMethod<String>('probe');
      } on Object {
        throw const SttCaptureException(SpeechDictationEnd.failed);
      }
      if (status != 'allowed') throw SttCaptureException(_endFor(status));
      if (abandoned()) {
        throw const SttCaptureException(SpeechDictationEnd.finished);
      }
      // Cancelling the listen stops the capture; then the next may start.
      final capture = await flowingCapture(
        _audio.receiveBroadcastStream().map((chunk) => chunk as Uint8List),
        onClose: () async {
          if (!done.isCompleted) done.complete();
        },
        abandoned: abandoned,
        classify: (error) =>
            _endFor(error is PlatformException ? error.code : null),
      );
      handedOver = true;
      return capture;
    } finally {
      // flowingCapture closed on failure already; this covers the rest.
      if (!handedOver && !done.isCompleted) done.complete();
    }
  }
}
