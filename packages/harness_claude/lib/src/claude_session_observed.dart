import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import 'claude_json.dart';
import 'claude_protocol.dart';
import 'claude_runs.dart';
import 'claude_session_core.dart';
import 'claude_session_engine.dart';
import 'claude_session_owners.dart';
import 'claude_session_support.dart';

const _goalObjectiveLimit = 4000;

/// The objective of a `/goal <objective>` prompt or command, or null when
/// [text] is not one or names a known `/goal` subcommand.
String? claudeGoalObjective(String text) {
  if (!text.startsWith('/goal ')) return null;
  final objective = text.substring('/goal '.length).trim();
  if (objective.isEmpty || claudeGoalSubcommand(objective)) return null;
  return objective;
}

/// What a watched session learns besides its live run: the goal its
/// transcript reports and what the session list read for it.
extension ClaudeSessionObserved on ClaudeSessionEngine {
  /// Refuses what the CLI asks and the app cannot show (#722): a turn waits
  /// for its answer without a limit. It goes on trying until one is written,
  /// here or by another client; only one reaches the run.
  Future<void> refuseUnknown(SessionRef ref, ClaudeWatch watch) async {
    if (watch.refusing) return;
    watch.refusing = true;
    final asking = watch.run;
    var delay = const Duration(milliseconds: 300);
    try {
      while (watch.refusals.isNotEmpty) {
        // What was over before this was read is known by then.
        await Future<void>.delayed(delay);
        if (closed || !isCurrentWatch(ref, watch) || asking == null) return;
        if (watch.readOnly || watch.run != asking) return;
        for (final id in [...watch.refusals]) {
          try {
            final run = await attachedRunOrNull(ref, watch);
            if (run != asking || !watch.refusals.contains(id)) continue;
            final line = refusalLine(id, 'Not supported here');
            if (await asking.sendAnswer(id, line) !=
                ClaudeSendOutcome.uncertain) {
              watch.refusals.remove(id);
            }
          } on Object {
            // The connection failed: it is tried again.
          }
        }
        if (delay < const Duration(minutes: 1)) delay *= 2;
      }
    } finally {
      watch.refusing = false;
      // Another run took over and asked meanwhile.
      if (!closed && watch.run != asking && watch.refusals.isNotEmpty) {
        unawaited(refuseUnknown(ref, watch));
      }
    }
  }

  /// Settles a request another client answered first.
  void resolveElsewhere(
    SessionRef ref,
    ClaudeWatch watch,
    PermissionRequest request,
    InteractionResponse? response,
  ) {
    final owner =
        store
            .peek(ref)
            ?.interactions
            .where((open) => open.id.value == request.requestId)
            .firstOrNull
            ?.owner ??
        SessionOwner(ref);
    watch.requests.remove(request.requestId);
    watch.resolved.add(request.requestId);
    reduceEvent(
      ref,
      InteractionResolved(
        meta: meta(ref, 'answer.elsewhere'),
        resolution: InteractionResolution(
          id: InteractionId(request.requestId),
          owner: owner,
          kind: const OpenValue.known(InteractionResolutionKind.elsewhere),
          response: response,
          resolvedAt: now(),
        ),
      ),
    );
    // A sub-agent's wait never was the conversation's own.
    final own = SessionOwner(ref);
    final waits =
        store.peek(ref)?.interactions.any((open) => open.owner == own) ?? false;
    if (owner == own && !waits) {
      reduceEvent(
        ref,
        ExecutionChanged(
          meta: meta(ref, 'answer.elsewhere'),
          state: ExecutionState(
            kind: const OpenValue.known(ExecutionKind.running),
            lastOutcome: store.peek(ref)?.execution?.lastOutcome,
          ),
        ),
      );
    }
    mark(ref);
  }

  /// Whether what the log of the live run says was not all read yet.
  bool isCatchingUp(SessionRef ref) {
    final watch = watches[ref];
    final end = watch?.run == null ? null : watch?.catchupBoundary;
    return end != null && (watch!.cursor?.offset ?? 0) < end;
  }

  /// Whether it was shown; when not, the next look tries again.
  Future<bool> followSubagent(
    SessionRef ref, {
    required bool running,
    required bool grown,
  }) async {
    final watch = watches[ref];
    if (watch == null || closed || watch.phase != ClaudeWatchPhase.live) {
      return false;
    }
    final generation = watch.generation;
    bool current() =>
        !closed && isCurrentWatch(ref, watch) && watch.generation == generation;
    if (grown) {
      final page = await history.newest(ref.nativeId);
      if (!current() || page == null) return false;
      final shown = {
        for (final item in store.peek(ref)?.timeline ?? const <TimelineItem>[])
          item.id,
      };
      // Too much came at once for one page: the gap is read as on opening.
      if (shown.isNotEmpty &&
          page.items.isNotEmpty &&
          !page.items.any((item) => shown.contains(item.id))) {
        await hydrateSession(ref, watch);
        if (closed ||
            !isCurrentWatch(ref, watch) ||
            watch.phase != ClaudeWatchPhase.live) {
          return false;
        }
      } else {
        for (final item in page.items) {
          reduceEvent(
            ref,
            ItemUpserted(meta: meta(ref, 'subagent'), item: item),
          );
        }
      }
    }
    final kind = running ? ExecutionKind.running : ExecutionKind.idle;
    if (store.peek(ref)?.execution?.kind.known != kind) {
      reduceEvent(
        ref,
        ExecutionChanged(
          meta: meta(ref, 'subagent'),
          state: ExecutionState(kind: OpenValue.known(kind)),
        ),
      );
    }
    mark(ref);
    return true;
  }

  void forgetChoice(SessionRef ref, String? reported) {
    final watch = watches[ref];
    if (watch == null || closed) return;
    watch
      ..keptRelaunch = false
      ..relaunchPending = false
      ..effortOwed = false
      ..selection = Selection(
        permissionMode: watch.selection.permissionMode,
        modelId: reported,
      );
    if (store.peek(ref) != null) {
      reduceEvent(
        ref,
        SelectionChanged(
          meta: meta(ref, 'selection'),
          selection: watch.selection,
        ),
      );
    }
    mark(ref);
  }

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

  /// Reads [ref]'s owners again in the background, as when a reused watch
  /// opens or a run ends on its own: a foreign `claude` may hold the session
  /// now. One read runs at a time; requests made while it runs, up to the
  /// moment it ends, coalesce into one more read after it. A failed read
  /// keeps whatever ownership was known.
  void scheduleOwnershipRefresh(SessionRef ref, ClaudeWatch watch) {
    if (closed || !isCurrentWatch(ref, watch)) return;
    if (watch.ownershipRefreshing) {
      watch.ownershipRefreshAgain = true;
      return;
    }
    watch.ownershipRefreshing = true;
    unawaited(_refreshOwners(ref, watch));
  }

  Future<void> _refreshOwners(SessionRef ref, ClaudeWatch watch) async {
    try {
      do {
        watch.ownershipRefreshAgain = false;
        try {
          await watch.hydrateFuture;
        } on Object {
          // The hydration reports its own failure.
        }
        // A hydration still reading (a resync) reads the owners itself.
        if (closed ||
            !isCurrentWatch(ref, watch) ||
            watch.phase == ClaudeWatchPhase.reading) {
          return;
        }
        try {
          await refreshOwnershipFor(
            ref,
            watch,
            adopt: false,
            keepUnknown: true,
          );
        } on Object {
          return;
        }
        if (closed || !isCurrentWatch(ref, watch)) return;
        reassertOwnerTitle(ref, watch);
      } while (watch.ownershipRefreshAgain);
    } finally {
      // Cleared with no await after the last check, so no request is lost.
      watch
        ..ownershipRefreshing = false
        ..ownershipRefreshAgain = false;
    }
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
      lineage: watch.parent == null
          ? existing?.lineage ?? const SessionLineage()
          : SessionLineage(parent: watch.parent),
      metadata: existing?.metadata,
    );
  }

  /// Applies the goal [goal] the transcript reported; a transcript without
  /// one leaves the current goal, an optimistic one say, untouched.
  void observeGoal(SessionRef ref, SessionGoal? goal) {
    if (goal == null) return;
    showGoal(ref, GoalObservation(goal), 'attachment:goal_status');
  }

  void showGoal(SessionRef ref, GoalObservation observation, String label) {
    if (store.peek(ref) == null || store.peek(ref)!.goal == observation) {
      return;
    }
    reduceEvent(
      ref,
      GoalChanged(meta: meta(ref, label), observation: observation),
    );
    mark(ref);
  }

  /// The goal a hydration read, unless a sent `/goal` still waits: then the
  /// transcript is read again once nothing waits.
  void observeHydratedGoal(
    SessionRef ref,
    ClaudeWatch watch,
    SessionGoal? goal,
  ) {
    if (watch.pendingGoals.isEmpty) {
      observeGoal(ref, goal);
    } else {
      watch.goalRefreshWithheld = true;
    }
  }

  /// Remember a sent `/goal` until its turn starts, so no transcript goal
  /// replaces the optimistic one while it waits in the queue.
  void beginGoalSend(SessionRef ref, ClaudeWatch watch, String uuid) {
    watch.pendingGoals.add(uuid);
  }

  /// Shows a sent `/goal` active at once, as the goal port does, and leaves
  /// the refresh at turn end to replace it with the transcript's goal. A
  /// receipt that arrives after the `/goal` was cancelled changes nothing,
  /// and after its turn started it no longer waits in the queue.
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
    final seen = watch.seenGoals.remove(uuid);
    if (seen == true || !applied || closed || !isCurrentWatch(ref, watch)) {
      forgetGoalSend(watch, uuid);
      return;
    }
    final optimistic = SessionGoal(
      id: 'claude:${now().microsecondsSinceEpoch}',
      objective: safeText(objective, _goalObjectiveLimit),
      status: const OpenValue.known(GoalStatus.active),
      updatedAt: now().toUtc(),
    );
    if (seen == null) {
      watch.pendingGoals.add(uuid);
      watch.optimisticGoals[uuid] = optimistic;
    } else {
      // Its turn already started: the hint shows until that turn ends.
      watch.goalRefreshWithheld = true;
    }
    showGoal(ref, GoalObservation(optimistic), 'goal');
  }

  /// Drops a pending `/goal` whose send produced no receipt.
  void forgetGoalSend(ClaudeWatch watch, String uuid) {
    watch.pendingGoals.remove(uuid);
    watch.optimisticGoals.remove(uuid);
    watch.seenGoals.remove(uuid);
  }

  /// A run that ended for good took its queued `/goal`s with it: the
  /// transcript says again what the goal is.
  void endGoalSends(SessionRef ref, ClaudeWatch watch) {
    final had = watch.pendingGoals.isNotEmpty || watch.goalRefreshWithheld;
    watch
      ..pendingGoals.clear()
      ..optimisticGoals.clear()
      ..seenGoals.clear();
    if (had || store.peek(ref)?.goal?.goal?.isActive == true) {
      unawaited(refreshGoal(ref, watch));
    }
  }

  void noteGoalLifecycle(
    SessionRef ref,
    ClaudeWatch watch,
    String uuid,
    String state,
  ) {
    if (state == 'queued' || !watch.pendingGoals.remove(uuid)) return;
    final optimistic = watch.optimisticGoals.remove(uuid);
    // A receipt still on its way must not wait for this turn again, nor show
    // a goal that was cancelled or already ran.
    if (optimistic == null) watch.seenGoals[uuid] = state != 'started';
    // The refresh at the end of a started turn reads the transcript.
    if (state == 'started') return;
    if (state == 'cancelled' &&
        optimistic != null &&
        store.peek(ref)?.goal?.goal == optimistic) {
      final next = watch.optimisticGoals.values.lastOrNull;
      if (next != null) {
        showGoal(ref, GoalObservation(next), 'goal.cancelled');
      } else {
        unawaited(refreshGoal(ref, watch));
      }
    } else if (watch.pendingGoals.isEmpty && watch.goalRefreshWithheld) {
      unawaited(refreshGoal(ref, watch));
    }
  }

  /// The echo of a sent `/goal` means its turn started; the refresh at that
  /// turn's end reads what a pending `/goal` withheld.
  void noteGoalInput(ClaudeWatch watch, String uuid) {
    if (!watch.pendingGoals.remove(uuid)) return;
    if (watch.optimisticGoals.remove(uuid) == null) {
      watch.seenGoals[uuid] = false;
    }
  }

  /// Applies the transcript's newest goal, or none, unless a `/goal` waits.
  Future<void> refreshGoal(SessionRef ref, ClaudeWatch watch) async {
    final observation = ++watch.observation;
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
    if (watch.pendingGoals.isNotEmpty) {
      watch.goalRefreshWithheld = true;
      return;
    }
    watch.goalRefreshWithheld = false;
    showGoal(ref, GoalObservation(page.goal), 'goal.refresh');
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
  /// Stop hook also writes the outcome of an active goal only to disk. While
  /// a sent `/goal` waits, no transcript goal applies; a later turn end reads
  /// it again.
  Future<void> refreshAfterTurn(SessionRef ref, ClaudeWatch watch) async {
    final current = store.peek(ref)?.goal?.goal;
    final unnamed = watch.listedTitle == null && watch.title == null;
    if (!unnamed && current?.isActive != true && !watch.goalRefreshWithheld) {
      return;
    }
    final observation = ++watch.observation;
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
    if (watch.pendingGoals.isNotEmpty) {
      watch.goalRefreshWithheld = true;
      return;
    }
    if (!identical(current, store.peek(ref)?.goal?.goal)) return;
    watch.goalRefreshWithheld = false;
    observeGoal(ref, page.goal);
  }
}
