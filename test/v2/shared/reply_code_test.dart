import 'dart:convert';

import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/rendering/markdown_content.dart';
import 'package:codewalk/shared/rendering/reply_code.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;

List<md.Node> _parse(String source) => md.Document(
  extensionSet: md.ExtensionSet(md.ExtensionSet.gitHubFlavored.blockSyntaxes, [
    ReplyCodeSyntax(),
    ...md.ExtensionSet.gitHubFlavored.inlineSyntaxes,
  ]),
  encodeHtml: false,
).parseLines(const LineSplitter().convert(source));

md.Element _code(List<md.Node> nodes) {
  for (final node in nodes) {
    if (node is md.Element) {
      if (node.tag == 'code') return node;
      final found = _codeOrNull(node.children ?? const []);
      if (found != null) return found;
    }
  }
  throw StateError('no code');
}

md.Element? _codeOrNull(List<md.Node> nodes) {
  try {
    return _code(nodes);
  } on StateError {
    return null;
  }
}

Future<void> _pump(
  WidgetTester tester,
  String source, {
  ValueChanged<String>? onReply,
  ValueChanged<String>? onCopy,
}) => tester.pumpWidget(
  MaterialApp(
    localizationsDelegates: V2Localizations.localizationsDelegates,
    supportedLocales: V2Localizations.supportedLocales,
    home: Scaffold(
      body: MarkdownContent(
        source: source,
        onReply: onReply,
        onCopyInlineCode: onCopy ?? (_) {},
      ),
    ),
  ),
);

void main() {
  test('brackets around code make a reply of it (#635, #754)', () {
    final nodes = _parse('Answer with [`yes, go ahead`] or not.');
    final code = _code(nodes);
    expect(code.textContent, 'yes, go ahead');
    expect(code.attributes['reply'], '1');
    // The brackets never reach the text.
    expect(nodes.single.textContent, 'Answer with yes, go ahead or not.');
    // Plain code stays code.
    expect(_code(_parse('Run `ls`.')).attributes['reply'], isNull);
  });

  test('a reply that could send other than it shows is only code', () {
    for (final text in [
      'safe\u202Etxet',
      'zero\u200Bwidth',
      'y\u034Fes',
      'y\uFE0Fes',
      'x' * 101,
      '   ',
    ]) {
      final code = _code(_parse('[`$text`]'));
      expect(code.attributes['reply'], isNull, reason: text);
      expect(isReplyText(text), isFalse, reason: text);
    }
    expect(isReplyText('Sim, pode seguir'), isTrue);
    expect(isReplyText('\u2764\uFE0F Sim'), isTrue);
    expect(isReplyText('1\uFE0F\u20E3'), isTrue);
  });

  test('only code alone in its own brackets is a reply (#754)', () {
    List<String> replies(String source) {
      final found = <String>[];
      void visit(List<md.Node>? nodes) {
        for (final node in nodes ?? const <md.Node>[]) {
          if (node is! md.Element) continue;
          if (node.attributes['reply'] == '1') found.add(node.textContent);
          visit(node.children);
        }
      }

      visit(_parse(source));
      return found;
    }

    expect(replies('[`Yes`][`No`] [`Later`]: or'), ['Yes', 'No', 'Later']);
    expect(replies('- [`Yes`]\n- [`No`]'), ['Yes', 'No']);
    expect(replies('[``a ` b``]'), ['a ` b']);
    for (final source in [
      '[`x`](https://example.com)',
      '[`x`][ref]\n\n[ref]: https://example.com',
      '[`x`][]\n\n[`x`]: https://example.com',
      '[`x`]\n\n[`x`]: https://example.com',
      '[text][`x`]\n\n[`x`]: https://example.com',
      '![`x`]',
      r'\[`x`]',
      '[[`x`]](https://example.com)',
      '[`a` and `b`]',
      '[ `x` ]',
      '[see [`x`] here](https://example.com)',
      '[ [`x`]](https://example.com)',
      '[ `]` [`x`]](https://example.com)',
      r'[`y`][`C:\\t`]'
          '\n\n'
          r'[`C:\\t`]: https://example.com',
      '![alt [`x`]](https://example.com/a.png)',
      '[`y`][`x`]\n\n[`x`]: https://example.com',
      '[`x  y`]\n\n[`X y`]: https://example.com',
      '- [x] `done`',
      '    [`x`]',
      '```\n[`x`]\n```',
      '`` [`x`] ``',
      '\u2063`x`',
    ]) {
      expect(replies(source), isEmpty, reason: source);
    }
    // A link elsewhere, or a stray bracket, takes none away.
    expect(replies('[a](https://a.b) [`x`] [c](https://a.b)'), ['x']);
    expect(replies('1 [ 2: [`x`] or [docs](https://a.b)'), ['x']);
    expect(replies('Use `a[` and [`x`], see [docs](https://a.b)'), ['x']);
    expect(replies('Use ``` and [`x`], see [docs](https://a.b)'), ['x']);
    // A long broken text costs little.
    final broken = [
      for (var i = 1; i < 400; i++) '[${'`' * (i % 9 + 1)}a',
    ].join(' ');
    final clock = Stopwatch()..start();
    expect(hasReplyCode('$broken ${'word ' * 40000}'), isFalse);
    expect(replies('${'[`x`] ' * 4000}[a](https://a.b)'), hasLength(4000));
    expect(clock.elapsedMilliseconds, lessThan(3000));
    expect(hasReplyCode('Choose [`x`].'), isTrue);
    expect(hasReplyCode('[`x`](y)'), isFalse);
    // What cannot be offered keeps what its author wrote.
    expect(_parse('[`a\u200Bb`]').single.textContent, '[a\u200Bb]');
  });

  testWidgets('the button sinks into its edge while pressed (#755)', (
    tester,
  ) async {
    await _pump(tester, 'Choose [`yes`].', onReply: (_) {});
    final button = find.byKey(const ValueKey('reply-button-yes'));
    final body = find.byType(MarkdownContent);
    final rest = tester.getRect(button);
    final height = tester.getSize(body).height;
    final press = await tester.startGesture(rest.center);
    await tester.pumpAndSettle();
    expect(tester.getRect(button), rest.translate(0, 3));
    expect(tester.getSize(body).height, height);
    await press.cancel();
    await tester.pumpAndSettle();
    expect(tester.getRect(button), rest);
  });

  testWidgets('its edge answers a tap, once (#755)', (tester) async {
    final sent = <String>[];
    await _pump(tester, 'Choose [`yes`].', onReply: sent.add);
    final face = tester.getRect(find.byKey(const ValueKey('reply-button-yes')));
    await tester.tapAt(face.bottomCenter + const Offset(0, 2));
    await tester.pumpAndSettle();
    expect(sent, ['yes']);
    await tester.tapAt(face.center);
    await tester.pumpAndSettle();
    expect(sent, ['yes', 'yes']);
  });

  testWidgets('a reply in the last answer sends itself on a tap', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final sent = <String>[];
    final copied = <String>[];
    await _pump(tester, '[`yes`]', onReply: sent.add, onCopy: copied.add);
    expect(find.textContaining('[', findRichText: true), findsNothing);
    await tester.tap(find.textContaining('yes', findRichText: true));
    await tester.pump();
    expect(sent, ['yes']);
    expect(copied, isEmpty);
    // Spoken as a button that sends it.
    expect(
      tester.getSemantics(find.byType(MarkdownContent)).toStringDeep(),
      contains('label: "Send reply: yes"'),
    );
    semantics.dispose();
  });

  testWidgets('a reply is a compact button that flows and wraps (#637)', (
    tester,
  ) async {
    final long = List.filled(14, 'answer').join(' ');
    final sent = <String>[];
    await _pump(
      tester,
      'Choose [`yes`] or [`$long`].\n\n'
      '| A | B |\n| - | - |\n| one | [`no`] |\n',
      onReply: sent.add,
    );
    final yes = find.byKey(const ValueKey('reply-button-yes'));
    final size = tester.getSize(yes);
    expect(size.height, lessThan(36));
    expect(size.width, greaterThan(size.height));
    final box = tester.getRect(find.byKey(ValueKey('reply-button-$long')));
    expect(box.right, lessThanOrEqualTo(800));
    expect(box.height, greaterThan(size.height));
    // The text around them starts below the taller button, never under it.
    final around = find.descendant(
      of: find.byType(MarkdownContent),
      matching: find.byType(RichText),
    );
    for (final button in [tester.getRect(yes), box]) {
      for (final element in around.evaluate()) {
        final text = tester.getRect(
          find.byElementPredicate((e) => e == element),
        );
        final inside =
            button.contains(text.topLeft) &&
            button.contains(text.bottomRight - const Offset(1, 1));
        expect(inside || !button.deflate(1).overlaps(text), isTrue);
      }
    }
    // In a table too.
    await tester.tap(find.byKey(const ValueKey('reply-button-no')));
    expect(sent, ['no']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('elsewhere a reply copies like any code', (tester) async {
    final copied = <String>[];
    await _pump(tester, '[`yes`]', onCopy: copied.add);
    await tester.tap(find.textContaining('yes', findRichText: true));
    await tester.pump();
    expect(copied, ['yes']);
  });
}
