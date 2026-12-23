import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/voice/voice_send_words.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';

void main() {
  Future<VoiceSendWords> words(List<String> entries) async {
    final words = VoiceSendWords();
    for (final entry in entries) {
      expect(await words.add(entry), isTrue, reason: entry);
    }
    return words;
  }

  test('a word needs four letters, whatever stands between them', () async {
    final w = VoiceSendWords();
    for (final short in ['OK', 'o.k.', 'fim', '123456', 'a b c', '']) {
      expect(await w.add(short), isFalse, reason: short);
    }
    expect(await w.add('x' * (VoiceSendWords.maxLength + 1)), isFalse);
    expect(w.entries, isEmpty);
    expect(await w.add(' pode   ir '), isTrue);
    expect(await w.add('发送消息'), isTrue);
    expect(w.entries, ['pode ir', '发送消息']);
  });

  test('the same word is kept once, and the list has an end', () async {
    final w = await words(['câmbio']);
    expect(await w.add('CAMBIO!'), isTrue);
    expect(w.entries, ['câmbio']);
    expect(w.contains('Cambio'), isTrue);
    for (var i = 0; w.entries.length < VoiceSendWords.maxEntries; i++) {
      expect(await w.add('palavra $i'), isTrue);
    }
    expect(w.full, isTrue);
    expect(await w.add('mais uma'), isFalse);
    expect(await w.remove('cambio'), isTrue);
    expect(w.contains('câmbio'), isFalse);
  });

  test('the words are kept, and a list nobody can read is left alone', () async {
    final backend = FakeMetadataBackend();
    final metadata = V2MetadataStore(backend: backend);
    final first = VoiceSendWords(metadata: metadata);
    await first.load();
    expect(await first.add('câmbio'), isTrue);
    final second = VoiceSendWords(metadata: metadata);
    await second.load();
    expect(second.entries, ['câmbio']);

    await metadata.write(VoiceSendWords.key, '["câmbio", 7]');
    final broken = VoiceSendWords(metadata: metadata);
    await broken.load();
    expect(broken.strip('vai câmbio'), 'vai');
    expect(await broken.add('manda'), isFalse);
    expect(await metadata.read(VoiceSendWords.key), '["câmbio", 7]');
  });

  test('a kept word too short to use sends nothing and can go', () async {
    final metadata = V2MetadataStore(backend: FakeMetadataBackend());
    await metadata.write(VoiceSendWords.key, '["OK", "câmbio"]');
    final w = VoiceSendWords(metadata: metadata);
    await w.load();
    expect(w.entries, ['OK', 'câmbio']);
    expect(w.strip('tudo ok'), isNull);
    expect(w.strip('vai câmbio'), 'vai');
    expect(await w.remove('OK'), isTrue);
    expect(await metadata.read(VoiceSendWords.key), '["câmbio"]');
  });

  test('a word that ends what was said is cut with what joined it', () async {
    final w = await words(['câmbio', 'enviar', 'pode enviar', 'over and out']);
    for (final (spoken, rest) in [
      ('Faça isso, câmbio.', 'Faça isso'),
      ('Faça isso. Câmbio', 'Faça isso.'),
      ('faça isso CAMBIO...', 'faça isso'),
      ('já é ação — câmbio!', 'já é ação'),
      ('câmbio', ''),
      // The longest wins, however the recognizer writes it.
      ('está bom, pode, enviar!', 'está bom'),
      ('it works over  and\nout', 'it works'),
    ]) {
      expect(w.strip(spoken), rest, reason: spoken);
    }
    for (final spoken in [
      'o câmbio subiu',
      'intercâmbio',
      'câmbios',
      '',
      '...',
    ]) {
      expect(w.strip(spoken), isNull, reason: spoken);
    }
    expect(VoiceSendWords().strip('câmbio'), isNull);
  });

  test('letters that change length in lower case keep the cut right', () async {
    final w = await words(['Straße', 'приём', '发送消息']);
    expect(w.strip('İİ İstanbul strasse'), 'İİ İstanbul');
    expect(w.strip('😀 всё, прием.'), '😀 всё');
    // No spaces between words: the end alone counts.
    expect(w.strip('修好它发送消息。'), '修好它');
  });

  test('every language suggests words that can be picked', () async {
    for (final locale in V2Localizations.supportedLocales) {
      final l10n = await V2Localizations.delegate.load(locale);
      final suggestions = l10n.voiceSendWordsSuggestions.split('|');
      final common = l10n.voiceSendWordsCommonList.split('|');
      expect(suggestions, hasLength(4), reason: '$locale');
      expect(
        suggestions.map(VoiceSendWords.spokenKey).toSet(),
        hasLength(4),
        reason: '$locale',
      );
      await words(suggestions);
      // The one offered in place of a common word is not common itself, and
      // each common one is a word that can be typed.
      expect(
        common.where((word) => VoiceSendWords.same(word, suggestions.first)),
        isEmpty,
      );
      expect(
        common.where((word) => !VoiceSendWords.longEnough(word)),
        isEmpty,
        reason: '$locale',
      );
    }
  });
}
