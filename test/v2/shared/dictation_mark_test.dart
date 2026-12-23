import 'package:codewalk/shared/sessions/dictation_mark.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

MentionRef _mention(String text, String label) {
  final start = text.indexOf('@$label');
  return MentionRef(
    id: 'm',
    kind: const OpenValue.known(MentionKind.file),
    label: label,
    target: label,
    start: start,
    end: start + label.length + 1,
  );
}

String _at(String text, MentionRef mention) =>
    text.substring(mention.start!, mention.end!);

void main() {
  test('running text takes the mark on its own line', () {
    expect(dictationMark, '\u{1F399}\uFE0F');
    for (final text in ['fix it', '2 things', '-5 is less', '#659 first']) {
      expect(markDictated(text).text, '🎙️ $text');
    }
  });

  test('a text that opens with a Markdown block takes it a line above', () {
    for (final text in [
      '> quoted\n\nspoken',
      '- one\n- two',
      '* one',
      '+ one',
      '1. one',
      '2) two',
      '# Title',
      '```dart\nvoid main() {}\n```',
      '~~~\ncode\n~~~',
      r'$$x^2$$',
      '| a | b |\n| - | - |',
      '<b>bold</b>',
      '    code',
      '\tcode',
      '---\ntext',
      '* * *',
      '[ref]: https://a.b',
      '![alt](a.png)',
      '\n> quoted',
    ]) {
      expect(markDictated(text).text, '🎙️\n\n$text', reason: text);
    }
  });

  test('the mark comes and goes without a trace, and once', () {
    for (final text in ['fix it', ' led by a space', '> quote', '\n\nlate']) {
      final sent = markDictated(text).text;
      expect(markDictated(sent).text, sent);
      final back = splitDictated(sent);
      expect(back.text, text);
      expect(back.dictated, isTrue);
    }
  });

  test('mentions stay on their words', () {
    for (final (text, shift) in [
      ('😀 look at @a.dart now', 4),
      ('> 😀 @a.dart', 5),
    ]) {
      final mention = _mention(text, 'a.dart');
      final sent = markDictated(text, [mention]);
      expect(sent.mentions.single.start, mention.start! + shift);
      expect(_at(sent.text, sent.mentions.single), '@a.dart');
      final back = splitDictated(sent.text, sent.mentions);
      expect(back.mentions, [mention]);
    }
  });

  test('a command and a prompt without words take no mark', () {
    for (final text in [
      '/compact',
      '  /unknown thing',
      '',
      ' \n',
      // Its own microphone would show twice.
      '🎙️',
      '\u{1F399}',
      ' 🎙️ ',
    ]) {
      expect(markDictated(text).text, text);
    }
  });

  test('the mark is read without its variation selector or its space', () {
    expect(splitDictated('\u{1F399} hi').text, 'hi');
    expect(splitDictated('🎙️hi').text, 'hi');
    expect(splitDictated('🎙️\nhi').text, '\nhi');
  });

  test('a microphone anywhere else, or alone, is only an emoji', () {
    for (final text in ['on 🎙️ air', ' 🎙️ late', '🎙️', '🎙️ ', '🎤 sung']) {
      final read = splitDictated(text);
      expect(read.dictated, isFalse, reason: text);
      expect(read.text, text);
    }
  });
}
