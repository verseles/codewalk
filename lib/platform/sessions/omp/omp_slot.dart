import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_omp/harness_omp.dart';

import '../../../shared/sessions/command_ids.dart';
import '../../../shared/sessions/permission_mode.dart';
import '../../../shared/sessions/session_actions.dart';
import '../../../shared/sessions/session_attachments.dart';
import '../../../shared/sessions/session_catalog_changes.dart';
import '../../../shared/sessions/session_live_source.dart';
import '../../../shared/sessions/session_permission_reply.dart';
import '../../../shared/sessions/session_selection.dart';
import '../../../shared/sessions/session_stop.dart';
import '../../../shared/sessions/session_unrestricted.dart';
import '../../storage/payload_store.dart';
import '../../storage/storage_support.dart';
import '../host/host_attachments.dart';
import '../host/host_catalog_feed.dart';
import '../host/host_failures.dart';
import '../host/host_files.dart';
import '../host/host_outbox.dart';
import '../host/host_project_files.dart';
import '../host/host_servers.dart';
import '../host/host_terminal.dart';
import '../host/host_workspace.dart';
import 'omp_live_handle.dart';
import 'omp_models.dart';
import 'omp_prompt_port.dart';
import 'omp_servers.dart';

/// One OMP server's shared watches, approval policy and outbox (#761).
final class OmpSlot {
  OmpSlot({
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
    this.workspace = const HostWorkspaceHooks(),
  });

  final OmpLease lease;
  final EndpointProfile profile;
  final EndpointCredential credential;
  final HostPickerOpener files;
  final bool Function() current;
  final void Function() onIdle;
  final PermissionModePolicy? permissionModes;
  final PayloadStore? payloads;
  final KeySerialExecutor queue;
  final DateTime Function() now;
  final AttachmentBlobRepository? blobs;
  final HostWorkspaceHooks workspace;

  OmpServer get server => lease.server;
  OmpLiveData get data => server.data;

  late final OmpSessions sessions;
  late final OmpPromptPort _promptPort;
  late final String version;
  late final HostAttachments attachments = hostAttachmentsFor(
    server,
    blobs: blobs,
    usable: () => !closed && _current,
    openUploads: workspace.uploads,
    reject: ompRejectAttachment,
  );
  late final HostTerminals terminals = hostTerminalsFor(
    server,
    open: workspace.pty,
  );
  HostOutbox? outbox;
  bool _started = false;
  bool closed = false;
  int opening = 0;
  final handles = <OmpLiveHandle>{};
  final _feeds = <HostCatalogFeed>{};
  final _subscriptions = <StreamSubscription<Object?>>[];
  final _stops = <SessionRef, SessionStopState>{};
  final _replies = <(SessionRef, InteractionId), SessionPermissionReplyState>{};
  final _autoAttempted = <(SessionRef, InteractionId)>{};
  final _selections = <SessionRef, SessionSelectionState>{};
  final _settling = <SessionRef>{};
  final _retries = <SessionRef, Timer>{};
  final _approvalRetries = <SessionRef, Timer>{};
  final _approvalInFlight = <SessionRef>{};
  final _syncedAt = <SessionRef, DateTime>{};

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
    final path = server.ompPath;
    if (path == null) throw const FormatException('Missing OMP path');
    final observedVersion = server.version;
    await data.loadCatalog(observedVersion);
    if (!_current) {
      throw const SessionLiveException(SessionLiveFailure.sourceChanged);
    }
    if (_started) return;
    version = observedVersion;
    sessions = OmpSessions(
      runs: server.runs,
      harness: server.harness,
      ompPath: path,
      version: version,
      now: now,
      localApprovalYolo: _skips,
    );
    _promptPort = OmpPromptPort(sessions);
    data.liveSessions = sessions;
    if (payloads case final store?) {
      outbox = HostOutbox(
        sessions: _promptPort,
        profile: profile,
        store: store,
        canSend: canSend,
        projectAvailable: (ref) async {
          if (!_current) return false;
          final dir = directoryOf(ref);
          if (dir == null) return false;
          return await _canonical(dir) != null && _current;
        },
        isCurrent: () => _current,
        queue: queue,
        now: now,
        onRowsChanged: (ref) {
          if (!closed) _scheduleSettle(ref, Duration.zero);
        },
        blobs: blobs,
        attachments: attachments,
        fate: _promptPort.fate,
      );
    }
    _started = true;
    _subscriptions
      ..add(sessions.changed.listen(_changed))
      ..add(server.changes.listen(_connectionChanged));
    permissionModes?.addListener(_policyChanged);
    final cached = data.catalog(version);
    if (cached != null && cached.models.isNotEmpty) {
      sessions.seedModels(cached.models);
    } else {
      unawaited(_discoverModels());
    }
  }

  Future<void> _discoverModels() async {
    try {
      final loaded = await sessions.refreshModels();
      if (loaded != null && !_closedOrDead) {
        await data.saveCatalog(version, OmpCatalog.fromModels(version, loaded));
        for (final ref in _watched) {
          publish(ref);
        }
      }
    } on Object {
      // Catalog can be retried when opening the picker.
    }
  }

  bool get _closedOrDead => closed || !_current;

  String? directoryOf(SessionRef ref) =>
      sessions.store.peek(ref)?.info?.project?.canonicalDirectory ??
      data.created[ref.nativeId]?.info.project?.canonicalDirectory ??
      data.listed(ref.nativeId)?.directory;

  HostProjectFiles projectFilesFor(String root, bool Function() usable) =>
      hostProjectFilesFor(
        server,
        ProjectRef(server.harness.host, root),
        usable,
        openSftp: workspace.sftp,
      );

  Future<String?> _canonical(String path) async {
    if (!_current || !path.startsWith('/')) return null;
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
        if (resolved == null || !resolved.startsWith('/')) return null;
        canonical = await remote.isDirectory(resolved) == true
            ? resolved
            : null;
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
    final canonical = await _canonical(directory);
    if (canonical == null || !_current) {
      return const SessionCreateResult(SessionActionOutcome.unavailable);
    }
    try {
      final ref = await sessions.create(
        canonical,
        selection: selection == null ? null : ompLaunchSelection(selection),
      );
      final createdAt = now();
      final name = title?.trim();
      data.created[ref.nativeId] = SessionSummary(
        info: SessionInfo(
          ref: ref,
          title: name == null || name.isEmpty ? 'OMP' : name,
          project: ProjectRef(server.harness.host, canonical),
          ownership: OwnershipInfo.known(
            OwnershipKind.hostOwned,
            proof: OwnershipProof(source: 'omp-owned', observedAt: createdAt),
          ),
        ),
        updatedAt: createdAt,
        createdAt: createdAt,
      );
      data.changed();
      for (final feed in _feeds) {
        feed.add(const SessionCatalogChanged());
      }
      return SessionCreateResult(SessionActionOutcome.accepted, ref);
    } on Object {
      return const SessionCreateResult(SessionActionOutcome.unavailable);
    }
  }

  OmpLiveHandle open(SessionRef ref, {required bool watching}) {
    final handle = OmpLiveHandle(this, ref, watching: watching);
    handles.add(handle);
    final listed = data.listed(ref.nativeId);
    sessions.watch(
      ref,
      directory:
          data.created[ref.nativeId]?.info.project?.canonicalDirectory ??
          listed?.directory,
      title: listed?.title,
    );
    _syncApproval(ref);
    considerAutoApproval();
    _scheduleSettle(ref, const Duration(seconds: 1));
    return handle;
  }

  bool isLive(SessionRef ref) =>
      _current && _phase(ref).$1 == SessionLivePhase.live;

  void release(OmpLiveHandle handle) {
    if (!handles.remove(handle)) return;
    final ref = handle.session;
    unawaited(sessions.unwatch(ref));
    if (!_watched.contains(ref)) {
      _retries.remove(ref)?.cancel();
      _approvalRetries.remove(ref)?.cancel();
      _approvalInFlight.remove(ref);
      _stops.remove(ref);
      _selections.remove(ref);
      _syncedAt.remove(ref);
      _replies.removeWhere((key, _) => key.$1 == ref);
      _autoAttempted.removeWhere((key) => key.$1 == ref);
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
      lastSyncedAt: _syncedAt[ref],
      stale: phase != SessionLivePhase.live && _syncedAt[ref] != null,
      state: sessions.store.peek(ref),
    );
  }

  (SessionLivePhase, SessionLiveFailure?) _phase(SessionRef ref) =>
      switch (server.phase) {
        _ when closed => (SessionLivePhase.closed, null),
        HostServerPhase.closed => (SessionLivePhase.closed, null),
        HostServerPhase.waiting => (SessionLivePhase.reconnecting, null),
        HostServerPhase.connecting => (
          _syncedAt[ref] == null
              ? SessionLivePhase.connecting
              : SessionLivePhase.reconnecting,
          null,
        ),
        HostServerPhase.refused => (
          switch (hostLiveRefusal(server)) {
            SessionLiveFailure.authenticationRequired ||
            SessionLiveFailure.harnessSignedOut =>
              SessionLivePhase.authRequired,
            _ => SessionLivePhase.incompatible,
          },
          hostLiveRefusal(server),
        ),
        HostServerPhase.live => switch (sessions.phase(ref)) {
          OmpWatchPhase.offline when sessions.isHeldExternally(ref) => (
            SessionLivePhase.live,
            null,
          ),
          OmpWatchPhase.offline ||
          OmpWatchPhase.reading => (SessionLivePhase.hydrating, null),
          OmpWatchPhase.failed => (
            SessionLivePhase.degraded,
            SessionLiveFailure.unavailable,
          ),
          OmpWatchPhase.live => (SessionLivePhase.live, null),
        },
      };

  bool readOnly(SessionRef ref) =>
      sessions.isHeldExternally(ref) || sessions.isDaemonUnavailable(ref);
  bool _mutable(SessionRef ref) =>
      _current && !readOnly(ref) && _phase(ref).$1 == SessionLivePhase.live;
  bool canSend(SessionRef ref) =>
      _mutable(ref) && _selections[ref]?.phase != SessionSelectionPhase.pending;

  void publish(SessionRef ref) {
    final viewNow = view(ref);
    for (final handle in handles.toList()) {
      if (handle.session == ref) handle.emit(viewNow);
    }
  }

  void _changed(SessionRef ref) {
    if (sessions.phase(ref) == OmpWatchPhase.live ||
        sessions.isHeldExternally(ref)) {
      _syncedAt[ref] = now();
    }
    if (sessions.store.peek(ref)?.execution?.kind.known == ExecutionKind.idle &&
        stopState(ref).phase != SessionStopPhase.requesting) {
      _stops.remove(ref);
    }
    _replies.removeWhere(
      (key, _) => key.$1 == ref && sessions.request(ref, key.$2) == null,
    );
    _syncApproval(ref);
    publish(ref);
    considerAutoApproval();
    _settle(ref);
  }

  void _policyChanged() {
    if (closed || !_started) return;
    for (final ref in _watched) {
      _syncApproval(ref);
    }
    considerAutoApproval();
  }

  void _syncApproval(SessionRef ref) {
    if (!_mutable(ref) || permissionModes?.loaded != true) return;
    final wantsYolo = permissionModes!.effectiveFor(ref).answering;
    final hostDiffers = sessions.isHostApprovalYolo(ref) != wantsYolo;
    final liveNeedsTighten = !wantsYolo && sessions.isRunApprovalYolo(ref);
    if (!hostDiffers && !liveNeedsTighten) {
      _approvalRetries.remove(ref)?.cancel();
      return;
    }
    if (!wantsYolo && !_approvalInFlight.add(ref)) return;
    var succeeded = false;
    unawaited(
      sessions
          .setApproval(ref, yolo: wantsYolo)
          .then(
            (_) {
              succeeded = true;
              _approvalRetries.remove(ref)?.cancel();
            },
            onError: (Object _) {
              if (!wantsYolo && _current && _watched.contains(ref)) {
                _approvalRetries.remove(ref)?.cancel();
                _approvalRetries[ref] = Timer(const Duration(seconds: 2), () {
                  _approvalRetries.remove(ref);
                  if (_current && _watched.contains(ref)) _syncApproval(ref);
                });
              }
            },
          )
          .whenComplete(() {
            if (!wantsYolo) {
              _approvalInFlight.remove(ref);
              if (succeeded &&
                  _current &&
                  _watched.contains(ref) &&
                  sessions.isRunApprovalYolo(ref)) {
                _syncApproval(ref);
              }
            }
          }),
    );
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
          .settle(ref)
          .then(
            (changed) {
              if (closed) return;
              if (changed) publish(ref);
            },
            onError: (Object _) {
              if (!closed) _scheduleSettle(ref, const Duration(seconds: 1));
            },
          )
          .whenComplete(() => _settling.remove(ref)),
    );
  }

  void _connectionChanged(HostServerPhase phase) {
    for (final feed in _feeds) {
      feed.add(SessionCatalogConnection(phase == HostServerPhase.live));
    }
    if (phase == HostServerPhase.live) {
      wake();
      return;
    }
    for (final ref in _watched) {
      publish(ref);
    }
  }

  void wake() {
    if (closed || !_started || server.phase != HostServerPhase.live) return;
    for (final ref in _watched) {
      unawaited(sessions.refresh(ref).onError((_, _) {}));
    }
  }

  SessionCatalogChanges feed() {
    late final HostCatalogFeed feed;
    feed = HostCatalogFeed(() {
      _feeds.remove(feed);
      onIdle();
    }, server.phase == HostServerPhase.live);
    _feeds.add(feed);
    return feed;
  }

  SessionStopState stopState(SessionRef ref) =>
      _stops[ref] ?? const SessionStopState();

  bool canStop(SessionRef ref) {
    final execution = sessions.store.peek(ref)?.execution?.kind.known;
    return _current &&
        _phase(ref).$1 == SessionLivePhase.live &&
        sessions.liveRun(ref)?.alive == true &&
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
    OmpSendOutcome? outcome;
    try {
      outcome = await sessions.stop(ref);
    } on Object {
      // Unconfirmed stop when transport fails.
    }
    if (closed || !_watched.contains(ref)) return;
    final owner = SessionOwner(ref);
    _stops[ref] = SessionStopState(
      phase: switch (outcome) {
        OmpSendOutcome.written => SessionStopPhase.requested,
        OmpSendOutcome.rejected ||
        OmpSendOutcome.dead => SessionStopPhase.refused,
        _ => SessionStopPhase.unconfirmed,
      },
      receipt: outcome == OmpSendOutcome.written
          ? CommandReceipt.accepted(id: id, owner: owner)
          : null,
    );
    publish(ref);
  }

  SessionPermissionReplyState replyState(SessionRef ref, InteractionId id) =>
      _replies[(ref, id)] ?? const SessionPermissionReplyState();

  bool canReply(SessionRef ref, InteractionRequest request) =>
      _mutable(ref) &&
      sessions.liveRun(ref)?.alive == true &&
      request.owner == SessionOwner(ref) &&
      sessions.request(ref, request.id)?.request.identityKey ==
          request.identityKey &&
      !replyState(ref, request.id).busy;

  Future<void> reply(
    SessionRef ref,
    InteractionRequest request,
    InteractionResponse response,
    CommandId id, {
    bool Function()? allowed,
    bool decline = false,
  }) async {
    if (!canReply(ref, request)) return;
    final interaction = sessions.request(ref, request.id);
    if (interaction == null) return;
    final Map<String, Object?> fields;
    try {
      fields = decline ? interaction.dismiss() : interaction.answer(response);
    } on ArgumentError {
      _replies[(ref, request.id)] = SessionPermissionReplyState(
        phase: SessionPermissionReplyPhase.refused,
        receipt: CommandReceipt.rejected(
          id: id,
          owner: SessionOwner(ref),
          error: ErrorInfo(
            kind: const OpenValue.known(ErrorKind.protocol),
            rawType: 'invalidAnswer',
            rawMessage: 'invalidAnswer',
          ),
        ),
      );
      publish(ref);
      return;
    }
    if (allowed?.call() == false) return;
    final expectedRunId = sessions.liveRun(ref)?.runId;
    final key = (ref, request.id);
    _replies[key] = const SessionPermissionReplyState(
      phase: SessionPermissionReplyPhase.requesting,
    );
    publish(ref);
    OmpSendOutcome? outcome;
    try {
      outcome = await sessions.respond(
        ref,
        interaction.dialogId,
        fields,
        allowed: allowed,
        expectedRunId: expectedRunId,
        expectedRequestId: request.id,
        expectedIdentityKey: request.identityKey,
      );
    } on Object {
      // Unconfirmed answer on dropped transport.
    }
    if (closed || !_replies.containsKey(key)) return;
    if (outcome == OmpSendOutcome.withdrawn) {
      _replies.remove(key);
      if (allowed != null) _autoAttempted.remove(key);
      publish(ref);
      return;
    }
    _replies[key] = SessionPermissionReplyState(
      phase: switch (outcome) {
        OmpSendOutcome.written => SessionPermissionReplyPhase.requested,
        OmpSendOutcome.alreadyAnswered => SessionPermissionReplyPhase.idle,
        OmpSendOutcome.rejected ||
        OmpSendOutcome.dead => SessionPermissionReplyPhase.refused,
        _ => SessionPermissionReplyPhase.unconfirmed,
      },
    );
    publish(ref);
  }

  bool _skips(SessionRef ref) =>
      permissionModes?.loaded == true &&
      permissionModes!.effectiveFor(ref).answering;

  SessionAccessNotice accessNotice(SessionRef ref) {
    final run = _started && isLive(ref) ? sessions.liveRun(ref) : null;
    if (run == null || !run.alive) return SessionAccessNotice.none;
    final skips = _skips(ref);
    if (!skips) {
      return sessions.isRunEverYolo(ref) || run.approvalYolo
          ? SessionAccessNotice.nextMessage
          : SessionAccessNotice.none;
    }
    return !sessions.isRunApprovalYolo(ref)
        ? SessionAccessNotice.nextMessage
        : SessionAccessNotice.none;
  }

  bool _autoAllowed(SessionRef ref) =>
      _skips(ref) &&
      handles.any((handle) => handle.session == ref && handle.watching);

  void considerAutoApproval() {
    if (closed || !_started) return;
    for (final ref in _watched.where(_autoAllowed)) {
      final requests = sessions.store.peek(ref)?.interactions ?? const [];
      for (final request in requests) {
        final choice = request.automaticChoice;
        if (choice == null ||
            !canReply(ref, request) ||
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

  bool isLoading(SessionRef ref) =>
      _current &&
      server.phase != HostServerPhase.waiting &&
      !sessions.isHeldExternally(ref) &&
      switch (_phase(ref)) {
        (
          SessionLivePhase.connecting ||
              SessionLivePhase.hydrating ||
              SessionLivePhase.reconnecting,
          null,
        ) =>
          true,
        _ => false,
      };

  SessionSelectionState selectionState(SessionRef ref) {
    final live = sessions.catalog;
    final cached = data.catalog(version);
    final models = ompSafeModels(live?.models ?? cached?.models);
    final previous = _selections[ref];
    final current = sessions.selection(ref);
    return SessionSelectionState(
      selection: previous?.phase == SessionSelectionPhase.pending
          ? previous!.selection
          : current.modelId == null
          ? null
          : ompAppSelection(current),
      models: models,
      agents: const [],
      agentsSupported: false,
      modes: const [],
      providers: ompProvidersOf(models),
      loading: isLoading(ref),
      modelUnavailable: isLive(ref) && models.isEmpty
          ? SessionSelectionUnavailable.emptyCatalog
          : null,
      phase: previous?.phase ?? SessionSelectionPhase.idle,
      notice: previous?.notice ?? SessionSelectionNotice.none,
      receipt: previous?.receipt,
    );
  }

  bool canChangeSelection(SessionRef ref) =>
      _mutable(ref) && _selections[ref]?.phase != SessionSelectionPhase.pending;

  Future<void> changeSelection(
    SessionRef ref,
    Selection pick,
    CommandId id,
  ) async {
    if (!canChangeSelection(ref)) return;
    _selections[ref] = SessionSelectionState(
      selection: ompAppSelection(pick),
      phase: SessionSelectionPhase.pending,
    );
    publish(ref);
    var refused = false;
    try {
      refused = !await sessions.setSelection(ref, ompLaunchSelection(pick));
    } on ArgumentError {
      refused = true;
    } on Object {
      // Unconfirmed selection change.
    }
    if (closed || !_watched.contains(ref)) return;
    _selections[ref] = SessionSelectionState(
      phase: SessionSelectionPhase.idle,
      notice: refused
          ? SessionSelectionNotice.refused
          : SessionSelectionNotice.none,
    );
    publish(ref);
  }

  Future<void> refreshSelection(SessionRef ref) async {
    if (!_mutable(ref) ||
        _selections[ref]?.phase == SessionSelectionPhase.pending) {
      return;
    }
    if (sessions.catalog == null || sessions.catalog!.models.isEmpty) {
      await _discoverModels();
    }
    publish(ref);
  }

  SessionOlderHistoryState older(SessionRef ref) => SessionOlderHistoryState(
    loading: false,
    failure: null,
    trimmed:
        (sessions.store.peek(ref)?.timeline.length ?? 0) >=
        sessions.store.limits.maxItems,
  );

  Future<void> close() async {
    if (closed) return;
    closed = true;
    for (final timer in _retries.values) {
      timer.cancel();
    }
    _retries.clear();
    for (final timer in _approvalRetries.values) {
      timer.cancel();
    }
    _approvalRetries.clear();
    _approvalInFlight.clear();
    unawaited(terminals.close());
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
