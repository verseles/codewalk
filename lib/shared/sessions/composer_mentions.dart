import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';

/// Active autocomplete trigger at the composer caret (#292).
sealed class ComposerTrigger {
  const ComposerTrigger();
}

/// Leading `/` command query (field holds only `/` and a single word).
final class ComposerSlashTrigger extends ComposerTrigger {
  const ComposerSlashTrigger({required this.query});
  final String query;
}

/// Active `@<query>` mention token at the caret, bounded by UTF-16 offsets.
final class ComposerMentionTrigger extends ComposerTrigger {
  const ComposerMentionTrigger({
    required this.start,
    required this.end,
    required this.query,
  });

  /// Inclusive index of `@`.
  final int start;

  /// Exclusive index (the caret position).
  final int end;

  /// Characters typed after `@` up to [end].
  final String query;
}

final _slashOnlyPattern = RegExp(r'^/(\S*)$');
final _whitespaceChar = RegExp(r'\s');

/// Detects whether the composer has an active `/` command or `@` mention
/// trigger at [caretOffset].
///
/// Always returns null for non-collapsed selections or `!` shell mode. Remains
/// active while a mobile IME keeps the typed word in `composing` for
/// autocorrect/prediction.
ComposerTrigger? detectComposerTrigger(
  String text, {
  required int caretOffset,
  bool hasSelection = false,
  bool shellMode = false,
}) {
  if (hasSelection || shellMode) return null;
  if (caretOffset < 0 || caretOffset > text.length) return null;

  final slashMatch = _slashOnlyPattern.firstMatch(text.trimLeft());
  if (slashMatch != null) {
    return ComposerSlashTrigger(query: slashMatch.group(1)!);
  }

  if (caretOffset == 0) return null;
  var index = caretOffset - 1;
  while (index >= 0) {
    final ch = text[index];
    if (_whitespaceChar.hasMatch(ch)) return null;
    if (ch == '@') {
      final precededByBoundary =
          index == 0 || _whitespaceChar.hasMatch(text[index - 1]);
      if (!precededByBoundary) return null;
      return ComposerMentionTrigger(
        start: index,
        end: caretOffset,
        query: text.substring(index + 1, caretOffset),
      );
    }
    index--;
  }
  return null;
}

/// Realigns tracked [mentions] after a text edit from [oldText] to [newText].
///
/// Spans strictly before the edit stay unchanged; spans strictly after shift by
/// the UTF-16 length delta; spans touched by the edit or whose visible text no
/// longer matches `@<label>` are dropped so stale references are never sent.
List<MentionRef> realignComposerMentions(
  String oldText,
  String newText,
  List<MentionRef> mentions,
) {
  if (mentions.isEmpty) return const [];
  if (oldText == newText) {
    return _validatedMentions(newText, mentions);
  }

  final minLen = min(oldText.length, newText.length);
  var prefix = 0;
  while (prefix < minLen &&
      oldText.codeUnitAt(prefix) == newText.codeUnitAt(prefix)) {
    prefix++;
  }
  final delta = newText.length - oldText.length;

  final next = <MentionRef>[];
  for (final ref in mentions) {
    final start = ref.start;
    final end = ref.end;
    if (start == null || end == null) continue;
    int newStart;
    int newEndOffset;
    if (end <= prefix) {
      newStart = start;
      newEndOffset = end;
    } else if (start < prefix) {
      // Edit started inside the mention span itself: drop it.
      continue;
    } else {
      newStart = start + delta;
      newEndOffset = end + delta;
    }
    if (newStart < 0 ||
        newEndOffset <= newStart ||
        newEndOffset > newText.length) {
      continue;
    }
    if (newText.substring(newStart, newEndOffset) != '@${ref.label}') {
      continue;
    }
    final overlaps = next.any(
      (kept) => kept.start! < newEndOffset && kept.end! > newStart,
    );
    if (overlaps) continue;
    next.add(ref.withRange(newStart, newEndOffset));
  }
  return List.unmodifiable(next);
}

List<MentionRef> _validatedMentions(String text, List<MentionRef> mentions) {
  final valid = <MentionRef>[];
  for (final ref in mentions) {
    final start = ref.start;
    final end = ref.end;
    if (start == null || end == null) continue;
    if (start < 0 || end <= start || end > text.length) continue;
    if (text.substring(start, end) != '@${ref.label}') continue;
    valid.add(ref);
  }
  return List.unmodifiable(valid);
}

/// Replaces the `@<query>` trigger span `[triggerStart, triggerEnd)` in [text]
/// with `@<mention.label> ` and returns the updated text, caret offset, and
/// realigned mention list.
({String text, int caretOffset, List<MentionRef> mentions})
insertComposerMention({
  required String text,
  required int triggerStart,
  required int triggerEnd,
  required MentionRef mention,
  required List<MentionRef> existing,
}) {
  final token = '@${mention.label}';
  final needsSpace =
      triggerEnd >= text.length || !_whitespaceChar.hasMatch(text[triggerEnd]);
  final inserted = needsSpace ? '$token ' : token;
  final nextText =
      text.substring(0, triggerStart) + inserted + text.substring(triggerEnd);
  final nonOverlapping = [
    for (final ref in existing)
      if (ref.start == null ||
          ref.end == null ||
          ref.end! <= triggerStart ||
          ref.start! >= triggerEnd)
        ref,
  ];
  final realigned = realignComposerMentions(text, nextText, nonOverlapping);
  final placed = mention.withRange(triggerStart, triggerStart + token.length);
  final combined = <MentionRef>[...realigned, placed]
    ..sort((a, b) => (a.start ?? 0).compareTo(b.start ?? 0));
  return (
    text: nextText,
    caretOffset: triggerStart + inserted.length,
    mentions: List.unmodifiable(combined),
  );
}

/// Parsed verified harness slash command ready for `SessionCommandPort.run`.
final class ParsedServerSlashCommand {
  const ParsedServerSlashCommand({
    required this.name,
    required this.arguments,
    required this.argumentsOffset,
  });

  final String name;
  final String arguments;

  /// UTF-16 offset of [arguments] inside the original full draft text.
  final int argumentsOffset;
}

final _leadingSlashCommand = RegExp(r'^(\s*)/(\S+)(?:\s+([\s\S]*))?$');

/// Classifies [text] as a verified harness slash command only when:
/// 1. The command name does NOT match any local builtin (case-insensitive).
/// 2. The exact case-sensitive command name is in [serverCommandNames].
///
/// Returns null for local builtins, unknown commands, or ordinary text.
ParsedServerSlashCommand? parseServerSlashCommand(
  String text, {
  required Set<String> builtinNames,
  required Set<String> serverCommandNames,
}) {
  final match = _leadingSlashCommand.firstMatch(text);
  if (match == null) return null;
  final name = match.group(2)!;
  if (builtinNames.contains(name.toLowerCase())) return null;
  if (!serverCommandNames.contains(name)) return null;
  final args = match.group(3) ?? '';
  final argsOffset = match.group(3) == null
      ? text.length
      : text.length - args.length;
  return ParsedServerSlashCommand(
    name: name,
    arguments: args,
    argumentsOffset: argsOffset,
  );
}

/// Rebases tracked [mentions] from full draft offsets to offsets inside a
/// command's [arguments] substring starting at [argumentsOffset].
List<MentionRef> rebaseMentionsForCommandArguments(
  List<MentionRef> mentions, {
  required int argumentsOffset,
  required String arguments,
}) {
  if (mentions.isEmpty) return const [];
  final out = <MentionRef>[];
  for (final ref in mentions) {
    final start = ref.start;
    final end = ref.end;
    if (start == null || end == null) continue;
    final newStart = start - argumentsOffset;
    final newEnd = end - argumentsOffset;
    if (newStart < 0 || newEnd <= newStart || newEnd > arguments.length) {
      continue;
    }
    if (arguments.substring(newStart, newEnd) != '@${ref.label}') continue;
    out.add(ref.withRange(newStart, newEnd));
  }
  return List.unmodifiable(out);
}

/// Encodes [mentions] into a backward-compatible JSON list for draft and
/// outbox persistence.
List<Map<String, Object?>> encodeMentionRefs(List<MentionRef> mentions) => [
  for (final ref in mentions)
    {
      'id': ref.id,
      'kind': ref.kind.value,
      'label': ref.label,
      'target': ref.target,
      if (ref.start != null && ref.end != null) ...{
        'start': ref.start,
        'end': ref.end,
      },
    },
];

/// Decodes a persisted JSON list of mentions. Missing or null input decodes as
/// an empty list so older records remain valid.
List<MentionRef> decodeMentionRefs(Object? raw) {
  if (raw is! List || raw.isEmpty) return const [];
  final out = <MentionRef>[];
  for (final item in raw) {
    if (item is! Map) continue;
    final id = item['id'];
    final kindRaw = item['kind'];
    final label = item['label'];
    final target = item['target'];
    final start = item['start'];
    final end = item['end'];
    if (id is! String ||
        id.trim().isEmpty ||
        kindRaw is! String ||
        label is! String ||
        target is! String ||
        target.trim().isEmpty) {
      continue;
    }
    final kind = switch (kindRaw) {
      'file' => const OpenValue.known(MentionKind.file),
      'agent' => const OpenValue.known(MentionKind.agent),
      'skill' => const OpenValue.known(MentionKind.skill),
      'session' => const OpenValue.known(MentionKind.session),
      'item' => const OpenValue.known(MentionKind.item),
      _ => OpenValue<MentionKind>.unknown(kindRaw),
    };
    final hasRange = start is int && end is int && start >= 0 && end >= start;
    out.add(
      MentionRef(
        id: id,
        kind: kind,
        label: label,
        target: target,
        start: hasRange ? start : null,
        end: hasRange ? end : null,
      ),
    );
  }
  return List.unmodifiable(out);
}
