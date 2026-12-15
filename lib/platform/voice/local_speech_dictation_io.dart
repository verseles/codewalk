import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show EventChannel;

import '../../shared/voice/local_stt.dart';
import '../../shared/voice/speech_dictation.dart';
import 'local_stt_engine_io.dart';

/// Dictation with the local model where the platform has no recognizer CodeWalk
/// uses: Linux and Windows (#625, ADR-069). It records until stopped, then
/// writes the words heard all at once.
SpeechDictation? createLocalSpeechDictation() {
  final controller = LocalSttController.instance;
  return controller == null ? null : LocalSpeechDictation(controller);
}

final class LocalSpeechDictation implements SpeechDictation {
  LocalSpeechDictation(this.controller, {SttRecorder? recorder})
    : _recorder = recorder ?? SttRecorder.platform();

  final LocalSttController controller;
  final SttRecorder _recorder;
  LocalSttEngine? _engine;
  _Recording? _recording;

  /// The longest a dictation records before it stops by itself.
  static const maxLength = Duration(minutes: 3);

  @override
  bool get supported => true;

  @override
  Future<bool> start({
    required void Function(String words, bool done) onWords,
    required void Function(double level) onLevel,
    required void Function(SpeechDictationEnd end) onEnd,
  }) async {
    await cancel();
    await controller.refresh();
    if (controller.state != LocalSttState.installed) {
      onEnd(SpeechDictationEnd.needsSetup);
      return false;
    }
    final directory = controller.store.directory(controller.model);
    final engine = _engine?.directory == directory
        ? _engine!
        : (_engine = LocalSttEngine(directory, controller.model));
    // The model loads while the user speaks.
    unawaited(engine.warmUp().catchError((Object _) {}));
    final Stream<Uint8List> audio;
    try {
      audio = await _recorder.open();
    } on Object {
      onEnd(SpeechDictationEnd.unavailable);
      return false;
    }
    final recording = _recording = _Recording(onWords, onEnd);
    recording.subscription = audio.listen(
      (chunk) {
        recording.bytes.add(chunk);
        onLevel(_level(chunk));
      },
      onError: (Object _) => _finish(recording, engine, keep: true),
      onDone: () => _finish(recording, engine, keep: true),
    );
    recording.limit = Timer(maxLength, stop);
    return true;
  }

  @override
  Future<void> stop() async {
    final recording = _recording;
    final engine = _engine;
    if (recording == null || engine == null) return;
    await _finish(recording, engine, keep: true);
  }

  @override
  Future<void> cancel() async {
    final recording = _recording;
    final engine = _engine;
    if (recording == null || engine == null) return;
    await _finish(recording, engine, keep: false);
  }

  Future<void> _finish(
    _Recording recording,
    LocalSttEngine engine, {
    required bool keep,
  }) async {
    if (recording.stopping) return;
    recording.stopping = true;
    recording.limit?.cancel();
    await recording.subscription?.cancel();
    await _recorder.close();
    if (identical(_recording, recording)) _recording = null;
    final bytes = recording.bytes.takeBytes();
    // Under a quarter second is a tap, not speech.
    if (!keep || bytes.length < 8000) {
      recording.onEnd(SpeechDictationEnd.finished);
      return;
    }
    try {
      final words = await engine.transcribe(pcm16ToFloat(bytes));
      if (words.isNotEmpty) recording.onWords(words, true);
      recording.onEnd(SpeechDictationEnd.finished);
    } on Object {
      recording.onEnd(SpeechDictationEnd.failed);
    }
  }

  /// The chunk's loudness in decibels, as the native recognizer reports it.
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

final class _Recording {
  _Recording(this.onWords, this.onEnd);

  final void Function(String words, bool done) onWords;
  final void Function(SpeechDictationEnd end) onEnd;
  final bytes = BytesBuilder(copy: false);
  // Cancelled by LocalSpeechDictation._finish, the one way a recording ends.
  // ignore: cancel_subscriptions
  StreamSubscription<Uint8List>? subscription;
  Timer? limit;
  bool stopping = false;
}

/// Raw 16 kHz mono s16le audio from the microphone.
abstract class SttRecorder {
  factory SttRecorder.platform() =>
      Platform.isWindows ? _WindowsRecorder() : _ProcessRecorder();

  Future<Stream<Uint8List>> open();
  Future<void> close();
}

/// Linux: the sound server's own recorder, on stdout.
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
      try {
        final process = _process = await Process.start(tool, args);
        unawaited(process.stderr.drain<void>());
        return process.stdout.map(Uint8List.fromList);
      } on ProcessException {
        continue;
      }
    }
    throw const ProcessException('pw-record', [], 'no recorder');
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
/// while this stream is listened to; untested on Windows hardware here
/// (ADR-069).
final class _WindowsRecorder implements SttRecorder {
  static const _audio = EventChannel('codewalk/windows_microphone_stream');

  @override
  Future<Stream<Uint8List>> open() async =>
      _audio.receiveBroadcastStream().map((chunk) => chunk as Uint8List);

  /// Cancelling the listen stops the capture.
  @override
  Future<void> close() async {}
}
