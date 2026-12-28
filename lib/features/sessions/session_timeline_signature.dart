import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import 'session_timeline_projection.dart';

/// A signature of one item: its identity, its known status, the content it
/// carries that can change and the outcome it carries, when it has one. A
/// change means content arrived.
///
/// The content is the value itself, not its size: a replacement of the same
/// size is a change too, and the reader has to be told about it. The
/// comparison costs the size of the content when the items are rebuilt, as
/// a rehydration does; the rows that did not change keep the same string.
typedef TimelineItemSignature = ({
  ItemId id,
  ItemStatus? status,
  String? text,
  OutcomeKind? outcome,
  int? exitCode,
  Object? payload,
});

/// The signature of every resident item, so a change in any of them — not
/// only in the last — is an arrival.
List<TimelineItemSignature> timelineSignature(List<TimelineItem> items) =>
    items.map(_itemSignature).toList(growable: false);

/// The signature of what [rows] show: a hidden call, or a response the
/// Block render mode still holds, does not arrive. An opened work group
/// lists its work twice, under its header and in its own rows.
List<TimelineItemSignature> timelineShownSignature(
  List<SessionTimelineRow> rows,
) {
  final shown = <ItemId>{};
  return timelineSignature([
    for (final row in rows)
      for (final item in row.items)
        if (shown.add(item.id)) item,
  ]);
}

/// The signature of one item.
///
/// The generation is not part of it: a rehydration gives the item a new
/// generation without any new content, and the reader must not be told that
/// something arrived.
TimelineItemSignature _itemSignature(TimelineItem item) => (
  id: item.id,
  status: item.status.known,
  text: switch (item) {
    AssistantText(:final text) => text,
    Reasoning(:final text) => text,
    UserInput(:final text) => text,
    Notice(:final text) => text,
    TurnOutcome(:final reason) => reason,
    UnknownItem(:final fallbackText) => fallbackText,
    // The rows show these on demand, so a change in them is content too.
    ShellRun(:final outputText, :final exitToken) =>
      exitToken == null ? outputText : '$exitToken\n$outputText',
    ToolCall(:final error) => error?.rawMessage,
  },
  // The outcome the row shows, which the reason behind it does not replace.
  outcome: switch (item) {
    TurnOutcome(:final kind) => kind.known,
    _ => null,
  },
  exitCode: switch (item) {
    ShellRun(:final exitCode) => exitCode,
    Notice(:final shellReport?) => shellReport.exitCode,
    _ => null,
  },
  // A tool's input, output and runtime facts, compared by value: a re-read
  // that brings the same values back is not an arrival. A failed turn's error
  // card too.
  payload: switch (item) {
    ToolCall(
      :final input,
      :final output,
      :final outputRef,
      :final error,
      :final runFacts,
      :final label,
      :final nested,
      :final media,
    ) =>
      (
        input,
        output,
        outputRef,
        error?.details,
        runFacts,
        label,
        nested,
        _mediaIds(media),
      ),
    Notice(:final shellReport?) => shellReport,
    Notice(:final summary, :final media)
        when summary != null || media.isNotEmpty =>
      (summary, _mediaIds(media)),
    TurnOutcome(:final error) => (error?.kind.value, error?.rawMessage),
    _ => null,
  },
);

String _mediaIds(List<AttachmentRef> media) =>
    media.map((ref) => ref.content.id).join(' ');

/// Whether [now] holds content [previous] did not show. A removal is not an
/// arrival, and neither is history that loaded above the rows [previous] saw,
/// nor the rows it saw that were unloaded.
///
/// With no row in common, [known] tells the items that were resident then: an
/// undo that removes every loaded row shows older ones, which did not arrive.
bool timelineArrived(
  List<TimelineItemSignature>? previous,
  List<TimelineItemSignature> now, {
  List<TimelineItem> known = const [],
}) {
  if (previous == null) return false;
  if (previous.isEmpty) return now.isNotEmpty;
  // Both are compared from the first row they share on.
  for (final (seen, row) in previous.indexed) {
    final at = now.indexWhere((s) => s.id == row.id);
    if (at < 0) continue;
    final before = previous.sublist(seen);
    final after = now.sublist(at);
    return after.length > before.length ||
        (after.length == before.length && !listEquals(after, before));
  }
  final resident = {for (final item in known) item.id};
  return now.any((row) => !resident.contains(row.id));
}
