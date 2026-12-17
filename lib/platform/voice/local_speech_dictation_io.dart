import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:record_platform_interface/record_platform_interface.dart';

import '../../shared/voice/local_stt.dart';
import '../../shared/voice/speech_dictation.dart';
import '../../shared/voice/stt_model_catalog.dart';
import '../storage/metadata_store.dart';
import 'api_speech_dictation_io.dart';
import 'local_stt_engine_io.dart';

/// Dictation with what Settings > Voice input says, kept in [metadata]
/// (#640, ADR-070, ADR-071): a local model, a speech-to-text service, or on
/// Android and macOS also the platform's own recognizer. Null where no local
/// model can run.
SpeechDictation? createLocalSpeechDictation(V2MetadataStore metadata) {
  final controller = LocalSttController.instance?..attach(metadata);
  if (controller == null) return null;
  return ChoosingSpeechDictation(
    controller,
    LocalSpeechDictation(controller),
    localSttOptional ? NativeSpeechDictation() : null,
    ApiSpeechDictation(controller),
  );
}

/// The local model, the platform's own recognizer or a service, as the user
/// chose; one that cannot run never hands the audio to another.
final class ChoosingSpeechDictation implements SpeechDictation {
  ChoosingSpeechDictation(this.controller, this.local, this.native, this.api);

  final LocalSttController controller;
  final SpeechDictation local;

  /// Null on Linux and Windows, which have none.
  final SpeechDictation? native;
  final SpeechDictation api;
  SpeechDictation? _active;

  /// Counts starts, stops and cancels, so one that comes while a start waits
  /// for the other recognizer ends that start.
  int _turn = 0;

  /// The other recognizer letting go of the microphone: every start waits
  /// for it, also one that comes while an earlier start does.
  Future<void> _handoff = Future.value();

  @override
  bool get supported => true;

  @override
  Future<bool> start({
    required void Function(String words, bool done) onWords,
    required void Function(double level) onLevel,
    required void Function(SpeechDictationEnd end) onEnd,
  }) async {
    final turn = ++_turn;
    await controller.ready;
    if (turn != _turn) {
      onEnd(SpeechDictationEnd.finished);
      return false;
    }
    final next = switch (controller.choice) {
      SttChoice.system => native ?? local,
      SttChoice.api => api,
      SttChoice.tinyasr || SttChoice.parakeet => local,
    };
    final previous = _active;
    // The same one ends its own earlier dictation.
    if (previous != null && !identical(previous, next)) {
      _handoff = _handoff
          .then((_) => previous.cancel())
          // One that never answers must not hold every later start.
          .timeout(const Duration(seconds: 3))
          .catchError((Object _) {});
    }
    await _handoff;
    if (turn != _turn) {
      onEnd(SpeechDictationEnd.finished);
      return false;
    }
    _active = next;
    return next.start(
      onWords: onWords,
      onLevel: onLevel,
      // A device without a recognizer can still use the model: its page
      // opens, as on Linux and Windows, and the mic stays on.
      onEnd: (end) => onEnd(
        end == SpeechDictationEnd.unavailable && _offersModel
            ? SpeechDictationEnd.needsSetup
            : end,
      ),
    );
  }

  bool get _offersModel => controller.choices.any((choice) {
    final model = controller.modelOf(choice);
    return model != null && controller.fits(model);
  });

  @override
  Future<void> stop() async {
    _turn++;
    await _active?.stop();
  }

  @override
  Future<void> cancel() async {
    _turn++;
    await _active?.cancel();
  }
}

/// Starts one take of a recording.
typedef SttTakeStart =
    SttTake Function({
      required void Function(String words) onWords,
      required void Function() onError,
    });

/// Dictation that records until stopped, for whatever writes the words.
abstract base class RecordedSpeechDictation implements SpeechDictation {
  RecordedSpeechDictation({SttRecorder? recorder})
    : _recorder = recorder ?? SttRecorder.platform();

  final SttRecorder _recorder;
  _Session? _session;

  /// The longest a dictation records before it stops by itself.
  static const maxLength = Duration(minutes: 3);

  @override
  bool get supported => true;

  /// What will write the next recording; throws [SttCaptureException] with
  /// the reason when nothing can, before the microphone opens.
  @protected
  Future<SttTakeStart> prepare();

  /// A dictation starts, and none is left.
  @protected
  void onBusy() {}
  @protected
  void onIdle() {}

  @protected
  bool get recording => _session != null;

  @override
  Future<bool> start({
    required void Function(String words, bool done) onWords,
    required void Function(double level) onLevel,
    required void Function(SpeechDictationEnd end) onEnd,
  }) async {
    // The session exists from the tap, so a stop or a cancel at any point
    // while it starts ends it.
    onBusy();
    final previous = _session;
    final session = _session = _Session(onWords, onEnd);
    if (previous != null) {
      previous.take?.cancel();
      _end(previous, SpeechDictationEnd.finished);
      await _release(previous);
    }
    if (session.ended) return false;
    final SttTakeStart begin;
    final SttCapture capture;
    try {
      begin = await prepare();
      if (session.ended) return false;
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
    final take = session.take = begin(
      onWords: (words) {
        if (session.ended || session.stopping || session.tap) return;
        session.shown = true;
        session.onWords(words, false);
      },
      // Deaf from here on: it ends now, keeping what was written.
      onError: () => _finish(session, broken: true),
    );
    session.subscription = capture.audio.listen(
      (chunk) {
        final audio = session.whole(chunk, 2 * capture.channels);
        session.frames += audio.length ~/ (2 * capture.channels);
        take.add(
          audio,
          sampleRate: capture.sampleRate,
          channels: capture.channels,
        );
        if (audio.isNotEmpty) onLevel(_level(audio));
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
    session.take?.cancel();
    _end(session, SpeechDictationEnd.finished);
    await _release(session);
  }

  void _end(_Session session, SpeechDictationEnd end) {
    if (session.ended) return;
    session.ended = true;
    if (identical(_session, session)) {
      _session = null;
      onIdle();
    }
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
    final take = session.take!;
    final end = broken
        ? SpeechDictationEnd.failed
        : SpeechDictationEnd.finished;
    // A tap, not words.
    if (session.tap) {
      take.cancel();
      _end(session, end);
      return;
    }
    try {
      final words = await take.finish();
      if (session.ended) return;
      // An empty final text takes back the words shown.
      if (words.isNotEmpty || session.shown) session.onWords(words, true);
      _end(session, end);
    } on SttCaptureException catch (error) {
      _end(session, error.end);
    } on Object {
      _end(session, SpeechDictationEnd.failed);
    }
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

/// The chosen local model: it writes while the user speaks, or all at once
/// after the stop, as its engine does.
final class LocalSpeechDictation extends RecordedSpeechDictation {
  LocalSpeechDictation(
    this.controller, {
    super.recorder,
    Duration? idleRelease,
    @visibleForTesting
    LocalSttEngine Function(
          String directory,
          SttModel model, {
          Future<bool>? after,
        })
        engine =
        LocalSttEngine.new,
  }) : _create = engine,
       _idleRelease =
           idleRelease ??
           (Platform.isAndroid ? const Duration(minutes: 1) : null) {
    // A model being removed ends the dictation and leaves memory, and its
    // files unlocked, first.
    controller.addReleaser(_releaseModel);
  }

  final LocalSttController controller;
  final LocalSttEngine Function(
    String directory,
    SttModel model, {
    Future<bool>? after,
  })
  _create;
  LocalSttEngine? _engine;

  /// How long the model stays in memory after a dictation, or null to keep
  /// it: a phone closes an app that holds this much in the background.
  final Duration? _idleRelease;
  Timer? _idle;

  static const maxLength = RecordedSpeechDictation.maxLength;

  @override
  Future<SttTakeStart> prepare() async {
    await controller.refresh();
    final model = controller.model;
    final language = controller.language;
    if (model == null || !controller.usable) {
      throw SttCaptureException(
        recording && controller.prepare()
            ? SpeechDictationEnd.downloading
            : SpeechDictationEnd.needsSetup,
      );
    }
    return ({required onWords, required onError}) {
      final directory = controller.store.directory(model);
      var engine = _engine;
      if (engine == null || engine.model.id != model.id) {
        // The model before it leaves memory first.
        engine = _engine = _create(directory, model, after: engine?.dispose());
      }
      // The model loads while the user speaks.
      unawaited(engine.warmUp().catchError((Object _) {}));
      return engine.take(
        language: language,
        onWords: onWords,
        onError: onError,
      );
    };
  }

  @override
  void onBusy() => _idle?.cancel();

  @override
  void onIdle() {
    final wait = _idleRelease;
    if (wait != null && _engine != null) _idle = Timer(wait, _releaseIdle);
  }

  void _releaseIdle() {
    // The engine itself stays, and loads again for the next dictation.
    if (!recording) unawaited(_engine?.dispose());
  }

  /// Before the model is removed: the dictation ends without writing, and
  /// the recognizer frees it. False when it would not let go in time.
  Future<bool> _releaseModel() async {
    await cancel();
    _idle?.cancel();
    final engine = _engine;
    _engine = null;
    return engine?.dispose() ?? Future.value(true);
  }
}

final class _Session {
  _Session(this.onWords, this.onEnd);

  final void Function(String words, bool done) onWords;
  final void Function(SpeechDictationEnd end) onEnd;

  /// Whether words were written before the end.
  bool shown = false;

  /// How much was recorded, per channel.
  int frames = 0;

  /// Under a quarter second: no words yet.
  bool get tap => frames * 4 < capture!.sampleRate;

  /// The bytes of a frame whose rest comes in the next chunk: a pipe splits
  /// the audio anywhere.
  Uint8List _split = Uint8List(0);

  /// [chunk] in whole frames of [size] bytes.
  Uint8List whole(Uint8List chunk, int size) {
    final all = _split.isEmpty
        ? chunk
        : (BytesBuilder(copy: false)
                ..add(_split)
                ..add(chunk))
              .takeBytes();
    final end = all.length - all.length % size;
    _split = all.sublist(end);
    return end == all.length ? all : Uint8List.sublistView(all, 0, end);
  }

  SttTake? take;
  SttCapture? capture;
  // Cancelled by RecordedSpeechDictation._release, the one way a recording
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

  /// The audio's rate and interleaved channels, which a device may set to
  /// others than asked.
  int sampleRate = 16000;
  int channels = 1;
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
  factory SttRecorder.platform() => Platform.isWindows
      ? SttRecorder.windows()
      : Platform.isLinux
      ? SttRecorder.linux()
      : SttRecorder.plugin();

  /// The sound server's own recorder, on stdout.
  factory SttRecorder.linux() = _ProcessRecorder;

  /// The runner's WASAPI capture.
  factory SttRecorder.windows() = _WindowsRecorder;

  /// Android and macOS: the `record` plugin's microphone stream.
  factory SttRecorder.plugin({RecordPlatform? platform}) = _PluginRecorder;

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

/// Android and macOS: the platform parts of the `record` plugin (#637),
/// which ask for the microphone and stream raw 16 kHz mono s16le.
final class _PluginRecorder implements SttRecorder {
  _PluginRecorder({RecordPlatform? platform}) : _given = platform;

  final RecordPlatform? _given;
  static int _next = 0;

  /// How long the plugin may give no audio, silence included, before the
  /// recording counts as broken off: another app took the audio, or the
  /// microphone went away, which macOS does not report at all.
  static const _stallLimit = Duration(seconds: 3);

  @override
  Future<SttCapture> open({required bool Function() abandoned}) async {
    final platform = _given ?? RecordPlatform.instance;
    final id = 'codewalk-stt-${_next++}';
    final out = StreamController<Uint8List>();
    StreamSubscription<Uint8List>? audio;
    StreamSubscription<RecordState>? states;
    Timer? stall;
    var closed = false;
    Future<void> close() async {
      if (closed) return;
      closed = true;
      stall?.cancel();
      platform.setOnConfigChanged(id, null);
      await audio?.cancel();
      await states?.cancel();
      unawaited(out.close());
      // Disposing stops it too; a recorder already gone has nothing to stop.
      try {
        await platform.dispose(id);
      } on Object {
        // Gone.
      }
    }

    // The plugin's audio stays open when it pauses or stops by itself, so
    // its state ends the recording instead of leaving a deaf microphone.
    void broken() {
      if (!closed && !out.isClosed) unawaited(out.close());
    }

    var rate = 16000;
    var channels = 1;
    SttCapture? capture;
    try {
      await platform.create(id);
      // The first use asks; a refusal leaves the mic on to ask again.
      if (!await platform.hasPermission(id)) {
        throw const SttCaptureException(SpeechDictationEnd.denied);
      }
      if (abandoned()) {
        throw const SttCaptureException(SpeechDictationEnd.finished);
      }
      platform.setOnConfigChanged(id, (config) {
        rate = config.sampleRate;
        channels = config.numChannels;
        capture
          ?..sampleRate = rate
          ..channels = channels;
      });
      states = platform.onStateChanged(id).listen((state) {
        if (state == RecordState.stop) broken();
      }, onError: (Object _) {});
      final stream = await platform.startStream(
        id,
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
          // A tenth of a second at most is lost when the user stops.
          streamBufferSize: 3200,
          // Android's: a short sound only pauses it, and a headset unplugged
          // leaves the device's own microphone.
          audioInterruption: AudioInterruptionMode.pauseResume,
          audioRouteChange: AudioRouteChangeMode.follow,
          androidConfig: AndroidRecordConfig(
            audioSource: AndroidAudioSource.voiceRecognition,
            // Only the microphone, as the platform's recognizer does.
            manageBluetooth: false,
          ),
        ),
      );
      audio = stream.listen(
        (chunk) {
          if (closed || out.isClosed) return;
          stall?.cancel();
          stall = Timer(_stallLimit, broken);
          out.add(chunk);
        },
        onError: (Object error) {
          if (!out.isClosed) out.addError(error);
        },
        onDone: broken,
      );
      capture = await flowingCapture(
        out.stream,
        onClose: close,
        abandoned: abandoned,
      );
      return capture
        ..sampleRate = rate
        ..channels = channels;
    } on SttCaptureException {
      await close();
      rethrow;
    } on Object {
      await close();
      throw const SttCaptureException(SpeechDictationEnd.failed);
    }
  }
}
