import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:codewalk/features/settings/voice_input_settings_page.dart';
import 'package:codewalk/platform/voice/local_speech_dictation_io.dart';
import 'package:codewalk/platform/voice/local_stt_engine_io.dart';
import 'package:codewalk/platform/voice/stt_model_installer_io.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/voice/local_stt.dart';
import 'package:codewalk/shared/voice/speech_dictation.dart';
import 'package:codewalk/shared/voice/stt_model_catalog.dart';
import 'package:crypto/crypto.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

SttModel _model(Uint8List archive) => SttModel(
  id: 'tiny',
  name: 'Tiny',
  archive: Uri.parse('https://github.com/example/tiny.tar.bz2'),
  sha256: sha256.convert(archive).toString(),
  bytes: archive.length,
  encoder: 'encoder.onnx',
  decoder: 'decoder.onnx',
  joiner: 'joiner.onnx',
  tokens: 'tokens.txt',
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
      archive: Uri.parse('https://example.com/model.tar.bz2'),
      sha256: '0' * 64,
      bytes: 10,
      encoder: 'e',
      decoder: 'd',
      joiner: 'j',
      tokens: 't',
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
}
