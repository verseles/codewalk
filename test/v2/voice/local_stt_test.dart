import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:codewalk/features/settings/voice_input_settings_page.dart';
import 'package:codewalk/platform/voice/local_stt_engine_io.dart';
import 'package:codewalk/platform/voice/stt_model_installer_io.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/voice/local_stt.dart';
import 'package:codewalk/shared/voice/stt_model_catalog.dart';
import 'package:crypto/crypto.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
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
}
