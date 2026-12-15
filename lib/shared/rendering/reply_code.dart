// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:markdown/markdown.dart' as md;

/// The mark an agent puts right before inline code to offer it as a reply
/// (#635): U+2063 INVISIBLE SEPARATOR, which other apps do not show.
const replyCodeMark = '⁣';

/// Inline code right after [replyCodeMark]: the mark is consumed, so it
/// never reaches the text, and the code is marked as a reply when its text
/// is one a tap may send. Other code is left to the usual code syntax.
class ReplyCodeSyntax extends md.InlineSyntax {
  ReplyCodeSyntax() : super(r'⁣(`+)(?!`)([\s\S]*?[^`])\1(?!`)');

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    var text = match[2]!;
    // As CommonMark trims one space at both ends of a code span.
    if (text.length > 2 && text.startsWith(' ') && text.endsWith(' ')) {
      text = text.substring(1, text.length - 1);
    }
    final element = md.Element.text('code', text);
    if (isReplyText(text)) element.attributes['reply'] = '1';
    parser.addNode(element);
    return true;
  }
}

/// Whether [text] is one a tap may send as the user's reply: not empty, at
/// most 100 characters, on one line, and with no control, format, private
/// or unassigned character (bidirectional overrides, zero widths, tags) that
/// could make what is sent differ from what is shown.
bool isReplyText(String text) {
  if (text.trim().isEmpty || text.runes.length > 100) return false;
  return !_hidden.hasMatch(text);
}

final _hidden = RegExp(r'[\p{C}\p{Zl}\p{Zp}]', unicode: true);

/// Which message of a live conversation offers its replies, and what a tap
/// on one does (#635): only the last answer, while nothing came after it and
/// the composer can send.
class ReplyCodeScope extends InheritedWidget {
  const ReplyCodeScope({
    super.key,
    required this.itemId,
    required this.onReply,
    required super.child,
  });

  /// The answer whose replies are buttons; null when none is.
  final String? itemId;
  final ValueChanged<String> onReply;

  /// What a reply in the answer [itemId] does, or null.
  static ValueChanged<String>? of(BuildContext context, String itemId) {
    final scope = context.dependOnInheritedWidgetOfExactType<ReplyCodeScope>();
    return scope != null && scope.itemId == itemId ? scope.onReply : null;
  }

  @override
  bool updateShouldNotify(ReplyCodeScope oldWidget) =>
      oldWidget.itemId != itemId || oldWidget.onReply != onReply;
}
