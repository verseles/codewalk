import 'package:codewalk_core/codewalk_core.dart';

import 'claude_json.dart';
import 'claude_protocol.dart';
import 'claude_runs.dart';
import 'claude_session_core.dart';
import 'claude_session_engine.dart';
import 'claude_session_support.dart';

const _goalObjectiveLimit = 4000;
const _goalSubcommands = {'clear', 'pause', 'resume'};

/// The objective of a `/goal <objective>` prompt or command, or null when
/// [text] is not one or names a known `/goal` subcommand.
String? claudeGoalObjective(String text) {
  if (!text.startsWith('/goal ')) return null;
  final objective = text.substring('/goal '.length).trim();
  if (objective.isEmpty || _goalSubcommands.contains(objective)) return null;
  return objective;
}

/// What a watched session learns besides its live run: the goal its
/// transcript reports and what the session list read for it.
extension ClaudeSessionObserved on ClaudeSessionEngine {
  /// What the session list read for [ref]: its title, and the project a
  /// watch opened without one keeps.
  void observeListed(SessionRef ref, {String? title, String? directory}) {
    final watch = watches[ref];
    if (closed || watch == null) return;
    final ownerName = watch.externalOwner?.name;
    final listed = ownerName ?? title;
    final retitled =
        listed != null &&
        (listed != watch.listedTitle ||
            (ownerName != null && ownerName != watch.title));
    final moved = directory != null && watch.directory == null;
    if (retitled) {
      if (ownerName != null) watch.title = ownerName;
      watch.listedTitle = listed;
    }
    if (moved) watch.directory = directory;
    final info = store.peek(ref)?.info;
    if ((!retitled && !moved) || info == null) return;
    reduceEvent(
      ref,
      SessionInfoChanged(
        meta: meta(ref, 'listing'),
        info: sessionInfo(ref, watch, watch.ownership ?? info.ownership),
      ),
    );
    mark(ref);
  }

  /// Re-asserts an external owner's name over a title a hydration or a list
  /// read stored while the owner was set.
  void reassertOwnerTitle(SessionRef ref, ClaudeWatch watch) {
    final after = watch.externalOwner;
    final ownerName = after?.name;
    if (ownerName == null ||
        (watch.title == ownerName && watch.listedTitle == ownerName)) {
      return;
    }
    watch
      ..title = ownerName
      ..listedTitle = ownerName;
    if (store.peek(ref) == null) return;
    reduceEvent(
      ref,
      SessionInfoChanged(
        meta: meta(ref, 'title'),
        info: sessionInfo(
          ref,
          watch,
          watch.ownership ??
              claudeOwnership(
                now: now(),
                external: after,
                ownLive: false,
                runId: watch.run?.runId,
              ),
        ),
      ),
    );
    lists.add(ClaudeListChange.sessions);
    mark(ref);
  }

  SessionInfo sessionInfo(
    SessionRef ref,
    ClaudeWatch watch,
    OwnershipInfo ownership,
  ) {
    final existing = store.peek(ref)?.info;
    // A placeholder kept from an earlier projection never hides a real title.
    final title =
        watch.listedTitle ??
        watch.title ??
        existing?.title ??
        claudeUntitledSessionTitle;
    final dir = watch.directory ?? watch.systemCwd;
    return SessionInfo(
      ref: ref,
      title: title,
      ownership: ownership,
      project: dir == null ? existing?.project : ProjectRef(ref.host, dir),
      lineage: existing?.lineage ?? const SessionLineage(),
      metadata: existing?.metadata,
    );
  }

  /// Applies the goal [goal] the transcript reported; a transcript without
  /// one leaves the current goal, an optimistic one say, untouched.
  void observeGoal(SessionRef ref, SessionGoal? goal) {
    if (goal == null) return;
    reduceEvent(
      ref,
      GoalChanged(
        meta: meta(ref, 'attachment:goal_status'),
        observation: GoalObservation(goal),
      ),
    );
    mark(ref);
  }

  /// Remember a sent `/goal` until its turn starts, so an older transcript
  /// goal cannot replace the optimistic one while it waits in the queue.
  void beginGoalSend(SessionRef ref, ClaudeWatch watch, String uuid) {
    watch.pendingGoals[uuid] =
        store.peek(ref)?.goal ?? const GoalObservation(null);
  }

  /// Shows a sent `/goal` active at once, as the goal port does, and leaves
  /// the refresh at turn end to replace it with the transcript's goal.
  void finishGoalSend(
    SessionRef ref,
    ClaudeWatch watch,
    String uuid,
    String objective,
    CommandReceipt receipt,
  ) {
    final known = receipt.state.known;
    final applied =
        known == ReceiptState.accepted || known == ReceiptState.duplicate;
    if (!applied || closed || !isCurrentWatch(ref, watch)) {
      forgetGoalSend(watch, uuid);
      return;
    }
    final optimistic = SessionGoal(
      id: 'claude:${now().microsecondsSinceEpoch}',
      objective: safeText(objective, _goalObjectiveLimit),
      status: const OpenValue.known(GoalStatus.active),
      updatedAt: now().toUtc(),
    );
    watch.pendingGoals[uuid] =
        store.peek(ref)?.goal ?? const GoalObservation(null);
    watch.optimisticGoals[uuid] = optimistic;
    reduceEvent(
      ref,
      GoalChanged(
        meta: meta(ref, 'goal'),
        observation: GoalObservation(optimistic),
      ),
    );
    mark(ref);
  }

  /// Drops a pending `/goal` whose send produced no receipt.
  void forgetGoalSend(ClaudeWatch watch, String uuid) {
    watch.pendingGoals.remove(uuid);
    watch.optimisticGoals.remove(uuid);
  }

  void noteGoalLifecycle(
    SessionRef ref,
    ClaudeWatch watch,
    String uuid,
    String state,
  ) {
    if (state == 'cancelled' && watch.pendingGoals.containsKey(uuid)) {
      final previous = watch.pendingGoals.remove(uuid)!;
      final optimistic = watch.optimisticGoals.remove(uuid);
      if (optimistic != null && store.peek(ref)?.goal?.goal == optimistic) {
        reduceEvent(
          ref,
          GoalChanged(meta: meta(ref, 'goal.cancelled'), observation: previous),
        );
        mark(ref);
      }
      return;
    }
    if (state != 'queued') forgetGoalSend(watch, uuid);
  }

  void noteGoalInput(ClaudeWatch watch, String uuid) {
    forgetGoalSend(watch, uuid);
  }

  /// Cancels a queued message by its message UUID (the canonical [input] id).
  Future<CommandReceipt> cancelQueued(
    SessionRef ref,
    CommandId id,
    ItemId input,
  ) async {
    final watch = watches[ref];
    if (watch == null || closed) {
      return claudeUnavailable(id, ref, 'session.cancelQueued', 'notWatched');
    }
    if (watch.readOnly ||
        (watch.ownershipUnknown && !claudeAttachedOwnRun(watch))) {
      return claudeUnavailable(
        id,
        ref,
        'session.cancelQueued',
        'ownershipUnavailable',
      );
    }
    final run = await attachedRunOrNull(ref, watch);
    if (run == null) {
      return claudeUnavailable(
        id,
        ref,
        'session.cancelQueued',
        'runUnavailable',
      );
    }
    final requestId = claudeNewId();
    final line = controlLine(requestId, 'cancel_async_message', {
      'message_uuid': input.value,
    });
    final outcome = await writeWithRetry(run, line);
    return claudeSendReceipt(id, ref, outcome, nativeRef: requestId);
  }

  /// The first prompt can name the session before the list refreshes. The
  /// Stop hook also writes the outcome of an active goal only to disk.
  Future<void> refreshAfterTurn(SessionRef ref, ClaudeWatch watch) async {
    final current = store.peek(ref)?.goal?.goal;
    final unnamed = watch.listedTitle == null && watch.title == null;
    final pendingGoal = watch.pendingGoals.isNotEmpty;
    final observation = ++watch.observation;
    if (!unnamed && current?.isActive != true) return;
    final generation = watch.generation;
    final page = await history
        .newest(ref.nativeId)
        .catchError((Object _) => null);
    if (page == null ||
        closed ||
        !isCurrentWatch(ref, watch) ||
        watch.generation != generation ||
        watch.observation != observation) {
      return;
    }
    if (unnamed && watch.listedTitle == null && watch.title == null) {
      observeListed(ref, title: page.title, directory: page.directory);
    }
    if (!identical(current, store.peek(ref)?.goal?.goal)) return;
    final goal = page.goal;
    if (current?.isActive == true &&
        goal != null &&
        current!.objective != goal.objective &&
        pendingGoal) {
      return;
    }
    observeGoal(ref, goal);
  }
}
