import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../shared/sessions/dictation_mark.dart';
import '../../../shared/sessions/session_turn_actions.dart';
import 'codex_slot.dart';

/// Going back and summing up on one Codex thread. Codex goes back at once and
/// keeps nothing of what it cut, so nothing is ever staged and there is no
/// redo; files stay as they are.
final class CodexTurnPort
    implements SessionTurnActionPort, SessionConversationRevert {
  CodexTurnPort(this._slot, this._ref, this._open);
  final CodexSlot _slot;
  final SessionRef _ref;
  final bool Function() _open;

  bool get _pending => _slot.turnActions.contains(_ref);

  @override
  SessionTurnState get state => SessionTurnState(
    phase: _pending ? SessionTurnPhase.pending : SessionTurnPhase.idle,
    compacting: _slot.sessions.compacting(_ref),
    revert: const RevertState(kind: OpenValue.known(RevertKind.none)),
    redoSupported: false,
  );

  @override
  SessionTurnUnavailable? unavailable(SessionTurnAction action) {
    if (action == SessionTurnAction.redoNext ||
        action == SessionTurnAction.redoAll) {
      return SessionTurnUnavailable.noRevert;
    }
    if (!_open() || !_slot.isLive(_ref)) return SessionTurnUnavailable.offline;
    if (_pending) return SessionTurnUnavailable.pending;
    if (_slot.sessions.runningTurn(_ref) != null) {
      return SessionTurnUnavailable.busy;
    }
    final timeline = _slot.sessions.store.peek(_ref)?.timeline ?? const [];
    return timeline.any((item) => item is UserInput)
        ? null
        : SessionTurnUnavailable.targetUnknown;
  }

  /// Cuts before the turn [boundary] is in. What was said during that turn
  /// goes with it, so all of it comes back as text.
  @override
  Future<SessionTurnResult> stage(
    ItemId boundary, {
    required CommandId id,
  }) async {
    if (unavailable(SessionTurnAction.undo) case final reason?) {
      return SessionTurnResult(unavailable: reason);
    }
    final timeline = _slot.sessions.store.peek(_ref)!.timeline;
    final turn = timeline
        .where((item) => item.id == boundary)
        .map(codexTurnOf)
        .firstOrNull;
    if (turn == null) {
      return const SessionTurnResult(
        unavailable: SessionTurnUnavailable.targetUnknown,
      );
    }
    final said = timeline
        .whereType<UserInput>()
        .where((item) => codexTurnOf(item) == turn)
        .toList();
    final receipt = await _run(id, 'thread/revert', {
      'beforeTurnId': turn,
    }, cuts: true);
    final outcome = receipt.state.known;
    // Ids follow time: a turn as new as this one is only there when nothing
    // was cut.
    final gone =
        _slot.isLive(_ref) &&
        !(_slot.sessions.store.peek(_ref)?.timeline ?? const []).any(
          (item) => (codexTurnOf(item) ?? '').compareTo(turn) >= 0,
        );
    final first = said.firstOrNull;
    // Joined as one prompt, with one dictation mark at its start (#659).
    final parts = [for (final item in said) splitDictated(item.text)];
    final text = parts.map((part) => part.text).join('\n\n');
    return SessionTurnResult(
      receipt: receipt,
      applied:
          outcome == ReceiptState.accepted ||
          (outcome == ReceiptState.uncertain && gone),
      restored: first == null
          ? null
          : UserInput(
              meta: first.meta,
              text: parts.any((part) => part.dictated)
                  ? markDictated(text).text
                  : text,
              attachments: first.attachments,
              delivery: first.delivery,
              confirmed: true,
              createdAt: first.createdAt,
            ),
    );
  }

  /// The whole turn goes, for good: only when [boundary] is all that was said
  /// in it, read again here because a steer may have joined it meanwhile.
  @override
  Future<SessionTurnResult> stageConversation(
    ItemId boundary, {
    required CommandId id,
  }) async {
    final said = (_slot.sessions.store.peek(_ref)?.timeline ?? const [])
        .whereType<UserInput>();
    final turn = said
        .where((item) => item.id == boundary)
        .map(codexTurnOf)
        .firstOrNull;
    if (turn == null || said.where((i) => codexTurnOf(i) == turn).length > 1) {
      return const SessionTurnResult(
        unavailable: SessionTurnUnavailable.targetUnknown,
      );
    }
    return stage(boundary, id: id);
  }

  @override
  Future<SessionTurnResult> compact({required CommandId id}) async {
    if (unavailable(SessionTurnAction.compact) case final reason?) {
      return SessionTurnResult(unavailable: reason);
    }
    final receipt = await _run(id, 'thread/compact/start', const {});
    return SessionTurnResult(
      receipt: receipt,
      applied: receipt.state.known == ReceiptState.accepted,
    );
  }

  Future<CommandReceipt> _run(
    CommandId id,
    String method,
    Json params, {
    bool cuts = false,
  }) async {
    _slot.turnActions.add(_ref);
    _slot.publish(_ref);
    try {
      final receipt = await codexReceipt(
        id,
        SessionOwner(_ref),
        () => _slot.server.link.call(method, {
          'threadId': _ref.nativeId,
          ...params,
        }),
      );
      // The server tells every client; reading it here also settles an answer
      // that was lost.
      if (cuts && receipt.state.known != ReceiptState.rejected) {
        await _slot.sessions.refresh(_ref, replace: true);
      }
      return receipt;
    } finally {
      _slot.turnActions.remove(_ref);
      _slot.publish(_ref);
    }
  }

  static const _none = SessionTurnResult(
    unavailable: SessionTurnUnavailable.noRevert,
  );
  @override
  Future<SessionTurnResult> redoNext({required CommandId id}) async => _none;
  @override
  Future<SessionTurnResult> redoAll({required CommandId id}) async => _none;
  @override
  Future<void> refresh() => _slot.sessions.refresh(_ref);
}
