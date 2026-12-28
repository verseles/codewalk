import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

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
import 'antigravity_attachments.dart';
import 'antigravity_files.dart';
import 'antigravity_live_data.dart';
import 'antigravity_live_handle.dart';
import 'antigravity_models.dart';
import 'antigravity_outbox.dart';
import 'antigravity_project_files.dart';
import 'antigravity_servers.dart';
import 'antigravity_support.dart';
import 'antigravity_terminal.dart';
import 'antigravity_workspace.dart';

/// One server's shared watches, policy and mutation fences.
final class AntigravitySlot {
  AntigravitySlot({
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
    this.workspace = const AntigravityWorkspaceHooks(),
  });

  final AntigravityLease lease;
  final EndpointProfile profile;
  final EndpointCredential credential;
  final AntigravityFilesOpener files;
  final bool Function() current;
  final void Function() onIdle;
  final PermissionModePolicy? permissionModes;
  final PayloadStore? payloads;
  final KeySerialExecutor queue;
  final DateTime Function() now;
  final AttachmentBlobRepository? blobs;
  final AntigravityWorkspaceHooks workspace;
  AntigravityServer get server => lease.server;
  AntigravityLiveData get data => server.data;

  late final AntigravitySessions sessions;
  late final String version;
  late final AntigravityAttachments attachments = antigravityAttachmentsFor(
    server,
    blobs: blobs,
    usable: () => !closed && _current,
    openUploads: workspace.uploads,
  );
  late final AntigravityTerminals terminals = antigravityTerminalsFor(
    server,
    open: workspace.pty,
  );
  AntigravityOutbox? outbox;
  bool _started = false;
  bool closed = false;
  int opening = 0;
  final handles = <AntigravityLiveHandle>{};
  final _feeds = <_AntigravityFeed>{};
  final _subscriptions = <StreamSubscription<Object?>>[];
  final _stops = <SessionRef, SessionStopState>{};
  final _replies = <(SessionRef, InteractionId), SessionPermissionReplyState>{};
  final _autoAttempted = <(SessionRef, InteractionId)>{};
  final _selections = <SessionRef, SessionSelectionState>{};
  final _sendingCommands = <SessionRef>{};
  final _settling = <SessionRef>{};
  final _retries = <SessionRef, Timer>{};
  String? _savedCatalogJson;
  bool _waking = false;
  bool _wakePending = false;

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
    final path = server.agyPath;
    if (path == null) throw const FormatException('Missing Antigravity path');
    final observedVersion = antigravityVersion(server);
    await data.loadCatalog(observedVersion);
    if (!_current) {
      throw const SessionLiveException(SessionLiveFailure.sourceChanged);
    }
    if (_started) return;
    version = observedVersion;
    sessions = AntigravitySessions(
      runs: server.runs,
      harness: server.harness,
      agyPath: path,
      version: version,
      resolveLaunchDirectory: _canonical,
      skipPermissions: _skips,
      now: now,
    );
    data.liveSessions = sessions;
    if (payloads case final store?) {
      outbox = AntigravityOutbox(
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
    _subscriptions
      ..add(sessions.changed.listen(_changed))
      ..add(sessions.listChanges.listen(_listChanged))
      ..add(server.changes.listen(_connectionChanged));
    permissionModes?.addListener(considerAutoApproval);
  }

  String? _directory(SessionRef ref) =>
      sessions.store.peek(ref)?.info?.project?.canonicalDirectory ??
      data.created[ref.nativeId]?.info.project?.canonicalDirectory ??
      data.listed(ref.nativeId)?.directory;

  String? directoryOf(SessionRef ref) => _directory(ref);

  AntigravityProjectFiles projectFilesFor(
    String root,
    bool Function() usable,
  ) => antigravityProjectFilesFor(
    server,
    ProjectRef(server.harness.host, root),
    usable,
    openSftp: workspace.sftp,
  );

  Future<String?> _canonical(String path) async {
    if (!_current || !path.startsWith('/')) return null;
    try {
      final remote = await files(server);
      String? canonical;
      try {
        final resolved = await remote.canonical(path);
        if (resolved == null || !resolved.startsWith('/')) return null;
        final isDirectory = await remote.isDirectory(resolved) == true;
        canonical = isDirectory ? resolved : null;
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
    final chosen = antigravityLaunchSelection(selection);
    final result = await sessions.create(
      project: ProjectRef(server.harness.host, directory),
      selection: chosen,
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
    final createdAt = now();
    final run = sessions.liveRun(ref);
    final name = title?.trim();
    data.created[ref.nativeId] = SessionSummary(
      info: SessionInfo(
        ref: ref,
        title: name == null || name.isEmpty ? 'Antigravity' : name,
        project: result.project,
        ownership: antigravityOwnership(true, run?.runId, createdAt),
      ),
      updatedAt: createdAt,
      createdAt: createdAt,
    );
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

  AntigravityLiveHandle open(SessionRef ref, {required bool watching}) {
    final handle = AntigravityLiveHandle(this, ref, watching: watching);
    handles.add(handle);
    final listed = data.listed(ref.nativeId);
    sessions.watch(
      ref,
      directory:
          data.created[ref.nativeId]?.info.project?.canonicalDirectory ??
          listed?.directory,
      title: listed?.title,
    );
    considerAutoApproval();
    _scheduleSettle(ref, const Duration(seconds: 1));
    return handle;
  }

  bool isLive(SessionRef ref) =>
      _current && _phase(ref).$1 == SessionLivePhase.live;

  void release(AntigravityLiveHandle handle) {
    if (!handles.remove(handle)) return;
    final ref = handle.session;
    sessions.unwatch(ref);
    if (!_watched.contains(ref)) {
      _retries.remove(ref)?.cancel();
      _stops.remove(ref);
      _selections.remove(ref);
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
      lastSyncedAt: sessions.syncedAt(ref),
      stale: phase != SessionLivePhase.live && sessions.syncedAt(ref) != null,
      state: sessions.store.peek(ref),
    );
  }

  (SessionLivePhase, SessionLiveFailure?) _phase(SessionRef ref) =>
      switch (server.phase) {
        _ when closed => (SessionLivePhase.closed, null),
        AntigravityServerPhase.closed => (SessionLivePhase.closed, null),
        AntigravityServerPhase.waiting => (SessionLivePhase.reconnecting, null),
        AntigravityServerPhase.connecting => (
          sessions.syncedAt(ref) == null
              ? SessionLivePhase.connecting
              : SessionLivePhase.reconnecting,
          null,
        ),
        AntigravityServerPhase.refused => (
          switch (antigravityLiveRefusal(server)) {
            SessionLiveFailure.authenticationRequired ||
            SessionLiveFailure.harnessSignedOut =>
              SessionLivePhase.authRequired,
            _ => SessionLivePhase.incompatible,
          },
          antigravityLiveRefusal(server),
        ),
        AntigravityServerPhase.live => switch (sessions.phase(ref)) {
          AntigravityWatchPhase.offline ||
          AntigravityWatchPhase.reading => (SessionLivePhase.hydrating, null),
          AntigravityWatchPhase.failed => (
            SessionLivePhase.degraded,
            SessionLiveFailure.unavailable,
          ),
          AntigravityWatchPhase.live
              when sessions.liveRun(ref) != null && !sessions.isAttached(ref) =>
            (SessionLivePhase.reconnecting, null),
          AntigravityWatchPhase.live => (SessionLivePhase.live, null),
        },
      };

  bool readOnly(SessionRef ref) => sessions.isReadOnly(ref);
  bool _mutable(SessionRef ref) =>
      _current && !readOnly(ref) && _phase(ref).$1 == SessionLivePhase.live;
  bool canSend(SessionRef ref) =>
      _mutable(ref) &&
      !_sendingCommands.contains(ref) &&
      !sessions.isCompacting(ref) &&
      _selectionPhase(ref) == SessionSelectionPhase.idle;

  bool advertises(SessionRef ref, String name) =>
      sessions.commands(ref).any((command) => command.id == name);

  bool commandPending(SessionRef ref) => _sendingCommands.contains(ref);

  bool canSendIdleCommand(SessionRef ref) {
    final state = sessions.store.peek(ref);
    return canSend(ref) &&
        state?.execution?.kind.known == ExecutionKind.idle &&
        state!.pending.isEmpty;
  }

  Future<CommandReceipt> sendIdleCommand(
    SessionRef ref,
    CommandId id,
    String name, {
    String arguments = '',
  }) async {
    _sendingCommands.add(ref);
    publish(ref);
    try {
      return await sessions.send(
        ref,
        id,
        text: arguments.isEmpty ? '/$name' : '/$name $arguments',
        advertisedCommand: name,
      );
    } finally {
      _sendingCommands.remove(ref);
      if (_current) publish(ref);
    }
  }

  void publish(SessionRef ref) {
    final viewNow = view(ref);
    for (final handle in handles.toList()) {
      if (handle.session == ref) handle.emit(viewNow);
    }
  }

  void _saveCatalog(SessionRef ref) {
    final live = sessions.catalog(ref);
    final commands = sessions.commands(ref);
    if ((live == null || live.models.isEmpty) && commands.isEmpty) return;
    final current = data.catalog(version);
    final snapshot = live != null && live.models.isNotEmpty
        ? AntigravityCatalog.fromLive(version, live, commands)
        : (current ?? AntigravityCatalog.empty(version)).withCommands([
            for (final entry in antigravityCommandEntries(commands)) entry.id,
          ]);
    final json = jsonEncode(snapshot.toJson());
    if (json == _savedCatalogJson) return;
    _savedCatalogJson = json;
    unawaited(data.saveCatalog(version, snapshot));
  }

  void _changed(SessionRef ref) {
    _saveCatalog(ref);
    if (sessions.store.peek(ref)?.execution?.kind.known == ExecutionKind.idle &&
        stopState(ref).phase != SessionStopPhase.requesting &&
        !sessions.stopRequested(ref)) {
      _stops.remove(ref);
    }
    _replies.removeWhere(
      (key, _) => key.$1 == ref && sessions.interaction(ref, key.$2) == null,
    );
    // Once a read after the pick told what became of it, a change that the
    // run did not answer holds the selection by itself, until the reply.
    if (_selections[ref]?.phase == SessionSelectionPhase.unconfirmed &&
        isLive(ref) &&
        (sessions.hasUnansweredSelection(ref) ||
            sessions.hasSettledSelection(ref))) {
      _selections.remove(ref);
    }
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

  void _connectionChanged(AntigravityServerPhase phase) {
    for (final feed in _feeds) {
      feed.add(SessionCatalogConnection(phase == AntigravityServerPhase.live));
    }
    if (phase == AntigravityServerPhase.live) {
      // The reconnect's hydration publishes the next view. Announcing the
      // previous snapshot as live first lets a grace send race that refresh.
      wake();
      return;
    }
    for (final ref in _watched) {
      publish(ref);
    }
  }

  void wake() {
    if (closed || !_started || server.phase != AntigravityServerPhase.live) {
      return;
    }
    if (_waking) {
      _wakePending = true;
      return;
    }
    _waking = true;
    unawaited(
      Future.wait([
        for (final ref in _watched) sessions.reattach(ref),
      ]).then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
        _waking = false;
        // Some watches may have finished before the latest reconnect.
        if (_wakePending) {
          _wakePending = false;
          wake();
        }
      }),
    );
  }

  SessionCatalogChanges feed() {
    late final _AntigravityFeed feed;
    feed = _AntigravityFeed(() {
      _feeds.remove(feed);
      onIdle();
    }, server.phase == AntigravityServerPhase.live);
    _feeds.add(feed);
    return feed;
  }

  void _listChanged(AntigravityListChange change) {
    for (final feed in _feeds) {
      feed.add(switch (change) {
        AntigravityListChange.runs ||
        AntigravityListChange.sessions => const SessionCatalogChanged(),
        AntigravityListChange.activity => const SessionActivityChanged(),
      });
    }
  }

  SessionStopState stopState(SessionRef ref) =>
      _stops[ref] ?? const SessionStopState();

  bool canStop(SessionRef ref) {
    final execution = sessions.store.peek(ref)?.execution?.kind.known;
    return _current &&
        _phase(ref).$1 == SessionLivePhase.live &&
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
    bool decline = false,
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
        decline: decline,
      );
    } on Object {
      // A dropped transport cannot confirm the answer.
    }
    if (closed || !_replies.containsKey(key)) return;
    _replies[key] = SessionPermissionReplyState(
      phase: switch (receipt?.state.known) {
        ReceiptState.accepted => SessionPermissionReplyPhase.requested,
        ReceiptState.rejected
            when receipt?.error?.rawType == 'alreadyAnswered' ||
                receipt?.error?.rawType == 'AlreadyAnswered' =>
          SessionPermissionReplyPhase.idle,
        ReceiptState.rejected ||
        ReceiptState.unavailable => SessionPermissionReplyPhase.refused,
        _ => SessionPermissionReplyPhase.unconfirmed,
      },
      receipt: receipt,
    );
    publish(ref);
  }

  /// Whether this device wants nothing asked in [ref]: the runs it starts then
  /// skip permission requests, open here or not (#745).
  bool _skips(SessionRef ref) =>
      permissionModes?.loaded == true &&
      permissionModes!.effectiveFor(ref).answering;

  SessionAccessNotice accessNotice(SessionRef ref) =>
      switch (_started && isLive(ref) ? sessions.access(ref) : null) {
        AntigravityAccess.nextStart => SessionAccessNotice.nextMessage,
        AntigravityAccess.asks when !_mayPlan(ref) =>
          SessionAccessNotice.answeredHere,
        _ => SessionAccessNotice.none,
      };

  /// Plan is only an instruction before the prompt to agy, which holds nothing
  /// back by itself: what it asks there is the user's to answer. So is it while
  /// any change of the selection has no known outcome: whoever asked for it,
  /// here or in another client, it may be a move to Plan.
  bool _mayPlan(SessionRef ref) =>
      sessions.selection(ref).modeId == 'plan' ||
      _selectionPhase(ref) != SessionSelectionPhase.idle;

  bool _autoAllowed(SessionRef ref) =>
      permissionModes?.loaded == true &&
      permissionModes!.effectiveFor(ref).answering &&
      !_mayPlan(ref) &&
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

  List<CatalogEntry> commandsFor(SessionRef ref) {
    final live = antigravityCommandEntries(sessions.commands(ref));
    if (live.isNotEmpty || sessions.syncedAt(ref) != null) return live;
    return data.catalog(version)?.commandEntries ?? const [];
  }

  /// Whether an opened conversation is still being read, so its picker waits.
  /// One held elsewhere, offline or failed has nothing to wait for.
  bool isLoading(SessionRef ref) =>
      _current &&
      server.phase != AntigravityServerPhase.waiting &&
      !(server.phase == AntigravityServerPhase.live &&
          sessions.phase(ref) == AntigravityWatchPhase.live &&
          sessions.liveRun(ref) != null &&
          !sessions.isAttached(ref)) &&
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

  /// A change that the run took and has not answered may still apply, so it
  /// stays unconfirmed however often it is read again.
  SessionSelectionPhase _selectionPhase(SessionRef ref) =>
      switch (_selections[ref]?.phase) {
        null || SessionSelectionPhase.idle =>
          sessions.hasUnansweredSelection(ref)
              ? SessionSelectionPhase.unconfirmed
              : SessionSelectionPhase.idle,
        final phase => phase,
      };

  SessionSelectionState selectionState(SessionRef ref) {
    final native = sessions.selection(ref);
    final live = sessions.catalog(ref);
    final cached = data.catalog(version);
    final previous = _selections[ref];
    final phase = _selectionPhase(ref);
    final models = antigravityModels(
      live?.models ?? (isLive(ref) ? null : cached?.models),
    );
    return SessionSelectionState(
      // A pick shows while it is applied; the run's own selection is back as
      // soon as it settles.
      selection: previous?.phase == SessionSelectionPhase.pending
          ? previous!.selection
          : sessions.syncedAt(ref) == null && native.modelId == null
          ? null
          : antigravityAppSelection(native),
      models: models,
      agents: const [],
      agentsSupported: false,
      modes: antigravityModes(live?.modes ?? cached?.modes, native),
      providers: antigravityProviders,
      loading: isLoading(ref),
      modelUnavailable: isLive(ref) && models.isEmpty
          ? SessionSelectionUnavailable.emptyCatalog
          : null,
      phase: phase,
      notice: previous?.notice ?? SessionSelectionNotice.none,
      receipt: previous?.receipt,
      awaitingReport:
          phase == SessionSelectionPhase.unconfirmed &&
          _mutable(ref) &&
          sessions.hasUnansweredSelection(ref),
    );
  }

  bool canChangeSelection(SessionRef ref) =>
      _mutable(ref) &&
      _selections[ref]?.phase != SessionSelectionPhase.pending &&
      !sessions.hasUnansweredSelection(ref);

  /// Applies [pick], what the user chose over the current selection.
  Future<void> changeSelection(
    SessionRef ref,
    Selection pick,
    CommandId id,
  ) async {
    if (!canChangeSelection(ref)) return;
    final change = SelectionChange(selection: pick);
    _selections[ref] = SessionSelectionState(
      selection: antigravityAppSelection(
        sessions.previewSelection(ref, change),
      ),
      phase: SessionSelectionPhase.pending,
    );
    publish(ref);
    CommandReceipt? receipt;
    try {
      receipt = await sessions.select(ref, change, id);
    } on Object {
      // Keep sends held until a refresh or a new pick settles the outcome.
    }
    if (closed || !_watched.contains(ref)) return;
    final accepted = receipt?.state.known == ReceiptState.accepted;
    final refused =
        receipt?.state.known == ReceiptState.rejected ||
        receipt?.state.known == ReceiptState.unavailable;
    _selections[ref] = SessionSelectionState(
      // A change known to be unanswered holds the selection by itself.
      phase: accepted || refused || sessions.hasUnansweredSelection(ref)
          ? SessionSelectionPhase.idle
          : SessionSelectionPhase.unconfirmed,
      notice: refused
          ? SessionSelectionNotice.refused
          : SessionSelectionNotice.none,
      receipt: receipt,
    );
    publish(ref);
    considerAutoApproval();
  }

  Future<void> refreshSelection(SessionRef ref) async {
    if (!_mutable(ref) ||
        _selections[ref]?.phase == SessionSelectionPhase.pending) {
      return;
    }
    // The picker asks on every open, and reading the conversation again keeps
    // it disabled meanwhile. A live one already follows the run's selection.
    // It does not ask while a change is known to be unanswered, so then the
    // user did.
    final unanswered = sessions.hasUnansweredSelection(ref);
    if (_selectionPhase(ref) == SessionSelectionPhase.unconfirmed ||
        (sessions.catalog(ref)?.models.isEmpty ?? true)) {
      await sessions.refresh(ref);
      if (!_mutable(ref)) return;
    }
    if (unanswered &&
        sessions.hasUnansweredSelection(ref) &&
        sessions.store.peek(ref)?.execution?.kind.known == ExecutionKind.idle) {
      // The reply may never come. Nothing else is under way in this run, and
      // without it the conversation goes on from what was confirmed last.
      await sessions.stopUnanswered(ref, mintCommandId());
      if (!_mutable(ref)) return;
    }
    _selections.remove(ref);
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

final class _AntigravityFeed implements SessionCatalogChanges {
  _AntigravityFeed(this._closed, this._live);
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
