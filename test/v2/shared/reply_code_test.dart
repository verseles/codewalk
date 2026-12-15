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
    for (final text in ['safe\u202Etxet', 'zero\u200Bwidth', 'x' * 101, '   ']) {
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
    // Spoken as a link that sends it.
    expect(
      tester.getSemantics(find.byType(MarkdownContent)).toStringDeep(),
      contains('label: "Send reply: yes"'),
    );
    semantics.dispose();
  });

  testWidgets('elsewhere a reply copies like any code', (tester) async {
    final copied = <String>[];
    await _pump(tester, '$replyCodeMark`yes`', onCopy: copied.add);
    await tester.tap(find.textContaining('yes', findRichText: true));
    await tester.pump();
    expect(copied, ['yes']);
  });
}
