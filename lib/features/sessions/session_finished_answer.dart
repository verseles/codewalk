import 'package:codewalk_core/codewalk_core.dart';

import 'session_timeline_projection.dart';

/// Whether [state] has a turn in flight.
bool sessionTurnRuns(SessionState? state) =>
    switch (state?.execution?.kind.known) {
      ExecutionKind.running ||
      ExecutionKind.waitingForApproval ||
      ExecutionKind.waitingForInput ||
      ExecutionKind.retrying ||
      ExecutionKind.interrupting => true,
      _ => false,
    };

/// The answer of the last turn that ended well, for a reading nobody asks
/// for (#667): what the agent wrote after its last tool, prompt or command,
/// which may be several texts around its reasoning, under the last one's id.
///
/// A turn ends with its outcome, with the delivery of a prompt that waited in
/// the queue ([queued] holds the ids seen there), or with the session at
/// rest. Null after a prompt of any other kind, after a turn that failed or
/// was stopped, and for a text that is not whole.
({ItemId id, String text})? finishedAnswer(
  SessionState? state, {
  required Set<ItemId> queued,
}) {
  if (state == null) return null;
  final execution = state.execution;
  var ended =
      execution?.kind.known == ExecutionKind.idle && state.pending.isEmpty;
  if (ended &&
      const {
        ExecutionOutcomeKind.failed,
        ExecutionOutcomeKind.interrupted,
      }.contains(execution?.lastOutcome?.kind.known)) {
    return null;
  }
  final parts = <AssistantText>[];
  walk:
  for (final item in state.timeline.reversed) {
    switch (item) {
      case UserInput() when sessionPromptWaits(item):
        continue;
      case UserInput():
        if (ended && parts.isNotEmpty) break walk;
        if (!queued.contains(item.id)) return null;
        ended = true;
      case TurnOutcome(:final kind):
        if (ended && parts.isNotEmpty) break walk;
        if (kind.known != OutcomeKind.succeeded) return null;
        ended = true;
      case ToolCall(:final kind) when kind.known == ToolKind.plan:
        continue;
      case ToolCall() || ShellRun():
        if (ended) break walk;
      case AssistantText():
        // Before the turn's end, it is only what the next one says so far.
        if (ended) parts.add(item);
      default:
        continue;
    }
  }
  if (parts.isEmpty ||
      parts.any((part) => !part.complete || part.prefixMissing)) {
    return null;
  }
  final text = [
    for (final part in parts.reversed)
      if (part.text.trim().isNotEmpty) part.text.trim(),
  ].join('\n\n');
  return text.isEmpty ? null : (id: parts.first.id, text: text);
}
