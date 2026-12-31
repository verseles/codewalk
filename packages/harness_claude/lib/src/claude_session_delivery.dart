import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import 'claude_run_reads.dart';
import 'claude_runs.dart';
import 'claude_session_engine.dart';
import 'claude_session_unattended.dart';
import 'claude_watch.dart';

/// Delivery of a line to a run, once whatever the connection and the run do.
extension ClaudeSessionDelivery on ClaudeSessionEngine {
  Future<bool> historyHasUuid(SessionRef ref, String uuid) async {
    try {
      final page = await history.newest(ref.nativeId);
      for (final item in page?.items ?? const <TimelineItem>[]) {
        if (item is UserInput &&
            (item.id.value == uuid || item.commandId?.value == uuid)) {
          return true;
        }
      }
    } on Object {
      // No history to consult.
    }
    return false;
  }

  /// Sends [line], whose message id is [uuid], to [run] until its outcome is
  /// known, and to the next run when this one ended without it.
  Future<ClaudeSendOutcome> deliver(
    SessionRef ref,
    ClaudeWatch watch,
    ClaudeRun run,
    String uuid,
    String line,
  ) async {
    var currentRun = run;
    var outcome = await currentRun.sendLine(line);
    var attempts = 0;
    var relaunched = false;
    // The follower outlives a run that ended since the last check: the line
    // goes to the next run, unless this one took it.
    while ((outcome == ClaudeSendOutcome.uncertain ||
            (outcome == ClaudeSendOutcome.dead && !relaunched)) &&
        attempts < 3) {
      attempts++;
      await Future<void>.delayed(uncertainRetryDelay);
      if (closed || !isCurrentWatch(ref, watch)) return outcome;
      if (watch.readOnly || watch.ownershipUnknown) {
        return ClaudeSendOutcome.dead;
      }
      final status = await safeState(currentRun);
      if (!status.known) continue;
      if (!status.alive) {
        if (await runs.hasUuid(currentRun, uuid) ||
            await historyHasUuid(ref, uuid)) {
          return ClaudeSendOutcome.written;
        }
        if (isCurrentWatch(ref, watch) &&
            watch.run?.runId == currentRun.runId) {
          await markRunEnded(ref, watch, reason: 'dead-before-retry');
        }
        final next = await ensureRun(ref, watch);
        if (next == null) return ClaudeSendOutcome.dead;
        if (!await settlePermissions(ref) || cutOwed(ref, next)) {
          return ClaudeSendOutcome.dead;
        }
        currentRun = next;
        relaunched = true;
        beginCut(ref);
        rememberInput(watch, line);
        outcome = await currentRun.sendLine(line);
        continue;
      }
      if (outcome == ClaudeSendOutcome.dead) return outcome;
      outcome = await currentRun.sendLine(line);
    }
    return outcome;
  }
}
