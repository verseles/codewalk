import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../../shared/sessions/command_ids.dart';
import '../../../shared/sessions/permission_mode.dart';
import '../../../shared/sessions/session_actions.dart';
import '../../../shared/sessions/session_attachments.dart';
import '../../../shared/sessions/session_catalog_changes.dart';
import '../../../shared/sessions/session_live_source.dart';
import '../../../shared/sessions/session_permission_reply.dart';
import '../../../shared/sessions/session_selection.dart';
import '../../../shared/sessions/session_stop.dart';
import '../../storage/payload_store.dart';
import '../../storage/storage_support.dart';
import 'claude_attachments.dart';
import 'claude_choices.dart';
import 'claude_files.dart';
import 'claude_live_data.dart';
import 'claude_live_handle.dart';
import 'claude_models.dart';
import 'claude_outbox.dart';
import 'claude_project_files.dart';
import 'claude_servers.dart';
import 'claude_support.dart';
import 'claude_terminal.dart';
import 'claude_workspace.dart';

/// One server's shared watches, policy and mutation fences.
final class ClaudeSlot {
  ClaudeSlot({
    required this.lease,
    required this.profile,
    required this.credential,
    required this.files,
    required this.current,
    required this.onIdle,
    required this.permissionModes,
    required this.payloads,
    required this.queue,
    required this.now,
    this.blobs,
    this.workspace = const ClaudeWorkspaceHooks(),
  });

  final ClaudeLease lease;
  final EndpointProfile profile;
  final EndpointCredential credential;
  final ClaudeFilesOpener files;
  final bool Function() current;
  final void Function() onIdle;
  final PermissionModePolicy? permissionModes;
  final PayloadStore? payloads;
  final KeySerialExecutor queue;
  final DateTime Function() now;
  final AttachmentBlobRepository? blobs;
  final ClaudeWorkspaceHooks workspace;
  ClaudeServer get server => lease.server;
  ClaudeLiveData get data => server.data;

  late final ClaudeSessions sessions;
  late final ClaudeAttachments attachments = claudeAttachmentsFor(
    server,
    blobs: blobs,
    usable: () => !closed && _current,
    openUploads: workspace.uploads,
  );
  late final ClaudeTerminals terminals = claudeTerminalsFor(
    server,
    open: workspace.pty,
  );
  ClaudeOutbox? outbox;
  bool _started = false;
  bool closed = false;
  int opening = 0;
  final handles = <ClaudeLiveHandle>{};
  final _feeds = <_ClaudeFeed>{};
  final _subscriptions = <StreamSubscription<Object?>>[];
  final _stops = <SessionRef, SessionStopState>{};
  final _replies = <(SessionRef, InteractionId), SessionPermissionReplyState>{};
  final _autoAttempted = <(SessionRef, InteractionId)>{};
  final _selections = <SessionRef, SessionSelectionState>{};
  final _older = <SessionRef, SessionLiveFailure>{};

  /// Opened with a kept choice not yet compared with what happened since.
  final _restored = <SessionRef>{};

  /// The Allow all of each open conversation, as last seen here.
  final _skipped = <SessionRef, bool>{};

  Timer? _subagentTimer;
  bool _followingSubagents = false;
  final _subagentSizes = <SessionRef, int>{};
  final _settling = <SessionRef>{};
  final _retries = <SessionRef, Timer>{};
  final turnActions = <SessionRef>{};
  final compacting = <SessionRef>{};
  final _compactingRunning = <SessionRef>{};
  final _compactionBaseline =
      <SessionRef, ({Set<ItemId> notices, ItemId? oldest, String input})>{};
  final stoppingWork = <(SessionRef, WorkId)>{};
  bool _waking = false;

  Iterable<SessionRef> get _watched => {
    for (final handle in handles) handle.session,
  };
  bool get idle => opening == 0 && handles.isEmpty && _feeds.isEmpty;
  bool get _current => !closed && current();

  Future<void> ready() async {
    await server.ready();
    if (!_current) {
      throw const SessionLiveException(SessionLiveFailure.sourceChanged);
    }
    await data.choices.load();
    // A kept choice is judged by the catalog's names, before any run.
    await data.loadCatalog(claudeVersion(server));
    if (!_current) {
      throw const SessionLiveException(SessionLiveFailure.sourceChanged);
    }
    if (_started) return;
    final path = server.claudePath;
    if (path == null) throw const FormatException('Missing Claude Code path');
    sessions = ClaudeSessions(
      runs: server.runs,
      harness: server.harness,
      history: ClaudeTranscripts(
        shell: server.runs.shell,
        harness: server.harness,
        configRoot: claudeConfigRoot(server),
        version: claudeVersion(server),
        now: now,
        rememberImage: attachments.rememberTranscriptImage,
      ),
      claudePath: path,
      resolveLaunchDirectory: _canonical,
      rememberImage: attachments.rememberTranscriptImage,
      version: claudeVersion(server),
      onInitializeCatalog: (value) {
        if (!_current) return;
        unawaited(data.saveCatalog(claudeVersion(server), value));
        for (final ref in _watched) {
          publish(ref);
        }
      },
      now: now,
      skipPermissions: _skips,
      cuts: data.cuts,
      onLimits: (event) {
        if (_current) data.limits.add(event);
      },
    );
    data.liveSessions = sessions;
    if (payloads case final store?) {
      outbox = ClaudeOutbox(
        sessions: sessions,
        profile: profile,
        store: store,
        canSend: canSend,
        projectAvailable: (ref) async {
          if (!_current) return false;
          final path = _directory(ref);
          if (path == null) return false;
          return await _canonical(path) != null && _current;
        },
        isCurrent: () => _current,
        queue: queue,
        now: now,
        onRowsChanged: (ref) {
          if (!closed) _scheduleSettle(ref, Duration.zero);
        },
        blobs: blobs,
        attachments: attachments,
      );
    }
    _started = true;
    _followWork();
    _subscriptions
      ..add(sessions.changed.listen(_changed))
      ..add(sessions.listChanges.listen(_listChanged))
      ..add(server.changes.listen(_connectionChanged));
    permissionModes?.addListener(_policyChanged);
  }

  String? _directory(SessionRef ref) =>
      sessions.store.peek(ref)?.info?.project?.canonicalDirectory ??
      data.created[ref.nativeId]?.info.project?.canonicalDirectory;

  String? directoryOf(SessionRef ref) => _directory(ref);

  ClaudeProjectFiles projectFilesFor(String root, bool Function() usable) =>
      claudeProjectFilesFor(
        server,
        ProjectRef(server.harness.host, root),
        usable,
        openSftp: workspace.sftp,
      );

  Future<String?> _canonical(String path) async {
    if (!_current || !claudeIsAbsolute(path)) return null;
    try {
      final connection = await server.ready();
      if (connection is SshConnection) {
        final real = await resolveDirectory(connection, path);
        return _current ? real : null;
      }
      final remote = await files(server);
      String? canonical;
      try {
        final resolved = await remote.canonical(path);
        if (resolved == null || !claudeIsAbsolute(resolved)) return null;
        final isDirectory = await remote.isDirectory(resolved) == true;
        canonical = isDirectory ? claudeShownPath(resolved) : null;
      } finally {
        await remote.close();
      }
      return _current ? canonical : null;
    } on Object {
      return null;
    }
  }

  Future<SessionCreateResult> create(
    String directory,
    String? title,
    Selection? selection,
  ) async {
    if (!_current) {
      return const SessionCreateResult(SessionActionOutcome.unavailable);
    }
    final version = claudeVersion(server);
    final catalog = await data.loadCatalog(version);
    if (!_current || version != claudeVersion(server)) {
      return const SessionCreateResult(SessionActionOutcome.unavailable);
    }
    final chosen = claudeLaunchSelection(selection);
    final result = await sessions.create(
      project: ProjectRef(server.harness.host, directory),
      selection: claudeWithSelection(
        chosen,
        permissionMode:
            chosen.permissionMode ??
            claudeDefaultPermissionMode(chosen, catalog),
      ),
      title: title,
    );
    final ref = result.ref;
    if (!_current) {
      sessions.unwatch(ref);
      final known = result.receipt.state.known;
      return known == ReceiptState.accepted || known == ReceiptState.uncertain
          ? SessionCreateResult(SessionActionOutcome.uncertain, ref)
          : const SessionCreateResult(SessionActionOutcome.unavailable);
    }
    if (result.receipt.state.known != ReceiptState.accepted) {
      final known = result.receipt.state.known;
      if (known == ReceiptState.uncertain) data.changed();
      return SessionCreateResult(switch (known) {
        ReceiptState.rejected => SessionActionOutcome.rejected,
        ReceiptState.uncertain => SessionActionOutcome.uncertain,
        _ => SessionActionOutcome.unavailable,
      });
    }
    data.changed();
    if (chosen.modelId != null ||
        chosen.effort != null ||
        chosen.agentId != null) {
      _keepChoice(ref, chosen);
    }
    final createdAt = now();
    final run = sessions.liveRun(ref);
    data.created[ref.nativeId] = SessionSummary(
      info: SessionInfo(
        ref: ref,
        title: title ?? claudeUntitledSessionTitle,
        project: result.project,
        ownership: claudeOwnership(
          now: createdAt,
          external: null,
          ownLive: run != null,
          runId: run?.runId,
        ),
      ),
      updatedAt: createdAt,
      createdAt: createdAt,
    );
    // Keep the creating watch alive until its initialize can seed the picker;
    // opening the session in the meantime shares the same watch.
    opening++;
    unawaited(
      sessions.finishCreating(ref).whenComplete(() {
        sessions.unwatch(ref);
        opening--;
        onIdle();
      }),
    );
    return SessionCreateResult(SessionActionOutcome.accepted, ref);
  }

  ClaudeLiveHandle open(SessionRef ref, {required bool watching}) {
    final handle = ClaudeLiveHandle(this, ref, watching: watching);
    handles.add(handle);
    // A listed session's transcript names its project and title before the
    // watch reads it, so the session opens in its project.
    final listed = data.listed(ref.nativeId);
    final choice = data.choices[ref.nativeId];
    // An already followed one works with its own.
    if (choice != null && !sessions.isWatched(ref)) _restored.add(ref);
    sessions.watch(
      ref,
      directory:
          data.created[ref.nativeId]?.info.project?.canonicalDirectory ??
          data.subagents[ref.nativeId]?.info.project?.canonicalDirectory ??
          listed?.directory,
      title: data.subagents[ref.nativeId]?.info.title ?? listed?.title,
      selection: choice?.selection,
      relaunch: choice?.pending ?? false,
      parent: data.subagents[ref.nativeId]?.info.lineage.parent,
    );
    if (isClaudeSubagentId(ref.nativeId)) _followSubagents();
    ensureGoalObserved(ref);
    if (permissionModes?.loaded == true) {
      // Its run may have been left skipping them, by an earlier run of the app
      // too.
      if (!(_skipped[ref] = _skips(ref))) {
        unawaited(sessions.settlePermissions(ref));
      }
    }
    considerAutoApproval();
    // A row persisted by an earlier run is discovered once; after an idle
    // settle no retry remains.
    _scheduleSettle(ref, const Duration(seconds: 1));
    return handle;
  }

  /// A sub-agent writes only its own transcript: while one is open and at
  /// work, its file is looked at every few seconds (#713).
  void _followSubagents() {
    if (_followingSubagents) return;
    _followingSubagents = true;
    _subagentTimer = Timer(const Duration(seconds: 4), () async {
      final open = [
        for (final ref in _watched)
          if (isClaudeSubagentId(ref.nativeId)) ref,
      ];
      if (closed || open.isEmpty) {
        _followingSubagents = false;
        return;
      }
      for (final ref in open) {
        if (!_current || !isLive(ref)) continue;
        try {
          final now = await ClaudeSubagents(
            shell: server.runs.shell,
            configRoot: claudeConfigRoot(server),
          ).read(ref.nativeId);
          if (now == null || closed || !_watched.contains(ref)) continue;
          final before = _subagentSizes[ref];
          // Without a word from Claude Code, one that went quiet is over.
          final quiet = this.now().difference(now.modifiedAt).inMinutes >= 10;
          final shown = await sessions.followSubagent(
            ref,
            running: now.finished != true && !quiet,
            grown: before != now.size,
          );
          if (shown) _subagentSizes[ref] = now.size;
        } on Object {
          // The next look may reach it.
        }
      }
      _followingSubagents = false;
      if (!closed && _watched.any((ref) => isClaudeSubagentId(ref.nativeId))) {
        _followSubagents();
      }
    });
  }

  bool isLive(SessionRef ref) =>
      _current && _phase(ref).$1 == SessionLivePhase.live;

  /// Claude Code sets a goal with a `/goal` prompt and reports it only in the
  /// transcript, which the watch reads on hydration and after each turn while
  /// a goal is active. Until one is read, an empty observation lets the
  /// canonical goal UI offer setting one.
  void ensureGoalObserved(SessionRef ref) {
    if (closed) return;
    final state = sessions.store.peek(ref);
    if (state == null || state.goal != null) return;
    sessions.apply(
      ref,
      (meta) =>
          GoalChanged(meta: meta, observation: const GoalObservation(null)),
    );
  }

  void beginCompacting(SessionRef ref, CommandId id) {
    compacting.add(ref);
    final timeline =
        sessions.store.peek(ref)?.timeline ?? const <TimelineItem>[];
    _compactionBaseline[ref] = (
      notices: {
        for (final item in timeline)
          if (_isCompacted(item)) item.id,
      },
      oldest: timeline.isEmpty ? null : timeline.first.id,
      input: claudeMessageUuid(id),
    );
  }

  static bool _isCompacted(TimelineItem item) =>
      item is Notice &&
      item.kind.known == NoticeKind.compaction &&
      item.status.known == ItemStatus.completed;

  /// Ends the compaction of [ref] once it left its notice or its own turn is
  /// over. That a turn with nothing to compact ends with an outcome and no
  /// notice is assumed, not recorded.
  void settleCompacting(SessionRef ref) {
    final baseline = _compactionBaseline[ref];
    if (baseline == null) return;
    final current = sessions.store.peek(ref);
    final kind = current?.execution?.kind.known;
    final timeline = current?.timeline ?? const <TimelineItem>[];
    // Older history pages prepend rows before the oldest row present when
    // compaction started; only what comes after that row is new.
    final boundary = timeline.indexWhere((item) => item.id == baseline.oldest);
    var ended = false;
    for (final (index, item) in timeline.indexed) {
      if (item is UserInput && item.id.value == baseline.input) {
        final delivery = item.delivery.known;
        if (delivery == DeliveryState.cancelled) ended = true;
        // Another turn may still be running while this one waits.
        if (delivery == DeliveryState.delivered &&
            (kind == ExecutionKind.running || kind == ExecutionKind.retrying)) {
          _compactingRunning.add(ref);
        }
      } else if (item is TurnOutcome) {
        if (item.meta.turnId?.value == baseline.input) ended = true;
      } else if (_isCompacted(item) &&
          index > boundary &&
          !baseline.notices.contains(item.id)) {
        ended = true;
      }
    }
    // Changes arrive in batches, so a short turn, or one whose process died
    // at once, may never be seen running here.
    final gone = !turnActions.contains(ref) && sessions.liveRun(ref) == null;
    if (ended ||
        (kind == ExecutionKind.idle &&
            (_compactingRunning.contains(ref) || gone))) {
      endCompacting(ref);
    }
  }

  void endCompacting(SessionRef ref) {
    compacting.remove(ref);
    _compactingRunning.remove(ref);
    _compactionBaseline.remove(ref);
  }

  void release(ClaudeLiveHandle handle) {
    if (!handles.remove(handle)) return;
    final ref = handle.session;
    final idle = view(ref).state?.execution?.kind.known == ExecutionKind.idle;
    sessions.unwatch(ref);
    if (!_watched.contains(ref)) {
      // The list speaks for it from now on.
      data.workOwed = true;
      if (idle) data.seenEnded.add(ref.nativeId);
      _retries.remove(ref)?.cancel();
      _stops.remove(ref);
      _older.remove(ref);
      _selections.remove(ref);
      _restored.remove(ref);
      _skipped.remove(ref);
      _subagentSizes.remove(ref);
      _replies.removeWhere((key, _) => key.$1 == ref);
      _autoAttempted.removeWhere((key) => key.$1 == ref);
      turnActions.remove(ref);
      compacting.remove(ref);
      _compactingRunning.remove(ref);
      _compactionBaseline.remove(ref);
      stoppingWork.removeWhere((key) => key.$1 == ref);
    }
    onIdle();
  }

  SessionLiveView view(SessionRef ref) {
    final (phase, failure) = _phase(ref);
    return SessionLiveView(
      session: ref,
      phase: phase,
      failure: failure,
      version: server.assessment?.version,
      lastSyncedAt: sessions.syncedAt(ref),
      stale: phase != SessionLivePhase.live && sessions.syncedAt(ref) != null,
      state: sessions.store.peek(ref),
    );
  }

  (SessionLivePhase, SessionLiveFailure?) _phase(SessionRef ref) =>
      switch (server.phase) {
        _ when closed => (SessionLivePhase.closed, null),
        ClaudeServerPhase.closed => (SessionLivePhase.closed, null),
        ClaudeServerPhase.waiting => (SessionLivePhase.reconnecting, null),
        ClaudeServerPhase.connecting => (
          sessions.syncedAt(ref) == null
              ? SessionLivePhase.connecting
              : SessionLivePhase.reconnecting,
          null,
        ),
        ClaudeServerPhase.refused => (
          switch (claudeLiveRefusal(server)) {
            SessionLiveFailure.authenticationRequired ||
            SessionLiveFailure.harnessSignedOut =>
              SessionLivePhase.authRequired,
            _ => SessionLivePhase.incompatible,
          },
          claudeLiveRefusal(server),
        ),
        ClaudeServerPhase.live => switch (sessions.phase(ref)) {
          ClaudeWatchPhase.offline ||
          ClaudeWatchPhase.reading => (SessionLivePhase.hydrating, null),
          ClaudeWatchPhase.failed => (
            SessionLivePhase.degraded,
            SessionLiveFailure.unavailable,
          ),
          ClaudeWatchPhase.live
              when sessions.liveRun(ref) != null && !sessions.isAttached(ref) =>
            (SessionLivePhase.reconnecting, null),
          ClaudeWatchPhase.live => (SessionLivePhase.live, null),
        },
      };

  bool readOnly(SessionRef ref) => sessions.isReadOnly(ref);
  bool _mutable(SessionRef ref) =>
      _current && !readOnly(ref) && _phase(ref).$1 == SessionLivePhase.live;
  bool canSend(SessionRef ref) =>
      _mutable(ref) && !selectionState(ref).holdsSend;

  /// Keeps what was chosen for [ref] for the next run of the app.
  void _keepChoice(SessionRef ref, Selection chosen) {
    _restored.remove(ref);
    unawaited(
      data.choices.put(
        ref.nativeId,
        ClaudeChoice(
          model: chosen.modelId,
          effort: chosen.effort,
          agent: chosen.agentId,
          seen: _answeringModel(ref),
          pending: sessions.relaunchPending(ref),
        ),
      ),
    );
  }

  /// The full id of the model that last answered in the conversation itself.
  String? _answeringModel(SessionRef ref) {
    final items = sessions.store.peek(ref)?.timeline ?? const <TimelineItem>[];
    for (final item in items.reversed) {
      final model = item.meta.message?.modelId;
      // Claude Code signs its own notices with a name in brackets.
      if (model != null && !model.startsWith('<')) return model;
    }
    return null;
  }

  /// Whether [last], a full id, is what [model] stands for.
  bool _answers(SessionRef ref, String model, String last) =>
      last == model ||
      claudeCatalogModel(catalogFor(ref), model)?.resolvedModel == last;

  /// Compares a restored choice, once, with the model that last answered: one
  /// chosen elsewhere since wins. Later, keeps what a next restore needs.
  void _followChoice(SessionRef ref) {
    final id = ref.nativeId;
    final choice = data.choices[id];
    if (choice == null) return;
    if (sessions.phase(ref) != ClaudeWatchPhase.live) return;
    final last = _answeringModel(ref);
    if (_restored.contains(ref)) {
      // Another model may have answered in what is still being read.
      if (sessions.isCatchingUp(ref)) return;
      final model = choice.model;
      if (last != null && (model != null || choice.seen != null)) {
        final same =
            last == choice.seen || model != null && _answers(ref, model, last);
        // Without a catalog its names are not known yet.
        if (!same && catalogFor(ref) == null) return;
        if (!same) {
          _restored.remove(ref);
          unawaited(data.choices.put(id, null));
          sessions.forgetChoice(
            ref,
            reported: sessions.liveRun(ref) == null ? null : last,
          );
          return;
        }
      }
      _restored.remove(ref);
    }
    // Another model answering here was picked elsewhere: left as it was, so
    // the next restore finds out.
    final own =
        last != null &&
        (choice.model == null || _answers(ref, choice.model!, last));
    final next = choice.copyWith(
      seen: own ? last : null,
      pending:
          choice.pending &&
          (sessions.relaunchPending(ref) ||
              // Still on its way to the run (#727).
              _selections[ref]?.phase == SessionSelectionPhase.pending),
    );
    if (next.seen != choice.seen || next.pending != choice.pending) {
      unawaited(data.choices.put(id, next));
    }
  }

  void publish(SessionRef ref) {
    final viewNow = view(ref);
    for (final handle in handles.toList()) {
      if (handle.session == ref) handle.emit(viewNow);
    }
  }

  void _changed(SessionRef ref) {
    _followChoice(ref);
    settleCompacting(ref);
    ensureGoalObserved(ref);
    if (sessions.store.peek(ref)?.execution?.kind.known == ExecutionKind.idle &&
        stopState(ref).phase != SessionStopPhase.requesting &&
        !sessions.stopRequested(ref)) {
      _stops.remove(ref);
    }
    _replies.removeWhere(
      (key, _) => key.$1 == ref && sessions.interaction(ref, key.$2) == null,
    );
    publish(ref);
    considerAutoApproval();
    _settle(ref);
  }

  void _scheduleSettle(SessionRef ref, Duration delay) {
    _retries.remove(ref)?.cancel();
    if (closed || !_current || !_watched.contains(ref)) return;
    _retries[ref] = Timer(delay, () {
      _retries.remove(ref);
      if (closed || !_current || !_watched.contains(ref)) return;
      if (_settling.contains(ref)) {
        _scheduleSettle(ref, const Duration(milliseconds: 50));
        return;
      }
      _settle(ref);
    });
  }

  void _settle(SessionRef ref) {
    final box = outbox;
    if (box == null ||
        closed ||
        !_watched.contains(ref) ||
        !_settling.add(ref)) {
      return;
    }
    _retries.remove(ref)?.cancel();
    unawaited(
      box
          .settleWithSchedule(ref)
          .then(
            (result) {
              if (closed) return;
              if (result.changed) publish(ref);
              if (result.pending) {
                _scheduleSettle(ref, result.wait ?? const Duration(seconds: 1));
              }
            },
            onError: (Object _) {
              if (!closed) _scheduleSettle(ref, const Duration(seconds: 1));
            },
          )
          .whenComplete(() => _settling.remove(ref)),
    );
  }

  void _connectionChanged(ClaudeServerPhase phase) {
    for (final feed in _feeds) {
      feed.add(SessionCatalogConnection(phase == ClaudeServerPhase.live));
    }
    for (final ref in _watched) {
      publish(ref);
    }
    if (phase == ClaudeServerPhase.live) wake();
  }

  void wake() {
    if (closed ||
        !_started ||
        _waking ||
        server.phase != ClaudeServerPhase.live) {
      return;
    }
    _waking = true;
    unawaited(
      Future.wait([for (final ref in _watched) sessions.reattach(ref)])
          .then<void>((_) {}, onError: (Object _) {})
          .whenComplete(() => _waking = false),
    );
  }

  SessionCatalogChanges feed() {
    late final _ClaudeFeed feed;
    feed = _ClaudeFeed(() {
      _feeds.remove(feed);
      onIdle();
    }, server.phase == ClaudeServerPhase.live);
    _feeds.add(feed);
    return feed;
  }

  Timer? _workTimer;
  var _workTold = '';

  /// Follows the runs of the conversations that are not open (#729), which no
  /// stream tells of: every 10 s while one works or waits, else once a minute.
  void _followWork() {
    _workTimer = Timer(const Duration(seconds: 10), () async {
      if (closed) return;
      if (_feeds.isNotEmpty && server.phase == ClaudeServerPhase.live) {
        final open = {for (final ref in _watched) ref.nativeId};
        final at = data.workAt;
        final owed = data.workOwed;
        if (at == null ||
            owed ||
            now().difference(at).abs() >= const Duration(minutes: 1) ||
            data.work.values.any(
              (run) => run.busy && !open.contains(run.sessionId),
            )) {
          await data.readWork(server.runs, now);
          if (closed) return;
        }
        final seen = _workSeen();
        if (!data.workOwed && (owed || seen != _workTold)) {
          _workTold = seen;
          _listChanged(ClaudeListChange.activity);
        }
      }
      _followWork();
    });
  }

  /// What a change of is worth telling. An open conversation counts too: once
  /// it closes, the list speaks for it.
  String _workSeen() => [
    for (final MapEntry(key: id, value: run) in data.work.entries)
      '$id ${run.busy} ${run.end?.id} ${run.asks.keys.join(',')}',
  ].join('\n');

  void _listChanged(ClaudeListChange change) {
    for (final feed in _feeds) {
      feed.add(switch (change) {
        ClaudeListChange.runs ||
        ClaudeListChange.sessions => const SessionCatalogChanged(),
        ClaudeListChange.activity => const SessionActivityChanged(),
      });
    }
  }

  SessionStopState stopState(SessionRef ref) =>
      _stops[ref] ?? const SessionStopState();

  bool canStop(SessionRef ref) {
    final execution = sessions.store.peek(ref)?.execution?.kind.known;
    return _mutable(ref) &&
        sessions.isAttached(ref) &&
        !sessions.stopRequested(ref) &&
        !stopState(ref).busy &&
        const {
          ExecutionKind.running,
          ExecutionKind.waitingForApproval,
          ExecutionKind.waitingForInput,
          ExecutionKind.retrying,
        }.contains(execution);
  }

  Future<void> stop(SessionRef ref, CommandId id) async {
    if (!canStop(ref)) return;
    _stops[ref] = const SessionStopState(phase: SessionStopPhase.requesting);
    publish(ref);
    CommandReceipt? receipt;
    try {
      receipt = await sessions.interrupt(ref, id);
    } on Object {
      // A dropped transport cannot confirm the stop.
    }
    if (closed || !_watched.contains(ref)) return;
    _stops[ref] = SessionStopState(
      phase: switch (receipt?.state.known) {
        ReceiptState.accepted when sessions.stopRequested(ref) =>
          SessionStopPhase.requested,
        ReceiptState.accepted => SessionStopPhase.idle,
        ReceiptState.rejected ||
        ReceiptState.unavailable => SessionStopPhase.refused,
        _ => SessionStopPhase.unconfirmed,
      },
      receipt: receipt,
    );
    publish(ref);
  }

  SessionPermissionReplyState replyState(SessionRef ref, InteractionId id) =>
      _replies[(ref, id)] ?? const SessionPermissionReplyState();

  bool canReply(SessionRef ref, InteractionRequest request) =>
      _mutable(ref) &&
      sessions.isAttached(ref) &&
      // A sub-agent's request is answered here too, on the same run (#715).
      sessions.interaction(ref, request.id)?.identityKey ==
          request.identityKey &&
      !replyState(ref, request.id).busy;

  Future<void> reply(
    SessionRef ref,
    InteractionRequest request,
    InteractionResponse response,
    CommandId id, {
    bool Function()? allowed,
  }) async {
    if (!canReply(ref, request)) return;
    final key = (ref, request.id);
    _replies[key] = const SessionPermissionReplyState(
      phase: SessionPermissionReplyPhase.requesting,
    );
    publish(ref);
    CommandReceipt? receipt;
    try {
      receipt = await sessions.answer(
        ref,
        request.id,
        response,
        command: id,
        isCurrent: () => _mutable(ref) && (allowed?.call() ?? true),
      );
    } on Object {
      // A dropped transport cannot confirm the answer.
    }
    if (closed || !_replies.containsKey(key)) return;
    _replies[key] = SessionPermissionReplyState(
      phase: switch (receipt?.state.known) {
        ReceiptState.accepted => SessionPermissionReplyPhase.requested,
        ReceiptState.rejected
            when receipt?.error?.rawType == 'AlreadyAnswered' =>
          SessionPermissionReplyPhase.idle,
        ReceiptState.rejected ||
        ReceiptState.unavailable => SessionPermissionReplyPhase.refused,
        _ => SessionPermissionReplyPhase.unconfirmed,
      },
      receipt: receipt,
    );
    publish(ref);
  }

  bool _autoAllowed(SessionRef ref) =>
      permissionModes?.loaded == true &&
      permissionModes!.effectiveFor(ref).answering &&
      handles.any((handle) => handle.session == ref && handle.watching);

  /// Whether this device wants nothing asked in [ref]: its runs then skip
  /// permissions, open here or not (#719).
  bool _skips(SessionRef ref) =>
      permissionModes?.loaded == true &&
      permissionModes!.effectiveFor(ref).answering;

  /// Only a change made here reaches a live run: another device may want
  /// otherwise, and each settles it again when it sends.
  void _policyChanged() {
    if (!closed && _started && permissionModes?.loaded == true) {
      for (final ref in _watched) {
        final skips = _skips(ref);
        final before = _skipped[ref];
        _skipped[ref] = skips;
        // Off already, as learned only now, counts as on opening.
        if (before == null ? !skips : before != skips) {
          unawaited(sessions.settlePermissions(ref));
        }
      }
    }
    considerAutoApproval();
  }

  void considerAutoApproval() {
    if (closed || !_started) return;
    for (final ref in _watched.where(_autoAllowed)) {
      final requests = sessions.store.peek(ref)?.interactions ?? const [];
      for (final request in requests) {
        final choice = request.automaticChoice;
        if (choice == null ||
            !canReply(ref, request) ||
            !sessions.canAutoApprove(ref, request.id) ||
            !_autoAttempted.add((ref, request.id))) {
          continue;
        }
        unawaited(
          reply(
            ref,
            request,
            ApprovalResponse(choice.id),
            mintCommandId(),
            allowed: () => _autoAllowed(ref),
          ),
        );
      }
    }
  }

  ClaudeInitialize? catalogFor(SessionRef ref) =>
      sessions.catalog(ref) ?? data.catalog(claudeVersion(server));

  SessionSelectionState selectionState(SessionRef ref) {
    final native = sessions.selection(ref);
    final catalog = catalogFor(ref);
    final agents = claudeEntries(catalog?.agents, CatalogKind.agent);
    final previous = _selections[ref];
    return SessionSelectionState(
      selection: claudeAppSelection(native, catalog),
      models: claudeModels(catalog),
      agents: agents,
      agentsSupported: agents.isNotEmpty,
      modes: claudeModes(catalog, native),
      providers: claudeProviders,
      phase: previous?.phase ?? SessionSelectionPhase.idle,
      notice: previous?.notice ?? SessionSelectionNotice.none,
      receipt: previous?.receipt,
    );
  }

  bool canChangeSelection(SessionRef ref) =>
      _mutable(ref) && _selections[ref]?.phase != SessionSelectionPhase.pending;

  Future<void> changeSelection(
    SessionRef ref,
    Future<CommandReceipt> Function() change, {
    ({String model, String? effort})? picked,
  }) async {
    if (!canChangeSelection(ref)) return;
    final before = sessions.selection(ref);
    final id = ref.nativeId;
    final kept = data.choices[id];
    if (picked != null) {
      // Kept at once: the conversation may be left before the answer (#727).
      unawaited(
        data.choices.put(
          id,
          ClaudeChoice(
            model: picked.model != before.modelId ? picked.model : kept?.model,
            effort: picked.effort,
            agent: before.agentId,
            seen: _answeringModel(ref),
            pending: true,
          ),
        ),
      );
    }
    _selections[ref] = const SessionSelectionState(
      phase: SessionSelectionPhase.pending,
    );
    publish(ref);
    CommandReceipt? receipt;
    try {
      receipt = await change();
    } on Object {
      // Keep sends held until a refresh or a new pick settles the outcome.
    }
    if (closed || !_watched.contains(ref)) return;
    final accepted = receipt?.state.known == ReceiptState.accepted;
    // Also when only part of it was: the model stands without the effort.
    if (receipt != null) {
      final now = sessions.selection(ref);
      if (now.modelId != before.modelId ||
          now.effort != before.effort ||
          now.agentId != before.agentId) {
        _keepChoice(
          ref,
          Selection(
            // The one a run reported was not picked here.
            modelId: now.modelId != before.modelId ? now.modelId : kept?.model,
            effort: now.effort,
            agentId: now.agentId,
          ),
        );
      } else if (picked != null) {
        unawaited(data.choices.put(id, kept));
      }
    }
    final refused =
        receipt?.state.known == ReceiptState.rejected ||
        receipt?.state.known == ReceiptState.unavailable;
    _selections[ref] = SessionSelectionState(
      phase: accepted || refused
          ? SessionSelectionPhase.idle
          : SessionSelectionPhase.unconfirmed,
      notice: refused
          ? SessionSelectionNotice.refused
          : SessionSelectionNotice.none,
      receipt: receipt,
    );
    publish(ref);
  }

  Future<void> refreshSelection(SessionRef ref) async {
    if (!_mutable(ref) ||
        _selections[ref]?.phase == SessionSelectionPhase.pending) {
      return;
    }
    await sessions.refresh(ref);
    if (!_mutable(ref)) return;
    _selections.remove(ref);
    publish(ref);
  }

  SessionOlderHistoryState older(SessionRef ref) => SessionOlderHistoryState(
    loading: sessions.isLoadingOlder(ref),
    failure: _older[ref],
    trimmed:
        (sessions.store.peek(ref)?.timeline.length ?? 0) >=
        sessions.store.limits.maxItems,
  );

  Future<void> loadOlder(SessionRef ref) async {
    if (!sessions.canLoadOlder(ref)) return;
    _older.remove(ref);
    try {
      await sessions.loadOlder(ref);
    } on Object catch (error) {
      if (!closed && _watched.contains(ref)) {
        _older[ref] = claudeLiveFailure(claudeFailureKind(error, server));
        publish(ref);
      }
    }
  }

  Future<void> close() async {
    if (closed) return;
    closed = true;
    for (final timer in _retries.values) {
      timer.cancel();
    }
    _retries.clear();
    unawaited(terminals.close());
    _subagentTimer?.cancel();
    _workTimer?.cancel();
    permissionModes?.removeListener(_policyChanged);
    for (final handle in handles) {
      handle.detach();
    }
    handles.clear();
    for (final feed in _feeds.toList()) {
      feed.close();
    }
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    if (_started) {
      if (identical(data.liveSessions, sessions)) data.liveSessions = null;
      await sessions.close();
    }
    lease.release();
  }
}

final class _ClaudeFeed implements SessionCatalogChanges {
  _ClaudeFeed(this._closed, this._live);
  final void Function() _closed;
  bool _live;
  final _signals = StreamController<SessionCatalogSignal>.broadcast();

  void add(SessionCatalogSignal signal) {
    if (signal is SessionCatalogConnection) _live = signal.connected;
    if (!_signals.isClosed) _signals.add(signal);
  }

  @override
  Stream<SessionCatalogSignal> get signals => Stream.multi((listener) {
    listener.add(SessionCatalogConnection(_live));
    final subscription = _signals.stream.listen(
      listener.add,
      onDone: listener.close,
    );
    listener.onCancel = subscription.cancel;
  });

  @override
  void close() {
    if (_signals.isClosed) return;
    unawaited(_signals.close());
    _closed();
  }
}
