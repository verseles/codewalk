import 'dart:convert';

import 'package:codewalk/features/settings/voice_dictionary_section.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/voice/speech_dictation.dart';
import 'package:codewalk/shared/voice/voice_dictionary.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';

final class _Dictation implements SpeechDictation {
  late void Function(String words, bool done) words;
  int stops = 0, cancels = 0;

  @override
  bool get supported => true;
  @override
  Future<bool> start({
    required void Function(String words, bool done) onWords,
    required void Function(double level) onLevel,
    required void Function(SpeechDictationEnd end) onEnd,
  }) async {
    words = onWords;
    return true;
  }

  @override
  Future<void> stop() async => stops++;
  @override
  Future<void> cancel() async => cancels++;
}

void main() {
  Future<VoiceDictionary> dictionary(Map<String, String> entries) async {
    final d = VoiceDictionary();
    for (final MapEntry(:key, :value) in entries.entries) {
      expect(await d.add(key, value), isTrue);
    }
    return d;
  }

  test('whole words and phrases are replaced, whatever their case', () async {
    final d = await dictionary({
      'comete': 'commit',
      'push': 'git push',
      'get rube': 'GitHub',
      'é': 'E',
      'c++': 'C++',
    });
    expect(d.apply('Comete o arquivo.'), 'commit o arquivo.');
    // Inside another word nothing changes, accents included.
    expect(d.apply('cometeu, acomete, época'), 'cometeu, acomete, época');
    expect(d.apply('abra o Get  Rube, comete'), 'abra o GitHub, commit');
    // What was written is not replaced again.
    expect(d.apply('push'), 'git push');
    expect(d.apply('em c++ e é'), 'em C++ e E');
    expect(VoiceDictionary().apply('comete'), 'comete');
  });

  test('a phrase wins over a word in it', () async {
    final d = await dictionary({'pull': 'puxar', 'pull request': 'PR'});
    expect(d.apply('abre o pull request e dá pull'), 'abre o PR e dá puxar');
  });

  test('a long list stays quick, and each entry keeps its own', () async {
    final metadata = V2MetadataStore(backend: FakeMetadataBackend());
    await metadata.write(
      VoiceDictionary.key,
      jsonEncode([
        for (var i = 0; i < VoiceDictionary.maxEntries; i++)
          {'heard': i.isEven ? 'palavra $i' : '词$i+', 'written': 'w$i'},
      ]),
    );
    final d = VoiceDictionary(metadata: metadata);
    await d.load();
    expect(d.apply('palavra 10, palavra 498 词7+ 词499+'), 'w10, w498 w7 w499');
    expect(d.apply('palavra 1000'), 'palavra 1000');
  });

  test('a script without spaces needs no boundary', () async {
    final d = await dictionary({'提交': 'commit', 'コミット': 'commit'});
    expect(d.apply('请提交代码'), '请commit代码');
    expect(d.apply('今コミットして'), '今commitして');
    // Nor does a word beside one, or a kana's long mark.
    final mixed = await dictionary({'push': 'git push', 'サーバー': 'server'});
    expect(mixed.apply('请push代码'), '请git push代码');
    expect(mixed.apply('サーバーを起動'), 'serverを起動');
  });

  test('letters whose cases do not pair still match', () async {
    final d = await dictionary({'İstanbul': 'IST', 'λόγοσ': 'logos'});
    expect(d.apply('İstanbul λόγος'), 'IST logos');
    final tr = await dictionary({'iyi': 'good', 'ışık': 'light'});
    expect(tr.apply('İyi Işık iyi ışık'), 'good light good light');
  });

  test('entries are kept, changed in place and removed', () async {
    final metadata = V2MetadataStore(backend: FakeMetadataBackend());
    final d = VoiceDictionary(metadata: metadata);
    // Asked together, one after the other.
    expect(
      await Future.wait([d.add('comete', 'x'), d.add(' get  rube ', 'GitHub')]),
      [true, true],
    );
    expect(await d.add('Comete', 'commit'), isTrue);
    expect(await d.add(' ', 'x'), isFalse);
    expect(await d.add('x', ' '), isFalse);
    expect(await d.add('x' * 121, 'x'), isFalse);
    // Counted as the field counts them.
    expect(await d.add('👍' * 120, 'x'), isTrue);
    expect(await d.remove('👍' * 120), isTrue);

    final again = VoiceDictionary(metadata: metadata);
    await again.load();
    expect(again.entries, [
      (heard: 'Comete', written: 'commit'),
      (heard: 'get rube', written: 'GitHub'),
    ]);
    expect(await again.remove('comete'), isTrue);
    expect(again.apply('comete get rube'), 'comete GitHub');
  });

  test('a record it cannot read is never overwritten', () async {
    final metadata = V2MetadataStore(backend: FakeMetadataBackend());
    await metadata.write(VoiceDictionary.key, '{oops');
    final d = VoiceDictionary(metadata: metadata);
    await d.load();
    expect(await d.add('a', 'b'), isFalse);
    expect(await metadata.read(VoiceDictionary.key), '{oops');

    // One bad row: the others apply, and nothing is saved over it.
    const partial = '[{"heard":"a","written":"b"},{"heard":1}]';
    await metadata.write(VoiceDictionary.key, partial);
    final p = VoiceDictionary(metadata: metadata);
    await p.load();
    expect(p.apply('a'), 'b');
    expect(await p.remove('a'), isFalse);
    expect(await metadata.read(VoiceDictionary.key), partial);
  });

  test('live and final words go through it; the rest passes on', () async {
    final inner = _Dictation();
    final dictation = DictionarySpeechDictation(
      inner,
      await dictionary({'comete': 'commit'}),
    );
    final heard = <(String, bool)>[];
    await dictation.start(
      onWords: (words, done) => heard.add((words, done)),
      onLevel: (_) {},
      onEnd: (_) {},
    );
    inner
      ..words('comet', false)
      ..words('comete isso', false)
      ..words('Comete isso.', true);
    expect(heard, [
      ('comet', false),
      ('commit isso', false),
      ('commit isso.', true),
    ]);
    await dictation.stop();
    await dictation.cancel();
    expect((inner.stops, inner.cancels), (1, 1));
  });

  testWidgets('Settings adds, changes and removes an entry', (tester) async {
    final d = VoiceDictionary();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: VoiceDictionarySection(dictionary: d),
          ),
        ),
      ),
    );
    final heard = find.byKey(const ValueKey('voice-dictionary-heard'));
    final written = find.byKey(const ValueKey('voice-dictionary-written'));
    final add = find.byKey(const ValueKey('voice-dictionary-add'));
    await tester.enterText(heard, 'comete');
    await tester.enterText(written, 'comit');
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(d.entries, [(heard: 'comete', written: 'comit')]);
    expect(tester.widget<TextField>(heard).controller!.text, isEmpty);

    await tester.tap(
      find.byKey(const ValueKey('voice-dictionary-entry-comete')),
    );
    await tester.enterText(written, 'commit');
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(d.entries, [(heard: 'comete', written: 'commit')]);

    await tester.tap(find.byTooltip('Remove'));
    await tester.pumpAndSettle();
    expect(d.entries, isEmpty);
  });
}
