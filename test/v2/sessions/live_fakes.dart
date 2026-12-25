import 'dart:async';

import 'package:codewalk/shared/sessions/prompt_outbox.dart';
import 'package:codewalk/shared/sessions/session_catalog_changes.dart';
import 'package:codewalk/shared/sessions/session_goal.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_permission_reply.dart';
import 'package:codewalk/shared/sessions/session_plan.dart';
import 'package:codewalk/shared/sessions/session_project_changes.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk/shared/sessions/session_prompt_index.dart';
import 'package:codewalk/shared/sessions/session_selection.dart';
import 'package:codewalk/shared/sessions/session_shells.dart';
import 'package:codewalk/shared/sessions/session_side_question.dart';
import 'package:codewalk/shared/sessions/session_stop.dart';
import 'package:codewalk/shared/sessions/session_terminal.dart';
import 'package:codewalk/shared/sessions/session_turn_actions.dart';
import 'package:codewalk/shared/sessions/session_unrestricted.dart';
import 'package:codewalk/shared/sessions/session_usage.dart';
import 'package:codewalk/shared/sessions/session_work_stop.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_opencode/harness_opencode.dart';

import 'fakes.dart';

class LiveHandle
    implements
        SessionLiveHandle,
        SessionTurnActionSource,
        SessionShellSource,
        SessionWorkOutputSource,
        SessionTerminalSource,
        SessionShellRunSource,
        SessionPlanSource,
        SessionUsageSource,
        SessionSubagentCostSource,
        SessionProjectFilesSource,
        SessionProjectChangesSource,
        SessionSideQuestionSource,
        SessionPromptIndexSource,
        SessionGoalSource,
        SessionWorkStopSource {
  LiveHandle(
    this.session, {
    this.outbox,
    this.turnActions,
    this.shells,
    this.terminalPort,
    this.terminalCapabilities = const {},
    this.shellRun,
    this.planCapabilities = const {},
    this.usageCapabilities = const {},
    this.projectFilesPort,
    this.projectChangesPort,
  });
  @override
  final SessionRef session;
  @override
  PromptOutbox? outbox;
  @override
  SessionTurnActionPort? turnActions;
  @override
  SessionShellPort? shells;
  @override
  SessionShellPort? workOutput;
  SessionTerminalPort? terminalPort;
  @override
  Map<String, Capability> terminalCapabilities;
  @override
  SessionTerminalPort? terminalFor(String root) => terminalPort;
  @override
  SessionShellRunPort? shellRun;
  @override
  Map<String, Capability> planCapabilities;
  @override
  Map<String, Capability> usageCapabilities;

  /// The reads of the sub-agents' cost, answered by the test.
  final subagentCosts = <({Completer<Cost?> answer, bool Function() wanted})>[];
  @override
  Future<Cost?> subagentCost({required bool Function() wanted}) {
    final answer = Completer<Cost?>();
    subagentCosts.add((answer: answer, wanted: wanted));
    return answer.future;
  }

  ProjectFiles? projectFilesPort;
  @override
  ProjectFiles? projectFiles(String root) =>
      projectFilesPort?.root == root ? projectFilesPort : null;
  ProjectChanges? projectChangesPort;
  @override
  ProjectChanges? projectChanges(String root) =>
      projectChangesPort?.root == root ? projectChangesPort : null;
  @override
  SessionSideQuestionPort? sideQuestions;
  @override
  SessionPromptIndexPort? promptIndex;
  @override
  SessionGoalPort? goals;
  @override
  SessionWorkStopPort? workStop;
  bool stopAvailable = false;
  Future<SessionStopState> Function(CommandId)? stopAction;
  final stops = <CommandId>[];
  @override
  SessionStopState stopState = const SessionStopState();
  @override
  bool get canStop =>
      stopAvailable &&
      closes == 0 &&
      !stopState.busy &&
      current.phase == SessionLivePhase.live &&
      !current.stale &&
      switch (current.state?.execution?.kind.known) {
        ExecutionKind.running || ExecutionKind.retrying => true,
        _ => false,
      };
  @override
  Future<void> stop({required CommandId id}) async {
    if (!canStop) return;
    stops.add(id);
    stopState = const SessionStopState(phase: SessionStopPhase.requesting);
    emit(current);
    stopState =
        await (stopAction?.call(id) ??
            Future.value(
              const SessionStopState(phase: SessionStopPhase.requested),
            ));
    if (closes == 0) emit(current);
  }

  /// Older paging: off unless a test supplies [olderAction], which returns
  /// the failure of that read (null on success) and may emit a new view.
  Future<SessionLiveFailure?> Function()? olderAction;
  int olderLoads = 0;
  @override
  SessionOlderHistoryState olderHistory = const SessionOlderHistoryState();
  @override
  bool get canLoadOlderHistory =>
      olderAction != null &&
      closes == 0 &&
      !olderHistory.loading &&
      current.phase == SessionLivePhase.live &&
      !current.stale &&
      current.state?.nextHistoryCursor != null &&
      current.state!.timeline.length < current.state!.limits.maxItems;
  @override
  Future<void> loadOlderHistory() async {
    if (!canLoadOlderHistory) return;
    olderLoads++;
    olderHistory = const SessionOlderHistoryState(loading: true);
    emit(current);
    final failure = await olderAction!();
    olderHistory = SessionOlderHistoryState(failure: failure);
    if (closes == 0) emit(current);
  }

  @override
  String? nativeMessageOf(ItemId id) => openCodeMessageIdOf(id, session);
  final _controller = StreamController<SessionLiveView>.broadcast();
  late SessionLiveView _current = SessionLiveView(
    session: session,
    phase: SessionLivePhase.connecting,
  );
  int closes = 0;
  @override
  SessionLiveView get current => _current;
  @override
  Stream<SessionLiveView> get updates => Stream.multi((listener) {
    listener.add(_current);
    final subscription = _controller.stream.listen(listener.add);
    listener.onCancel = subscription.cancel;
  });
  void emit(SessionLiveView view) {
    _current = view;
    _controller.add(view);
  }

  @override
  void close() => closes++;

  int prioritized = 0;
  @override
  void prioritize() => prioritized++;
  int deprioritized = 0;
  @override
  void deprioritize() => deprioritized++;

  bool replyAvailable = false;
  @override
  bool get supportsReplies => replyAvailable && closes == 0;
  Future<SessionPermissionReplyState> Function(
    InteractionRequest,
    ApprovalResponse,
  )?
  replyAction;
  final replies = <(InteractionId, String, String?, CommandId)>[];
  final _replyStates = <String, SessionPermissionReplyState>{};

  String _replyKey(InteractionId id, SessionRef? owner) =>
      owner != null ? '${owner.nativeId}/${id.value}' : id.value;

  @override
  SessionPermissionReplyState replyState(
    InteractionId id, {
    SessionRef? owner,
  }) =>
      _replyStates[_replyKey(id, owner)] ?? const SessionPermissionReplyState();

  @override
  bool canReply(InteractionRequest request) {
    final owner = request.owner;
    final child = owner is SessionOwner && owner.session != session
        ? owner.session
        : null;
    return replyAvailable &&
        closes == 0 &&
        const {
          InteractionKind.permission,
          InteractionKind.planApproval,
        }.contains(request.kind.known) &&
        owner is SessionOwner &&
        (owner.session == session || owner.origin == session) &&
        current.phase == SessionLivePhase.live &&
        !current.stale &&
        (current.state?.interactions.any(
              (r) => r.id.value == request.id.value,
            ) ??
            false) &&
        !replyState(request.id, owner: child).busy;
  }

  @override
  Future<void> reply({
    required InteractionRequest request,
    required ApprovalResponse response,
    required CommandId id,
  }) async {
    if (!canReply(request)) return;
    final owner = request.owner;
    final child = owner is SessionOwner && owner.session != session
        ? owner.session
        : null;
    final key = _replyKey(request.id, child);
    replies.add((request.id, response.choiceId, response.note, id));
    _replyStates[key] = const SessionPermissionReplyState(
      phase: SessionPermissionReplyPhase.requesting,
    );
    emit(current);
    final result =
        await (replyAction?.call(request, response) ??
            Future.value(
              const SessionPermissionReplyState(
                phase: SessionPermissionReplyPhase.requested,
              ),
            ));
    if (closes == 0) {
      _replyStates[key] = result;
      emit(current);
    }
  }

  final formReplies = <(InteractionId, FormResponse, CommandId)>[];
  final formDismissals = <(InteractionId, CommandId)>[];
  Future<SessionPermissionReplyState> Function(
    InteractionRequest,
    FormResponse?,
  )?
  formAction;

  @override
  bool canReplyForm(InteractionRequest request) {
    final owner = request.owner;
    final child = owner is SessionOwner && owner.session != session
        ? owner.session
        : null;
    return replyAvailable &&
        closes == 0 &&
        request.form != null &&
        (owner is GlobalOwner ||
            (owner is SessionOwner &&
                (owner.session == session || owner.origin == session))) &&
        current.phase == SessionLivePhase.live &&
        !current.stale &&
        (current.state?.interactions.any(
              (r) => r.id.value == request.id.value,
            ) ??
            false) &&
        !replyState(request.id, owner: child).busy;
  }

  @override
  Future<void> replyForm({
    required InteractionRequest request,
    required FormResponse response,
    required CommandId id,
  }) async {
    if (!canReplyForm(request)) return;
    final owner = request.owner;
    final child = owner is SessionOwner && owner.session != session
        ? owner.session
        : null;
    final key = _replyKey(request.id, child);
    formReplies.add((request.id, response, id));
    _replyStates[key] = const SessionPermissionReplyState(
      phase: SessionPermissionReplyPhase.requesting,
    );
    emit(current);
    final result =
        await (formAction?.call(request, response) ??
            Future.value(
              const SessionPermissionReplyState(
                phase: SessionPermissionReplyPhase.requested,
              ),
            ));
    if (closes == 0) {
      _replyStates[key] = result;
      emit(current);
    }
  }

  @override
  Future<void> dismissForm({
    required InteractionRequest request,
    required CommandId id,
  }) async {
    if (!canReplyForm(request)) return;
    final owner = request.owner;
    final child = owner is SessionOwner && owner.session != session
        ? owner.session
        : null;
    final key = _replyKey(request.id, child);
    formDismissals.add((request.id, id));
    _replyStates[key] = const SessionPermissionReplyState(
      phase: SessionPermissionReplyPhase.requesting,
    );
    emit(current);
    final result =
        await (formAction?.call(request, null) ??
            Future.value(
              const SessionPermissionReplyState(
                phase: SessionPermissionReplyPhase.requested,
              ),
            ));
    if (closes == 0) {
      _replyStates[key] = result;
      emit(current);
    }
  }

  bool unrestrictedAvailable = false;
  @override
  SessionUnrestrictedControl unrestrictedControl =
      SessionUnrestrictedControl.autoApprove;
  @override
  SessionUnrestrictedState unrestrictedState = const SessionUnrestrictedState();
  final unrestrictedCalls = <String>[];
  SessionUnrestrictedState Function(String change)? unrestrictedAction;

  bool get _unrestrictedReady =>
      unrestrictedAvailable &&
      closes == 0 &&
      !unrestrictedState.busy &&
      current.phase == SessionLivePhase.live &&
      !current.stale;

  @override
  bool get supportsUnrestricted => unrestrictedAvailable && closes == 0;
  @override
  bool get canEnableUnrestricted =>
      _unrestrictedReady &&
      !unrestrictedState.inEffect &&
      const {
        SessionUnrestrictedPhase.off,
        SessionUnrestrictedPhase.conflict,
      }.contains(unrestrictedState.phase);
  @override
  bool get canDisableUnrestricted =>
      _unrestrictedReady &&
      unrestrictedState.inEffect &&
      const {
        SessionUnrestrictedPhase.on,
        SessionUnrestrictedPhase.elsewhere,
        SessionUnrestrictedPhase.conflict,
      }.contains(unrestrictedState.phase);
  @override
  bool get canRefreshUnrestricted => _unrestrictedReady;

  Future<void> _unrestricted(String change, bool allowed) async {
    if (!allowed) return;
    unrestrictedCalls.add(change);
    final action = unrestrictedAction;
    if (action != null) unrestrictedState = action(change);
    emit(current);
  }

  @override
  Future<void> enableUnrestricted({required CommandId id}) =>
      _unrestricted('enable', canEnableUnrestricted);
  @override
  Future<void> disableUnrestricted({required CommandId id}) =>
      _unrestricted('disable', canDisableUnrestricted);
  @override
  Future<void> refreshUnrestricted() =>
      _unrestricted('refresh', canRefreshUnrestricted);

  /// Selection: off unless a test sets [selectionAvailable]; [selectionAction]
  /// answers each switch or refresh with the state that follows it.
  bool selectionAvailable = false;
  @override
  SessionSelectionState selectionState = const SessionSelectionState();
  final selectionCalls = <String>[];
  final selectionIds = <CommandId>[];
  Future<SessionSelectionState> Function(String change)? selectionAction;

  @override
  bool get supportsSelection => selectionAvailable && closes == 0;

  /// A switch the server took and has not reported yet: like the lane, the
  /// next pick waits for that report.
  bool awaitingEcho = false;
  @override
  bool get canChangeSelection =>
      supportsSelection &&
      !awaitingEcho &&
      selectionState.phase != SessionSelectionPhase.pending &&
      current.phase == SessionLivePhase.live &&
      !current.stale;

  Future<void> _select(String change, CommandId? id, bool allowed) async {
    if (!allowed) return;
    selectionCalls.add(change);
    if (id != null) selectionIds.add(id);
    final action = selectionAction;
    if (action == null) return emit(current);
    selectionState = await action(change);
    if (closes == 0) emit(current);
  }

  @override
  Future<void> selectModel({
    required String modelId,
    required String providerId,
    String? variant,
    required CommandId id,
  }) => _select(
    'model:$providerId/$modelId${variant == null ? '' : ':$variant'}',
    id,
    canChangeSelection,
  );
  @override
  Future<void> selectAgent({required String agentId, required CommandId id}) =>
      _select('agent:$agentId', id, canChangeSelection);
  @override
  Future<void> refreshSelection() =>
      _select('refresh', null, supportsSelection);
}

class LiveDirectory implements SessionLiveDirectory {
  @override
  void reconcileProfiles({
    required List<EndpointProfile> profiles,
    required Map<String, EndpointCredential> credentials,
    required bool available,
    bool complete = true,
    String? changingProfile,
  }) {}

  final opens = <Completer<SessionLiveHandle>>[];
  final credentials = <EndpointCredential>[];
  final handles = <LiveHandle>[];
  final feeds = <LiveCatalogChanges>[];
  int closes = 0;
  int wakes = 0;
  int resumedWakes = 0;
  @override
  Future<SessionLiveHandle> open({
    required EndpointProfile profile,
    required EndpointCredential credential,
    required SessionRef session,
    bool watching = true,
  }) {
    credentials.add(credential);
    final completer = Completer<SessionLiveHandle>();
    opens.add(completer);
    return completer.future;
  }

  LiveHandle grant(
    SessionRef session, {
    PromptOutbox? outbox,
    SessionTurnActionPort? turnActions,
    SessionTerminalPort? terminalPort,
    Map<String, Capability> terminalCapabilities = const {},
    SessionShellRunPort? shellRun,
    Map<String, Capability> usageCapabilities = const {},
    SessionWorkStopPort? workStop,
  }) {
    final handle = LiveHandle(
      session,
      outbox: outbox,
      turnActions: turnActions,
      terminalPort: terminalPort,
      terminalCapabilities: terminalCapabilities,
      shellRun: shellRun,
      usageCapabilities: usageCapabilities,
    );
    handle.workStop = workStop;
    handles.add(handle);
    opens.last.complete(handle);
    return handle;
  }

  void fail(SessionLiveFailure failure) =>
      opens.last.completeError(SessionLiveException(failure));

  @override
  Future<SessionCatalogChanges> catalogChanges({
    required EndpointProfile profile,
    required EndpointCredential credential,
  }) async {
    final feed = LiveCatalogChanges();
    feeds.add(feed);
    return feed;
  }

  @override
  void wake({bool resumed = false}) {
    wakes++;
    if (resumed) resumedWakes++;
  }

  @override
  Future<void> close() async => closes++;
}

final _now = DateTime.utc(2026, 10, 15);

SnapshotBoundary _boundary(SessionRef ref) => SnapshotBoundary(
  owner: SessionOwner(ref),
  hydrationGeneration: 'live',
  readStart: StreamPosition(id: 'stream', epoch: 'e', seq: BigInt.one),
  readStartedAt: _now,
  authority: const OpenValue.known(SnapshotAuthority.authoritative),
);

ItemMeta liveMeta(SessionRef ref, String id, {MessageAnchor? anchor}) =>
    ItemMeta(
      id: ItemId(id),
      anchor: anchor,
      generation: 'live',
      status: const OpenValue.known(ItemStatus.completed),
      source: SourceProvenance(
        harness: ref.harnessRef,
        version: '2.0.22',
        nativeType: 'live',
      ),
    );

/// A hydrated canonical state, built through the Core reducer like the
/// native stream owner does.
SessionState liveState(
  SessionRef ref, {
  List<TimelineItem> items = const [],
  ExecutionState? execution,
  List<InteractionRequest> interactions = const [],
  List<PendingInput> pending = const [],
  List<WorkItem> work = const [],
  List<ShellWork> shells = const [],
  bool shellsObserved = true,
  bool hasMore = false,
  String? cursor,
  Selection? selection,
  RevertState? revert,
  SessionInfo? info,
}) {
  final start = beginHydration(
    SessionState(
      ref,
      streamPosition: StreamPosition(
        id: 'stream',
        epoch: 'e',
        seq: BigInt.zero,
      ),
    ),
    generation: 'live',
    readStart: StreamPosition(id: 'stream', epoch: 'e', seq: BigInt.one),
  );
  return hydrate(
    start,
    SessionSnapshot(
      ref: ref,
      hydrationGeneration: 'live',
      info: info == null
          ? null
          : SnapshotValue(value: info, boundary: _boundary(ref)),
      execution: execution == null
          ? null
          : SnapshotValue(value: execution, boundary: _boundary(ref)),
      timeline: SnapshotCollection(values: items, boundary: _boundary(ref)),
      pending: SnapshotCollection(values: pending, boundary: _boundary(ref)),
      interactions: SnapshotCollection(
        values: interactions,
        boundary: _boundary(ref),
      ),
      work: SnapshotCollection(values: work, boundary: _boundary(ref)),
      shells: shellsObserved
          ? SnapshotCollection(values: shells, boundary: _boundary(ref))
          : null,
      selection: selection == null
          ? null
          : SnapshotValue(value: selection, boundary: _boundary(ref)),
      revert: revert == null
          ? null
          : SnapshotValue(value: revert, boundary: _boundary(ref)),
      nextHistoryCursor: cursor == null ? null : HistoryCursor(cursor),
      hasMoreHistory: hasMore || cursor != null,
    ),
  ).state;
}
