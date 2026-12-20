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
import 'claude_session_scripts.dart';
import 'claude_session_support.dart';
import 'claude_session_core.dart';
import 'claude_session_observed.dart';

/// Whether [watch] follows its own live run and may write to our FIFO even
/// while an ownership read fails.
bool claudeAttachedOwnRun(ClaudeWatch watch) =>
    !watch.readOnly && watch.run != null && watch.attached;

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
      final (foundAgents, foundInfos) = await _ownershipListings();
      if (!isCurrentWatch(ref, watch) || watch.generation != gen) return;
      final agents = foundAgents ?? const <ClaudeAgent>[];
      final infos = foundInfos ?? const <ClaudeRunInfo>[];
      final known = foundAgents != null && foundInfos != null;
      final ownInfo = claudeFindLiveRunInfo(ref, infos);
      final ownPids = claudeOwnPids(
        ref,
        infos,
        watchRunPid: watch.runPid,
        hasRun: watch.run != null,
      );
      final external = known
          ? claudeExternalOwner(ref, agents, ownPids)
          : watch.externalOwner;
      final ownership = known
          ? claudeOwnership(
              now: now(),
              external: external,
              ownLive: ownInfo != null,
              runId: ownInfo?.runId,
            )
          : watch.ownership ??
                claudeOwnership(
                  now: now(),
                  external: external,
                  ownLive: ownInfo != null,
                  runId: ownInfo?.runId,
                );
      watch.ownershipUnknown = !known;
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
        }
        return;
      }
      if (!isCurrentWatch(ref, watch) || watch.generation != gen) return;
      watch.directory ??= page?.directory;
      watch.listedTitle = page?.title ?? watch.listedTitle;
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
      observeGoal(ref, page?.goal);
      watch
        ..catalog = null
        ..ownership = ownership
        ..externalOwner = external
        ..readOnly = external != null
        ..requests.clear()
        ..resolved.clear()
        ..resyncRequested = false
        ..loadingOlder = false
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
      watch.syncedAt = now();
      if (known && external == null && ownInfo != null && attach) {
        ClaudeRun? run;
        try {
          run = await runs.open(sessionId: ref.nativeId, runId: ownInfo.runId);
        } on Object {
          run = null;
        }
        if (run != null &&
            isCurrentWatch(ref, watch) &&
            watch.generation == gen) {
          watch
            ..run = run
            ..runPid = ownInfo.meta?.pid;
          await startFollower(
            ref,
            watch,
            run,
            catchupBoundary: ownInfo.outSize,
          );
        }
      }
      if (isCurrentWatch(ref, watch) && watch.generation == gen) {
        watch.phase = ClaudeWatchPhase.live;
        mark(ref);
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
    if (initialize.currentPermissionMode != null) {
      updateSelection(
        ref,
        watch,
        permissionMode: initialize.currentPermissionMode,
      );
    }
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
        if (watch.ownershipUnknown) {
          delay = Duration(
            milliseconds: min(2000, max(10, delay.inMilliseconds * 2)),
          );
          continue;
        }
        if (blocked || watch.readOnly) return;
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
      ..run = null
      ..runPid = null
      ..cursor = null
      ..catchupBoundary = null
      ..attached = false
      ..stopRequested = false
      ..resendInterruptAfterInit = false
      ..resendInterruptUsed = false
      ..relaunchPending = false
      ..diedNeedsResync = true
      ..requests.clear()
      ..resolved.clear();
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
    lists.add(ClaudeListChange.runs);
    lists.add(ClaudeListChange.sessions);
    lists.add(ClaudeListChange.activity);
    mark(ref);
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
    if (frame is ControlAnswer) {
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
      if (frame.model != null && watch.selection.modelId == null) {
        updateSelection(ref, watch, modelId: frame.model);
      }
    }
    if (frame is SystemStatus && frame.permissionMode != null) {
      updateSelection(ref, watch, permissionMode: frame.permissionMode);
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
      }
      mark(ref);
    }
    if (frame is UserMessage) noteGoalInput(watch, frame.id);
    if (frame is PermissionRequest) {
      watch.requests[frame.requestId] = frame;
      watch.resolved.remove(frame.requestId);
    } else if (frame is ControlCancel) {
      watch.requests.remove(frame.requestId);
      watch.resolved.add(frame.requestId);
    } else if (frame is ControlAnswer) {
      final body = frame.body;
      if (body['behavior'] == 'allow' || body['behavior'] == 'deny') {
        watch.requests.remove(frame.requestId);
        watch.resolved.add(frame.requestId);
      }
    } else if (frame is Result) {
      onResult(ref, watch);
    } else if (frame is CommandLifecycle) {
      noteGoalLifecycle(watch, frame.commandUuid, frame.state);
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
        if (relaunchIfNeeded && watch.relaunchPending) {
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

  Future<ClaudeRun?> launchResume(
    SessionRef ref,
    ClaudeWatch watch,
    String? resolved,
  ) async {
    if (watch.readOnly || watch.ownershipUnknown) return null;
    if (watch.run != null) return watch.run;
    if (resolved == null) {
      watch.launchRefusal = 'projectDirectoryUnavailable';
      return null;
    }
    final chosen = watch.selection;
    if (claudeValidateLaunchSelection(chosen) != null) return null;
    final ClaudeRun run;
    try {
      run = await runs.launch(
        claudePath: claudePath,
        sessionId: ref.nativeId,
        runId: claudeNewId(),
        resume: true,
        permissionMode: chosen.permissionMode ?? 'default',
        model: claudeLaunchModel(chosen.modelId),
        effort: chosen.effort,
        agent: chosen.agentId,
        projectDir: resolved,
      );
    } on ClaudeRunException catch (error) {
      if (error.exitCode == 4) {
        return adoptLiveRun(ref, watch);
      }
      return null;
    } on Object {
      return null;
    }
    final current = watches[ref];
    final held = watch.run?.runId == run.runId
        ? watch.run
        : current?.run?.runId == run.runId
        ? current!.run
        : null;
    if (held != null) return held;
    if (!identical(current, watch)) {
      await _stopDiscardedRun(ref, run);
      return null;
    }
    if (watch.run != null) {
      await _stopDiscardedRun(ref, run);
      return watch.run;
    }
    if (watch.readOnly) {
      await _stopDiscardedRun(ref, run);
      return null;
    }
    watch
      ..run = run
      ..runPid = run.pid
      ..relaunchPending = false
      ..stopRequested = false
      ..resendInterruptAfterInit = false
      ..resendInterruptUsed = false
      ..cursor = null
      ..catchupBoundary = 0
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
    await startFollower(ref, watch, run, catchupBoundary: 0);
    return !isCurrentWatch(ref, watch) ||
            watch.readOnly ||
            watch.ownershipUnknown
        ? null
        : watch.run;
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
        ..run = null
        ..runPid = null
        ..attached = false
        ..cursor = null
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
        runInfos = await runs.listRuns();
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
      ..run = run
      ..runPid = info.meta?.pid
      ..relaunchPending = false
      ..stopRequested = false
      ..resendInterruptAfterInit = false
      ..resendInterruptUsed = false
      ..cursor = null
      ..catchupBoundary = 0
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

  Future<(List<ClaudeAgent>?, List<ClaudeRunInfo>?)> _ownershipListings({
    List<ClaudeAgent>? agents,
    List<ClaudeRunInfo>? infos,
  }) async {
    Future<T?> read<T>(Future<T> Function() operation) async {
      try {
        return await operation();
      } on Object {
        return null;
      }
    }

    final (found, runInfos) = await (
      agents != null
          ? Future<List<ClaudeAgent>?>.value(agents)
          : read(() async => claudeParseAgents(await runs.agents(claudePath))),
      infos != null
          ? Future<List<ClaudeRunInfo>?>.value(infos)
          : read(runs.listRuns),
    ).wait;
    return (found, runInfos);
  }

  Future<bool> refreshOwnershipFor(
    SessionRef ref,
    ClaudeWatch watch, {
    List<ClaudeAgent>? agents,
    List<ClaudeRunInfo>? infos,
    bool adopt = true,
  }) async {
    if (!isCurrentWatch(ref, watch)) return true;
    final (found, runInfos) = await _ownershipListings(
      agents: agents,
      infos: infos,
    );
    if (!isCurrentWatch(ref, watch)) return true;
    if (found == null || runInfos == null) {
      watch.ownershipUnknown = true;
      return true;
    }
    final ownPids = claudeOwnPids(
      ref,
      runInfos,
      watchRunPid: watch.runPid,
      hasRun: watch.run != null,
    );
    final external = claudeExternalOwner(ref, found, ownPids);
    final hadExternal = watch.externalOwner != null;
    final wasUnknown = watch.ownershipUnknown;
    watch
      ..ownershipUnknown = false
      ..externalOwner = external;
    if (external != null) {
      watch.readOnly = true;
      final ownership = claudeOwnership(
        now: now(),
        external: external,
        ownLive: watch.run != null,
        runId: watch.run?.runId,
      );
      setOwnership(ref, watch, ownership);
      if (watch.attached || watch.run != null) {
        resolveOpenInteractions(ref, watch, 'external.owner');
        watch
          ..run = null
          ..runPid = null
          ..cursor = null
          ..catchupBoundary = null
          ..attached = false
          ..requests.clear();
        cancelStop(watch);
        failPendingControls(watch);
        await detach(ref, watch);
        mark(ref);
      }
      return true;
    }
    watch.readOnly = false;
    if (adopt && watch.run == null && !watch.resyncing) {
      final info = claudeFindLiveRunInfo(ref, runInfos);
      if (info != null) {
        await adoptLiveRun(ref, watch, infos: runInfos);
        if (!isCurrentWatch(ref, watch)) return false;
      }
    }
    final ownLive = watch.run != null;
    final ownership = claudeOwnership(
      now: now(),
      external: null,
      ownLive: ownLive,
      runId: watch.run?.runId,
    );
    setOwnership(ref, watch, ownership);
    if (hadExternal && watch.run == null && !watch.resyncing) {
      scheduleResync(ref, watch, 'owner-ended');
    }
    if (wasUnknown &&
        watch.run != null &&
        !watch.attached &&
        !watch.reattachPending &&
        !watch.resyncing) {
      await startFollower(ref, watch, watch.run!, cursor: watch.cursor);
    }
    return false;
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

  // --- periodic checks ------------------------------------------------------

  Future<void> ownershipTick() async {
    if (closed) return;
    final watched = orderedWatches();
    if (watched.isEmpty) return;
    final (agents, infos) = await _ownershipListings();
    if (agents == null || infos == null) {
      for (final ref in watched) {
        final watch = watches[ref];
        if (watch == null || closed) continue;
        watch.ownershipUnknown = true;
      }
      return;
    }
    for (final ref in orderedWatches()) {
      final watch = watches[ref];
      if (watch == null || closed) continue;
      if (watch.phase == ClaudeWatchPhase.reading) continue;
      await refreshOwnershipFor(ref, watch, agents: agents, infos: infos);
      final after = watch.externalOwner;
      if (after?.name != null && watch.title != after!.name) {
        watch.title = after.name;
        watch.listedTitle = after.name;
        if (store.peek(ref) != null) {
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
      }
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
