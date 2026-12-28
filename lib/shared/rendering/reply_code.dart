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
    final document = parser.document;
    final known = _labels[document] ??= document.linkReferences.keys
        .map(_label)
        .toSet();
    if (known.isNotEmpty) {
      final next = _nextLabel.matchAsPrefix(source, match.end)?[1];
      if (known.contains(_label(source.substring(start + 1, match.end - 1))) ||
          next != null && known.contains(_label(next))) {
        return false;
      }
    }
    if (_linksIn(
      source,
    ).any((link) => link.$1 < start && link.$2 >= match.end)) {
      return false;
    }
    parser.writeText();
    onMatch(parser, match);
    parser.consume(match.end - match.start);
    return true;
  }

  /// The labels each message defines, once for all of its replies.
  static final _labels = Expando<Set<String>>();
  static final _nextLabel = RegExp(r'\[((?:[^\[\]\\]|\\.)+)\]');
  static final _escape = RegExp(r'\\([!-/:-@\[-`{-~])');
  static final _spaces = RegExp(r'\s+');
  static String _label(String text) => text
      .replaceAllMapped(_escape, (match) => match[1]!)
      .trim()
      .replaceAll(_spaces, ' ')
      .toLowerCase();

  static String? _read;
  static List<(int, int)> _links = const [];

  /// Where the brackets of what may be a link's or an image's text open and
  /// close in [source]; read once for all of its replies.
  static List<(int, int)> _linksIn(String source) {
    if (_read == source) return _links;
    final links = <(int, int)>[];
    final open = <int>[];
    final runs = _backticks.allMatches(source).toList();
    // The next run of each length, from the end back.
    final closes = List<int?>.filled(runs.length, null);
    final last = <int, int>{};
    for (var i = runs.length - 1; i >= 0; i--) {
      final length = runs[i].end - runs[i].start;
      closes[i] = last[length];
      last[length] = i;
    }
    var run = 0;
    for (var i = 0; i < source.length; i++) {
      switch (source.codeUnitAt(i)) {
        case 0x5c: // An escape.
          i++;
        case 0x60:
          while (run < runs.length && runs[run].end <= i) {
            run++;
          }
          // Code: what it holds opens and closes nothing.
          final close = runs[run].start == i ? closes[run] : null;
          i = (close == null ? runs[run].end : runs[close].end) - 1;
        case 0x5b:
          open.add(i);
        case 0x5d when open.isNotEmpty:
          final start = open.removeLast();
          final after = i + 1 < source.length ? source.codeUnitAt(i + 1) : 0;
          if (after == 0x28 || after == 0x5b) links.add((start, i));
      }
    }
    _read = source;
    return _links = links;
  }

  static final _backticks = RegExp('`+');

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

/// What a reader does not see. The one that asks for an emoji's picture is
/// fine right after an emoji, or in a keycap.
final _hidden = RegExp(
  // The check reads it without `unicode`; the tests run it as it is.
  // ignore: valid_regexps
  r'[\p{C}\p{Zl}\p{Zp}]|(?!\uFE0F)\p{Default_Ignorable_Code_Point}'
  r'|(?<!\p{Extended_Pictographic})\uFE0F(?!\u20E3)',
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
