import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:codewalk/features/settings/voice_input_settings_page.dart';
import 'package:codewalk/platform/voice/local_speech_dictation_io.dart';
import 'package:codewalk/platform/voice/local_stt_engine_io.dart';
import 'package:codewalk/platform/voice/stt_model_installer_io.dart';
import 'package:codewalk/platform/voice/stt_model_store_io.dart';
import 'package:codewalk/platform/voice/stt_worker_io.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/voice/local_stt.dart';
import 'package:codewalk/shared/voice/speech_dictation.dart';
import 'package:codewalk/shared/voice/stt_model_catalog.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:record_platform_interface/record_platform_interface.dart';

SttModel _model(Uint8List archive) => SttModel(
  id: 'tiny',
  name: 'Tiny',
  engine: SttEngineKind.sherpa,
  parts: [
    SttModelPart(
      url: Uri.parse('https://github.com/example/tiny.tar.bz2'),
      sha256: sha256.convert(archive).toString(),
      bytes: archive.length,
      packing: SttPacking.tarBz2,
      files: const [
        'encoder.onnx',
        'decoder.onnx',
        'joiner.onnx',
        'tokens.txt',
      ],
    ),
  ],
  license: 'test',
  credit: 'test',
);

Uint8List _tarBz2(Map<String, String> files) {
  final archive = Archive();
  for (final MapEntry(:key, :value) in files.entries) {
    archive.add(ArchiveFile.string(key, value));
  }
  return Uint8List.fromList(
    BZip2Encoder().encodeBytes(TarEncoder().encode(archive)),
  );
}

final class _Store implements SttModelStore {
  bool has = false;
  bool fail = false;
  int installs = 0;

  @override
  Future<bool> installed(SttModel model) async => has;

  @override
  Future<void> install(
    SttModel model, {
    void Function(int received, int total)? onProgress,
  }) async {
    installs++;
    onProgress?.call(model.bytes ~/ 2, model.bytes);
    if (fail) throw const SttInstallException(SttInstallFailure.network);
    onProgress?.call(model.bytes, model.bytes);
    has = true;
  }

  @override
  void cancel() {}

  @override
  Future<void> remove(SttModel model) async => has = false;

  @override
  String directory(SttModel model) => '/models/${model.id}';

  @override
  Future<String?> recorder() async => 'pw-record';

  bool memory = true;
  @override
  Future<bool> fits(SttModel model) async => memory;
}

final class _Recorder implements SttRecorder {
  Completer<SttCapture>? opening;
  Object? refuse;
  // Closed by the test, or left to the dictation's cancel.
  // ignore: close_sinks
  StreamController<Uint8List>? audio;
  int closes = 0;

  SttCapture capture(Stream<Uint8List> stream) =>
      SttCapture(stream, () async => closes++);

  @override
  Future<SttCapture> open({required bool Function() abandoned}) async {
    if (refuse case final error?) throw error;
    final pending = opening;
    if (pending != null) return pending.future;
    // ignore: close_sinks
    final controller = audio = StreamController<Uint8List>();
    return capture(controller.stream);
  }
}

/// A `record` plugin whose microphone the test drives.
final class _Plugin extends RecordPlatform {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');

  bool allowed = true;
  int? adjustedRate;
  final calls = <String>[];
  RecordConfig? config;
  // Left to the capture's close.
  // ignore: close_sinks
  final audio = StreamController<Uint8List>();
  void Function(RecordConfig config)? _adjusted;
  // ignore: close_sinks
  final states = StreamController<RecordState>.broadcast();
  int adjustedChannels = 1;
  bool silent = false;

  @override
  Stream<RecordState> onStateChanged(String recorderId) => states.stream;

  @override
  Future<void> create(String recorderId) async => calls.add('create');
  @override
  Future<bool> hasPermission(String recorderId, {bool request = true}) async =>
      allowed;
  @override
  void setOnConfigChanged(
    String recorderId,
    void Function(RecordConfig config)? handler,
  ) => _adjusted = handler;
  @override
  Future<Stream<Uint8List>> startStream(
    String recorderId,
    RecordConfig config,
  ) async {
    calls.add('start');
    this.config = config;
    if (adjustedRate case final rate?) {
      _adjusted?.call(
        config.copyWith(sampleRate: rate, numChannels: adjustedChannels),
      );
    }
    // Its close completes only once somebody listens.
    silent ? unawaited(audio.close()) : audio.add(Uint8List(4));
    return audio.stream;
  }

  @override
  Future<void> dispose(String recorderId) async => calls.add('dispose');
}

final class _Dictation implements SpeechDictation {
  int starts = 0, stops = 0, cancels = 0;
  Completer<void>? cancelling;
  void Function(SpeechDictationEnd end)? end;
  @override
  bool get supported => true;
  @override
  Future<bool> start({
    required void Function(String words, bool done) onWords,
    required void Function(double level) onLevel,
    required void Function(SpeechDictationEnd end) onEnd,
  }) async {
    starts++;
    end = onEnd;
    return true;
  }

  @override
  Future<void> stop() async => stops++;
  @override
  Future<void> cancel() async {
    cancels++;
    await cancelling?.future;
  }
}

/// An engine the test speaks for.
final class _Engine implements LocalSttEngine, SttTake {
  _Engine(this.model, this.after);

  @override
  final SttModel model;
  final Future<bool>? after;
  late void Function(String words) onWords;
  late void Function() onError;
  bool broken = false;
  int bytes = 0;

  @override
  Future<void> warmUp() async {}
  @override
  SttTake take({
    String? language,
    required void Function(String words) onWords,
    required void Function() onError,
  }) {
    this.onWords = onWords;
    this.onError = onError;
    bytes = 0;
    return this;
  }

  @override
  Future<bool> dispose() async => true;
  bool odd = false;
  @override
  void add(Uint8List pcm, {required int sampleRate, required int channels}) {
    bytes += pcm.length;
    odd |= pcm.length.isOdd;
  }

  @override
  Future<String> finish() async =>
      broken ? throw StateError('broken') : 'final $bytes';
  @override
  void cancel() {}
}

/// A worker without a model, slow enough for calls to pile up.
void _worker(SttWorkerSetup setup) => serveStt(setup.$1, (request) {
  final (samples, _) = request as (Float32List, int);
  sleep(const Duration(milliseconds: 100));
  return 'heard ${samples.length}';
}, () {});

({List<SpeechDictationEnd> ends, List<String> words}) _heard() =>
    (ends: <SpeechDictationEnd>[], words: <String>[]);

Future<bool> _start(
  LocalSpeechDictation dictation,
  ({List<SpeechDictationEnd> ends, List<String> words}) heard,
) => dictation.start(
  onWords: (words, _) => heard.words.add(words),
  onLevel: (_) {},
  onEnd: heard.ends.add,
);

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('stt-test'));
  tearDown(() => root.deleteSync(recursive: true));

  test(
    'installs only the model files, flat, from a verified archive',
    () async {
      final bytes = _tarBz2({
        'model/encoder.onnx': 'e',
        'model/decoder.onnx': 'd',
        'model/joiner.onnx': 'j',
        'model/tokens.txt': 't',
        'model/test_wavs/en.wav': 'w',
        '../escape.txt': 'x',
      });
      final model = _model(bytes);
      // Already downloaded: the installer verifies and unpacks it.
      File('${root.path}/tiny.download').writeAsBytesSync(bytes);
      final installer = SttModelInstaller(root);
      final progress = <int>[];
      await installer.install(model, onProgress: (got, _) => progress.add(got));
      expect(await installer.installed(model), isTrue);
      expect(progress, [bytes.length]);
      final names = installer
          .directory(model)
          .listSync()
          .map((e) => e.uri.pathSegments.last)
          .toSet();
      expect(names, {
        'encoder.onnx',
        'decoder.onnx',
        'joiner.onnx',
        'tokens.txt',
      });
      expect(File('${root.parent.path}/escape.txt').existsSync(), isFalse);
      // Nothing else is left behind.
      expect(
        root.listSync().map(
          (e) => e.uri.pathSegments.where((s) => s.isNotEmpty).last,
        ),
        ['tiny'],
      );
      await installer.remove(model);
      expect(await installer.installed(model), isFalse);
      installer.close();
    },
  );

  test('refuses an archive whose digest differs, and drops it', () async {
    final bytes = _tarBz2({'model/encoder.onnx': 'e'});
    final model = _model(bytes);
    final tampered = Uint8List.fromList([...bytes])..[bytes.length - 1] ^= 1;
    File('${root.path}/tiny.download').writeAsBytesSync(tampered);
    final installer = SttModelInstaller(root);
    await expectLater(
      installer.install(model),
      throwsA(
        isA<SttInstallException>().having(
          (e) => e.failure,
          'failure',
          SttInstallFailure.digest,
        ),
      ),
    );
    expect(File('${root.path}/tiny.download').existsSync(), isFalse);
    installer.close();
  });

  test('an archive missing a model file installs nothing', () async {
    final bytes = _tarBz2({'model/encoder.onnx': 'e', 'model/tokens.txt': 't'});
    final model = _model(bytes);
    File('${root.path}/tiny.download').writeAsBytesSync(bytes);
    final installer = SttModelInstaller(root);
    await expectLater(
      installer.install(model),
      throwsA(isA<SttInstallException>()),
    );
    expect(await installer.installed(model), isFalse);
    expect(Directory('${root.path}/tiny.partial').existsSync(), isFalse);
    installer.close();
  });

  test('a download only goes to the release hosts over https', () async {
    final model = SttModel(
      id: 'elsewhere',
      name: 'x',
      engine: SttEngineKind.sherpa,
      parts: [
        SttModelPart(
          url: Uri.parse('https://example.com/model.tar.bz2'),
          sha256: '0' * 64,
          bytes: 10,
          packing: SttPacking.tarBz2,
          files: const ['e'],
        ),
      ],
      license: 'x',
      credit: 'x',
    );
    final installer = SttModelInstaller(root);
    await expectLater(
      installer.install(model),
      throwsA(
        isA<SttInstallException>().having(
          (e) => e.failure,
          'failure',
          SttInstallFailure.host,
        ),
      ),
    );
    installer.close();
  });

  test('raw s16le becomes samples from -1 to 1', () {
    final bytes = Uint8List(6);
    ByteData.sublistView(bytes)
      ..setInt16(0, 0, Endian.little)
      ..setInt16(2, -32768, Endian.little)
      ..setInt16(4, 16384, Endian.little);
    expect(pcm16ToFloat(bytes), [0.0, -1.0, 0.5]);
  });

  test('the controller downloads, fails and removes', () async {
    final store = _Store();
    final c = LocalSttController(store);
    await c.refresh();
    expect(c.state, LocalSttState.missing);
    expect(c.recorder, 'pw-record');
    store.fail = true;
    await c.download();
    expect(c.state, LocalSttState.failed);
    store.fail = false;
    await c.download();
    expect(c.state, LocalSttState.installed);
    expect(c.progress, 1);
    await c.remove();
    expect(c.state, LocalSttState.missing);
  });

  testWidgets('Settings > Voice input downloads the model on request', (
    tester,
  ) async {
    final store = _Store();
    final c = LocalSttController(store);
    await tester.runAsync(c.refresh);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(body: VoiceInputSettingsPage(controller: c)),
      ),
    );
    await tester.pump();
    expect(find.text(parakeetTdtV3.name), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('voice-input-download')));
    await tester.runAsync(() async {});
    await tester.pump();
    expect(store.installs, 1);
    expect(find.byKey(const ValueKey('voice-input-remove')), findsOneWidget);
  });

  group('local dictation (#625)', () {
    test('without the model it asks for setup', () async {
      final recorder = _Recorder();
      final dictation = LocalSpeechDictation(
        LocalSttController(_Store()),
        recorder: recorder,
      );
      final heard = _heard();
      expect(await _start(dictation, heard), isFalse);
      expect(heard.ends, [SpeechDictationEnd.needsSetup]);
    });

    test('a refused microphone says why', () async {
      final recorder = _Recorder()
        ..refuse = const SttCaptureException(SpeechDictationEnd.denied);
      final dictation = LocalSpeechDictation(
        LocalSttController(_Store()..has = true),
        recorder: recorder,
      );
      final heard = _heard();
      expect(await _start(dictation, heard), isFalse);
      expect(heard.ends, [SpeechDictationEnd.denied]);
    });

    test(
      'a stop while it starts ends it, and the late recorder closes',
      () async {
        final opening = Completer<SttCapture>();
        final recorder = _Recorder()..opening = opening;
        final dictation = LocalSpeechDictation(
          LocalSttController(_Store()..has = true),
          recorder: recorder,
        );
        final heard = _heard();
        final started = _start(dictation, heard);
        await Future<void>.delayed(Duration.zero);
        await dictation.stop();
        expect(heard.ends, [SpeechDictationEnd.finished]);
        opening.complete(recorder.capture(const Stream<Uint8List>.empty()));
        expect(await started, isFalse);
        expect(recorder.closes, 1);
        expect(heard.ends, [SpeechDictationEnd.finished]);
      },
    );

    test('a tap writes nothing; audio that dies by itself fails', () async {
      final recorder = _Recorder();
      final dictation = LocalSpeechDictation(
        LocalSttController(_Store()..has = true),
        recorder: recorder,
      );
      var heard = _heard();
      expect(await _start(dictation, heard), isTrue);
      recorder.audio!.add(Uint8List(200));
      await dictation.stop();
      expect(heard.ends, [SpeechDictationEnd.finished]);
      expect(heard.words, isEmpty);

      heard = _heard();
      expect(await _start(dictation, heard), isTrue);
      recorder.audio!.add(Uint8List(200));
      await recorder.audio!.close();
      await Future<void>.delayed(Duration.zero);
      expect(heard.ends, [SpeechDictationEnd.failed]);
    });

    test('words show while the user speaks; a broken engine ends it', () async {
      final recorder = _Recorder();
      final controller = LocalSttController(_Store()..has = true);
      final engines = <_Engine>[];
      final dictation = LocalSpeechDictation(
        controller,
        recorder: recorder,
        engine: (directory, model, {after}) {
          engines.add(_Engine(model, after));
          return engines.last;
        },
      );
      final heard = <(String, bool)>[];
      final ends = <SpeechDictationEnd>[];
      Future<bool> start() => dictation.start(
        onWords: (words, done) => heard.add((words, done)),
        onLevel: (_) {},
        onEnd: ends.add,
      );
      expect(await start(), isTrue);
      recorder.audio!.add(Uint8List(16000));
      await Future<void>.delayed(Duration.zero);
      engines.single.onWords('live');
      await dictation.stop();
      expect(heard, [('live', false), ('final 16000', true)]);
      expect(ends, [SpeechDictationEnd.finished]);

      // The engine breaks while it listens: the mic does not stay deaf.
      expect(await start(), isTrue);
      expect(engines, hasLength(1));
      recorder.audio!.add(Uint8List(16000));
      await Future<void>.delayed(Duration.zero);
      engines.single
        ..broken = true
        ..onError();
      await Future<void>.delayed(Duration.zero);
      expect(ends.last, SpeechDictationEnd.failed);
      expect(recorder.closes, 2);

      // Also before a quarter second of audio, whatever it wrote by then.
      expect(await start(), isTrue);
      recorder.audio!.add(Uint8List(3200));
      await Future<void>.delayed(Duration.zero);
      engines.single
        ..onWords('early')
        ..onError();
      await Future<void>.delayed(Duration.zero);
      expect(ends, hasLength(3));
      expect(ends.last, SpeechDictationEnd.failed);
      expect(heard, hasLength(2));

      // A frame split between chunks is put together again.
      engines.single.broken = false;
      expect(await start(), isTrue);
      recorder.audio!
        ..add(Uint8List(3999))
        ..add(Uint8List(4001));
      await Future<void>.delayed(Duration.zero);
      await dictation.stop();
      expect(engines.single.odd, isFalse);
      expect(heard.last, ('final 8000', true));
    });

    test(
      'removing the model lets go of it first; a cancel is no failure',
      () async {
        final store = _Store()..has = true;
        final c = LocalSttController(store);
        final order = <String>[];
        c.addReleaser(() async {
          order.add('released');
          return true;
        });
        await c.refresh();
        await c.remove();
        expect(order, ['released']);
        expect(c.state, LocalSttState.missing);

        store.fail = true;
        final download = c.download();
        c.cancel();
        await download;
        expect(c.state, LocalSttState.missing);
      },
    );
  });

  group('capture (#625)', () {
    test('audio that never comes fails, and the source stops', () async {
      var cancelled = false;
      final source = StreamController<Uint8List>(
        onCancel: () => cancelled = true,
      );
      await expectLater(
        flowingCapture(source.stream, wait: const Duration(milliseconds: 20)),
        throwsA(
          isA<SttCaptureException>().having(
            (e) => e.end,
            'end',
            SpeechDictationEnd.failed,
          ),
        ),
      );
      expect(cancelled, isTrue);
      await source.close();
    });

    test('a capture closes its source even when nobody listened', () async {
      var cancelled = false;
      var closed = false;
      final source = StreamController<Uint8List>(
        onCancel: () => cancelled = true,
      );
      source.add(Uint8List(4));
      final capture = await flowingCapture(
        source.stream,
        onClose: () async => closed = true,
      );
      await capture.close();
      expect(cancelled, isTrue);
      expect(closed, isTrue);
      await source.close();
    });

    testWidgets('Windows asks first and reports a blocked microphone', (
      tester,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('codewalk/windows_microphone'),
        (call) async => call.method == 'probe' ? 'denied' : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('codewalk/windows_microphone'),
          null,
        ),
      );
      await expectLater(
        SttRecorder.windows().open(abandoned: () => false),
        throwsA(
          isA<SttCaptureException>().having(
            (e) => e.end,
            'end',
            SpeechDictationEnd.denied,
          ),
        ),
      );
    });
  });

  group('Android and macOS (#637)', () {
    test('the plugin records 16 kHz mono and disposes on close', () async {
      final plugin = _Plugin()
        ..adjustedRate = 48000
        ..adjustedChannels = 2;
      final capture = await SttRecorder.plugin(
        platform: plugin,
      ).open(abandoned: () => false);
      expect(plugin.config!.encoder, AudioEncoder.pcm16bits);
      expect(plugin.config!.sampleRate, 16000);
      expect(plugin.config!.numChannels, 1);
      expect(plugin.config!.androidConfig.manageBluetooth, isFalse);
      // A device that records at another rate says so.
      expect((capture.sampleRate, capture.channels), (48000, 2));
      expect(
        plugin.config!.audioInterruption,
        AudioInterruptionMode.pauseResume,
      );
      expect(plugin.config!.audioRouteChange, AudioRouteChangeMode.follow);
      await capture.close();
      expect(plugin.calls, ['create', 'start', 'dispose']);
    });

    test('a refusal, or a stop meanwhile, records nothing', () async {
      for (final (allowed, abandoned, end) in [
        (false, false, SpeechDictationEnd.denied),
        (true, true, SpeechDictationEnd.finished),
      ]) {
        final plugin = _Plugin()..allowed = allowed;
        await expectLater(
          SttRecorder.plugin(platform: plugin).open(abandoned: () => abandoned),
          throwsA(isA<SttCaptureException>().having((e) => e.end, 'end', end)),
        );
        expect(plugin.calls, ['create', 'dispose']);
      }
    });

    test(
      'a stream that ends before its first chunk is disposed once',
      () async {
        final plugin = _Plugin()..silent = true;
        await expectLater(
          SttRecorder.plugin(platform: plugin).open(abandoned: () => false),
          throwsA(isA<SttCaptureException>()),
        );
        expect(plugin.calls, ['create', 'start', 'dispose']);
      },
    );

    testWidgets('a pause that lasts, or a stop of its own, ends the audio', (
      tester,
    ) async {
      for (final state in [RecordState.pause, RecordState.stop]) {
        final plugin = _Plugin();
        late SttCapture capture;
        unawaited(
          SttRecorder.plugin(
            platform: plugin,
          ).open(abandoned: () => false).then((opened) => capture = opened),
        );
        await tester.pump();
        await tester.pump();
        var ended = false;
        capture.audio.listen((_) {}, onDone: () => ended = true);
        if (state == RecordState.pause) {
          // A short one goes on.
          for (var i = 0; i < 3; i++) {
            await tester.pump(const Duration(seconds: 2));
            plugin.audio.add(Uint8List(4));
            await tester.pump();
          }
          expect(ended, isFalse);
        }
        // macOS says nothing when the microphone goes: no audio is the sign.
        if (state == RecordState.stop) plugin.states.add(state);
        await tester.pump(const Duration(seconds: 4));
        expect(ended, isTrue, reason: '$state');
        await tester.runAsync(capture.close);
        expect(plugin.calls.last, 'dispose');
      }
    });

    test('a stop while the recognizers switch starts nothing', () async {
      final store = _Store();
      final c = LocalSttController(store);
      final local = _Dictation();
      final native = _Dictation();
      final dictation = ChoosingSpeechDictation(c, local, native);
      final ends = <SpeechDictationEnd>[];
      Future<bool> start() =>
          dictation.start(onWords: (_, _) {}, onLevel: (_) {}, onEnd: ends.add);
      await start();
      await c.download();
      final switching = native.cancelling = Completer<void>();
      final started = start();
      await dictation.stop();
      switching.complete();
      expect(await started, isFalse);
      expect(local.starts, 0);
      expect(ends, [SpeechDictationEnd.finished]);
    });

    test('a start waits for a handoff an earlier start began', () async {
      final c = LocalSttController(_Store());
      final local = _Dictation();
      final native = _Dictation();
      final dictation = ChoosingSpeechDictation(c, local, native);
      Future<bool> start() =>
          dictation.start(onWords: (_, _) {}, onLevel: (_) {}, onEnd: (_) {});
      await start();
      await c.download();
      final switching = native.cancelling = Completer<void>();
      final first = start();
      await Future<void>.delayed(Duration.zero);
      native.cancelling = null;
      final second = start();
      await Future<void>.delayed(Duration.zero);
      expect(local.starts, 0);
      switching.complete();
      expect(await first, isFalse);
      expect(await second, isTrue);
      expect(local.starts, 1);
    });

    test('releases, loads and decodes never overlap', () async {
      final engine = SherpaSttEngine(parakeetTdtV3, const [], worker: _worker);
      final words = engine.transcribe(Float32List(1));
      // Asked while it decodes: it waits for the words.
      final released = engine.dispose();
      // The next dictation, and its own idle release.
      final loaded = engine.warmUp();
      final again = engine.dispose();
      final later = engine.transcribe(Float32List(2));
      expect(await words, 'heard 1');
      expect(await released, isTrue);
      await loaded;
      expect(await again, isTrue);
      expect(await later, 'heard 2');
      expect(await engine.dispose(), isTrue);
    });

    test('a device without a recognizer offers the model', () async {
      final store = _Store();
      final c = LocalSttController(store);
      await c.refresh();
      final native = _Dictation();
      final dictation = ChoosingSpeechDictation(c, _Dictation(), native);
      final ends = <SpeechDictationEnd>[];
      Future<bool> start() =>
          dictation.start(onWords: (_, _) {}, onLevel: (_) {}, onEnd: ends.add);
      await start();
      native.end!(SpeechDictationEnd.unavailable);
      store.memory = false;
      await c.refresh();
      await start();
      native.end!(SpeechDictationEnd.unavailable);
      expect(ends, [
        SpeechDictationEnd.needsSetup,
        SpeechDictationEnd.unavailable,
      ]);
    });

    test('stereo becomes one channel; a long take gets longer to decode', () {
      final bytes = Uint8List(4);
      ByteData.sublistView(bytes)
        ..setInt16(0, 16384, Endian.little)
        ..setInt16(2, 0, Endian.little);
      expect(pcm16ToFloat(bytes, channels: 2), [0.25]);
      expect(SherpaSttEngine.limitFor(16000, 16000), SttWorker.limit);
      expect(
        SherpaSttEngine.limitFor(180 * 16000, 16000),
        const Duration(minutes: 6),
      );
    });

    test('the model serves once downloaded, the system until then', () async {
      final store = _Store();
      final c = LocalSttController(store);
      final local = _Dictation();
      final native = _Dictation();
      final dictation = ChoosingSpeechDictation(c, local, native);
      Future<void> start() async =>
          dictation.start(onWords: (_, _) {}, onLevel: (_) {}, onEnd: (_) {});
      await start();
      expect((local.starts, native.starts), (0, 1));
      await c.download();
      await start();
      // The other recognizer lets go of the microphone first.
      expect((local.starts, native.starts, native.cancels), (1, 1, 1));
      await dictation.stop();
      expect((local.stops, native.stops), (1, 0));
      await c.remove();
      await start();
      expect((native.starts, local.cancels), (2, 1));
    });

    test('a phone under 6 GB does not fit the model', () {
      final needed = parakeetTdtV3.minMemoryKb;
      expect(
        memoryFits('MemTotal:        5597132 kB\nMemFree: 1 kB', needed),
        isTrue,
      );
      expect(memoryFits('MemTotal:        3870000 kB\n', needed), isFalse);
      expect(memoryFits('nothing', needed), isTrue);
    });

    for (final platform in [TargetPlatform.android, TargetPlatform.linux]) {
      testWidgets('Settings says what the mic does meanwhile ($platform)', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = platform;
        final c = LocalSttController(_Store()..memory = false);
        await tester.runAsync(c.refresh);
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: V2Localizations.localizationsDelegates,
            supportedLocales: V2Localizations.supportedLocales,
            home: Scaffold(body: VoiceInputSettingsPage(controller: c)),
          ),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('voice-input-system-fallback')),
          platform == TargetPlatform.android ? findsOneWidget : findsNothing,
        );
        expect(
          find.byKey(const ValueKey('voice-input-low-memory')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('voice-input-download')),
          findsNothing,
        );
        debugDefaultTargetPlatformOverride = null;
      });
    }
  });
}
