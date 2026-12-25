import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';

import 'claude_cursor.dart';
import 'claude_events.dart';
import 'claude_history_pages.dart';
import 'claude_images.dart';
import 'claude_initialize.dart';
import 'claude_protocol.dart';
import 'claude_runs.dart';
import 'claude_session_plans.dart';
import 'claude_session_scripts.dart';
import 'claude_session_support.dart';
import 'claude_session_unattended.dart';
import 'claude_scripts.dart' show isClaudeToken;
import 'claude_session_core.dart';
import 'claude_session_observed.dart';
import 'claude_session_owners.dart';

/// Whether [watch] follows its own live run and may write to our FIFO even
/// while an ownership read fails.
bool claudeAttachedOwnRun(ClaudeWatch watch) =>
    !watch.readOnly && watch.run != null && watch.attached;

/// Run ends that CodeWalk caused, or whose caller re-reads owners next.
const _endsRecheckedByCaller = {
  'stopped',
  'rotated',
  'unwatched-idle',
  'dead-before-send',
  'dead-before-retry',
};

/// Hydration, following, re-attachment and run lifecycle of [ClaudeSessions].
mixin ClaudeSessionEngine {
  ClaudeRuns get runs;
  ClaudeHistoryPages get history;
  ClaudeRememberImage? get rememberImage;
  SessionStore get store;
  String get claudePath;
  Future<String?> Function(String directory) get resolveLaunchDirectory;
  String get version;
  void setVersion(String value);
  void initialized(ClaudeInitialize value);
  bool get closed;
  Map<SessionRef, ClaudeWatch> get watches;
  StreamController<ClaudeListChange> get lists;
  Map<String, String> get projectDirs;
  Duration get stopRequestTimeout;
  Duration get controlAnswerTimeout;
  Duration get attachRetryDelay;
  Duration get uncertainRetryDelay;
  Duration get idleUnwatchedLimit;
  int get rotateOutBytes;
  DateTime now();
  StreamPosition nextPosition();
  EventMeta meta(SessionRef ref, String nativeType);
  SourceProvenance sourceFor(SessionRef ref, String nativeType);
  void reduceEvent(SessionRef ref, SessionEvent event);
  void mark(SessionRef ref);
  bool isCurrentWatch(SessionRef ref, ClaudeWatch watch);
  void updateSelection(
    SessionRef ref,
    ClaudeWatch watch, {
    String? permissionMode,
    String? modelId,
    String? effort,
    bool clearEffort = false,
    String? agentId,
  });
  void rememberInput(ClaudeWatch watch, String line);
  void failPendingControls(ClaudeWatch watch);
  List<SessionRef> orderedWatches();

  Future<CommandReceipt> controlRequest(
    SessionRef ref,
    ClaudeWatch watch,
    ClaudeRun run,
    CommandId id,
    String subtype,
    ClaudeJson params, {
    bool retry = true,
  });

  /// Whether the user wants nothing asked in [ref] (#719).
  bool Function(SessionRef ref)? skipPermissions;

  void Function(RateLimitEvent event)? onLimits;

  ClaudeInitialize? lastCatalog;

  /// The catalog the last initialize answered on this server, used when a
  /// watch's own catalog was cleared.
  ClaudeInitialize? catalogOf(ClaudeWatch watch) =>
      watch.catalog ?? lastCatalog;

  bool _isCurrentAttachment(
    SessionRef ref,
    ClaudeWatch watch,
    ClaudeAttachment attachment,
  ) => isCurrentWatch(ref, watch) && identical(watch.attachment, attachment);

  Future<void> waitHydrated(SessionRef ref, ClaudeWatch watch) async {
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (!closed &&
        isCurrentWatch(ref, watch) &&
        (watch.phase == ClaudeWatchPhase.reading || watch.resyncing) &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<void> hydrateSession(
    SessionRef ref,
    ClaudeWatch watch, {
    bool attach = true,
    bool firstRun = false,
  }) async {
    if (!isCurrentWatch(ref, watch)) return;
    final gen = ++watch.generation;
    final generation = '$gen';
    final readStart = nextPosition();
    final startedAt = now();
    watch.phase = ClaudeWatchPhase.reading;
    mark(ref);
    try {
      store.startHydration(ref, generation: generation, readStart: readStart);
      await detach(ref, watch);
      if (!isCurrentWatch(ref, watch) || watch.generation != gen) return;
      final claim = claimOwnerRead(watch);
      final listings = await ownershipListings();
      if (!isCurrentWatch(ref, watch) || watch.generation != gen) return;
      final (foundAgents, foundInfos) = listings;
      final agents = foundAgents ?? const <ClaudeAgent>[];
      final infos = foundInfos ?? const <ClaudeRunInfo>[];
      final known = foundAgents != null && foundInfos != null;
      final ownInfo = claudeFindLiveRunInfo(ref, infos);
      final listedOwner = externalOwnerIn(ref, watch, listings);
      dropDuringLaunch(watch, listedOwner);
      if (watch.directory == null) {
        for (final agent in agents) {
          if (agent.sessionId == ref.nativeId && agent.cwd != null) {
            watch.directory ??= agent.cwd;
            break;
          }
        }
      }
      final ClaudeHistoryPage? page;
      try {
        page = await history.newest(ref.nativeId);
      } on Object {
        if (isCurrentWatch(ref, watch) && watch.generation == gen) {
          watch.phase = ClaudeWatchPhase.failed;
          mark(ref);
          // The owners were read even though the history was not.
          final blocked = await applyOwners(
            ref,
            watch,
            claim,
            listings,
            adopt: false,
          );
          if (blocked == null) scheduleOwnershipRefresh(ref, watch);
        }
        return;
      }
      if (!isCurrentWatch(ref, watch) || watch.generation != gen) return;
      // While history was read, a launch, an adoption or an end may have
      // changed the run: leave it alone and read the owners again.
      final launching = dropDuringLaunch(watch, listedOwner);
      final runChanged = launching || claim.runs != watch.runEpoch;
      // A newer read may have applied: its owners stand.
      final superseded = runChanged || claim.epoch < watch.appliedOwnerEpoch;
      if (!superseded) {
        watch
          ..appliedOwnerEpoch = claim.epoch
          ..ownershipUnknown = !known;
        if (known) watch.externalOwner = listedOwner;
      }
      final external = watch.externalOwner;
      final previous = watch.ownership;
      final ownership =
          previous != null && (runChanged || watch.ownershipUnknown)
          ? previous
          : claudeOwnership(
              now: now(),
              external: external,
              ownLive: runChanged ? watch.run != null : ownInfo != null,
              runId: runChanged ? watch.run?.runId : ownInfo?.runId,
            );
      watch.directory ??= page?.directory;
      final ownerName = external?.name;
      if (ownerName != null) {
        watch
          ..title = ownerName
          ..listedTitle = ownerName;
      } else {
        watch.listedTitle = page?.title ?? watch.listedTitle;
      }
      final boundary = SnapshotBoundary(
        owner: SessionOwner(ref),
        hydrationGeneration: generation,
        readStart: readStart,
        readStartedAt: startedAt,
        source: sourceFor(ref, 'history'),
        authority: const OpenValue.known(SnapshotAuthority.authoritative),
      );
      final hasOlder = page?.olderCursor != null;
      store.applySnapshot(
        ref,
        SessionSnapshot(
          ref: ref,
          hydrationGeneration: generation,
          info: SnapshotValue(
            value: sessionInfo(ref, watch, ownership),
            boundary: boundary,
          ),
          execution: SnapshotValue(
            value: ExecutionState(
              kind: const OpenValue.known(ExecutionKind.idle),
            ),
            boundary: boundary,
          ),
          timeline: SnapshotCollection(
            values: page?.items ?? const <TimelineItem>[],
            boundary: boundary,
            complete: true,
          ),
          interactions: SnapshotCollection(
            values: const <InteractionRequest>[],
            boundary: boundary,
            complete: true,
          ),
          selection: SnapshotValue(value: watch.selection, boundary: boundary),
          plan: page?.plan == null
              ? null
              : SnapshotValue(value: page!.plan!, boundary: boundary),
          nextHistoryCursor: page?.olderCursor,
          hasMoreHistory: hasOlder,
        ),
      );
      observeHydratedGoal(ref, watch, page?.goal);
      watch
        ..ownership = ownership
        ..readOnly = external != null || watch.isSubagent
        ..resyncRequested = false
        ..loadingOlder = false;
      if (!runChanged) {
        watch
          ..catalog = null
          ..refusals.clear()
          ..requests.clear()
          ..resolved.clear()
          ..cursor = null
          ..catchupBoundary = null
          ..run = null
          ..runPid = null
          ..attached = false
          ..diedNeedsResync = false;
        cancelStop(watch);
        failPendingControls(watch);
        watch.events = ClaudeEvents(
          session: ref,
          version: version,
          previousCostUsd: !firstRun && ownInfo != null && ownInfo.outSize > 0
              ? null
              : 0,
          rememberImage: rememberImage,
          plan: page?.plan,
        );
      }
      watch.syncedAt = now();
      final changedRun = runChanged ? watch.run : null;
      if (changedRun != null) {
        if (attach && !launching && !watch.attached && !watch.reattachPending) {
          await startFollower(ref, watch, changedRun, cursor: watch.cursor);
        }
      } else if (!runChanged &&
          external == null &&
          !watch.ownershipUnknown &&
          ownInfo != null &&
          attach) {
        ClaudeRun? run;
        try {
          run = await runs.open(sessionId: ref.nativeId, runId: ownInfo.runId);
        } on Object {
          run = null;
        }
        if (run != null &&
            isCurrentWatch(ref, watch) &&
            watch.generation == gen &&
            !watch.readOnly &&
            !watch.launching &&
            claim.runs == watch.runEpoch) {
          watch
            ..run = run
            ..runPid = ownInfo.meta?.pid
            ..relaunchPending = watch.relaunchPending || watch.keptRelaunch
            ..keptRelaunch = false;
          await startFollower(
            ref,
            watch,
            run,
            catchupBoundary: ownInfo.outSize,
          );
        }
      }
      if (isCurrentWatch(ref, watch) && watch.generation == gen) {
        endWaitingPlans(ref, watch);
        watch.phase = ClaudeWatchPhase.live;
        mark(ref);
        if (runChanged && !launching) scheduleOwnershipRefresh(ref, watch);
      }
    } on Object {
      if (isCurrentWatch(ref, watch) && watch.generation == gen) {
        watch.phase = ClaudeWatchPhase.failed;
        mark(ref);
      }
    }
  }

  Future<void> startFollower(
    SessionRef ref,
    ClaudeWatch watch,
    ClaudeRun run, {
    ClaudeCursor? cursor,
    int? catchupBoundary,
  }) async {
    if (!isCurrentWatch(ref, watch) || watch.readOnly || watch.run != run) {
      return;
    }
    final gen = ++watch.attachGeneration;
    ClaudeAttachment attachment;
    try {
      attachment = await run.attach(cursor: cursor, initialize: true);
    } on Object {
      if (isCurrentWatch(ref, watch) &&
          watch.run == run &&
          watch.attachGeneration == gen) {
        scheduleReattach(ref, watch, run);
      }
      return;
    }
    if (!isCurrentWatch(ref, watch) ||
        watch.attachGeneration != gen ||
        watch.run != run) {
      await attachment.close();
      return;
    }
    watch
      ..attachment = attachment
      ..attached = true
      ..catchupBoundary = catchupBoundary
      ..cursor = cursor ?? ClaudeCursor(runId: run.runId, offset: 0);
    watch.eventsSub = attachment.events.listen(
      (event) => onAttachmentEvent(ref, watch, attachment, event),
      onError: (Object _) {},
    );
    unawaited(
      attachment.done.then((_) {
        if (identical(watch.attachment, attachment)) {
          unawaited(onAttachmentDone(ref, watch, attachment));
        }
      }),
    );
    unawaited(
      attachment.initialized.then((initialize) {
        if (initialize != null && identical(watch.attachment, attachment)) {
          onInitialize(ref, watch, initialize);
        }
      }),
    );
    mark(ref);
  }

  void onInitialize(
    SessionRef ref,
    ClaudeWatch watch,
    ClaudeInitialize initialize,
  ) {
    if (!isCurrentWatch(ref, watch)) return;
    watch.catalog = initialize;
    lastCatalog = initialize;
    if (initialize.version != null) setVersion(initialize.version!);
    for (final request in [
      ...initialize.pendingPermissions,
      ...initialize.pendingUserDialogs,
    ]) {
      watch.requests[request.requestId] = request;
      watch.resolved.remove(request.requestId);
    }
    if (initialize.currentPermissionMode case final mode?) {
      noteNativeMode(ref, watch, mode, answered: true);
    }
    settleOwedPermissions(ref, watch);
    initialized(initialize);
    mark(ref);
  }

  void onAttachmentEvent(
    SessionRef ref,
    ClaudeWatch watch,
    ClaudeAttachment attachment,
    ClaudeAttachmentEvent event,
  ) {
    if (!_isCurrentAttachment(ref, watch, attachment)) return;
    if (event is ClaudeResyncRequired) {
      scheduleResync(ref, watch, event.reason);
      return;
    }
    if (event is! ClaudeLogLineEvent) return;
    watch.cursor = event.cursor;
    final frame = event.frame;
    final boundary = watch.catchupBoundary;
    if (boundary != null) {
      if (event.cursor.offset <= boundary) {
        if (frame is StreamDelta) return;
      } else {
        watch.catchupBoundary = null;
      }
    }
    handleFrame(ref, watch, frame);
  }

  Future<void> onAttachmentDone(
    SessionRef ref,
    ClaudeWatch watch,
    ClaudeAttachment attachment,
  ) async {
    if (!_isCurrentAttachment(ref, watch, attachment)) return;
    watch
      ..attachment = null
      ..attached = false
      ..eventsSub = null
      ..cursor = attachment.cursor;
    if (watch.resyncRequested || watch.resyncing) return;
    final run = watch.run;
    if (run == null) return;
    final status = await safeState(run);
    if (!isCurrentWatch(ref, watch) || watch.run != run || watch.resyncing) {
      return;
    }
    if (status.dead) {
      await markRunEnded(ref, watch, reason: 'follow-ended');
      return;
    }
    if (!status.known) {
      if (watch.externalOwner == null) scheduleReattach(ref, watch, run);
      return;
    }
    if (watch.externalOwner != null) return;
    scheduleReattach(ref, watch, run);
  }

  void scheduleReattach(SessionRef ref, ClaudeWatch watch, ClaudeRun run) {
    if (watch.reattachPending ||
        !isCurrentWatch(ref, watch) ||
        watch.run != run) {
      return;
    }
    watch.reattachPending = true;
    final token = ++watch.reconnectToken;
    unawaited(reattachLoop(ref, watch, run, token));
  }

  Future<void> reattachLoop(
    SessionRef ref,
    ClaudeWatch watch,
    ClaudeRun run,
    int token,
  ) async {
    var delay = attachRetryDelay;
    try {
      while (!closed &&
          isCurrentWatch(ref, watch) &&
          watch.run == run &&
          !watch.attached &&
          watch.reconnectToken == token &&
          !watch.resyncing) {
        await Future<void>.delayed(delay);
        if (!isCurrentWatch(ref, watch) ||
            watch.run != run ||
            watch.attached ||
            watch.reconnectToken != token ||
            watch.resyncing) {
          return;
        }
        final blocked = await refreshOwnershipFor(ref, watch);
        if (!isCurrentWatch(ref, watch) ||
            watch.run != run ||
            watch.attached ||
            watch.reconnectToken != token) {
          return;
        }
        if (watch.readOnly) return;
        if (blocked) {
          delay = Duration(
            milliseconds: min(2000, max(10, delay.inMilliseconds * 2)),
          );
          continue;
        }
        final status = await safeState(run);
        if (!isCurrentWatch(ref, watch) ||
            watch.run != run ||
            watch.reconnectToken != token) {
          return;
        }
        if (status.dead) {
          await markRunEnded(ref, watch, reason: 'follow-ended');
          return;
        }
        if (!status.known) {
          delay = Duration(
            milliseconds: min(2000, max(10, delay.inMilliseconds * 2)),
          );
          continue;
        }
        await startFollower(ref, watch, run, cursor: watch.cursor);
        if (watch.attached || watch.resyncRequested) return;
        delay = Duration(
          milliseconds: min(2000, max(10, delay.inMilliseconds * 2)),
        );
      }
    } finally {
      watch.reattachPending = false;
    }
  }

  void scheduleResync(SessionRef ref, ClaudeWatch watch, String reason) {
    if (watch.resyncing || watch.resyncRequested) return;
    watch.resyncRequested = true;
    unawaited(resync(ref, watch, reason));
  }

  Future<void> resync(SessionRef ref, ClaudeWatch watch, String reason) async {
    if (!isCurrentWatch(ref, watch) || watch.resyncing) return;
    watch
      ..resyncing = true
      ..resyncRequested = false;
    try {
      await detach(ref, watch);
      if (!isCurrentWatch(ref, watch)) return;
      watch
        ..refusals.clear()
        ..requests.clear()
        ..resolved.clear()
        ..run = null
        ..runPid = null
        ..cursor = null
        ..attached = false;
      cancelStop(watch);
      failPendingControls(watch);
      final future = hydrateSession(ref, watch, attach: true);
      watch.hydrateFuture = future;
      await future;
    } finally {
      watch.resyncing = false;
    }
  }

  Future<void> detach(SessionRef ref, ClaudeWatch watch) async {
    watch.attachGeneration++;
    watch.reconnectToken++;
    watch.reattachPending = false;
    final sub = watch.eventsSub;
    watch.eventsSub = null;
    final attachment = watch.attachment;
    watch.attachment = null;
    watch.attached = false;
    if (sub != null) {
      try {
        await sub.cancel();
      } on Object {
        // Already done.
      }
    }
    if (attachment != null) {
      try {
        await attachment.close();
      } on Object {
        // Already closed.
      }
    }
  }

  void resolveOpenInteractions(
    SessionRef ref,
    ClaudeWatch watch,
    String label,
  ) {
    final open = <String, DomainOwner>{};
    for (final request
        in store.peek(ref)?.interactions ?? const <InteractionRequest>[]) {
      open[request.id.value] = request.owner;
    }
    for (final id in watch.requests.keys) {
      open.putIfAbsent(id, () => SessionOwner(ref));
    }
    for (final entry in open.entries) {
      reduceEvent(
        ref,
        InteractionResolved(
          meta: meta(ref, label),
          resolution: InteractionResolution(
            id: InteractionId(entry.key),
            owner: entry.value,
            kind: const OpenValue.known(InteractionResolutionKind.cancelled),
            resolvedAt: now(),
          ),
        ),
      );
    }
  }

  Future<void> markRunEnded(
    SessionRef ref,
    ClaudeWatch watch, {
    String? reason,
  }) async {
    if (!isCurrentWatch(ref, watch)) return;
    resolveOpenInteractions(
      ref,
      watch,
      reason == null ? 'run.ended' : 'run.ended:$reason',
    );
    watch
      ..runEpoch += 1
      ..run = null
      ..runPid = null
      ..cursor = null
      ..catchupBoundary = null
      ..attached = false
      ..stopRequested = false
      ..resendInterruptAfterInit = false
      ..resendInterruptUsed = false
      ..relaunchPending = false
      ..effortOwed = false
      ..diedNeedsResync = true
      ..refusals.clear()
      ..requests.clear()
      ..resolved.clear();
    endWaitingPlans(ref, watch);
    cancelStop(watch);
    failPendingControls(watch);
    await detach(ref, watch);
    if (!isCurrentWatch(ref, watch)) return;
    final ownership = claudeOwnership(
      now: now(),
      external: watch.externalOwner,
      ownLive: false,
      runId: watch.run?.runId,
    );
    watch.ownership = ownership;
    if (store.peek(ref) != null) {
      reduceEvent(
        ref,
        SessionInfoChanged(
          meta: meta(ref, 'run.ended${reason == null ? '' : ':$reason'}'),
          info: sessionInfo(ref, watch, ownership),
        ),
      );
      reduceEvent(
        ref,
        ExecutionChanged(
          meta: meta(ref, 'run.ended${reason == null ? '' : ':$reason'}'),
          state: ExecutionState(
            kind: const OpenValue.known(ExecutionKind.idle),
            lastOutcome: store.peek(ref)?.execution?.lastOutcome,
          ),
        ),
      );
    }
    if (reason != 'follow-ended') endGoalSends(ref, watch);
    lists.add(ClaudeListChange.runs);
    lists.add(ClaudeListChange.sessions);
    lists.add(ClaudeListChange.activity);
    mark(ref);
    // A run that ended on its own may have made way for a foreign `claude`;
    // the send paths re-read owners before launching again.
    if (!_endsRecheckedByCaller.contains(reason)) {
      scheduleOwnershipRefresh(ref, watch);
    }
  }

  // --- frames ---------------------------------------------------------------

  void handleFrame(SessionRef ref, ClaudeWatch watch, ClaudeFrame frame) {
    if (!isCurrentWatch(ref, watch)) return;
    if (watch.stopRequested) {
      watch.emissionsSinceStop++;
      if (frame is SystemInit) {
        watch.systemInitsSinceStop++;
        if (watch.resendInterruptAfterInit &&
            !watch.resendInterruptUsed &&
            watch.run != null) {
          watch.resendInterruptUsed = true;
          watch.resendInterruptAfterInit = false;
          unawaited(sendInterruptNow(ref, watch));
        }
      }
    }
    // An old line of its log tells what was used then.
    if (frame is RateLimitEvent && (watch.catchupBoundary ?? 0) <= 0) {
      onLimits?.call(frame);
    }
    if (frame is ControlAnswer) {
      watch.refusals.remove(frame.requestId);
      final waiter = watch.pendingControls.remove(frame.requestId);
      if (waiter != null && !waiter.isCompleted) waiter.complete(frame);
    }
    if (frame is SystemInit) {
      if (frame.cwd != null) {
        watch.systemCwd = frame.cwd;
        if (watch.directory == null) {
          observeListed(ref, directory: frame.cwd);
          projectDirs[ref.nativeId] = frame.cwd!;
        }
      }
      if (frame.permissionMode case final mode?) {
        noteInitMode(ref, watch, mode);
      }
      if (frame.model != null && watch.selection.modelId == null) {
        updateSelection(ref, watch, modelId: frame.model);
      }
    }
    if (frame is SystemStatus && frame.permissionMode != null) {
      noteNativeMode(ref, watch, frame.permissionMode!);
      lists.add(ClaudeListChange.activity);
    }
    final beforeKind = store.peek(ref)?.execution?.kind.known;
    final events = watch.events.project(
      frame,
      next: nextPosition,
      receivedAt: now(),
    );
    if (events.isNotEmpty) {
      for (final event in events) {
        reduceEvent(ref, event);
        if (event is InteractionResolved) {
          watch.requests.remove(event.resolution.id.value);
        }
      }
      mark(ref);
    }
    if (frame is UserMessage) noteGoalInput(watch, frame.id);
    if (frame is PermissionRequest) {
      watch.requests[frame.requestId] = frame;
      watch.resolved.remove(frame.requestId);
    } else if (frame is ControlCancel) {
      watch.refusals.remove(frame.requestId);
      watch.requests.remove(frame.requestId);
      watch.resolved.add(frame.requestId);
    } else if (frame is ControlAnswer) {
      if (frame.answersRequest) {
        watch.requests.remove(frame.requestId);
        watch.resolved.add(frame.requestId);
      }
    } else if (frame is Unknown) {
      if (frame.requestId case final id? when isClaudeToken(id)) {
        watch.refusals.add(id);
        unawaited(refuseUnknown(ref, watch));
      }
    } else if (frame is Result) {
      if (!watch.events.inBackground) watch.refusals.clear();
      onResult(ref, watch);
    } else if (frame is CommandLifecycle) {
      noteGoalLifecycle(ref, watch, frame.commandUuid, frame.state);
      lists.add(ClaudeListChange.activity);
      if (frame.state == 'completed' || frame.state == 'cancelled') {
        lists.add(ClaudeListChange.sessions);
      }
    }
    final afterKind = store.peek(ref)?.execution?.kind.known;
    if (beforeKind != afterKind) lists.add(ClaudeListChange.activity);
  }

  void onResult(SessionRef ref, ClaudeWatch watch) {
    watch
      ..stopRequested = false
      ..resendInterruptAfterInit = false
      ..resendInterruptUsed = false
      ..emissionsSinceStop = 0
      ..systemInitsSinceStop = 0;
    cancelStop(watch);
    lists.add(ClaudeListChange.activity);
    if (watch.catchupBoundary == null) {
      unawaited(refreshAfterTurn(ref, watch));
      final write = sendContextUsage(ref, watch);
      watch.pendingContextUsage = write;
      unawaited(
        write.whenComplete(() {
          if (identical(watch.pendingContextUsage, write)) {
            watch.pendingContextUsage = null;
          }
        }),
      );
    }
  }

  Future<void> sendContextUsage(SessionRef ref, ClaudeWatch watch) async {
    final run = watch.run;
    if (run == null || watch.readOnly || closed) return;
    final requestId = claudeNewId();
    final line = controlLine(requestId, 'get_context_usage');
    try {
      await writeWithRetry(run, line);
    } on Object {
      // Best effort: the next result tries again.
    }
  }

  Future<void> onStopTimeout(SessionRef ref, ClaudeWatch watch) async {
    if (!isCurrentWatch(ref, watch) || !watch.stopRequested) return;
    if (watch.emissionsSinceStop <= 0) return;
    if (watch.systemInitsSinceStop > 0) {
      if (!watch.resendInterruptUsed && watch.run != null) {
        watch.resendInterruptUsed = true;
        await sendInterruptNow(ref, watch);
      }
    } else {
      watch.resendInterruptAfterInit = true;
    }
  }

  Future<void> sendInterruptNow(SessionRef ref, ClaudeWatch watch) async {
    final run = watch.run;
    if (run == null || watch.readOnly || closed) return;
    final requestId = claudeNewId();
    final line = controlLine(requestId, 'interrupt');
    try {
      await writeWithRetry(run, line);
    } on Object {
      // Left for the next opportunity; the run keeps running.
    }
  }

  void cancelStop(ClaudeWatch watch) {
    watch.stopTimer?.cancel();
    watch.stopTimer = null;
  }

  Future<ClaudeRun?> attachedRunOrNull(
    SessionRef ref,
    ClaudeWatch watch,
  ) async {
    if (watch.readOnly) return null;
    if (watch.ownershipUnknown && !claudeAttachedOwnRun(watch)) return null;
    final run = watch.run;
    if (run == null) return null;
    final status = await safeState(run);
    if (status.dead) {
      await markRunEnded(ref, watch, reason: 'dead');
      return null;
    }
    if (!status.known) return null;
    if (!watch.attached && !watch.reattachPending && !watch.resyncing) {
      if (await refreshOwnershipFor(ref, watch)) return null;
    }
    return watch.readOnly ||
            (watch.ownershipUnknown && !claudeAttachedOwnRun(watch))
        ? null
        : run;
  }

  Future<ClaudeRun?> ensureRun(
    SessionRef ref,
    ClaudeWatch watch, {
    bool relaunchIfNeeded = true,
  }) async {
    watch.launchRefusal = null;
    if (watch.readOnly || watch.ownershipUnknown) return null;
    if (claudeValidateLaunchSelection(watch.selection) != null) return null;
    final open = watch.launch;
    if (open != null) return open;
    final existing = watch.run;
    if (existing != null) {
      final pending = watch.pendingContextUsage;
      if (pending != null) {
        try {
          await pending.timeout(const Duration(seconds: 5));
        } on Object {
          // Best effort: the idle check below observes the journal again.
        }
        if (!isCurrentWatch(ref, watch) || watch.run != existing) {
          return watch.run;
        }
      }
      final status = await safeState(existing);
      if (status.dead) {
        await markRunEnded(ref, watch, reason: 'dead-before-send');
      } else {
        if (!status.known) {
          if (!watch.attached && !watch.reattachPending && !watch.resyncing) {
            scheduleReattach(ref, watch, existing);
          }
          return existing;
        }
        if (relaunchIfNeeded && (watch.relaunchPending || watch.effortOwed)) {
          final idleInSize = await idleRunInSize(existing, status.state!);
          if (idleInSize != null) {
            final stopped = await stopForRelaunch(
              ref,
              watch,
              existing,
              expectedInSize: idleInSize,
            );
            if (!stopped) {
              if (!isCurrentWatch(ref, watch)) return null;
              if (watch.run?.runId == existing.runId) {
                if (!watch.attached && !watch.reattachPending) {
                  if (await refreshOwnershipFor(ref, watch)) return null;
                  if (watch.run == existing) {
                    await startFollower(
                      ref,
                      watch,
                      existing,
                      cursor: watch.cursor,
                    );
                  }
                }
                return watch.readOnly || watch.ownershipUnknown
                    ? null
                    : existing;
              }
              return watch.readOnly || watch.ownershipUnknown
                  ? null
                  : watch.run;
            }
            watch.diedNeedsResync = false;
          } else {
            if (!watch.attached && !watch.reattachPending) {
              if (await refreshOwnershipFor(ref, watch)) return null;
              if (watch.run == existing) {
                await startFollower(ref, watch, existing, cursor: watch.cursor);
              }
            }
            return watch.readOnly || watch.ownershipUnknown ? null : existing;
          }
        } else {
          if (!watch.attached && !watch.reattachPending) {
            if (await refreshOwnershipFor(ref, watch)) return null;
            if (watch.run == existing) {
              await startFollower(ref, watch, existing, cursor: watch.cursor);
            }
          }
          return watch.readOnly || watch.ownershipUnknown ? null : existing;
        }
      }
    }
    if (!isCurrentWatch(ref, watch) ||
        watch.readOnly ||
        watch.ownershipUnknown) {
      return null;
    }
    final dir = watch.directory ?? watch.systemCwd ?? projectDirs[ref.nativeId];
    final resolved = dir == null ? null : await resolveLaunchDirectory(dir);
    if (!isCurrentWatch(ref, watch) ||
        watch.readOnly ||
        watch.ownershipUnknown) {
      return null;
    }
    // One ownership observation can adopt a run or allow a launch. Read it
    // after directory resolution so that round trip cannot stale the result.
    if (watch.diedNeedsResync) {
      watch.diedNeedsResync = false;
      await hydrateSession(ref, watch, attach: false);
      if (!isCurrentWatch(ref, watch)) return null;
      // A failed history read leaves ownership unapplied; read it again so
      // readOnly/externalOwner are current before refusing the launch.
      final failed = watch.phase != ClaudeWatchPhase.live;
      if (await refreshOwnershipFor(ref, watch, adopt: !failed)) return null;
      if (failed) return null;
    } else if (await refreshOwnershipFor(ref, watch)) {
      return null;
    }
    if (!isCurrentWatch(ref, watch) ||
        watch.readOnly ||
        watch.ownershipUnknown) {
      return null;
    }
    final adopted = watch.run;
    if (adopted != null) {
      if (!watch.attached && !watch.reattachPending && !watch.resyncing) {
        await startFollower(ref, watch, adopted, cursor: watch.cursor);
      }
      return !isCurrentWatch(ref, watch) ||
              watch.readOnly ||
              watch.ownershipUnknown
          ? null
          : watch.run;
    }
    return launchResume(ref, watch, resolved);
  }

  /// Launches [ref]'s next run, or joins the launch already in progress.
  Future<ClaudeRun?> launchResume(
    SessionRef ref,
    ClaudeWatch watch,
    String? resolved,
  ) async {
    if (watch.readOnly || watch.ownershipUnknown) return null;
    final open = watch.launch;
    if (open != null) return open;
    if (watch.run != null) return watch.run;
    if (resolved == null) {
      watch.launchRefusal = 'projectDirectoryUnavailable';
      return null;
    }
    if (claudeValidateLaunchSelection(watch.selection) != null) return null;
    final launch = _launch(ref, watch, resolved);
    watch.launch = launch;
    try {
      return await launch;
    } finally {
      watch.launch = null;
    }
  }

  Future<ClaudeRun?> _launch(
    SessionRef ref,
    ClaudeWatch watch,
    String projectDir,
  ) async {
    final chosen = watch.selection;
    final skips = skipPermissions?.call(ref) ?? false;
    ClaudeRun? launched;
    var alreadyLive = false;
    watch
      ..launching = true
      ..ownerReadDropped = false
      ..ownerSeenInLaunch = false;
    try {
      launched = await runs.launch(
        claudePath: claudePath,
        sessionId: ref.nativeId,
        runId: claudeNewId(),
        resume: true,
        permissionMode: chosen.permissionMode ?? 'default',
        skipPermissions: skips,
        model: claudeLaunchModel(chosen.modelId),
        effort: chosen.effort,
        agent: chosen.agentId,
        projectDir: projectDir,
      );
    } on ClaudeRunException catch (error) {
      alreadyLive = error.exitCode == 4;
    } on Object {
      // Refused below: nothing was launched.
    }
    // No await between here and placing the run, so no listing slips between.
    watch
      ..launching = false
      ..runEpoch += 1;
    if (launched != null) {
      final current = watches[ref];
      if (!identical(current, watch)) {
        // A replacement watch may have adopted this very run.
        if (current?.run?.runId == launched.runId) return current!.run;
        await _stopDiscardedRun(ref, launched);
        return null;
      }
      final other = watch.run;
      if (other == null && watch.readOnly) {
        await _stopDiscardedRun(ref, launched);
        return null;
      }
      if (other == null) {
        _placeRun(ref, watch, launched);
        // Chosen while it started, too late for this launch.
        final now = watch.selection;
        watch
          ..effortOwed = now.effort != chosen.effort
          ..relaunchPending = now.agentId != chosen.agentId;
        noteLaunch(ref, watch, launched, chosen.permissionMode, skip: skips);
      } else if (other.runId != launched.runId) {
        await _stopDiscardedRun(ref, launched);
      }
    }
    if (watch.ownerSeenInLaunch) {
      // It may be our own process, listed before its run was, or a foreign
      // one that took the session: one read with the run placed tells.
      if (await refreshOwnershipFor(ref, watch)) {
        if (launched != null && watch.readOnly) {
          await _stopDiscardedRun(ref, launched);
        }
        return null;
      }
    } else if (watch.ownerReadDropped) {
      scheduleOwnershipRefresh(ref, watch);
    }
    if (alreadyLive) await adoptLiveRun(ref, watch);
    final run = watch.run;
    if (run != null && run.runId == launched?.runId && !watch.attached) {
      await startFollower(ref, watch, run, catchupBoundary: 0);
    }
    return !isCurrentWatch(ref, watch) ||
            watch.readOnly ||
            watch.ownershipUnknown
        ? null
        : watch.run;
  }

  void _placeRun(SessionRef ref, ClaudeWatch watch, ClaudeRun run) {
    watch
      ..run = run
      ..runPid = run.pid
      ..relaunchPending = false
      ..effortOwed = false
      ..keptRelaunch = false
      ..stopRequested = false
      ..resendInterruptAfterInit = false
      ..resendInterruptUsed = false
      ..cursor = null
      ..catchupBoundary = 0
      ..refusals.clear()
      ..requests.clear()
      ..resolved.clear();
    cancelStop(watch);
    failPendingControls(watch);
    watch.events = ClaudeEvents(
      session: ref,
      version: version,
      rememberImage: rememberImage,
      plan: store.peek(ref)?.plan,
    );
    final ownership = claudeOwnership(
      now: now(),
      external: watch.externalOwner,
      ownLive: true,
      runId: run.runId,
    );
    watch.ownership = ownership;
    if (store.peek(ref) != null) {
      reduceEvent(
        ref,
        SessionInfoChanged(
          meta: meta(ref, 'run.started'),
          info: sessionInfo(ref, watch, ownership),
        ),
      );
    }
    lists.add(ClaudeListChange.runs);
    mark(ref);
  }

  /// Best-effort stop for a run launched after its watch stopped being usable.
  Future<void> _stopDiscardedRun(SessionRef ref, ClaudeRun run) async {
    try {
      await run.stop(sessionId: ref.nativeId);
    } on Object {
      // Nothing follows a discarded run.
    }
  }

  Future<bool> stopForRelaunch(
    SessionRef ref,
    ClaudeWatch watch,
    ClaudeRun run, {
    int? expectedInSize,
  }) async {
    watch.relaunchPending = true;
    var stopped = false;
    try {
      final result = await run.stop(
        sessionId: ref.nativeId,
        expectedInSize: expectedInSize,
      );
      if (!result.stopped && result.reason == 'input-grown') {
        return false;
      }
      await waitDead(run);
      stopped = (await safeState(run)).dead;
    } on Object {
      await waitDead(run);
      stopped = (await safeState(run)).dead;
    }
    if (!isCurrentWatch(ref, watch)) return false;
    if (!stopped) return false;
    if (watch.run?.runId == run.runId) {
      watch
        ..runEpoch += 1
        ..run = null
        ..runPid = null
        ..attached = false
        ..cursor = null
        ..refusals.clear()
        ..requests.clear()
        ..resolved.clear();
      cancelStop(watch);
      failPendingControls(watch);
      await detach(ref, watch);
      watch.relaunchPending = true;
      lists.add(ClaudeListChange.runs);
      mark(ref);
    }
    return true;
  }

  Future<int?> idleRunInSize(ClaudeRun run, ClaudeRunState state) async {
    if (!state.alive) return null;
    final tailText = await tail(run.runDir);
    if (!claudeIsIdleTail(tailText, state.outSize, idleTailBytes)) return null;
    final fresh = await safeState(run);
    if (!fresh.alive) return null;
    return fresh.state!.inSize;
  }

  Future<bool> isIdleRun(ClaudeRun run) async {
    final status = await safeState(run);
    if (!status.alive) return false;
    return await idleRunInSize(run, status.state!) != null;
  }

  Future<void> waitDead(ClaudeRun run) async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (DateTime.now().isBefore(deadline)) {
      final status = await safeState(run);
      if (status.dead) return;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Future<ClaudeRunStatus> safeState(ClaudeRun run) async {
    try {
      return ClaudeRunStatus.known(await run.state());
    } on Object {
      return const ClaudeRunStatus.unknown();
    }
  }

  Future<String> tail(String runDir) async {
    try {
      final result = await runs.shell.run(claudeTailScript, [
        runDir,
        '$idleTailBytes',
      ]);
      return result.exitCode == 0 ? result.stdoutText : '';
    } on Object {
      return '';
    }
  }

  Future<bool> isOlderThan(String runDir, Duration limit) async {
    final minutes = limit <= Duration.zero
        ? 0
        : max(1, (limit.inSeconds / 60).ceil());
    try {
      final result = await runs.shell.run(claudeOutOlderScript, [
        runDir,
        '$minutes',
      ]);
      if (result.exitCode != 0) return false;
      final decoded = jsonDecode(result.stdoutText.trim());
      return decoded is Map && decoded['old'] == true;
    } on Object {
      return false;
    }
  }

  Future<bool> runHasUuid(ClaudeRun run, String uuid) async {
    try {
      final result = await runs.shell.run(claudeLogHasScript, [
        run.runDir,
        uuid,
      ]);
      return result.exitCode == 0;
    } on Object {
      return false;
    }
  }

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

  Future<ClaudeSendOutcome> sendWithReconcile(
    SessionRef ref,
    ClaudeWatch watch,
    ClaudeRun run,
    String uuid,
    String line,
  ) async {
    var currentRun = run;
    var outcome = await currentRun.sendLine(line);
    var attempts = 0;
    while (outcome == ClaudeSendOutcome.uncertain && attempts < 3) {
      attempts++;
      await Future<void>.delayed(uncertainRetryDelay);
      if (closed || !isCurrentWatch(ref, watch)) return outcome;
      if (watch.readOnly || watch.ownershipUnknown) {
        return ClaudeSendOutcome.dead;
      }
      final status = await safeState(currentRun);
      if (!status.known) continue;
      if (!status.alive) {
        if (await runHasUuid(currentRun, uuid) ||
            await historyHasUuid(ref, uuid)) {
          return ClaudeSendOutcome.written;
        }
        if (isCurrentWatch(ref, watch) &&
            watch.run?.runId == currentRun.runId) {
          await markRunEnded(ref, watch, reason: 'dead-before-retry');
        }
        final next = await ensureRun(ref, watch);
        if (next == null) return ClaudeSendOutcome.dead;
        if (!await settlePermissions(ref)) return ClaudeSendOutcome.dead;
        currentRun = next;
        rememberInput(watch, line);
        outcome = await currentRun.sendLine(line);
        continue;
      }
      outcome = await currentRun.sendLine(line);
    }
    return outcome;
  }

  Future<ClaudeSendOutcome> writeWithRetry(ClaudeRun run, String line) async {
    var outcome = await run.sendLine(line);
    var attempts = 0;
    while (outcome == ClaudeSendOutcome.uncertain && attempts < 2) {
      attempts++;
      await Future<void>.delayed(uncertainRetryDelay);
      if (closed) return outcome;
      outcome = await run.sendLine(line);
    }
    return outcome;
  }

  Future<ClaudeRun?> adoptLiveRun(
    SessionRef ref,
    ClaudeWatch watch, {
    List<ClaudeRunInfo>? infos,
  }) async {
    if (!isCurrentWatch(ref, watch) ||
        watch.readOnly ||
        watch.ownershipUnknown ||
        watch.run != null) {
      return watch.run;
    }
    var runInfos = infos;
    if (runInfos == null) {
      try {
        runInfos = await runs.listRuns(timeout: claudeOwnerReadTimeout);
      } on Object {
        return null;
      }
    }
    if (!isCurrentWatch(ref, watch) ||
        watch.readOnly ||
        watch.ownershipUnknown ||
        watch.run != null) {
      return watch.run;
    }
    final info = claudeFindLiveRunInfo(ref, runInfos);
    if (info == null) return null;
    ClaudeRun run;
    try {
      run = await runs.open(sessionId: ref.nativeId, runId: info.runId);
    } on Object {
      return null;
    }
    if (!isCurrentWatch(ref, watch) ||
        watch.readOnly ||
        watch.ownershipUnknown ||
        watch.run != null) {
      return watch.run;
    }
    resolveOpenInteractions(ref, watch, 'run.adopted');
    watch
      ..runEpoch += 1
      ..run = run
      ..runPid = info.meta?.pid
      ..relaunchPending = watch.keptRelaunch
      ..keptRelaunch = false
      ..stopRequested = false
      ..resendInterruptAfterInit = false
      ..resendInterruptUsed = false
      ..cursor = null
      ..catchupBoundary = 0
      ..refusals.clear()
      ..requests.clear()
      ..resolved.clear();
    cancelStop(watch);
    failPendingControls(watch);
    watch.events = ClaudeEvents(
      session: ref,
      version: version,
      rememberImage: rememberImage,
      plan: store.peek(ref)?.plan,
    );
    final ownership = claudeOwnership(
      now: now(),
      external: null,
      ownLive: true,
      runId: run.runId,
    );
    setOwnership(ref, watch, ownership);
    lists.add(ClaudeListChange.runs);
    mark(ref);
    if (!watch.attached && !watch.reattachPending && !watch.resyncing) {
      await startFollower(
        ref,
        watch,
        run,
        cursor: watch.cursor,
        catchupBoundary: info.outSize,
      );
    }
    return run;
  }

  void setOwnership(SessionRef ref, ClaudeWatch watch, OwnershipInfo info) {
    final previous = watch.ownership;
    watch.ownership = info;
    if (previous?.kind == info.kind &&
        previous?.proof?.reference == info.proof?.reference &&
        previous?.proof?.source == info.proof?.source) {
      return;
    }
    if (store.peek(ref) == null) return;
    reduceEvent(
      ref,
      SessionInfoChanged(
        meta: meta(ref, 'ownership'),
        info: sessionInfo(ref, watch, info),
      ),
    );
    mark(ref);
  }

  // --- periodic checks ------------------------------------------------------

  Future<void> ownershipTick() async {
    if (closed) return;
    final watched = orderedWatches();
    if (watched.isEmpty) return;
    final claims = <ClaudeWatch, ClaudeOwnerClaim>{};
    for (final ref in watched) {
      final watch = watches[ref];
      if (watch != null) claims[watch] = claimOwnerRead(watch);
    }
    final listings = await ownershipListings();
    for (final ref in orderedWatches()) {
      final watch = watches[ref];
      if (watch == null || closed) continue;
      final claim = claims[watch];
      if (claim == null || watch.phase == ClaudeWatchPhase.reading) continue;
      if (await applyOwners(ref, watch, claim, listings) == null) {
        scheduleOwnershipRefresh(ref, watch);
      }
      reassertOwnerTitle(ref, watch);
    }
  }

  Future<void> runTick() async {
    if (closed) return;
    for (final ref in orderedWatches()) {
      final watch = watches[ref];
      if (watch == null || closed) continue;
      final run = watch.run;
      if (run == null ||
          watch.resyncing ||
          watch.relaunchPending ||
          watch.phase == ClaudeWatchPhase.reading) {
        continue;
      }
      final cursorBefore = watch.cursor?.offset;
      final status = await safeState(run);
      if (!isCurrentWatch(ref, watch) || watch.run != run) continue;
      if (!status.known) continue;
      if (status.dead) {
        await markRunEnded(ref, watch, reason: 'process-ended');
        continue;
      }
      if (watch.attached &&
          cursorBefore != null &&
          watch.cursor?.offset == cursorBefore &&
          status.state!.outSize < cursorBefore) {
        scheduleResync(ref, watch, 'log-truncated');
      }
    }
  }
}
