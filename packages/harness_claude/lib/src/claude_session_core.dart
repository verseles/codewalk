import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import 'claude_cursor.dart';
import 'claude_events.dart';
import 'claude_fork_session.dart';
import 'claude_history_pages.dart';
import 'claude_images.dart';
import 'claude_initialize.dart';
import 'claude_interactions.dart' show claudeGrantsMode;
import 'claude_mutations.dart';
import 'claude_protocol.dart';
import 'claude_run_reads.dart';
import 'claude_runs.dart';
import 'claude_scripts.dart';
import 'claude_session_effort.dart';
import 'claude_session_cut.dart';
import 'claude_session_engine.dart';
import 'claude_session_owners.dart';
import 'claude_session_observed.dart';
import 'claude_session_support.dart';
import 'claude_session_unattended.dart';

Future<String?> _acceptLaunchDirectory(String directory) async => directory;

/// Follows the live sessions of one Claude Code server and keeps each watched
/// session's canonical state current from its transcript and its run log.
class ClaudeSessionsCore
    with ClaudeSessionEngine, ClaudeSessionFork, ClaudeSessionCuts {
  ClaudeSessionsCore({
    required this.runs,
    required this.harness,
    required this.history,
    required this.claudePath,
    Future<String?> Function(String directory)? resolveLaunchDirectory,
    this.rememberImage,
    this.onInitializeCatalog,
    String version = '2.1.350',
    int maxSessions = 64,
    DateTime Function()? now,
    this.stopRequestTimeout = const Duration(seconds: 10),
    this.controlAnswerTimeout = const Duration(seconds: 5),
    this.attachRetryDelay = const Duration(milliseconds: 100),
    this.uncertainRetryDelay = const Duration(milliseconds: 50),
    this.idleUnwatchedLimit = const Duration(hours: 2),
    this.idleSweepInterval = const Duration(minutes: 10),
    this.rotateOutBytes = 64 * 1024 * 1024,
    this.ownershipInterval = const Duration(seconds: 60),
    this.runCheckInterval = const Duration(seconds: 5),
    bool startTimers = true,
  }) : store = SessionStore(maxSessions: maxSessions),
       resolveLaunchDirectory =
           resolveLaunchDirectory ?? _acceptLaunchDirectory,
       clock = now ?? DateTime.now,
       versionValue = version {
    if (startTimers) {
      _ownershipTimer = Timer.periodic(
        ownershipInterval,
        (_) => unawaited(ownershipTick()),
      );
      _runTimer = Timer.periodic(runCheckInterval, (_) => unawaited(runTick()));
      _sweepTimer = Timer.periodic(
        idleSweepInterval,
        (_) => unawaited(sweepIdleRuns().then((_) {}, onError: (Object _) {})),
      );
      unawaited(sweepIdleRuns().then((_) {}, onError: (Object _) {}));
    }
  }

  @override
  final ClaudeRuns runs;
  @override
  final HarnessRef harness;
  @override
  final ClaudeHistoryPages history;
  @override
  final ClaudeRememberImage? rememberImage;
  final void Function(ClaudeInitialize)? onInitializeCatalog;

  @override
  void initialized(ClaudeInitialize value) => onInitializeCatalog?.call(value);
  @override
  final String claudePath;
  @override
  final Future<String?> Function(String directory) resolveLaunchDirectory;
  @override
  final SessionStore store;

  /// Time offered to a pending interrupt before the stop-requested retry.
  @override
  final Duration stopRequestTimeout;
  @override
  final Duration controlAnswerTimeout;
  @override
  final Duration attachRetryDelay;
  @override
  final Duration uncertainRetryDelay;

  /// An idle unwatched run older than this is stopped.
  @override
  final Duration idleUnwatchedLimit;

  /// How often idle runs are swept and dead run directories pruned.
  final Duration idleSweepInterval;

  /// An idle run whose output log passed this size is stopped for rotation.
  @override
  final int rotateOutBytes;

  /// How often owners are re-read while a session is watched.
  final Duration ownershipInterval;

  /// How often a followed run's liveness and log size are checked.
  final Duration runCheckInterval;

  final DateTime Function() clock;
  String versionValue;

  final _subscriptions = <StreamSubscription<Object?>>[];
  @override
  final watches = <SessionRef, ClaudeWatch>{};
  final _changed = StreamController<SessionRef>.broadcast(sync: true);
  @override
  final lists = StreamController<ClaudeListChange>.broadcast(sync: true);
  final dirty = <SessionRef>{};
  @override
  final projectDirs = <String, String>{};
  Timer? _ownershipTimer;
  Timer? _runTimer;
  Timer? _sweepTimer;
  SessionRef? first;
  int seq = 0;
  @override
  bool closed = false;

  /// A watched session whose state or phase changed.
  Stream<SessionRef> get changed => _changed.stream;

  /// Changes a session list can use.
  Stream<ClaudeListChange> get listChanges => lists.stream;

  @override
  String get version => versionValue;

  @override
  void setVersion(String value) => versionValue = value;

  ClaudeWatchPhase phase(SessionRef ref) =>
      watches[ref]?.phase ?? ClaudeWatchPhase.offline;
  DateTime? syncedAt(SessionRef ref) => watches[ref]?.syncedAt;

  /// The catalog answered by the last `initialize` of [ref].
  ClaudeInitialize? catalog(SessionRef ref) => watches[ref]?.catalog;

  /// The live run followed for [ref], if any.
  ClaudeRun? liveRun(SessionRef ref) => watches[ref]?.run;

  /// Whether a follower is attached to [ref]'s live run now.
  bool isAttached(SessionRef ref) => watches[ref]?.attached ?? false;

  /// Whether a turn of [ref] was asked to stop and has not ended yet.
  bool stopRequested(SessionRef ref) => watches[ref]?.stopRequested ?? false;

  /// Whether [ref] is read-only because another process holds it.
  bool isReadOnly(SessionRef ref) => watches[ref]?.readOnly ?? false;

  /// The process that makes [ref] read-only, when one is known.
  ClaudeExternalOwner? externalOwner(SessionRef ref) =>
      watches[ref]?.externalOwner;

  /// The reason shown when [ref] is read-only.
  String? readOnlyReason(SessionRef ref) => watches[ref]?.externalOwner?.reason;

  /// The canonical ownership of [ref] as last observed.
  OwnershipInfo? ownership(SessionRef ref) =>
      watches[ref]?.ownership ?? store.peek(ref)?.info?.ownership;

  /// The open permission request [id] of [ref], while it can be answered.
  PermissionRequest? request(SessionRef ref, InteractionId id) =>
      watches[ref]?.requests[id.value];

  /// The canonical open interaction [id] of [ref].
  InteractionRequest? interaction(SessionRef ref, InteractionId id) {
    for (final request
        in store.peek(ref)?.interactions ?? const <InteractionRequest>[]) {
      if (request.id == id) return request;
    }
    return null;
  }

  /// The selection [ref] uses now: applied live or sent at the next launch.
  Selection selection(SessionRef ref) =>
      store.peek(ref)?.selection ??
      watches[ref]?.selection ??
      const Selection(permissionMode: 'default');

  /// Whether allowing [id] is a safe auto-approval right now.
  bool canAutoApprove(SessionRef ref, InteractionId id) {
    final watch = watches[ref];
    if (watch == null ||
        !watch.attached ||
        watch.readOnly ||
        watch.ownershipUnknown ||
        watch.phase != ClaudeWatchPhase.live) {
      return false;
    }
    final open = watch.requests[id.value];
    if (open == null || open.requiresUserInteraction) return false;
    if (open.toolName == 'AskUserQuestion' || open.toolName == 'ExitPlanMode') {
      return false;
    }
    final request = interaction(ref, id);
    return request != null &&
        request.autoApprovable &&
        request.automaticChoice != null;
  }

  /// Starts following [ref]; each call needs one [unwatch].
  ///
  /// [directory] is the project directory used when a later send has to
  /// launch a run for a session that has none.
  /// [selection] is what the user last chose for it, for a session not
  /// watched yet; [relaunch] when a live run may not have it yet.
  void watch(
    SessionRef ref, {
    String? directory,
    String? title,
    Selection? selection,
    bool relaunch = false,
    SessionRef? parent,
  }) {
    if (closed) return;
    if (directory != null) {
      projectDirs[ref.nativeId] = directory;
    }
    final known = watches[ref];
    if (known != null) {
      known
        ..holds += 1
        ..parent ??= parent;
      observeListed(ref, title: title, directory: directory);
      // The watch may predate a foreign `claude` taking the session, as when
      // creating still holds it.
      scheduleOwnershipRefresh(ref, known);
      return;
    }
    store.open(ref);
    final watch = ClaudeWatch(ref, directory ?? projectDirs[ref.nativeId])
      ..listedTitle = title
      ..parent = parent
      ..readOnly = !isClaudeUuid(ref.nativeId)
      ..keptRelaunch = relaunch;
    if (selection != null) {
      watch.selection = claudeNormalizeSelection(selection);
    }
    watches[ref] = watch;
    watch.phase = ClaudeWatchPhase.reading;
    final future = hydrateSession(ref, watch);
    watch.hydrateFuture = future;
    unawaited(future);
  }

  void unwatch(SessionRef ref) {
    final watch = watches[ref];
    if (watch == null || --watch.holds > 0) return;
    _removeWatch(ref, watch);
  }

  void _removeWatch(SessionRef ref, ClaudeWatch watch) {
    if (!identical(watches[ref], watch)) return;
    watches.remove(ref);
    watch.attachGeneration++;
    watch.reconnectToken++;
    watch.resyncRequested = true;
    cancelStop(watch);
    failPendingControls(watch);
    final sub = watch.eventsSub;
    watch.eventsSub = null;
    if (sub != null) unawaited(sub.cancel());
    final attachment = watch.attachment;
    watch.attachment = null;
    watch.attached = false;
    if (attachment != null) unawaited(attachment.close());
    store.close(ref);
    dirty.remove(ref);
  }

  /// The session to read first whenever several have to be.
  void prioritize(SessionRef? ref) => first = ref;

  /// Reads [ref] again, whole.
  @override
  Future<void> refresh(SessionRef ref, {bool replace = false}) async {
    final watch = watches[ref];
    if (watch == null || closed) return;
    final future = hydrateSession(ref, watch);
    watch.hydrateFuture = future;
    await future;
  }

  /// Reopens a follower from its last completed line after an app wake.
  Future<void> reattach(SessionRef ref) async {
    final watch = watches[ref];
    if (watch == null || closed || watch.phase == ClaudeWatchPhase.reading) {
      return;
    }
    final run = watch.run;
    if (run == null || watch.phase == ClaudeWatchPhase.failed) {
      await refresh(ref);
      return;
    }
    final wasAttached = watch.attached;
    await refreshOwnershipFor(ref, watch);
    if (!isCurrentWatch(ref, watch) || watch.run != run) return;
    if (watch.readOnly) return;
    if ((!wasAttached && watch.attached) ||
        (watch.ownershipUnknown && watch.attached)) {
      return;
    }
    await detach(ref, watch);
    if (!isCurrentWatch(ref, watch) || watch.run != run) return;
    await startFollower(ref, watch, run, cursor: watch.cursor);
  }

  /// Applies what an action's own answer already tells, at this point of the
  /// stream.
  void apply(SessionRef ref, SessionEvent Function(EventMeta meta) event) {
    final watch = watches[ref];
    if (watch == null || closed) return;
    reduceEvent(ref, event(meta(ref, 'answer')));
    mark(ref);
  }

  bool canLoadOlder(SessionRef ref) {
    final watch = watches[ref];
    final state = store.peek(ref);
    return watch != null &&
        state != null &&
        watch.phase == ClaudeWatchPhase.live &&
        !watch.loadingOlder &&
        state.nextHistoryCursor != null &&
        state.timeline.length < state.limits.maxItems;
  }

  bool isLoadingOlder(SessionRef ref) => watches[ref]?.loadingOlder ?? false;

  /// Puts the page before the oldest row in front of it.
  Future<void> loadOlder(SessionRef ref) async {
    if (!canLoadOlder(ref)) return;
    final watch = watches[ref]!;
    final cursor = store.peek(ref)!.nextHistoryCursor!;
    final readStart = nextPosition();
    final startedAt = now();
    watch.loadingOlder = true;
    mark(ref);
    try {
      final page = await history.older(ref.nativeId, cursor);
      if (closed || !isCurrentWatch(ref, watch)) return;
      final state = store.peek(ref);
      if (state == null) return;
      final boundary = SnapshotBoundary(
        owner: SessionOwner(ref),
        hydrationGeneration: state.hydrationGeneration,
        readStart: readStart,
        readStartedAt: startedAt,
        source: sourceFor(ref, 'history.older'),
        authority: const OpenValue.known(SnapshotAuthority.authoritative),
      );
      store.applySnapshot(
        ref,
        SessionSnapshot(
          ref: ref,
          hydrationGeneration: state.hydrationGeneration,
          timeline: SnapshotCollection(
            values: page.items,
            boundary: boundary,
            complete: false,
          ),
          nextHistoryCursor: page.olderCursor,
          hasMoreHistory: page.olderCursor != null,
        ),
      );
      mark(ref);
    } finally {
      watch.loadingOlder = false;
      mark(ref);
    }
  }

  Future<void> close() async {
    if (closed) return;
    closed = true;
    _ownershipTimer?.cancel();
    _runTimer?.cancel();
    _sweepTimer?.cancel();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    final closing = watches.values.toList();
    watches.clear();
    for (final watch in closing) {
      watch.attachGeneration++;
      watch.reconnectToken++;
      watch.resyncRequested = true;
      cancelStop(watch);
      failPendingControls(watch);
      final sub = watch.eventsSub;
      watch.eventsSub = null;
      if (sub != null) {
        try {
          await sub.cancel();
        } on Object {
          // Already done.
        }
      }
      final attachment = watch.attachment;
      watch.attachment = null;
      watch.attached = false;
      if (attachment != null) {
        try {
          await attachment.close();
        } on Object {
          // Already closed.
        }
      }
    }
    store.clear();
    await _changed.close();
    await lists.close();
  }

  // --- creation and mutations ----------------------------------------------

  /// Creates a new session in [project] and launches its first run there.
  Future<ClaudeCreateResult> create({
    required ProjectRef project,
    Selection? selection,
    ClaudeInitialize? catalog,
    CommandId? id,
    String? title,
  }) async {
    final commandId = id ?? CommandId(claudeNewId());
    final sessionId = claudeNewId();
    final ref = SessionRef(harness.host, harness.harness, sessionId);
    if (closed) {
      return ClaudeCreateResult(
        ref: ref,
        receipt: claudeUnavailable(commandId, ref, 'session.create', 'closed'),
      );
    }
    final launchSelection = selection ?? const Selection();
    final chosen = claudeWithSelection(
      launchSelection,
      permissionMode:
          launchSelection.permissionMode ??
          claudeDefaultPermissionMode(launchSelection, catalog ?? lastCatalog),
    );
    final invalid = claudeValidateLaunchSelection(chosen);
    if (invalid != null) {
      return ClaudeCreateResult(
        ref: ref,
        receipt: claudeRejected(commandId, ref, 'invalidSelection', invalid),
      );
    }
    final skips = skipPermissions?.call(ref) ?? false;
    final ClaudeRun run;
    String? dir;
    try {
      dir = await resolveLaunchDirectory(project.canonicalDirectory);
    } on Object {
      dir = null;
    }
    if (dir == null || closed) {
      return ClaudeCreateResult(
        ref: ref,
        receipt: claudeUnavailable(
          commandId,
          ref,
          'session.create',
          closed ? 'closed' : 'projectDirectoryUnavailable',
        ),
      );
    }
    projectDirs[sessionId] = dir;
    try {
      run = await runs.launch(
        claudePath: claudePath,
        sessionId: sessionId,
        runId: claudeNewId(),
        resume: false,
        permissionMode: chosen.permissionMode ?? 'default',
        skipPermissions: skips,
        model: claudeLaunchModel(chosen.modelId),
        effort: chosen.effort,
        agent: chosen.agentId,
        projectDir: dir,
      );
    } on Object catch (error) {
      return ClaudeCreateResult(
        ref: ref,
        receipt: claudeRejected(commandId, ref, 'launchFailed', '$error'),
      );
    }
    if (closed) {
      // The conversation exists: report its minted ref so the caller adopts
      // it on reopen instead of creating another one.
      return ClaudeCreateResult(
        ref: ref,
        receipt: claudeUncertain(commandId, ref, 'closed'),
      );
    }
    final watch = ClaudeWatch(ref, dir)
      ..title = title
      ..selection = chosen
      ..run = run
      ..runPid = run.pid;
    noteLaunch(ref, watch, run, chosen.permissionMode, skip: skips);
    watches[ref] = watch;
    store.open(ref);
    watch.phase = ClaudeWatchPhase.reading;
    final future = hydrateSession(ref, watch, firstRun: true);
    watch.hydrateFuture = future;
    unawaited(future);
    lists.add(ClaudeListChange.sessions);
    lists.add(ClaudeListChange.runs);
    return ClaudeCreateResult(
      ref: ref,
      receipt: claudeAccepted(commandId, ref, nativeRef: sessionId),
      project: ProjectRef(project.host, dir),
    );
  }

  Future<void> finishCreating(SessionRef ref) async {
    final watch = watches[ref];
    if (watch == null) return;
    await watch.hydrateFuture;
    if (!isCurrentWatch(ref, watch) || watch.catalog != null) return;
    await watch.attachment?.initialized.timeout(
      const Duration(seconds: 5),
      onTimeout: () => null,
    );
  }

  Future<ClaudeMutationOutcome> rename(SessionRef ref, String title) async {
    if (closed || ref.harnessRef != harness) {
      return ClaudeMutationOutcome.refused;
    }
    final mutations = ClaudeSessionMutations(
      runs: runs,
      claudePath: claudePath,
    );
    final outcome = await mutations.rename(ref.nativeId, title);
    if (outcome == ClaudeMutationOutcome.applied && !closed) {
      final watch = watches[ref];
      if (watch != null) {
        watch.title = title.trim();
        watch.listedTitle = watch.title;
        final owner = watch.ownership;
        if (owner != null) {
          apply(
            ref,
            (meta) => SessionInfoChanged(
              meta: meta,
              info: sessionInfo(ref, watch, owner),
            ),
          );
        }
      }
      lists.add(ClaudeListChange.sessions);
    }
    return outcome;
  }

  Future<ClaudeMutationOutcome> delete(SessionRef ref) async {
    if (closed || ref.harnessRef != harness) {
      return ClaudeMutationOutcome.refused;
    }
    final mutations = ClaudeSessionMutations(
      runs: runs,
      claudePath: claudePath,
    );
    final outcome = await mutations.delete(ref.nativeId);
    if (outcome == ClaudeMutationOutcome.applied) {
      projectDirs.remove(ref.nativeId);
      final watch = watches[ref];
      if (watch != null) _removeWatch(ref, watch);
      if (!closed) lists.add(ClaudeListChange.sessions);
    }
    return outcome;
  }

  Future<CommandReceipt> stopTask(SessionRef ref, CommandId id, WorkId task) =>
      _workControl(ref, id, 'stop_task', {'task_id': task.value}, task: task);

  Future<CommandReceipt> rewindFiles(
    SessionRef ref,
    CommandId id,
    ItemId checkpoint,
  ) {
    if (!isClaudeUuid(checkpoint.value)) {
      return Future.value(
        claudeUnavailable(id, ref, 'rewind_files', 'invalidCheckpoint'),
      );
    }
    return _workControl(ref, id, 'rewind_files', {
      'user_message_id': checkpoint.value,
    });
  }

  Future<CommandReceipt> _workControl(
    SessionRef ref,
    CommandId id,
    String subtype,
    ClaudeJson params, {
    WorkId? task,
  }) async {
    final watch = watches[ref];
    if (watch == null || closed || watch.readOnly || !watch.attached) {
      return claudeUnavailable(id, ref, subtype, 'runUnavailable');
    }
    final run = await attachedRunOrNull(ref, watch);
    if (run == null || !isCurrentWatch(ref, watch) || watch.run != run) {
      return claudeUnavailable(id, ref, subtype, 'runUnavailable');
    }
    final state = store.peek(ref);
    if (task != null) {
      if (!(state?.work.any(
            (item) => item.id == task && item.canStop == true,
          ) ??
          false)) {
        return claudeUnavailable(id, ref, subtype, 'taskNotRunning');
      }
    } else if (state?.execution?.kind.known != ExecutionKind.idle ||
        state!.pending.isNotEmpty ||
        state.work.any(
          (item) => switch (item.status.known) {
            WorkStatus.queued ||
            WorkStatus.running ||
            WorkStatus.waiting => true,
            _ => false,
          },
        )) {
      return claudeUnavailable(id, ref, subtype, 'sessionBusy');
    }
    return controlRequest(ref, watch, run, id, subtype, params, retry: false);
  }

  /// Sends a user prompt. The message UUID derives from [id], so a retry of
  /// the same command is the same message.
  Future<CommandReceipt> send(
    SessionRef ref,
    CommandId id, {
    String text = '',
    Iterable<ClaudeImage> images = const [],
    ClaudePriority? priority,
  }) async {
    final watch = watches[ref];
    if (watch == null || closed) {
      return claudeUnavailable(id, ref, 'session.send', 'notWatched');
    }
    await waitHydrated(ref, watch);
    if (!isCurrentWatch(ref, watch) || watch.readOnly) {
      return claudeUnavailable(id, ref, 'session.send', 'ownershipUnavailable');
    }
    if (watch.phase == ClaudeWatchPhase.reading || watch.resyncing) {
      return claudeUnavailable(id, ref, 'session.send', 'runUnavailable');
    }
    if (watch.ownershipUnknown) {
      if (!claudeAttachedOwnRun(watch)) {
        return claudeUnavailable(
          id,
          ref,
          'session.send',
          'ownershipUnavailable',
        );
      }
      await refreshOwnershipFor(ref, watch);
      if (!isCurrentWatch(ref, watch) ||
          watch.readOnly ||
          watch.ownershipUnknown) {
        return claudeUnavailable(
          id,
          ref,
          'session.send',
          'ownershipUnavailable',
        );
      }
    }
    final invalid = claudeValidateLaunchSelection(watch.selection);
    if (invalid != null) {
      return claudeRejected(id, ref, 'invalidSelection', invalid);
    }
    final uuid = claudeMessageUuid(id);
    final goal = claudeGoalObjective(text);
    final line = userLine(
      uuid,
      text,
      sessionId: ref.nativeId,
      images: images,
      priority: priority,
    );
    final ClaudeRun? run;
    try {
      run = await ensureRun(ref, watch);
    } on Object catch (error) {
      return claudeRejected(id, ref, 'launchFailed', '$error');
    }
    if (!isCurrentWatch(ref, watch) ||
        watch.readOnly ||
        watch.ownershipUnknown) {
      return claudeUnavailable(id, ref, 'session.send', 'ownershipUnavailable');
    }
    if (run != null && !await settlePermissions(ref)) {
      return claudeUnavailable(id, ref, 'session.send', 'permissionsUnsettled');
    }
    if (run == null || watch.run != run) {
      final refusal = watch.launchRefusal;
      watch.launchRefusal = null;
      return claudeUnavailable(
        id,
        ref,
        'session.send',
        refusal ?? 'runUnavailable',
      );
    }
    if (cutOwed(ref, run)) {
      return claudeUnavailable(id, ref, 'session.send', 'sessionBusy');
    }
    final cut = beginCut(ref);
    rememberInput(watch, line);
    if (goal != null) beginGoalSend(ref, watch, uuid);
    CommandReceipt? receipt;
    try {
      final outcome = await sendWithReconcile(ref, watch, run, uuid, line);
      if (outcome == ClaudeSendOutcome.written) endCut(ref, cut);
      receipt = claudeSendReceipt(id, ref, outcome, nativeRef: uuid);
      if (goal != null) finishGoalSend(ref, watch, uuid, goal, receipt);
      return receipt;
    } finally {
      if (goal != null && receipt == null) forgetGoalSend(watch, uuid);
    }
  }

  /// Requests the current turn to stop. The run stays alive.
  Future<CommandReceipt> interrupt(SessionRef ref, CommandId id) async {
    final watch = watches[ref];
    if (watch == null || closed) {
      return claudeUnavailable(id, ref, 'session.interrupt', 'notWatched');
    }
    if (watch.readOnly ||
        (watch.ownershipUnknown && !claudeAttachedOwnRun(watch))) {
      return claudeUnavailable(
        id,
        ref,
        'session.interrupt',
        'ownershipUnavailable',
      );
    }
    final run = await attachedRunOrNull(ref, watch);
    if (run == null) {
      return claudeUnavailable(id, ref, 'session.interrupt', 'runUnavailable');
    }
    final requestId = claudeNewId();
    final line = controlLine(requestId, 'interrupt');
    final state = store.peek(ref)?.execution;
    // Mark the stop before the line goes out: frames answering it may arrive
    // before the writer reports its exit status.
    watch.stopRequested = true;
    watch.emissionsSinceStop = 0;
    watch.systemInitsSinceStop = 0;
    watch.resendInterruptAfterInit = false;
    watch.resendInterruptUsed = false;
    watch.stopTimer?.cancel();
    final outcome = await writeWithRetry(run, line);
    if (outcome != ClaudeSendOutcome.written) {
      watch.stopRequested = false;
      cancelStop(watch);
      return claudeSendReceipt(id, ref, outcome, nativeRef: requestId);
    }
    if (watch.stopRequested && !closed) {
      watch.stopTimer = Timer(stopRequestTimeout, () {
        unawaited(onStopTimeout(ref, watch));
      });
      reduceEvent(
        ref,
        ExecutionChanged(
          meta: meta(ref, 'interrupt'),
          state: ExecutionState(
            kind: const OpenValue.known(ExecutionKind.interrupting),
            lastOutcome: state?.lastOutcome,
          ),
        ),
      );
      lists.add(ClaudeListChange.activity);
      mark(ref);
    }
    return claudeAccepted(id, ref, nativeRef: requestId);
  }

  /// Ends the run with SIGTERM through the stop script (all three ids match).
  Future<CommandReceipt> stopRun(SessionRef ref, CommandId id) async {
    final watch = watches[ref];
    if (watch != null &&
        (watch.readOnly ||
            (watch.ownershipUnknown && !claudeAttachedOwnRun(watch)))) {
      return claudeUnavailable(id, ref, 'session.stop', 'ownershipUnavailable');
    }
    ClaudeRun? run = watch?.run;
    if (run == null) {
      try {
        final infos = await runs.listRuns();
        final info = claudeFindLiveRunInfo(ref, infos);
        if (info != null) {
          run = await runs.open(sessionId: ref.nativeId, runId: info.runId);
        }
      } on Object {
        run = null;
      }
    }
    if (run == null) {
      return claudeUnavailable(id, ref, 'session.stop', 'runUnavailable');
    }
    final ClaudeStopResult result;
    try {
      result = await run.stop(sessionId: ref.nativeId);
    } on Object catch (error) {
      return claudeRejected(id, ref, 'stopFailed', '$error');
    }
    if (!result.stopped) {
      return claudeUnavailable(
        id,
        ref,
        'session.stop',
        result.reason ?? 'not-stopped',
      );
    }
    await waitDead(run);
    if (watch != null &&
        isCurrentWatch(ref, watch) &&
        watch.run?.runId == run.runId) {
      await markRunEnded(ref, watch, reason: 'stopped');
    }
    return claudeAccepted(id, ref, nativeRef: run.runId);
  }

  /// Answers an open permission, question or plan request.
  Future<CommandReceipt> answer(
    SessionRef ref,
    InteractionId id,
    InteractionResponse? response, {
    CommandId? command,
    bool Function()? isCurrent,
  }) async {
    final commandId = command ?? CommandId(claudeNewId());
    final watch = watches[ref];
    if (watch == null || closed) {
      return claudeUnavailable(
        commandId,
        ref,
        'interaction.answer',
        'notWatched',
      );
    }
    if (watch.readOnly ||
        (watch.ownershipUnknown && !claudeAttachedOwnRun(watch))) {
      return claudeUnavailable(
        commandId,
        ref,
        'interaction.answer',
        'ownershipUnavailable',
      );
    }
    final open = watch.requests[id.value];
    if (open == null) {
      if (watch.resolved.contains(id.value)) {
        return claudeRejected(
          commandId,
          ref,
          'AlreadyAnswered',
          'This request was already answered',
        );
      }
      return claudeUnavailable(
        commandId,
        ref,
        'interaction.answer',
        'requestNotFound',
      );
    }
    final line = claudeAnswerLine(open, response);
    if (line == null) {
      return claudeRejected(
        commandId,
        ref,
        'UnsupportedResponse',
        'The response does not fit this request',
      );
    }
    final run = await attachedRunOrNull(ref, watch);
    if (run == null) {
      return claudeUnavailable(
        commandId,
        ref,
        'interaction.answer',
        'runUnavailable',
      );
    }
    if (isCurrent?.call() == false) {
      return claudeUnavailable(
        commandId,
        ref,
        'interaction.answer',
        'notWatched',
      );
    }
    var outcome = await run.sendAnswer(open.requestId, line);
    var attempts = 0;
    while (outcome == ClaudeSendOutcome.uncertain && attempts < 3) {
      attempts++;
      await Future<void>.delayed(uncertainRetryDelay);
      if (closed || !isCurrentWatch(ref, watch) || isCurrent?.call() == false) {
        break;
      }
      outcome = await run.sendAnswer(open.requestId, line);
    }
    switch (outcome) {
      case ClaudeSendOutcome.written:
        if (response case ApprovalResponse(:final choiceId)) {
          if (claudeGrantsMode(open, choiceId)) watch.native.granted = true;
        }
        return claudeAccepted(commandId, ref, nativeRef: open.requestId);
      case ClaudeSendOutcome.alreadyAnswered:
        resolveElsewhere(ref, watch, open, response);
        return claudeRejected(
          commandId,
          ref,
          'AlreadyAnswered',
          'Another client answered this request first',
        );
      case ClaudeSendOutcome.dead:
        return claudeUnavailable(
          commandId,
          ref,
          'interaction.answer',
          'runDead',
        );
      case ClaudeSendOutcome.rejected:
        return claudeRejected(
          commandId,
          ref,
          'writeRejected',
          'The answer was refused',
        );
      case ClaudeSendOutcome.uncertain:
        return claudeUncertain(commandId, ref, 'channelDropped');
    }
  }

  /// Answers every ordinary request that `Allow all` may answer, only while a
  /// client is attached. Forms and `requires_user_interaction` requests are
  /// never auto-approved.
  Future<List<CommandReceipt>> allowAll(
    SessionRef ref, {
    required bool clientAttached,
  }) async {
    final watch = watches[ref];
    if (watch == null ||
        !clientAttached ||
        !watch.attached ||
        watch.readOnly ||
        watch.ownershipUnknown ||
        closed) {
      return const [];
    }
    final receipts = <CommandReceipt>[];
    final open = [
      for (final request
          in store.peek(ref)?.interactions ?? const <InteractionRequest>[])
        if (canAutoApprove(ref, request.id)) request,
    ];
    for (final request in open) {
      final choice = request.automaticChoice;
      if (choice == null) continue;
      receipts.add(
        await answer(
          ref,
          request.id,
          ApprovalResponse(choice.id),
          command: CommandId('auto_${request.id.value}'),
        ),
      );
    }
    return receipts;
  }

  /// Sets the permission mode: through `set_permission_mode` when a run is
  /// attached, or stored for the next launch.
  Future<CommandReceipt> setPermissionMode(
    SessionRef ref,
    String mode,
    CommandId id,
  ) async {
    final watch = watches[ref];
    if (watch == null || closed) {
      return claudeUnavailable(id, ref, 'session.mode', 'notWatched');
    }
    if (watch.readOnly || watch.ownershipUnknown) {
      return claudeUnavailable(id, ref, 'session.mode', 'ownershipUnavailable');
    }
    if (!claudeLaunchModes.contains(mode)) {
      return claudeRejected(
        id,
        ref,
        'invalidPermissionMode',
        'The permission mode is not offered',
      );
    }
    final attached = await attachedRunOrNull(ref, watch);
    if (attached == null) {
      updateSelection(ref, watch, permissionMode: mode);
      return claudeAccepted(id, ref);
    }
    if (mode == 'auto' &&
        !claudeModelSupportsAuto(watch.selection, catalogOf(watch))) {
      return claudeRejected(
        id,
        ref,
        'autoModeUnsupported',
        'The current model does not support auto mode',
      );
    }
    final receipt = await applyPermissionMode(ref, watch, attached, mode, id);
    if (receipt.state.known == ReceiptState.accepted) {
      updateSelection(ref, watch, permissionMode: mode);
    }
    return receipt;
  }

  /// Sets the model: through `set_model` when a run is attached, or stored
  /// for the next launch.
  Future<CommandReceipt> setModel(
    SessionRef ref,
    String model,
    CommandId id,
  ) async {
    final watch = watches[ref];
    if (watch == null || closed) {
      return claudeUnavailable(id, ref, 'session.model', 'notWatched');
    }
    if (watch.readOnly || watch.ownershipUnknown) {
      return claudeUnavailable(
        id,
        ref,
        'session.model',
        'ownershipUnavailable',
      );
    }
    final catalog = catalogOf(watch);
    final offered = catalog == null || catalog.models.isEmpty
        ? claudeModelOffered(model)
        : catalog.models.any((entry) => entry.value == model);
    if (!offered) {
      return claudeRejected(
        id,
        ref,
        'invalidModel',
        'The model is not offered',
      );
    }
    final attached = await attachedRunOrNull(ref, watch);
    if (attached == null) {
      updateSelection(ref, watch, modelId: model);
      return claudeAccepted(id, ref);
    }
    final receipt = await controlRequest(
      ref,
      watch,
      attached,
      id,
      'set_model',
      {'model': model},
    );
    if (receipt.state.known == ReceiptState.accepted) {
      updateSelection(ref, watch, modelId: model);
    }
    return receipt;
  }

  /// Sets the effort: on the live run when it can take it, else for the next
  /// launch, and an idle live run relaunches on the next send.
  Future<CommandReceipt> setEffort(
    SessionRef ref,
    String? effort,
    CommandId id,
  ) async {
    final watch = watches[ref];
    if (watch == null || closed) {
      return claudeUnavailable(id, ref, 'session.effort', 'notWatched');
    }
    if (watch.readOnly || watch.ownershipUnknown) {
      return claudeUnavailable(
        id,
        ref,
        'session.effort',
        'ownershipUnavailable',
      );
    }
    if (effort != null &&
        !claudeEffortOffered(watch.selection, catalogOf(watch), effort)) {
      return claudeRejected(
        id,
        ref,
        'invalidEffort',
        'The effort level is not offered',
      );
    }
    if (effort != watch.selection.effort) {
      updateSelection(ref, watch, effort: effort, clearEffort: effort == null);
      await settleEffort(ref, watch, effort);
    }
    return claudeAccepted(id, ref);
  }

  /// Sets the agent for the next launch; an idle live run relaunches on the
  /// next send.
  Future<CommandReceipt> setAgent(
    SessionRef ref,
    String agent,
    CommandId id,
  ) async {
    final watch = watches[ref];
    if (watch == null || closed) {
      return claudeUnavailable(id, ref, 'session.agent', 'notWatched');
    }
    if (watch.readOnly || watch.ownershipUnknown) {
      return claudeUnavailable(
        id,
        ref,
        'session.agent',
        'ownershipUnavailable',
      );
    }
    if (!claudeAgentOffered(catalogOf(watch), agent)) {
      return claudeRejected(
        id,
        ref,
        'invalidAgent',
        'The agent is not offered',
      );
    }
    updateSelection(ref, watch, agentId: agent);
    _markRelaunch(watch);
    return claudeAccepted(id, ref);
  }

  /// Applies a canonical selection change through the fitting mutations.
  Future<CommandReceipt> select(
    SessionRef ref,
    SelectionChange change,
    CommandId id,
  ) async {
    final now = selection(ref);
    final next = change.selection;
    CommandReceipt last = claudeAccepted(id, ref);
    if (next.permissionMode != null &&
        next.permissionMode != now.permissionMode) {
      last = await setPermissionMode(ref, next.permissionMode!, id);
      if (last.state.known != ReceiptState.accepted) return last;
    }
    if (next.modelId != null && next.modelId != now.modelId) {
      last = await setModel(ref, next.modelId!, id);
      if (last.state.known != ReceiptState.accepted) return last;
    }
    if (next.effort != null && next.effort != now.effort) {
      last = await setEffort(ref, next.effort!, id);
      if (last.state.known != ReceiptState.accepted) return last;
    }
    if (next.agentId != null && next.agentId != now.agentId) {
      last = await setAgent(ref, next.agentId!, id);
      if (last.state.known != ReceiptState.accepted) return last;
    }
    return last;
  }

  /// Reads the owners again; returns true when [ref] is read-only.
  Future<bool> refreshOwnership(SessionRef ref) async {
    final watch = watches[ref];
    if (watch == null || closed) return false;
    return refreshOwnershipFor(ref, watch);
  }

  /// Stops idle runs that are unwatched and old, or whose log passed the
  /// rotation size, and prunes dead run directories older than 7 days.
  Future<ClaudeSweepResult> sweepIdleRuns() async {
    if (closed) {
      return const ClaudeSweepResult(stoppedRunIds: [], pruned: []);
    }
    final infos = await runs.listRuns();
    final watchedIds = {
      for (final entry in watches.entries) entry.key.nativeId,
    };
    final stopped = <String>[];
    for (final info in infos) {
      if (!info.alive) continue;
      final isWatched = watchedIds.contains(info.sessionId);
      final rotate = info.outSize > rotateOutBytes;
      var old = false;
      if (!isWatched) {
        old = await runs.isOlderThan(info.dir, idleUnwatchedLimit);
      }
      if (!rotate && !old) continue;
      final tailText = await runs.tail(info.dir);
      if (!claudeIsIdleTail(tailText, info.outSize, idleTailBytes)) continue;
      final ClaudeRun run;
      try {
        run = await runs.open(sessionId: info.sessionId, runId: info.runId);
      } on Object {
        continue;
      }
      final result = await run.stop(sessionId: info.sessionId);
      if (!result.stopped) continue;
      await waitDead(run);
      stopped.add(info.runId);
      lists.add(ClaudeListChange.runs);
      final ref = SessionRef(harness.host, harness.harness, info.sessionId);
      final watch = watches[ref];
      if (watch != null &&
          isCurrentWatch(ref, watch) &&
          watch.run?.runId == info.runId) {
        await markRunEnded(
          ref,
          watch,
          reason: rotate ? 'rotated' : 'unwatched-idle',
        );
      }
    }
    var pruned = const <String>[];
    try {
      pruned = await runs.prune();
    } on Object {
      pruned = const [];
    }
    return ClaudeSweepResult(stoppedRunIds: stopped, pruned: pruned);
  }

  // --- hydration and following ---------------------------------------------

  @override
  bool isCurrentWatch(SessionRef ref, ClaudeWatch watch) =>
      !closed && identical(watches[ref], watch);

  @override
  Future<CommandReceipt> controlRequest(
    SessionRef ref,
    ClaudeWatch watch,
    ClaudeRun run,
    CommandId id,
    String subtype,
    ClaudeJson params, {
    bool retry = true,
  }) async {
    final requestId = claudeNewId();
    final completer = Completer<ControlAnswer?>();
    watch.pendingControls[requestId] = completer;
    final line = controlLine(requestId, subtype, params);
    final outcome = retry
        ? await writeWithRetry(run, line)
        : await run.sendLine(line);
    if (outcome != ClaudeSendOutcome.written) {
      watch.pendingControls.remove(requestId);
      return claudeSendReceipt(id, ref, outcome, nativeRef: requestId);
    }
    ControlAnswer? answer;
    try {
      answer = await completer.future.timeout(controlAnswerTimeout);
    } on TimeoutException {
      answer = null;
    }
    watch.pendingControls.remove(requestId);
    if (answer == null) {
      return claudeUncertain(id, ref, 'noControlAnswer');
    }
    if (!answer.success) {
      return claudeRejected(
        id,
        ref,
        answer.errorCode ?? 'controlRefused',
        answer.error ?? 'The control request was refused',
      );
    }
    if (subtype == 'rewind_files' && answer.body['canRewind'] != true) {
      return claudeUnavailable(id, ref, subtype, 'checkpointUnavailable');
    }
    return claudeAccepted(id, ref, nativeRef: requestId);
  }

  @override
  List<SessionRef> orderedWatches() {
    final preferred = first;
    return [
      if (preferred != null && watches.containsKey(preferred)) preferred,
      ...watches.keys.where((ref) => ref != preferred),
    ];
  }

  // --- helpers --------------------------------------------------------------

  @override
  void rememberInput(ClaudeWatch watch, String line) {
    final frame = ClaudeFrame.parse(line);
    if (frame is UserMessage) watch.events.rememberInput(frame);
  }

  @override
  void updateSelection(
    SessionRef ref,
    ClaudeWatch watch, {
    String? permissionMode,
    String? modelId,
    String? effort,
    bool clearEffort = false,
    String? agentId,
  }) {
    final now = watch.selection;
    final next = claudeWithSelection(
      now,
      permissionMode: permissionMode,
      modelId: modelId,
      effort: effort,
      clearEffort: clearEffort,
      agentId: agentId,
    );
    if (claudeSameSelection(now, next)) return;
    watch.selection = next;
    if (store.peek(ref) == null) return;
    reduceEvent(
      ref,
      SelectionChanged(meta: meta(ref, 'selection'), selection: next),
    );
    mark(ref);
  }

  void _markRelaunch(ClaudeWatch watch) {
    if (watch.run != null) {
      watch.relaunchPending = true;
      watch.diedNeedsResync = false;
    }
  }

  @override
  void failPendingControls(ClaudeWatch watch) {
    for (final completer in watch.pendingControls.values) {
      if (!completer.isCompleted) completer.complete(null);
    }
    watch.pendingControls.clear();
  }

  @override
  DateTime now() => clock();

  @override
  StreamPosition nextPosition() =>
      StreamPosition(id: 'claude', epoch: 'claude', seq: BigInt.from(++seq));

  @override
  EventMeta meta(SessionRef ref, String nativeType) => EventMeta(
    owner: SessionOwner(ref),
    position: nextPosition(),
    receivedAt: now(),
    source: sourceFor(ref, nativeType),
  );

  @override
  SourceProvenance sourceFor(SessionRef ref, String nativeType) =>
      SourceProvenance(
        harness: harness,
        version: versionValue,
        nativeType: nativeType,
      );

  @override
  void reduceEvent(SessionRef ref, SessionEvent event) {
    if (store.peek(ref) != null) store.apply(ref, event);
    noteArrived(ref, event);
  }

  @override
  void mark(SessionRef ref) {
    if (closed) return;
    if (dirty.isEmpty) Timer.run(_flush);
    dirty.add(ref);
  }

  void _flush() {
    final refs = dirty.toList();
    dirty.clear();
    if (closed) return;
    for (final ref in refs) {
      if (watches.containsKey(ref)) _changed.add(ref);
    }
  }
}

final class ClaudeWatch {
  ClaudeWatch(this.ref, this.directory)
    : selection = const Selection(permissionMode: 'default');

  final SessionRef ref;
  String? directory;
  String? systemCwd;
  int holds = 1;
  ClaudeWatchPhase phase = ClaudeWatchPhase.reading;
  DateTime? syncedAt;
  int generation = 0;
  ClaudeInitialize? catalog;
  Selection selection;
  String? title;

  /// The newest known title: the transcript's or list's, a rename, or an
  /// external owner's name, shown over the watch's earlier title.
  String? listedTitle;
  int observation = 0;
  ClaudeExternalOwner? externalOwner;
  OwnershipInfo? ownership;
  bool readOnly = false;
  bool ownershipUnknown = false;
  ClaudeRun? run;
  int? runPid;
  ClaudeEvents? _events;
  ClaudeEvents get events => _events!;
  set events(ClaudeEvents next) => _events = next..followOutputs(_events);
  String? taskOutput(String id) => _events?.taskOutput(id);
  ClaudeAttachment? attachment;
  StreamSubscription<ClaudeAttachmentEvent>? eventsSub;
  int attachGeneration = 0;
  ClaudeCursor? cursor;
  int? catchupBoundary;
  bool attached = false;
  bool resyncRequested = false;
  bool resyncing = false;
  bool reattachPending = false;
  int reconnectToken = 0;
  bool loadingOlder = false;
  Future<void>? hydrateFuture;
  Timer? stopTimer;
  bool stopRequested = false;
  bool resendInterruptAfterInit = false;
  bool resendInterruptUsed = false;
  int emissionsSinceStop = 0;
  int systemInitsSinceStop = 0;
  bool relaunchPending = false;

  /// The live run may not work with the chosen effort: a relaunch gives it.
  bool effortOwed = false;

  /// The last change of effort still being applied.
  Future<void> effortTurn = Future.value();
  bool keptRelaunch = false;
  final native = ClaudeNativeMode();

  /// The conversation or sub-agent that started this one, itself a sub-agent.
  SessionRef? parent;
  bool get isSubagent => !isClaudeUuid(ref.nativeId);
  bool diedNeedsResync = false;
  String? launchRefusal;
  Future<void>? pendingContextUsage;
  bool ownershipRefreshing = false;
  bool ownershipRefreshAgain = false;

  /// Owner reads claim [ownerEpoch] when they start; one older than the
  /// newest applied ([appliedOwnerEpoch]) leaves the state as it is.
  int ownerEpoch = 0;
  int appliedOwnerEpoch = 0;

  /// Bumped when a launch, an adoption or an end changes the run: listings
  /// begun before then predate it.
  int runEpoch = 0;

  /// The launch in progress, shared by concurrent sends.
  Future<ClaudeRun?>? launch;

  /// While the launch script runs, owner listings may show our new process as
  /// foreign or miss it: they are dropped, and the launch reads again.
  bool launching = false;
  bool ownerReadDropped = false;
  bool ownerSeenInLaunch = false;
  final requests = <String, PermissionRequest>{};
  final resolved = <String>{};

  /// Requests the app does not know, until they are refused.
  final refusals = <String>{};
  bool refusing = false;
  final pendingControls = <String, Completer<ControlAnswer?>>{};
  final pendingGoals = <String>{};
  final optimisticGoals = <String, SessionGoal>{};
  final seenGoals = <String, bool>{};
  bool goalRefreshWithheld = false;
}
