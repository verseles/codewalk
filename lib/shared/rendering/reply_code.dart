// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:markdown/markdown.dart' as md;

/// Inline code directly inside square brackets, [`like this`], which an agent
/// writes to offer it as a reply (#635, #754). Not one that is a link's text
/// or label, an image's, or inside other brackets; two may touch.
///
/// What it reads is bounded, so that a long broken message costs little: no
/// reply has more than 100 characters, and the two spaces code may have.
const _replyCode =
    r'(?<![\\!\[]|[^`]\])\[(`{1,8})(?!`)'
    r'((?:[^`]|(?!\1(?!`))`{1,8}(?!`)){1,204}?)\1(?!`)\]'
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
    final start = startMatchPos ?? parser.pos;
    final source = parser.source;
    if (source.codeUnitAt(start) != 0x5b) return false;
    final match = pattern.matchAsPrefix(source, start);
    if (match == null || !isReplyText(_text(match))) return false;
    // The message says where its label, or the one after it, leads: a link.
    final labels = parser.document.linkReferences.keys;
    if (labels.isNotEmpty) {
      final known = labels.map(_label).toSet();
      final own = source.substring(start + 1, match.end - 1);
      final next = _nextLabel.matchAsPrefix(source, match.end)?[1];
      if (known.contains(_label(own)) ||
          next != null && known.contains(_label(next))) {
        return false;
      }
    }
    if (_insideLink(source, start, match.end)) return false;
    parser.writeText();
    onMatch(parser, match);
    parser.consume(match.end - match.start);
    return true;
  }

  static final _nextLabel = RegExp(r'\[([^\[\]]+)\]');
  static final _spaces = RegExp(r'\s+');
  static String _label(String text) =>
      text.trim().replaceAll(_spaces, ' ').toLowerCase();

  /// Whether a bracket still open at [start] may close as a link's or an
  /// image's after [end].
  static bool _insideLink(String source, int start, int end) {
    if (!source.contains('](', end) && !source.contains('][', end)) {
      return false;
    }
    var open = 0;
    for (var i = 0; i < start; i++) {
      switch (source.codeUnitAt(i)) {
        case 0x5c: // An escape.
          i++;
        case 0x5b:
          open++;
        case 0x5d when open > 0:
          open--;
      }
    }
    return open > 0;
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

/// The one that asks for an emoji's picture is no harm.
final _hidden = RegExp(
  r'[\p{C}\p{Zl}\p{Zp}]|(?!\uFE0F)\p{Default_Ignorable_Code_Point}',
  unicode: true,
);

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
