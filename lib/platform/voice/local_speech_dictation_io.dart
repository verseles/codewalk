import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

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
    // A removed model leaves memory, and its files unlocked, first.
    controller.addReleaser(_releaseEngine);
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
    await cancel();
    // The session exists from the first moment, so a stop or a cancel while
    // it starts ends it.
    final session = _session = _Session(onWords, onEnd);
    await controller.refresh();
    if (session.ended) return false;
    if (controller.state != LocalSttState.installed) {
      _end(session, SpeechDictationEnd.needsSetup);
      return false;
    }
    final Stream<Uint8List> audio;
    try {
      audio = await _recorder.open();
    } on SttCaptureException catch (error) {
      _end(session, error.end);
      return false;
    } on Object {
      _end(session, SpeechDictationEnd.failed);
      return false;
    }
    if (session.ended) {
      await _recorder.close();
      return false;
    }
    final directory = controller.store.directory(controller.model);
    final engine = session.engine = _engine?.directory == directory
        ? _engine!
        : (_engine = LocalSttEngine(directory, controller.model));
    // The model loads while the user speaks.
    unawaited(engine.warmUp().catchError((Object _) {}));
    session.subscription = audio.listen(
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
    // Still starting: nothing was heard.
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

  Future<void> _release(_Session session) async {
    if (session.released) return;
    session.released = true;
    session.limit?.cancel();
    await session.subscription?.cancel();
    await _recorder.close();
  }

  /// Ends the recording and writes what it heard; [broken] when the audio
  /// stopped by itself rather than by a stop.
  Future<void> _finish(_Session session, {bool broken = false}) async {
    if (session.stopping || session.ended) return;
    session.stopping = true;
    await _release(session);
    final bytes = session.bytes.takeBytes();
    final engine = session.engine;
    if (bytes.length < minBytes || engine == null) {
      _end(
        session,
        broken ? SpeechDictationEnd.failed : SpeechDictationEnd.finished,
      );
      return;
    }
    try {
      final words = await engine.transcribe(pcm16ToFloat(bytes));
      if (session.ended) return;
      if (words.isNotEmpty) session.onWords(words, true);
      _end(session, SpeechDictationEnd.finished);
    } on Object {
      _end(session, SpeechDictationEnd.failed);
    }
  }

  Future<void> _releaseEngine() async {
    final engine = _engine;
    _engine = null;
    await engine?.dispose();
  }

  /// The chunk's loudness in decibels; the mic scales it to the room.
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
    return rms <= 0 ? -50 : math.max(-50, 20 * math.log(rms) / math.ln10) + 50;
  }
}

final class _Session {
  _Session(this.onWords, this.onEnd);

  final void Function(String words, bool done) onWords;
  final void Function(SpeechDictationEnd end) onEnd;
  final bytes = BytesBuilder(copy: false);
  LocalSttEngine? engine;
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

/// Raw 16 kHz mono s16le audio from the microphone. [open] returns once
/// audio flows, or throws [SttCaptureException].
abstract class SttRecorder {
  factory SttRecorder.platform() =>
      Platform.isWindows ? _WindowsRecorder() : _ProcessRecorder();

  Future<Stream<Uint8List>> open();
  Future<void> close();
}

/// [source] once its first chunk arrives, with that chunk first; throws
/// when it ends, fails or stays silent for [wait] before that.
Future<Stream<Uint8List>> _flowing(
  Stream<Uint8List> source, {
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
          const SttCaptureException(SpeechDictationEnd.unavailable),
        );
      }
      unawaited(out.close());
    },
  );
  out.onCancel = subscription.cancel;
  try {
    await first.future.timeout(wait);
  } on Object catch (error) {
    await subscription.cancel();
    if (error is SttCaptureException) rethrow;
    throw const SttCaptureException(SpeechDictationEnd.unavailable);
  }
  return out.stream;
}

/// Linux: the sound server's own recorder, on stdout; one that cannot
/// record gives way to the next.
final class _ProcessRecorder implements SttRecorder {
  Process? _process;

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
  Future<Stream<Uint8List>> open() async {
    for (final MapEntry(key: tool, value: args) in _tools.entries) {
      final Process process;
      try {
        process = await Process.start(tool, args);
      } on ProcessException {
        continue;
      }
      unawaited(process.stderr.drain<void>());
      _process = process;
      try {
        return await _flowing(process.stdout.map(Uint8List.fromList));
      } on SttCaptureException {
        process.kill(ProcessSignal.sigkill);
        _process = null;
      }
    }
    throw const SttCaptureException(SpeechDictationEnd.unavailable);
  }

  @override
  Future<void> close() async {
    final process = _process;
    _process = null;
    if (process == null) return;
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

  static SpeechDictationEnd _endFor(String? status) => switch (status) {
    'denied' => SpeechDictationEnd.denied,
    'noInputDevice' => SpeechDictationEnd.unavailable,
    _ => SpeechDictationEnd.failed,
  };

  @override
  Future<Stream<Uint8List>> open() async {
    // A refusal at listen time never reaches the stream, so ask first.
    final String? status;
    try {
      status = await _control.invokeMethod<String>('probe');
    } on Object {
      throw const SttCaptureException(SpeechDictationEnd.failed);
    }
    if (status != 'allowed') throw SttCaptureException(_endFor(status));
    return _flowing(
      _audio.receiveBroadcastStream().map((chunk) => chunk as Uint8List),
      classify: (error) =>
          _endFor(error is PlatformException ? error.code : null),
    );
  }

  /// Cancelling the listen stops the capture.
  @override
  Future<void> close() async {}
}
