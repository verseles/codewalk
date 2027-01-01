import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import 'claude_run_reads.dart';
import 'claude_runs.dart';
import 'claude_session_engine.dart';
import 'claude_session_unattended.dart';
import 'claude_watch.dart';

/// How long each read after an unanswered write may take, and all of them
/// together with the writes between them. Opening another run is not counted.
const _readLimit = Duration(seconds: 15);
const _recoveryLimit = Duration(seconds: 45);

/// Delivery of a line to a run, once whatever the connection and the run do.
extension ClaudeSessionDelivery on ClaudeSessionEngine {
  /// Whether the conversation has the message [uuid], or null when it was not
  /// read.
  Future<bool?> historyHasUuid(
    SessionRef ref,
    String uuid, {
    Duration timeout = _readLimit,
  }) async {
    try {
      final page = await history.newest(ref.nativeId).timeout(timeout);
      return (page?.items ?? const <TimelineItem>[]).any(
        (item) =>
            item is UserInput &&
            (item.id.value == uuid || item.commandId?.value == uuid),
      );
    } on Object {
      return null;
    }
  }

  /// Whether this app may write to the runs of [watch] now.
  bool mayWrite(SessionRef ref, ClaudeWatch watch) =>
      !closed &&
      isCurrentWatch(ref, watch) &&
      !watch.readOnly &&
      !watch.ownershipUnknown;

  /// Sends [line], whose message id is [uuid], to [run] until its outcome is
  /// known, and once to the next run when this one ended without it.
  ///
  /// [ClaudeSendOutcome.dead] means that no run has the message. Whatever was
  /// not read leaves it [ClaudeSendOutcome.uncertain].
  Future<ClaudeSendOutcome> deliver(
    SessionRef ref,
    ClaudeWatch watch,
    ClaudeRun run,
    String uuid,
    String line,
  ) async {
    bool ours() => mayWrite(ref, watch);
    bool takes(ClaudeRun run) => ours() && watch.run?.runId == run.runId;

    var target = run;
    var relaunched = false;
    // Whether a write to the target ended without a word about it.
    var unheard = false;
    var outcome = await target.sendLine(line);
    final recovery = Stopwatch()..start();
    // What the next read may take. Once the time is over, it fails at once.
    Duration allowed() {
      final left = _recoveryLimit - recovery.elapsed;
      return left < _readLimit ? left : _readLimit;
    }

    for (var attempt = 0; ; attempt++) {
      if (outcome == ClaudeSendOutcome.uncertain) {
        unheard = true;
      } else if (outcome != ClaudeSendOutcome.dead) {
        return unheard && outcome != ClaudeSendOutcome.written
            ? ClaudeSendOutcome.uncertain
            : outcome;
      }
      if (attempt == 3 || allowed() <= Duration.zero) {
        return ClaudeSendOutcome.uncertain;
      }
      await Future<void>.delayed(uncertainRetryDelay);
      if (!ours()) return ClaudeSendOutcome.uncertain;
      final status = await safeState(target, timeout: allowed());
      if (!status.known) continue;
      if (status.alive) {
        // A live run that refuses the line took nothing of it.
        if (outcome == ClaudeSendOutcome.dead && !unheard) return outcome;
        if (!takes(target)) return ClaudeSendOutcome.uncertain;
        outcome = await target.sendLine(line);
        continue;
      }
      // The follower outlives a run that ended since the last check: the line
      // goes to the next run, unless this one took it. Its log tells each
      // message that it read. Only a log that was read and does not have this
      // one says that it did not arrive.
      final inRun = await runs.hasUuid(target, uuid, timeout: allowed());
      final taken = inRun == false
          ? await historyHasUuid(ref, uuid, timeout: allowed())
          : inRun;
      if (taken == null) continue;
      if (taken) return ClaudeSendOutcome.written;
      if (relaunched || !ours()) return ClaudeSendOutcome.dead;
      if (watch.run?.runId == target.runId) {
        await markRunEnded(ref, watch, reason: 'dead-before-retry');
      }
      final next = await ensureRun(ref, watch);
      if (next == null ||
          !await settlePermissions(ref) ||
          cutOwed(ref, next) ||
          !takes(next)) {
        return ClaudeSendOutcome.dead;
      }
      target = next;
      relaunched = true;
      unheard = false;
      beginCut(ref);
      rememberInput(watch, line);
      outcome = await target.sendLine(line);
      recovery.reset();
    }
  }
}
