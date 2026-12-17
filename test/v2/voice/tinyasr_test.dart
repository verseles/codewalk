import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:codewalk/platform/voice/audio_resampler.dart';
import 'package:codewalk/platform/voice/local_stt_engine_io.dart';
import 'package:codewalk/platform/voice/stt_model_installer_io.dart';
import 'package:codewalk/platform/voice/stt_worker_io.dart';
import 'package:codewalk/platform/voice/tinyasr_engine_io.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/voice/stt_model_catalog.dart';
import 'package:codewalk/shared/voice/tinyasr_catalog.dart';
import 'package:codewalk/shared/voice/tinyasr_transcript.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _word(String text, {bool join = false}) => {
  'text': text,
  'start': 0,
  'end': 0,
  if (join) 'join': true,
};

/// Answers each request with what it got, as words: `take:samples`, then
/// `end` on a finish. Italian fails.
void _echo(SttWorkerSetup setup) {
  var heard = 0;
  serveStt(setup.$1, (request) {
    final (:take, :language, :audio, :finish) = request as TinyAsrRequest;
    if (language == 'it') throw StateError('broken');
    sleep(const Duration(milliseconds: 20));
    heard += audio?.length ?? 0;
    return <Object?>[
      if (audio != null)
        {
          'type': 'partial',
          'open': [_word('$language$take:$heard')],
          'tail': <Object?>[],
        },
      if (finish)
        {
          'type': 'commit',
          'words': [_word('$heard'), _word('end')],
        },
    ];
  }, () {});
}

void main() {
  final pt = tinyasrModelFor('pt')!;

  group('transcript (#640)', () {
    test('final words add up and the newest partial follows them', () {
      final t = TinyAsrTranscript();
      expect(
        t.add([
          {
            'type': 'partial',
            'open': [_word('ola')],
            'tail': [_word('mun')],
          },
        ]),
        isTrue,
      );
      expect(t.text, 'ola mun');
      t.add([
        {
          'type': 'commit',
          'words': [_word('Olá,'), _word('mundo.')],
        },
        {
          'type': 'partial',
          'open': [_word('tudo')],
          'tail': <Object?>[],
        },
      ]);
      expect(t.text, 'Olá, mundo. tudo');
      expect(
        t.add([
          {'type': 'eou', 'at': 1.0, 'p': 0.9},
        ]),
        isFalse,
      );
      // A partial the end never confirmed is not text.
      expect(t.finish(const []), 'Olá, mundo.');
    });

    test('a joined word gets no space, as in Chinese', () {
      final t = TinyAsrTranscript()
        ..add([
          {
            'type': 'commit',
            'words': [_word('你'), _word('好', join: true)],
          },
        ]);
      expect(t.text, '你好');
    });

    test('the mark for a sentence cut off is dropped, a said one stays', () {
      List<Object?> end(double p) => [
        {
          'type': 'commit',
          'words': [_word('então...')],
        },
        {'type': 'eou', 'at': 1.0, 'p': p},
      ];
      expect(TinyAsrTranscript().finish(end(0.2)), 'então');
      expect(TinyAsrTranscript().finish(end(0.9)), 'então...');
    });

    test('events it does not know change nothing', () {
      final t = TinyAsrTranscript();
      expect(
        t.add([
          {'type': 'language', 'lang': 'pt'},
          {'type': 'new'},
          null,
        ]),
        isFalse,
      );
      expect(t.text, '');
    });
  });

  group('resampler (#640)', () {
    Float32List tone(double hz, int rate, double seconds) =>
        Float32List.fromList([
          for (var i = 0; i < rate * seconds; i++)
            math.sin(2 * math.pi * hz * i / rate),
        ]);

    double peak(Float32List samples) => samples
        .sublist(samples.length ~/ 4, samples.length * 3 ~/ 4)
        .fold(0, (top, s) => math.max(top, s.abs()));

    for (final rate in [8000, 44100, 48000]) {
      test('$rate Hz keeps speech at its pitch, in chunks or whole', () {
        final input = tone(440, rate, 0.5);
        final whole = AudioResampler(from: rate, to: 16000).add(input);
        expect(whole.length, closeTo(8000, 40));
        final expected = tone(440, 16000, 0.5);
        for (var i = 1000; i < 7000; i++) {
          expect(whole[i], closeTo(expected[i], 0.02));
        }
        final chunked = AudioResampler(from: rate, to: 16000);
        final pieces = <double>[];
        for (var i = 0; i < input.length; i += 137) {
          pieces.addAll(
            chunked.add(
              Float32List.sublistView(
                input,
                i,
                math.min(i + 137, input.length),
              ),
            ),
          );
        }
        expect(pieces, whole);
      });
    }

    test('what the new rate cannot hold is silenced, not folded', () {
      final out = AudioResampler(
        from: 48000,
        to: 16000,
      ).add(tone(12000, 48000, 0.5));
      expect(peak(out), lessThan(0.01));
    });
  });

  group('engine (#640)', () {
    TinyAsrEngine engine() => TinyAsrEngine(pt, const [], worker: _echo);

    test('words come while it hears; audio meanwhile joins up', () async {
      final e = engine();
      final words = <String>[];
      final take = e.take(
        language: 'pt',
        onWords: words.add,
        onError: () => fail('no error'),
      );
      for (var i = 0; i < 50; i++) {
        take.add(Uint8List(200), sampleRate: 16000, channels: 1);
      }
      while (words.length < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      // The first chunk alone, then everything that waited.
      expect(words, ['pt1:100', 'pt1:5000']);
      take.add(Uint8List(200), sampleRate: 16000, channels: 1);
      // Still the last audio, but written only as the final text.
      expect(await take.finish(), '5100 end');
      expect(words, hasLength(2));
      expect(await e.dispose(), isTrue);
    });

    test('a language the model lacks falls to its first', () async {
      final e = engine();
      final words = Completer<String>();
      e
          .take(
            language: 'ja',
            onWords: words.complete,
            onError: () => fail('no error'),
          )
          .add(Uint8List(2), sampleRate: 16000, channels: 1);
      expect(await words.future, startsWith('es1'));
      await e.dispose();
    });

    test('a failure is told once, and again by the finish', () async {
      final e = engine();
      final failed = Completer<void>();
      final take = e.take(
        language: 'it',
        onWords: (_) => fail('no words'),
        onError: failed.complete,
      )..add(Uint8List(2), sampleRate: 16000, channels: 1);
      await failed.future;
      take.add(Uint8List(2), sampleRate: 16000, channels: 1);
      await expectLater(take.finish(), throwsStateError);
      await e.dispose();
    });

    test('a cancel while it finishes leaves the next take and the release '
        'alone', () async {
      final e = engine();
      SttTake take(void Function(String words) onWords) => e.take(
        language: 'pt',
        onWords: onWords,
        onError: () => fail('no error'),
      );
      final first = take((_) {});
      // One in flight and one waiting when the stop comes.
      first
        ..add(Uint8List(200), sampleRate: 16000, channels: 1)
        ..add(Uint8List(200), sampleRate: 16000, channels: 1);
      final words = first.finish();
      first.cancel();
      final heard = <String>[];
      final second = take(heard.add)
        ..add(Uint8List(20), sampleRate: 16000, channels: 1);
      expect(await words, '');
      expect(await second.finish(), '110 end');

      final third = take((_) {})
        ..add(Uint8List(200), sampleRate: 16000, channels: 1)
        ..add(Uint8List(200), sampleRate: 16000, channels: 1);
      final last = third.finish();
      third.cancel();
      expect(await e.dispose(), isTrue);
      expect(await last, '');
      // Nothing loaded the model again: there is nothing left to free.
      expect(e.loaded, isFalse);
    });

    test('a cancelled take writes nothing more', () async {
      final e = engine();
      final take = e.take(
        language: 'pt',
        onWords: (_) => fail('no words'),
        onError: () => fail('no error'),
      )..add(Uint8List(2), sampleRate: 16000, channels: 1);
      take.cancel();
      expect(await e.dispose(), isTrue);
    });
  });

  test('a model of several gzip files installs them all', () async {
    final root = Directory.systemTemp.createTempSync('tinyasr-install');
    addTearDown(() => root.deleteSync(recursive: true));
    SttModelPart part(String text, String file) {
      final packed = gzip.encode(text.codeUnits);
      return SttModelPart(
        url: Uri.parse('https://raw.githubusercontent.com/x/$file.gz'),
        sha256: sha256.convert(packed).toString(),
        bytes: packed.length,
        packing: SttPacking.gzip,
        files: [file],
      );
    }

    final model = SttModel(
      id: 'two',
      name: 'Two',
      engine: SttEngineKind.tinyasr,
      parts: [part('first', 'a.tzf'), part('second', 'b.onnx')],
      license: 'x',
      credit: 'x',
    );
    File(
      '${root.path}/two.download',
    ).writeAsBytesSync(gzip.encode('first'.codeUnits));
    final second = File('${root.path}/two.1.download')
      ..writeAsBytesSync(List.filled(model.parts.last.bytes, 0));
    final installer = SttModelInstaller(root);
    addTearDown(installer.close);
    // A bad second file leaves the good first one for the next try.
    await expectLater(
      installer.install(model),
      throwsA(isA<SttInstallException>()),
    );
    expect(second.existsSync(), isFalse);
    expect(File('${root.path}/two.download').existsSync(), isTrue);

    second.writeAsBytesSync(gzip.encode('second'.codeUnits));
    final progress = <int>[];
    await installer.install(model, onProgress: (got, _) => progress.add(got));
    expect(progress, [model.parts.first.bytes, model.bytes]);
    expect(await installer.installed(model), isTrue);
    expect(File('${root.path}/two/a.tzf').readAsStringSync(), 'first');
    expect(File('${root.path}/two/b.onnx').readAsStringSync(), 'second');
    expect(root.listSync(), hasLength(1));
  });

  test('every language has a model that knows it; tags find theirs', () {
    for (final code in tinyasrLanguages.keys) {
      expect(tinyasrModelFor(code)!.languages, contains(code));
    }
    expect(tinyasrModelFor('xx'), isNull);
    expect(tinyasrLanguageFor('pt-BR'), 'pt');
    expect(tinyasrLanguageFor('zh'), 'zh-Hans');
    expect(tinyasrLanguageFor('zh_TW'), 'zh-Hant');
    expect(tinyasrLanguageFor('nl-BE'), 'nl');
    expect(tinyasrLanguageFor('xx'), isNull);
    for (final (tag, code) in [
      ('nb-NO', 'no-Bokmål'),
      ('nn', 'no-Nynorsk'),
      ('sr-Latn-RS', 'sr_latn'),
      ('sr', 'sr'),
      ('uz-Cyrl-UZ', 'uz-Cyrl'),
      ('uz', 'uz-Latn'),
      ('ckb', 'ku-Sorani'),
      ('ku', 'ku-Kurmanji'),
      ('iw', 'he'),
      ('in', 'id'),
    ]) {
      expect(tinyasrLanguageFor(tag), code);
      expect(tinyasrLanguages, contains(code));
    }
    // Every language of the app can be dictated.
    for (final locale in V2Localizations.supportedLocales) {
      expect(tinyasrLanguageFor(locale.toLanguageTag()), isNotNull);
    }
  });

  test('every model is pinned to the library commit and its own folder', () {
    final ids = <String>{parakeetTdtV3.id};
    for (final model in tinyasrModels) {
      expect(ids.add(model.id), isTrue);
      expect(model.languages, isNotEmpty);
      expect(model.files, ['recognizer.tzf', 'silero_vad.onnx']);
      for (final part in model.parts) {
        expect(part.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
        expect(sttDownloadHosts, contains(part.url.host));
        expect(
          part.url.path,
          contains('/fe093cb214523821999dc66caca0a5ba0d87c07e/models/'),
        );
      }
    }
  });
}
