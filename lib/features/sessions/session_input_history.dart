import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/widgets.dart';

import '../../shared/sessions/dictation_mark.dart';
import '../../shared/sessions/voice_instruction.dart';

/// The prompts the user sent in a session, oldest first: the text of each of
/// its own [UserInput] items, trimmed, without the empty ones and those the
/// voice mode sent alone (#667), and at most
/// [limit] of the newest. A prompt sent twice is there twice, as in v1.
List<String> sessionInputHistory(
  Iterable<TimelineItem> items, {
  int limit = 100,
}) {
  final history = [
    for (final item in items)
      if (item case UserInput(
        :final text,
        automatic: false,
      ) when splitVoiceInstruction(text).text.trim().isNotEmpty)
        text.trim(),
  ];
  return history.length > limit
      ? history.sublist(history.length - limit)
      : history;
}

/// The prompts of [items] to pick from (#676), newest first, each text once
/// and without its dictation mark: all that are loaded, not the newest alone.
List<DictatedText> earlierPrompts(List<TimelineItem> items) {
  final seen = <String>{};
  return [
    for (final text in sessionInputHistory(items, limit: items.length).reversed)
      if (splitDictated(text) case final prompt when seen.add(prompt.text))
        prompt,
  ];
}

/// Two lines' worth of [text] around its first match of [query], in one line,
/// to tell which of many long prompts a row stands for.
String promptExcerpt(String text, String query) {
  const lead = 24, length = 200;
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final wanted = query.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
  final match = flat.toLowerCase().indexOf(wanted);
  var start = match <= 2 * lead ? 0 : min(match, flat.length) - lead;
  var end = min(flat.length, start + length);
  // Never half of a character outside the basic plane.
  bool splits(int at) =>
      at > 0 && at < flat.length && flat.codeUnitAt(at) & 0xFC00 == 0xDC00;
  if (splits(start)) start--;
  if (splits(end)) end--;
  return '${start > 0 ? '…' : ''}${flat.substring(start, end)}'
      '${end < flat.length ? '…' : ''}';
}

/// Brings the session's sent prompts back into the field, as v1 does: Up
/// shows the previous prompt, Down the next one, and Down past the newest
/// gives back what was being written. The first Up or Down on a recalled
/// prompt moves the caret to its start or end, so a long prompt can still be
/// read line by line.
///
/// A recalled prompt is shown through [show], which keeps it out of the
/// saved draft; an edit ends the browsing and the edited text is the draft
/// from then on.
final class SessionInputRecall {
  SessionInputRecall({required this.show, this.dictated});

  /// Shows a text in the field; [dictated] says whether its prompt carries
  /// the dictation mark (#659), null for a move of the caret alone.
  final void Function(TextEditingValue value, {bool? dictated}) show;

  /// Whether the draft in the field is a dictated one.
  final bool Function()? dictated;

  List<String>? _history;
  int? _fromNewest;
  TextEditingValue? _stash;
  bool _stashDictated = false;
  String? _shown;

  bool get browsing => _fromNewest != null;

  /// The field changed: unless it is the recalled prompt shown, the browsing
  /// ends.
  void changed(String text) {
    if (_fromNewest != null && text != _shown) end();
  }

  void end() {
    _history = null;
    _fromNewest = null;
    _stash = null;
    _shown = null;
  }

  /// Gives back what was being written, for something else to take the field.
  void leave() {
    final stash = _stash;
    if (stash == null) return;
    final dictated = _stashDictated;
    end();
    show(stash.copyWith(composing: TextRange.empty), dictated: dictated);
  }

  /// Shows the previous prompt; [history] is read when the browsing starts.
  /// False when there is nothing to recall.
  bool up(TextEditingValue current, List<String> Function() history) {
    final index = _fromNewest;
    if (index == null) {
      final prompts = history();
      if (prompts.isEmpty) return false;
      _history = List.unmodifiable(prompts);
      _stash = current;
      _stashDictated = dictated?.call() ?? false;
      _apply(0);
      return true;
    }
    if (_offset(current) > 0) {
      _caret(current, 0);
      return true;
    }
    if (index + 1 < _history!.length) _apply(index + 1);
    return true;
  }

  /// Shows the next prompt, or what was being written past the newest.
  /// False when not browsing.
  bool down(TextEditingValue current) {
    final index = _fromNewest;
    if (index == null) return false;
    if (_offset(current) < current.text.length) {
      _caret(current, current.text.length);
      return true;
    }
    if (index > 0) {
      _apply(index - 1);
      return true;
    }
    leave();
    return true;
  }

  void _apply(int fromNewest) {
    final history = _history!;
    final (:dictated, :text, mentions: _) = splitDictated(
      history[history.length - 1 - fromNewest],
    );
    _fromNewest = fromNewest;
    _shown = text;
    show(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      ),
      dictated: dictated,
    );
  }

  void _caret(TextEditingValue current, int offset) => show(
    current.copyWith(
      selection: TextSelection.collapsed(offset: offset),
      composing: TextRange.empty,
    ),
  );

  static int _offset(TextEditingValue value) => value.selection.isValid
      ? value.selection.baseOffset.clamp(0, value.text.length)
      : value.text.length;
}
