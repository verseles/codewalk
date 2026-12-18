import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../../shared/sessions/command_ids.dart';
import '../../../shared/sessions/permission_mode.dart';
import '../../../shared/sessions/project_trust.dart';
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
import 'claude_files.dart';
import 'claude_live_data.dart';
import 'claude_live_handle.dart';
import 'claude_models.dart';
import 'claude_outbox.dart';
import 'claude_project_files.dart';
import 'claude_project_trust.dart';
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
    required this.trust,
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
  final ClaudeProjectTrust trust;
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
  final _settling = <SessionRef>{};
  final _retries = <SessionRef, Timer>{};
  final turnActions = <SessionRef>{};
  final compacting = <SessionRef>{};
  final _compactingRunning = <SessionRef>{};
  final _compactionBaseline =
      <SessionRef, ({Set<ItemId> notices, ItemId? oldest})>{};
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
      rememberImage: attachments.rememberTranscriptImage,
      version: claudeVersion(server),
      now: now,
      authorizeLaunch: _authorize,
    );
    data.liveSessions = sessions;
    if (payloads case final store?) {
      outbox = ClaudeOutbox(
        sessions: sessions,
        profile: profile,
        store: store,
        canSend: canSend,
        authorize: (ref) async {
          final path = _directory(ref);
          return path != null && await _authorize(path) != null;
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
    _subscriptions
      ..add(sessions.changed.listen(_changed))
      ..add(sessions.listChanges.listen(_listChanged))
      ..add(server.changes.listen(_connectionChanged));
    permissionModes?.addListener(considerAutoApproval);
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

  Future<String?> _authorize(String directory) async {
    try {
      return await trust.authorize(
        profile,
        server,
        files,
        directory,
        () => _current,
      );
    } on Object {
      return null;
    }
  }

  Future<ProjectTrustGate?> projectTrust(
    String directory,
    bool Function() active,
  ) =>
      trust.gate(profile, server, files, directory, () => _current && active());

  Future<ProjectTrustGate?> trustFor(SessionRef ref, bool Function() active) {
    final directory = _directory(ref);
    if (directory == null) {
      throw const SessionLiveException(SessionLiveFailure.unavailable);
    }
    return projectTrust(directory, active);
  }

  Future<SessionCreateResult> create(
    String directory,
    String? title,
    Selection? selection,
  ) async {
    final path = await _authorize(directory);
    if (path == null || !_current) {
      return const SessionCreateResult(SessionActionOutcome.unavailable);
    }
    final result = await sessions.create(
      project: ProjectRef(server.harness.host, path),
      selection: claudeLaunchSelection(selection),
      title: title,
    );
    final ref = result.ref;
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
    final state = sessions.store.peek(ref);
    if (state?.info case final info?) {
      data.created[ref.nativeId] = SessionSummary(
        info: info,
        updatedAt: now(),
        createdAt: now(),
        execution: state?.execution,
      );
    }
    data.catalog = sessions.catalog(ref) ?? data.catalog;
    sessions.unwatch(ref);
    return SessionCreateResult(SessionActionOutcome.accepted, ref);
  }

  ClaudeLiveHandle open(SessionRef ref, {required bool watching}) {
    final handle = ClaudeLiveHandle(this, ref, watching: watching);
    handles.add(handle);
    sessions.watch(
      ref,
      directory: data.created[ref.nativeId]?.info.project?.canonicalDirectory,
    );
    ensureGoalObserved(ref);
    considerAutoApproval();
    // A row persisted by an earlier run is discovered once; after an idle
    // settle no retry remains.
    _scheduleSettle(ref, const Duration(seconds: 1));
    return handle;
  }

  bool isLive(SessionRef ref) =>
      _current && _phase(ref).$1 == SessionLivePhase.live;

  /// Claude Code goals are plain `/goal` prompts; the harness reports no goal
  /// events, so an empty observation lets the canonical goal UI offer setting.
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

  void beginCompacting(SessionRef ref) {
    compacting.add(ref);
    final timeline =
        sessions.store.peek(ref)?.timeline ?? const <TimelineItem>[];
    _compactionBaseline[ref] = (
      notices: {
        for (final item in timeline)
          if (item is Notice &&
              item.kind.known == NoticeKind.compaction &&
              item.status.known == ItemStatus.completed)
            item.id,
      },
      oldest: timeline.isEmpty ? null : timeline.first.id,
    );
  }

  void endCompacting(SessionRef ref) {
    compacting.remove(ref);
    _compactingRunning.remove(ref);
    _compactionBaseline.remove(ref);
  }

  void release(ClaudeLiveHandle handle) {
    if (!handles.remove(handle)) return;
    final ref = handle.session;
    sessions.unwatch(ref);
    if (!_watched.contains(ref)) {
      _retries.remove(ref)?.cancel();
      _stops.remove(ref);
      _older.remove(ref);
      _selections.remove(ref);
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
      stale: phase != SessionLivePhase.live,
      state: sessions.store.peek(ref),
    );
  }

  (SessionLivePhase, SessionLiveFailure?) _phase(SessionRef ref) =>
      switch (server.phase) {
        _ when closed => (SessionLivePhase.closed, null),
        ClaudeServerPhase.closed => (SessionLivePhase.closed, null),
        ClaudeServerPhase.waiting => (
          SessionLivePhase.reconnecting,
          SessionLiveFailure.connection,
        ),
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
            (SessionLivePhase.reconnecting, SessionLiveFailure.connection),
          ClaudeWatchPhase.live => (SessionLivePhase.live, null),
        },
      };

  bool readOnly(SessionRef ref) => sessions.isReadOnly(ref);
  bool _mutable(SessionRef ref) =>
      _current && !readOnly(ref) && _phase(ref).$1 == SessionLivePhase.live;
  bool canSend(SessionRef ref) =>
      _mutable(ref) && !selectionState(ref).holdsSend;

  void publish(SessionRef ref) {
    final viewNow = view(ref);
    for (final handle in handles.toList()) {
      if (handle.session == ref) handle.emit(viewNow);
    }
  }

  void _changed(SessionRef ref) {
    final catalog = sessions.catalog(ref);
    if (catalog != null && !identical(catalog, data.catalog)) {
      data.catalog = catalog;
      for (final other in _watched) {
        if (other != ref) publish(other);
      }
    }
    final current = sessions.store.peek(ref);
    if (compacting.contains(ref)) {
      final kind = current?.execution?.kind.known;
      if (kind == ExecutionKind.running || kind == ExecutionKind.retrying) {
        _compactingRunning.add(ref);
      }
      final baseline = _compactionBaseline[ref];
      var fresh = false;
      final timeline = current?.timeline ?? const <TimelineItem>[];
      if (baseline != null) {
        // Older history pages prepend rows before the oldest row present when
        // compaction started; only a notice after that row is newly produced.
        final oldest = baseline.oldest;
        final boundary = oldest == null
            ? -1
            : timeline.indexWhere((item) => item.id == oldest);
        for (var index = 0; index < timeline.length; index++) {
          final item = timeline[index];
          if (item is! Notice ||
              item.kind.known != NoticeKind.compaction ||
              item.status.known != ItemStatus.completed ||
              baseline.notices.contains(item.id)) {
            continue;
          }
          if (boundary >= 0 && index <= boundary) continue;
          fresh = true;
          break;
        }
      }
      if (fresh ||
          (kind == ExecutionKind.idle && _compactingRunning.remove(ref))) {
        endCompacting(ref);
      }
    }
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
      request.owner == SessionOwner(ref) &&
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
      sessions.catalog(ref) ?? data.catalog;

  SessionSelectionState selectionState(SessionRef ref) {
    final native = sessions.selection(ref);
    final catalog = catalogFor(ref);
    final agents = claudeEntries(catalog?.agents, CatalogKind.agent);
    final previous = _selections[ref];
    return SessionSelectionState(
      selection: claudeAppSelection(native),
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
    Future<CommandReceipt> Function() change,
  ) async {
    if (!canChangeSelection(ref)) return;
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
    permissionModes?.removeListener(considerAutoApproval);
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
