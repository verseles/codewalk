import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../shared/sessions/prompt_outbox.dart';
import '../../../shared/sessions/session_goal.dart';
import '../../../shared/sessions/session_live_source.dart';
import '../../../shared/sessions/session_permission_reply.dart';
import '../../../shared/sessions/session_selection.dart';
import '../../../shared/sessions/session_side_question.dart';
import '../../../shared/sessions/session_stop.dart';
import '../../../shared/sessions/session_unrestricted.dart';
import '../../../shared/sessions/session_usage.dart';
import 'codex_slot.dart';

/// One screen's lease on a conversation of a [CodexSlot].
final class CodexLiveHandle
    implements
        SessionLiveHandle,
        SessionGoalSource,
        SessionSideQuestionSource,
        SessionUsageSource {
  CodexLiveHandle(this._slot, this.session, {required this.watching});

  final CodexSlot _slot;
  final bool watching;
  @override
  final SessionRef session;
  final _views = StreamController<SessionLiveView>.broadcast();
  bool _closed = false;

  SessionOlderHistoryState _older = const SessionOlderHistoryState();

  void emit(SessionLiveView view) {
    if (!_closed) _views.add(view);
  }

  void detach() {
    if (_closed) return;
    _closed = true;
    _views.add(
      SessionLiveView(session: session, phase: SessionLivePhase.closed),
    );
    unawaited(_views.close());
  }

  @override
  SessionLiveView get current => _closed
      ? SessionLiveView(session: session, phase: SessionLivePhase.closed)
      : _slot.view(session);

  @override
  Stream<SessionLiveView> get updates => Stream.multi((listener) {
    listener.add(current);
    final subscription = _views.stream.listen(
      listener.add,
      onDone: listener.close,
    );
    listener.onCancel = subscription.cancel;
  });

  @override
  void prioritize() {
    if (!_closed) _slot.sessions.prioritize(session);
  }

  @override
  void deprioritize() {}

  @override
  PromptOutbox? get outbox => _closed ? null : _slot.outbox;

  @override
  SessionStopState get stopState =>
      _closed ? const SessionStopState() : _slot.stopState(session);
  @override
  bool get canStop => !_closed && _slot.canStop(session);
  @override
  Future<void> stop({required CommandId id}) async {
    if (!_closed) await _slot.stop(session, id);
  }

  @override
  bool get supportsReplies => !_closed;
  @override
  SessionPermissionReplyState replyState(
    InteractionId id, {
    SessionRef? owner,
  }) => _closed ? const SessionPermissionReplyState() : _slot.replyState(id);
  @override
  bool canReply(InteractionRequest request) =>
      !_closed && _slot.canReply(session, request);
  @override
  Future<void> reply({
    required InteractionRequest request,
    required ApprovalResponse response,
    required CommandId id,
  }) async {
    if (!_closed) _slot.reply(session, request, response, id);
  }

  @override
  bool canReplyForm(InteractionRequest request) => canReply(request);
  @override
  Future<void> replyForm({
    required InteractionRequest request,
    required FormResponse response,
    required CommandId id,
  }) async {
    if (!_closed) _slot.reply(session, request, response, id);
  }

  @override
  Future<void> dismissForm({
    required InteractionRequest request,
    required CommandId id,
  }) async {
    if (!_closed) _slot.reply(session, request, null, id);
  }

  @override
  bool get supportsUnrestricted => false;
  @override
  SessionUnrestrictedState get unrestrictedState =>
      const SessionUnrestrictedState();
  @override
  bool get canEnableUnrestricted => false;
  @override
  bool get canDisableUnrestricted => false;
  @override
  bool get canRefreshUnrestricted => false;
  @override
  Future<void> enableUnrestricted({required CommandId id}) async {}
  @override
  Future<void> disableUnrestricted({required CommandId id}) async {}
  @override
  Future<void> refreshUnrestricted() async {}

  @override
  bool get supportsSelection => !_closed;
  @override
  SessionSelectionState get selectionState =>
      _closed ? const SessionSelectionState() : _slot.selectionState(session);
  @override
  bool get canChangeSelection => !_closed && _slot.canChangeSelection(session);
  @override
  Future<void> selectModel({
    required String modelId,
    required String providerId,
    String? variant,
    required CommandId id,
  }) async {
    if (_closed) return;
    await _slot.changeSettings(
      session,
      (now) => Selection(
        modelId: modelId,
        modelProviderId: providerId,
        modelVariant: variant,
        modeId: now.modeId,
      ),
      id,
    );
  }

  @override
  Future<void> selectAgent({
    required String agentId,
    required CommandId id,
  }) async {
    if (_closed) return;
    await _slot.changeSettings(
      session,
      (now) => Selection(
        modelId: now.modelId,
        modelProviderId: now.modelProviderId,
        modelVariant: now.modelVariant,
        modeId: agentId,
      ),
      id,
    );
  }

  @override
  Future<void> refreshSelection() async {
    if (!_closed) await _slot.refreshSelection(session);
  }

  @override
  SessionOlderHistoryState get olderHistory => _closed
      ? const SessionOlderHistoryState()
      : SessionOlderHistoryState(
          loading: _slot.sessions.isLoadingOlder(session),
          failure: _older.failure,
          trimmed:
              (_slot.sessions.store.peek(session)?.timeline.length ?? 0) >=
              _slot.sessions.store.limits.maxItems,
        );
  @override
  bool get canLoadOlderHistory =>
      !_closed && _slot.sessions.canLoadOlder(session);
  @override
  Future<void> loadOlderHistory() async {
    if (!canLoadOlderHistory) return;
    _older = const SessionOlderHistoryState();
    try {
      await _slot.sessions.loadOlder(session);
    } on CodexCallException catch (error) {
      _older = SessionOlderHistoryState(
        failure: error.failure == CodexCallFailure.unanswered
            ? SessionLiveFailure.timeout
            : SessionLiveFailure.unavailable,
      );
      if (!_closed) _slot.publish(session);
    }
  }

  @override
  String? nativeMessageOf(ItemId id) =>
      codexClientIdOf(id) ??
      (id.value.startsWith('user|') ? id.value.split('|').last : null);

  @override
  SessionGoalPort? get goals =>
      _closed ? null : _slot.goalPort(session, () => !_closed);

  @override
  SessionSideQuestionPort? get sideQuestions =>
      _closed ? null : _slot.sideQuestionPort(session, () => !_closed);

  @override
  Map<String, Capability> get usageCapabilities => _closed
      ? const {}
      : {
          for (final key in const [
            UsageCapabilities.tokens,
            UsageCapabilities.context,
          ])
            key: Capability(
              support: const OpenValue.known(Support.native),
              verified: true,
            ),
        };

  @override
  void close() {
    if (_closed) return;
    _slot.release(this);
    detach();
  }
}
