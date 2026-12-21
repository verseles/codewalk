import 'package:codewalk_core/codewalk_core.dart';

import '../../../shared/sessions/command_ids.dart';
import '../../../shared/sessions/session_goal.dart';
import '../../../shared/sessions/session_turn_actions.dart';
import 'antigravity_composer_catalog.dart';
import 'antigravity_slot.dart';

final class AntigravityTurnPort implements SessionTurnActionPort {
  AntigravityTurnPort(this._slot, this._ref, this._open);

  final AntigravitySlot _slot;
  final SessionRef _ref;
  final bool Function() _open;

  @override
  SessionTurnState get state {
    final compacting = _open() && _slot.sessions.isCompacting(_ref);
    return SessionTurnState(
      phase: _open() && _slot.commandPending(_ref)
          ? SessionTurnPhase.pending
          : SessionTurnPhase.idle,
      revert: const RevertState(kind: OpenValue.known(RevertKind.none)),
      compacting: compacting,
      sendUnavailable: compacting ? SessionTurnUnavailable.busy : null,
      redoSupported: false,
    );
  }

  @override
  SessionTurnUnavailable? unavailable(SessionTurnAction action) {
    if (action != SessionTurnAction.compact) {
      return SessionTurnUnavailable.noRevert;
    }
    if (!_open() ||
        !_slot.isLive(_ref) ||
        _slot.readOnly(_ref) ||
        !_slot.advertises(_ref, 'compact')) {
      return SessionTurnUnavailable.offline;
    }
    if (_slot.commandPending(_ref) || _slot.sessions.isCompacting(_ref)) {
      return SessionTurnUnavailable.pending;
    }
    return _slot.canSendIdleCommand(_ref) ? null : SessionTurnUnavailable.busy;
  }

  @override
  Future<SessionTurnResult> compact({required CommandId id}) async {
    if (unavailable(SessionTurnAction.compact) case final reason?) {
      return SessionTurnResult(unavailable: reason);
    }
    final receipt = await _slot.sendIdleCommand(_ref, id, 'compact');
    final reason = switch (receipt.state.known) {
      ReceiptState.accepted || ReceiptState.duplicate => null,
      ReceiptState.unavailable when receipt.reason == 'sessionBusy' =>
        SessionTurnUnavailable.busy,
      ReceiptState.unavailable ||
      ReceiptState.rejected => SessionTurnUnavailable.offline,
      _ => SessionTurnUnavailable.unconfirmed,
    };
    return SessionTurnResult(
      receipt: receipt,
      applied: reason == null,
      unavailable: reason,
    );
  }

  static const _noRevert = SessionTurnResult(
    unavailable: SessionTurnUnavailable.noRevert,
  );
  @override
  Future<SessionTurnResult> stage(
    ItemId boundary, {
    required CommandId id,
  }) async => _noRevert;
  @override
  Future<SessionTurnResult> redoNext({required CommandId id}) async =>
      _noRevert;
  @override
  Future<SessionTurnResult> redoAll({required CommandId id}) async => _noRevert;
  @override
  Future<void> refresh() async {
    if (_open()) await _slot.sessions.refresh(_ref);
  }
}

/// ACP advertises `/goal`, with no structured goal status or lifecycle calls.
final class AntigravityGoalPort implements SessionGoalPortWithoutStatus {
  AntigravityGoalPort(this._slot, this._ref, this._open);

  final AntigravitySlot _slot;
  final SessionRef _ref;
  final bool Function() _open;

  bool get _advertised => _open() && _slot.advertises(_ref, 'goal');

  @override
  Map<String, Capability> get capabilities => _advertised
      ? {
          GoalCapabilities.start: antigravityNativeCapability,
          GoalCapabilities.startAgain: antigravityNativeCapability,
        }
      : const {};

  @override
  bool get canAct => _advertised && _slot.canSendIdleCommand(_ref);

  @override
  int get objectiveLimit => 4000;

  @override
  bool accepts(String objective) {
    final text = objective.trim();
    return text.isNotEmpty &&
        text.length <= objectiveLimit &&
        !text.contains('\n') &&
        !text.contains('\r') &&
        !text.startsWith('/');
  }

  @override
  Future<SessionGoalOutcome> act(
    SessionGoalAction action, {
    String objective = '',
  }) async {
    if (action != SessionGoalAction.start || !canAct) {
      return SessionGoalOutcome.unavailable;
    }
    if (!accepts(objective)) return SessionGoalOutcome.rejected;
    final receipt = await _slot.sendIdleCommand(
      _ref,
      mintCommandId(),
      'goal',
      arguments: objective.trim(),
    );
    return switch (receipt.state.known) {
      ReceiptState.accepted ||
      ReceiptState.duplicate => SessionGoalOutcome.done,
      ReceiptState.rejected => SessionGoalOutcome.rejected,
      ReceiptState.unavailable => SessionGoalOutcome.unavailable,
      _ => SessionGoalOutcome.uncertain,
    };
  }

  @override
  Future<void> refresh() async {}
}
