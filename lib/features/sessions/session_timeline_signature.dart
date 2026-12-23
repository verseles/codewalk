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
    ) =>
      (input, output, outputRef, error?.details, runFacts, label),
    Notice(:final shellReport?) => shellReport,
    TurnOutcome(:final error) => (error?.kind.value, error?.rawMessage),
    _ => null,
  },
);

/// Whether [now] holds content [previous] did not show. A removal
/// is not an arrival, and neither is history that loaded above the rows
/// [previous] saw, nor the rows it saw that were unloaded.
bool timelineArrived(
  List<TimelineItemSignature>? previous,
  List<TimelineItemSignature> now,
) {
  if (previous == null) return false;
  var before = previous;
  var after = now;
  if (previous.isNotEmpty && now.isNotEmpty) {
    final above = now.indexWhere((s) => s.id == previous.first.id);
    if (above >= 0) {
      after = now.sublist(above);
    } else {
      final unloaded = previous.indexWhere((s) => s.id == now.first.id);
      // Nothing in common: all of it arrived.
      if (unloaded < 0) return true;
      before = previous.sublist(unloaded);
    }
  }
  return after.length > before.length ||
      (after.length == before.length && !listEquals(after, before));
}
