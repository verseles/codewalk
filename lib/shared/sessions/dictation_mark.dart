import 'package:codewalk_core/codewalk_core.dart';

import 'voice_instruction.dart';

/// The studio microphone a dictated prompt starts with (#659), for the agent
/// and for other front ends to read; this app shows its own icon there.
const dictationMark = '\u{1F399}\uFE0F';

/// Another app may drop the variation selector. A microphone with nothing
/// after it is a message of its own, not a mark.
final _mark = RegExp(
  r'^\u{1F399}(?:\uFE0F|(?!\uFE0F))(?=[\s\S]*\S)',
  unicode: true,
);

/// A message that is only the microphone; marked, it would show two.
final _alone = RegExp(r'^\s*\u{1F399}\uFE0F?\s*$', unicode: true);

/// A first line that opens a Markdown block, or a blank one: the mark goes
/// on a line of its own then, since beside it the block would become plain
/// text. A false match only costs a blank line.
final _block = RegExp(
  r'^(?:[ \t]*(?:\r?\n)| {4}|\t| {0,3}(?:[>|<]|\$\$|```|~~~|!\[|'
  r'\[[^\]\n]+\]:|#{1,6}(?:\s|$)|[-+*](?:\s|$)|\d{1,9}[.)](?:\s|$)|'
  r'(?:[-*_][ \t]*){3,}(?:\r?\n|$)))',
);

typedef DictatedText = ({
  bool dictated,
  String text,
  List<MentionRef> mentions,
});

/// Whether [text] is, or may become, a `/` command, which takes no mark.
bool slashLike(String text) => text.trimLeft().startsWith('/');

/// How long the mark at the start of [text] is, 0 without one.
int dictationMarkLength(String text) => _mark.matchAsPrefix(text)?.end ?? 0;

/// [text] as it is sent when part of it was dictated: the mark in front,
/// once, with [mentions] still on their words. A `/` command, a microphone
/// alone and a prompt of attachments alone stay as they are.
({String text, List<MentionRef> mentions}) markDictated(
  String text, [
  List<MentionRef> mentions = const [],
]) {
  if (text.trim().isEmpty ||
      slashLike(text) ||
      _alone.hasMatch(text) ||
      dictationMarkLength(text) > 0) {
    return (text: text, mentions: mentions);
  }
  final lead = '$dictationMark${_block.hasMatch(text) ? '\n\n' : ' '}';
  return (text: '$lead$text', mentions: _shift(mentions, lead.length));
}

/// What [markDictated] was given for a sent [text], and whether it carries
/// the mark: how a sent prompt goes back to the field, without what the voice
/// mode added to the user's words (#667).
DictatedText splitDictated(
  String text, [
  List<MentionRef> mentions = const [],
]) {
  text = splitVoiceInstruction(text).text;
  var cut = dictationMarkLength(text);
  if (cut == 0) return (dictated: false, text: text, mentions: mentions);
  if (text.startsWith('\n\n', cut)) {
    cut += 2;
  } else if (text.startsWith(' ', cut)) {
    cut++;
  }
  return (
    dictated: true,
    text: text.substring(cut),
    mentions: _shift(mentions, -cut),
  );
}

List<MentionRef> _shift(List<MentionRef> mentions, int by) => [
  for (final mention in mentions)
    if (mention.start case final start? when start + by >= 0)
      mention.withRange(start + by, mention.end! + by)
    else
      mention,
];
