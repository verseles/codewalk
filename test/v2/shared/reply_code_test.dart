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
  test('the mark makes a reply of the code after it (#635)', () {
    final nodes = _parse('Answer with $replyCodeMark`yes, go ahead` or not.');
    final code = _code(nodes);
    expect(code.textContent, 'yes, go ahead');
    expect(code.attributes['reply'], '1');
    // The mark never reaches the text.
    expect(nodes.single.textContent.contains(replyCodeMark), isFalse);
    // Plain code stays code.
    expect(_code(_parse('Run `ls`.')).attributes['reply'], isNull);
  });

  test('a reply that could send other than it shows is only code', () {
    for (final text in [
      'safe\u202Etxet',
      'zero\u200Bwidth',
      'x' * 101,
      '   ',
    ]) {
      final code = _code(_parse('$replyCodeMark`$text`'));
      expect(code.attributes['reply'], isNull, reason: text);
      expect(isReplyText(text), isFalse, reason: text);
    }
    expect(isReplyText('Sim, pode seguir'), isTrue);
  });

  testWidgets('a reply in the last answer sends itself on a tap', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final sent = <String>[];
    final copied = <String>[];
    await _pump(
      tester,
      '$replyCodeMark`yes`',
      onReply: sent.add,
      onCopy: copied.add,
    );
    expect(
      find.textContaining(replyCodeMark, findRichText: true),
      findsNothing,
    );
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
      'Choose $replyCodeMark`yes` or $replyCodeMark`$long`.\n\n'
      '| A | B |\n| - | - |\n| one | $replyCodeMark`no` |\n',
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
    await _pump(tester, '$replyCodeMark`yes`', onCopy: copied.add);
    await tester.tap(find.textContaining('yes', findRichText: true));
    await tester.pump();
    expect(copied, ['yes']);
  });
}
