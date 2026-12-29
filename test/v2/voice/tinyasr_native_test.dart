import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:codewalk/platform/voice/local_stt_engine_io.dart';
import 'package:codewalk/platform/voice/stt_model_installer_io.dart';
import 'package:codewalk/shared/voice/tinyasr_catalog.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tinyasr/tinyasr.dart';

/// The real library, built by its hook for this host (#640).
void main() {
  test('the library answers from an isolate', () async {
    expect(tinyAsrVersion(), 9);
    expect(await Isolate.run(tinyAsrVersion), 9);
  });

  test('files that are not models are refused, not a crash', () {
    final root = Directory.systemTemp.createTempSync('tinyasr-test');
    addTearDown(() => root.deleteSync(recursive: true));
    for (final bytes in [
      <int>[],
      List.filled(4096, 0),
      [...'TZF7'.codeUnits, ...List.filled(4096, 255)],
    ]) {
      final file = File('${root.path}/model')..writeAsBytesSync(bytes);
      expect(
        () =>
            TinyAsrModels.load(recognizer: file.path, voiceDetector: file.path),
        throwsA(isA<TinyAsrException>()),
      );
    }
  });

  // Downloads 34 MB, so only where asked: the release builds run it on each
  // desktop system.
  final folder = Platform.environment['CODEWALK_TINYASR_MODELS'];
  test(
    'the pinned model writes Portuguese while it listens',
    () async {
      final model = tinyasrModels.firstWhere((m) => m.languages.contains('pt'));
      final installer = SttModelInstaller(Directory(folder!));
      addTearDown(installer.close);
      if (!await installer.installed(model)) await installer.install(model);
      final engine = LocalSttEngine(installer.directory(model).path, model);
      // The engine, then the same one after it was freed and loaded again.
      for (var round = 0; round < 2; round++) {
        final words = <String>[];
        final heard = Completer<void>();
        final take = engine.take(
          language: 'pt',
          onWords: (text) {
            words.add(text);
            if (!heard.isCompleted) heard.complete();
          },
          onError: () {},
        );
        final audio = File('test/fixtures/voice/fleurs_pt_br.wav')
            .readAsBytesSync();
        for (var at = 44; at < audio.length; at += 3200) {
          take.add(
            Uint8List.sublistView(
              audio,
              at,
              at + 3200 < audio.length ? at + 3200 : audio.length,
            ),
            sampleRate: 16000,
            channels: 1,
          );
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        // Words that come after the end are dropped, and a slow machine may
        // still be loading the model when the audio runs out (#769).
        await heard.future.timeout(const Duration(minutes: 2));
        expect(
          await take.finish(),
          'O resultado da análise do gráfico será disponibilizado no site '
          'público.',
        );
        expect(words, isNotEmpty);
        // Silence, then noise as loud as it gets: no words matter, no crash.
        final random = math.Random(1);
        final rough = engine.take(
          language: 'pt',
          onWords: (_) {},
          onError: () => fail('no error'),
        );
        for (final chunk in [
          Uint8List(320000),
          Uint8List.fromList(List.generate(320000, (_) => random.nextInt(256))),
        ]) {
          rough.add(chunk, sampleRate: 16000, channels: 1);
        }
        await rough.finish();
        expect(await engine.dispose(), isTrue);
      }
    },
    skip: folder == null ? 'CODEWALK_TINYASR_MODELS is not set' : false,
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
