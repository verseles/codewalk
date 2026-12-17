import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../shared/sessions/permission_mode.dart';
import '../../../shared/sessions/session_attachments.dart';
import '../../../shared/sessions/session_catalog_changes.dart';
import '../../../shared/sessions/session_goal.dart';
import '../../../shared/sessions/session_live_source.dart';
import '../../../shared/sessions/session_permission_reply.dart';
import '../../../shared/sessions/session_selection.dart';
import '../../../shared/sessions/session_side_question.dart';
import '../../../shared/sessions/session_stop.dart';
import '../../../shared/sessions/session_unrestricted.dart';
import '../../storage/payload_store.dart';
import 'codex_attachments.dart';
import 'codex_composer_catalog.dart';
import 'codex_live_handle.dart';
import 'codex_models.dart';
import 'codex_outbox.dart';
import 'codex_servers.dart';
import 'codex_terminal.dart';

part 'codex_unrestricted.dart';

/// Everything the open conversations of one Codex server share: their views,
/// what is being answered, stopped or changed, and who may be answered for.
final class CodexSlot {
  CodexSlot(
    this._lease, {
    required this.credential,
    this.onIdle,
    this.permissionModes,
    PayloadStore? payloads,
    AttachmentBlobRepository? blobs,
    DateTime Function()? now,
  }) : attachments = CodexAttachments(_lease.server, blobs: blobs),
       composerCatalog = CodexComposerCatalog(_lease.server),
       terminals = CodexTerminals(_lease.server) {
    outbox = CodexOutbox(
      server,
      payloads: payloads,
      blobs: blobs,
      now: now,
      onSettled: _checkIdle,
      encode: (session, draft) => attachments.encode(
        draft,
        acceptsImages:
            selectionState(
              session,
            ).effectiveCatalogModel?.inputModalities['image'] !=
            false,
      ),
    );
    _subscriptions
      ..add(server.sessions.changed.listen(_changed))
      ..add(server.link.changes.listen((_) => _linkChanged()))
      ..add(server.sessions.listChanges.listen(_listChanged));
    permissionModes?.addListener(considerAutoApproval);
    if (server.link.phase == CodexLinkPhase.live) {
      unawaited(_unrestricted.readRequirements());
    }
  }

  final CodexLease _lease;
  final EndpointCredential credential;

  /// Called when nobody uses it any more.
  final void Function(CodexSlot slot)? onIdle;

  /// How many wait for the connection to open a conversation or the feed.
  int opening = 0;
  final PermissionModePolicy? permissionModes;
  CodexServer get server => _lease.server;
  EndpointProfile get profile => server.profile;
  CodexSessions get sessions => server.sessions;
  late final CodexOutbox outbox;
  final CodexAttachments attachments;
  final CodexComposerCatalog composerCatalog;
  final CodexTerminals terminals;
  late final _unrestricted = CodexUnrestricted(this);
  CodexUnrestricted get unrestricted => _unrestricted;

  /// The conversations going back or summing up, and the commands being ended.
  final turnActions = <SessionRef>{};
  final stoppingShells = <(SessionRef, String)>{};

  final handles = <CodexLiveHandle>{};
  final _subscriptions = <StreamSubscription<Object?>>[];
  final _stops = <SessionRef, (SessionStopState, String)>{};
  final _replies = <InteractionId, (SessionRef, SessionPermissionReplyState)>{};
  final _selections = <SessionRef, SessionSelectionState>{};
  final _goals = <SessionRef>{};

  /// What the user or the policy answered here, by what was asked: asked
  /// again after a reconnect, it is the user's to answer.
  final _answered = <String>{};
  final _feeds = <_Feed>{};
  List<ModelEntry>? _models;
  bool _modelsFailed = false;
  List<CatalogEntry> _modes = const [];
  bool isClosed = false;

  // --- conversations -------------------------------------------------------

  CodexLiveHandle lease(SessionRef session, {required bool watching}) {
    final handle = CodexLiveHandle(this, session, watching: watching);
    handles.add(handle);
    sessions.watch(session);
    if (_models == null) unawaited(_readModels());
    return handle;
  }

  void release(CodexLiveHandle handle) {
    if (!handles.remove(handle)) return;
    sessions.unwatch(handle.session);
    _checkIdle();
  }

  SessionLiveView view(SessionRef ref) {
    final (phase, failure) = _phase(ref);
    return SessionLiveView(
      session: ref,
      phase: phase,
      failure: failure,
      version: server.link.assessment?.version,
      lastSyncedAt: sessions.syncedAt(ref),
      stale: phase != SessionLivePhase.live,
      state: phase == SessionLivePhase.evicted
          ? null
          : sessions.store.peek(ref),
    );
  }

  (SessionLivePhase, SessionLiveFailure?) _phase(SessionRef ref) {
    if (isClosed) return (SessionLivePhase.closed, null);
    switch (server.link.phase) {
      case CodexLinkPhase.closed:
        return (SessionLivePhase.closed, null);
      case CodexLinkPhase.refused:
        return codexRefusal(server.link.assessment);
      case CodexLinkPhase.waiting:
        return (SessionLivePhase.reconnecting, SessionLiveFailure.connection);
      case CodexLinkPhase.connecting:
        return (
          sessions.syncedAt(ref) == null
              ? SessionLivePhase.connecting
              : SessionLivePhase.reconnecting,
          null,
        );
      case CodexLinkPhase.live:
        return switch (sessions.phase(ref)) {
          CodexWatchPhase.live => (SessionLivePhase.live, null),
          CodexWatchPhase.offline ||
          CodexWatchPhase.reading => (SessionLivePhase.hydrating, null),
          CodexWatchPhase.missing => (
            SessionLivePhase.evicted,
            SessionLiveFailure.notFound,
          ),
          CodexWatchPhase.failed => (
            SessionLivePhase.degraded,
            SessionLiveFailure.timeout,
          ),
        };
    }
  }

  bool isLive(SessionRef ref) => _phase(ref).$1 == SessionLivePhase.live;

  void _changed(SessionRef ref) {
    _unrestricted.settleRead(ref);
    final running = sessions.runningTurn(ref);
    if (_stops[ref] case (_, final turn) when turn != running) {
      _stops.remove(ref);
    }
    // A read since the connection was lost tells which settings hold.
    if (_selections[ref]?.phase == SessionSelectionPhase.unconfirmed &&
        isLive(ref)) {
      _selections.remove(ref);
    }
    final open = {
      for (final request
          in sessions.store.peek(ref)?.interactions ??
              const <InteractionRequest>[])
        request.id,
    };
    _replies.removeWhere((id, reply) => reply.$1 == ref && !open.contains(id));
    publish(ref);
    _autoApprove(ref);
  }

  void _linkChanged() {
    final live = server.link.phase == CodexLinkPhase.live;
    if (!live) {
      _stops.clear();
      _replies.clear();
    } else {
      unawaited(_unrestricted.readRequirements());
    }
    for (final feed in _feeds) {
      feed.add(SessionCatalogConnection(live));
    }
    for (final ref in {for (final handle in handles) handle.session}) {
      publish(ref);
    }
    if (live) unawaited(_readModels());
  }

  void publish(SessionRef ref) {
    final now = view(ref);
    for (final handle in handles.toList()) {
      if (handle.session == ref) handle.emit(now);
    }
  }

  // --- the list's feed -----------------------------------------------------

  SessionCatalogChanges feed() {
    late final _Feed feed;
    feed = _Feed(() {
      _feeds.remove(feed);
      _checkIdle();
    }, server.link.phase == CodexLinkPhase.live);
    _feeds.add(feed);
    return feed;
  }

  bool get hasFeeds => _feeds.isNotEmpty;

  void _checkIdle() {
    if (!isClosed &&
        handles.isEmpty &&
        _feeds.isEmpty &&
        opening == 0 &&
        !_unrestricted.writing &&
        !outbox.busy) {
      onIdle?.call(this);
    }
  }

  void _listChanged(CodexListChange change) {
    for (final feed in _feeds) {
      feed.add(switch (change) {
        CodexListChange.threads => const SessionCatalogChanged(),
        CodexListChange.activity => const SessionActivityChanged(),
      });
    }
  }

  // --- stopping ------------------------------------------------------------

  SessionStopState stopState(SessionRef ref) =>
      _stops[ref]?.$1 ?? const SessionStopState();

  bool canStop(SessionRef ref) =>
      isLive(ref) && sessions.runningTurn(ref) != null && !stopState(ref).busy;

  Future<void> stop(SessionRef ref, CommandId id) async {
    final turn = sessions.runningTurn(ref);
    if (turn == null || !canStop(ref)) return;
    void set(SessionStopPhase phase, [CommandReceipt? receipt]) {
      _stops[ref] = (SessionStopState(phase: phase, receipt: receipt), turn);
      publish(ref);
    }

    set(SessionStopPhase.requesting);
    // An interrupted goal stays active and does nothing more until the next
    // message; paused says what it is, and lets the user resume it.
    final goal = sessions.store.peek(ref)?.goal?.goal;
    if (goal?.isActive ?? false) {
      await _setGoal(ref, {'status': 'paused'});
      if (isClosed || sessions.runningTurn(ref) != turn) return;
    }
    final receipt = await codexReceipt(
      id,
      SessionOwner(ref),
      () => server.callOnTurn(ref, turn, 'turn/interrupt', {
        'threadId': ref.nativeId,
        'turnId': turn,
      }),
    );
    if (isClosed || sessions.runningTurn(ref) != turn) return;
    set(switch (receipt.state.known) {
      ReceiptState.accepted => SessionStopPhase.requested,
      ReceiptState.rejected => SessionStopPhase.refused,
      _ => SessionStopPhase.unconfirmed,
    }, receipt);
  }

  /// Sets or, with a null [change], clears the goal; null when it was done.
  Future<CodexCallFailure?> _setGoal(SessionRef ref, Json? change) async {
    final thread = {'threadId': ref.nativeId};
    try {
      final answer = change == null
          ? await server.link.call('thread/goal/clear', thread)
          : await server.link.call('thread/goal/set', {...thread, ...change});
      sessions.apply(
        ref,
        (meta) => GoalChanged(
          meta: meta,
          observation: GoalObservation(codexGoal(answer['goal'])),
        ),
      );
      return null;
    } on CodexCallException catch (error) {
      return error.failure;
    }
  }

  // --- requests ------------------------------------------------------------

  SessionPermissionReplyState replyState(InteractionId id) =>
      _replies[id]?.$2 ?? const SessionPermissionReplyState();

  SessionRef _owner(SessionRef shown, InteractionRequest request) =>
      switch (request.owner) {
        SessionOwner(:final session) => session,
        _ => shown,
      };

  bool canReply(SessionRef ref, InteractionRequest request) =>
      isLive(ref) &&
      !replyState(request.id).busy &&
      sessions.interaction(_owner(ref, request), request.id) != null;

  void reply(
    SessionRef ref,
    InteractionRequest request,
    InteractionResponse? response,
    CommandId id,
  ) {
    if (!canReply(ref, request)) return;
    final owner = _owner(ref, request);
    final open = sessions.interaction(owner, request.id)!;
    // Before the answer goes: it may already bring the next state.
    final first = _answered.add(open.subject);
    final sent = sessions.answer(owner, request.id, response);
    if (!sent && first) _answered.remove(open.subject);
    _replies[request.id] = (
      ref,
      SessionPermissionReplyState(
        phase: sent
            ? SessionPermissionReplyPhase.requested
            : SessionPermissionReplyPhase.refused,
        receipt: sent
            ? CommandReceipt.accepted(id: id, owner: SessionOwner(owner))
            : CommandReceipt.rejected(
                id: id,
                owner: SessionOwner(owner),
                error: ErrorInfo(
                  kind: const OpenValue.known(ErrorKind.protocol),
                  rawType: 'NotFoundError',
                  rawMessage: '',
                ),
              ),
      ),
    );
    publish(ref);
  }

  /// Answers once each request the policy allows, only in a conversation a
  /// screen shows and that is current.
  void _autoApprove(SessionRef ref) {
    final policy = permissionModes;
    if (isClosed ||
        policy == null ||
        !policy.loaded ||
        !isLive(ref) ||
        !handles.any((h) => h.session == ref && h.watching)) {
      return;
    }
    final state = sessions.store.peek(ref);
    for (final request
        in state?.interactions.toList() ?? const <InteractionRequest>[]) {
      final choice = request.automaticChoice;
      if (choice == null) continue;
      final owner = _owner(ref, request);
      final open = sessions.interaction(owner, request.id);
      if (open == null || _answered.contains(open.subject)) continue;
      final parent = state?.info?.lineage.parent;
      final mode = owner != ref
          ? policy.effectiveForChild(child: owner, parent: ref)
          : parent != null
          ? policy.effectiveForChild(child: ref, parent: parent)
          : policy.effectiveFor(ref);
      if (!mode.answering) continue;
      reply(
        ref,
        request,
        ApprovalResponse(choice.id),
        CommandId('auto_${request.id.value}'),
      );
    }
  }

  void considerAutoApproval() {
    for (final ref in {for (final handle in handles) handle.session}) {
      _autoApprove(ref);
    }
  }

  // --- model, effort and mode ----------------------------------------------

  Future<void> _readModels() async {
    try {
      final models = codexModels(await server.models());
      final modes = codexModes(await server.modes());
      if (isClosed) return;
      _models = models;
      _modes = modes;
      _modelsFailed = false;
    } on CodexCallException {
      if (isClosed) return;
      _modelsFailed = true;
    }
    for (final ref in {for (final handle in handles) handle.session}) {
      publish(ref);
    }
  }

  SessionSelectionState selectionState(SessionRef ref) {
    final change = _selections[ref] ?? const SessionSelectionState();
    final models = _models;
    return SessionSelectionState(
      selection: sessions.store.peek(ref)?.selection,
      models: models ?? const [],
      modes: _modes,
      agentsSupported: false,
      providers: codexProviders,
      loading: models == null && !_modelsFailed,
      modelUnavailable: models != null && models.isEmpty
          ? SessionSelectionUnavailable.emptyCatalog
          : models == null && _modelsFailed
          ? SessionSelectionUnavailable.serviceUnavailable
          : null,
      phase: change.phase,
      notice: change.notice,
      receipt: change.receipt,
    );
  }

  bool canChangeSelection(SessionRef ref) =>
      isLive(ref) && _selections[ref]?.phase != SessionSelectionPhase.pending;

  /// Changes what the next turns run with. The server reports the settings to
  /// every client, which is what the screen shows.
  Future<void> changeSettings(
    SessionRef ref,
    Selection Function(Selection now) change,
    CommandId id,
  ) async {
    if (!canChangeSelection(ref)) return;
    final settings = codexSettings(
      change(sessions.store.peek(ref)?.selection ?? const Selection()),
    );
    _selections[ref] = const SessionSelectionState(
      phase: SessionSelectionPhase.pending,
    );
    publish(ref);
    final receipt = await codexReceipt(
      id,
      SessionOwner(ref),
      () => server.link.call('thread/settings/update', {
        'threadId': ref.nativeId,
        ...settings,
      }),
    );
    if (isClosed) return;
    switch (receipt.state.known) {
      case ReceiptState.accepted:
        _selections.remove(ref);
      case ReceiptState.rejected:
        _selections[ref] = SessionSelectionState(
          notice: SessionSelectionNotice.refused,
          receipt: receipt,
        );
      case _:
        // A whole read tells which settings the thread has now.
        _selections[ref] = SessionSelectionState(
          phase: SessionSelectionPhase.unconfirmed,
          receipt: receipt,
        );
        await sessions.refresh(ref);
        if (isLive(ref)) _selections.remove(ref);
    }
    publish(ref);
  }

  Future<void> refreshSelection(SessionRef ref) async {
    await _readModels();
    if (_selections[ref]?.phase != SessionSelectionPhase.unconfirmed) return;
    await sessions.refresh(ref);
    if (isLive(ref)) _selections.remove(ref);
    publish(ref);
  }

  // --- goal and side question ----------------------------------------------

  SessionGoalPort goalPort(SessionRef ref, bool Function() open) =>
      _GoalPort(this, ref, open);

  SessionSideQuestionPort sideQuestionPort(
    SessionRef ref,
    bool Function() open,
  ) => _SideQuestionPort(this, ref, open);

  // -------------------------------------------------------------------------

  Future<void> close() async {
    if (isClosed) return;
    isClosed = true;
    permissionModes?.removeListener(considerAutoApproval);
    unawaited(terminals.close());
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    for (final handle in handles.toList()) {
      handles.remove(handle);
      sessions.unwatch(handle.session);
      handle.detach();
    }
    for (final feed in _feeds.toList()) {
      feed.end();
    }
    _feeds.clear();
    _lease.release();
  }
}

/// How a refused connection reads on a conversation; the server's own status
/// says the rest.
(SessionLivePhase, SessionLiveFailure) codexRefusal(
  EndpointAssessment? found,
) => switch (found?.status) {
  EndpointStatus.authenticationRequired ||
  EndpointStatus.credentialUnusable ||
  EndpointStatus.identityUnconfirmed ||
  EndpointStatus.identityChanged => (
    SessionLivePhase.authRequired,
    SessionLiveFailure.authenticationRequired,
  ),
  EndpointStatus.sshUnsupported => (
    SessionLivePhase.incompatible,
    SessionLiveFailure.unsupportedPlatform,
  ),
  _ => (SessionLivePhase.incompatible, SessionLiveFailure.incompatibleResponse),
};

/// Runs one mutation and says how it ended. It is never sent again.
Future<CommandReceipt> codexReceipt(
  CommandId id,
  DomainOwner owner,
  Future<Json> Function() run,
) async {
  try {
    await run();
    return CommandReceipt.accepted(id: id, owner: owner);
  } on CodexCallException catch (error) {
    return switch (error.failure) {
      CodexCallFailure.unanswered => CommandReceipt.uncertain(
        id: id,
        owner: owner,
        reason: 'timeout',
      ),
      CodexCallFailure.disconnected => CommandReceipt.unavailable(
        id: id,
        owner: owner,
        unavailable: CapabilityUnavailable(
          error.method,
          reason: 'disconnected',
        ),
      ),
      _ => CommandReceipt.rejected(
        id: id,
        owner: owner,
        error: ErrorInfo(
          kind: const OpenValue.known(ErrorKind.protocol),
          rawType: 'Refused',
          rawMessage: safeText(error.message ?? '', 1000),
        ),
      ),
    };
  }
}

final class _Feed implements SessionCatalogChanges {
  _Feed(this._released, this._connected);
  final void Function() _released;
  final _signals = StreamController<SessionCatalogSignal>.broadcast();
  bool _connected;

  @override
  Stream<SessionCatalogSignal> get signals => Stream.multi((listener) {
    listener.add(SessionCatalogConnection(_connected));
    final subscription = _signals.stream.listen(
      listener.add,
      onDone: listener.close,
    );
    listener.onCancel = subscription.cancel;
  });

  void add(SessionCatalogSignal signal) {
    if (signal case SessionCatalogConnection(:final connected)) {
      _connected = connected;
    }
    if (!_signals.isClosed) _signals.add(signal);
  }

  void end() => unawaited(_signals.close());

  @override
  void close() {
    _released();
    end();
  }
}

final class _GoalPort implements SessionGoalPort {
  _GoalPort(this._slot, this._ref, this._open);
  final CodexSlot _slot;
  final SessionRef _ref;
  final bool Function() _open;

  @override
  Map<String, Capability> get capabilities => {
    for (final key in GoalCapabilities.keys)
      key: Capability(
        support: const OpenValue.known(Support.native),
        verified: _slot.sessions.store.peek(_ref)?.goal != null,
      ),
  };

  @override
  bool get canAct =>
      _open() &&
      _slot.isLive(_ref) &&
      _slot.sessions.store.peek(_ref)?.goal != null &&
      !_slot._goals.contains(_ref);

  @override
  int get objectiveLimit => 4000;

  @override
  bool accepts(String objective) {
    final text = objective.trim();
    return text.isNotEmpty && text.length <= objectiveLimit;
  }

  @override
  Future<SessionGoalOutcome> act(
    SessionGoalAction action, {
    String objective = '',
  }) async {
    if (!canAct) return SessionGoalOutcome.unavailable;
    if (action == SessionGoalAction.start && !accepts(objective)) {
      return SessionGoalOutcome.rejected;
    }
    _slot._goals.add(_ref);
    try {
      final failure = await _slot._setGoal(_ref, switch (action) {
        SessionGoalAction.start => {
          'objective': objective.trim(),
          'status': 'active',
        },
        SessionGoalAction.pause => {'status': 'paused'},
        SessionGoalAction.resume => {'status': 'active'},
        SessionGoalAction.clear => null,
      });
      if (failure != null) {
        return switch (failure) {
          CodexCallFailure.refused ||
          CodexCallFailure.unsupported => SessionGoalOutcome.rejected,
          CodexCallFailure.disconnected => SessionGoalOutcome.unavailable,
          CodexCallFailure.unanswered => SessionGoalOutcome.uncertain,
        };
      }
      // A goal at rest starts no other turn, but the one it runs goes on.
      final turn = _slot.sessions.runningTurn(_ref);
      if (turn != null &&
          (action == SessionGoalAction.pause ||
              action == SessionGoalAction.clear)) {
        await _slot.stop(_ref, CommandId('goal_$turn'));
      }
      return SessionGoalOutcome.done;
    } finally {
      _slot._goals.remove(_ref);
    }
  }

  @override
  Future<void> refresh() => _slot.sessions.refreshGoal(_ref);
}

final class _SideQuestionPort implements SessionSideQuestionPort {
  _SideQuestionPort(this._slot, this._ref, this._open);
  final CodexSlot _slot;
  final SessionRef _ref;
  final bool Function() _open;

  @override
  Object get scope => _slot.profile.endpoint;

  /// The turn the answer is given from: the one that runs, or the last.
  String? get _turn =>
      _slot.sessions.runningTurn(_ref) ??
      _slot.sessions.store
          .peek(_ref)
          ?.timeline
          .map(codexTurnOf)
          .nonNulls
          .lastOrNull;

  @override
  bool get canAsk => _open() && _slot.isLive(_ref) && _turn != null;

  @override
  Future<SessionSideAnswer> ask(String question) async {
    SessionSideAnswer none(SessionSideQuestionOutcome outcome) =>
        (outcome: outcome, text: null);
    final turn = _turn;
    if (!canAsk || turn == null) {
      return none(SessionSideQuestionOutcome.unavailable);
    }
    try {
      final answer = await _slot.server.link.call('thread/sample', {
        'threadId': _ref.nativeId,
        'prompt': question,
        'expectedTurnId': turn,
        'allowInProgressTurn': true,
        'disableMcp': true,
      }, timeout: const Duration(minutes: 3));
      final text = jsonText(answer['text']);
      return text == null
          ? none(SessionSideQuestionOutcome.failed)
          : (
              outcome: SessionSideQuestionOutcome.answered,
              text: safeText(text, 256 * 1024),
            );
    } on CodexCallException catch (error) {
      return none(switch (error.failure) {
        CodexCallFailure.refused => SessionSideQuestionOutcome.rejected,
        CodexCallFailure.unsupported => SessionSideQuestionOutcome.notFound,
        CodexCallFailure.disconnected => SessionSideQuestionOutcome.unavailable,
        CodexCallFailure.unanswered => SessionSideQuestionOutcome.failed,
      });
    }
  }
}
