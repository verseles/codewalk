// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:markdown/markdown.dart' as md;

/// Inline code directly inside square brackets, [`like this`], which an agent
/// writes to offer it as a reply (#635, #754). Not one that is a link's text
/// or label, an image's, or inside other brackets; two may touch.
const _replyCode =
    r'(?<![\\!\[]|[^`]\])\[(`+)(?!`)((?:[^`]|(?!\1(?!`))`+(?!`))+?)\1(?!`)\]'
    r'(?!\(|\[(?!`))';

final _replyCodes = RegExp(_replyCode);

/// Whether [markdown] may offer a reply.
bool hasReplyCode(String markdown) =>
    markdown.contains('[`') && _replyCodes.hasMatch(markdown);

/// Reads an offered reply: its brackets are consumed, so they never reach the
/// text, and the code is marked as a reply. One whose text a tap may not send
/// is left as it was written.
class ReplyCodeSyntax extends md.InlineSyntax {
  ReplyCodeSyntax() : super(_replyCode, startCharacter: 0x5b);

  static String _text(Match match) {
    final text = match[2]!;
    // As CommonMark trims one space at both ends of a code span.
    return text.length > 2 && text.startsWith(' ') && text.endsWith(' ')
        ? text.substring(1, text.length - 1)
        : text;
  }

  @override
  bool tryMatch(md.InlineParser parser, [int? startMatchPos]) {
    final match = pattern.matchAsPrefix(
      parser.source,
      startMatchPos ?? parser.pos,
    );
    if (match == null || !isReplyText(_text(match))) return false;
    // The message says where this label leads: it is a link.
    final whole = match[0]!;
    final label = whole.substring(1, whole.length - 1).toLowerCase();
    if (parser.document.linkReferences.keys.any(
      (key) => key.toLowerCase() == label,
    )) {
      return false;
    }
    return super.tryMatch(parser, startMatchPos);
  }

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(
      md.Element.text('code', _text(match))..attributes['reply'] = '1',
    );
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
