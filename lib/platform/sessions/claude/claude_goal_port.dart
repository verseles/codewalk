import 'package:codewalk_core/codewalk_core.dart';

import '../../../shared/sessions/command_ids.dart';
import '../../../shared/sessions/session_goal.dart';
import 'claude_composer_catalog.dart';
import 'claude_slot.dart';

/// Claude Code's goal is only `/goal <objective>` sent as a prompt: there is
/// no pause, resume or clear. An accepted prompt shows the goal active at once;
/// the `goal_status` the transcript then reports, met or not, replaces it.
final class ClaudeGoalPort implements SessionGoalPort {
  ClaudeGoalPort(this._slot, this._ref, this._open);
  final ClaudeSlot _slot;
  final SessionRef _ref;
  final bool Function() _open;

  static const _limit = 4000;
  bool _busy = false;

  @override
  Map<String, Capability> get capabilities => _open()
      ? {
          GoalCapabilities.start: claudeNativeCapability,
          GoalCapabilities.startAgain: claudeNativeCapability,
        }
      : const {};

  @override
  bool get canAct => _open() && _slot.canSend(_ref) && !_busy;

  @override
  int get objectiveLimit => _limit;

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
    final text = objective.trim();
    if (!accepts(text)) return SessionGoalOutcome.rejected;
    _busy = true;
    try {
      final receipt = await _slot.sessions.send(
        _ref,
        mintCommandId(),
        text: '/goal $text',
      );
      switch (receipt.state.known) {
        case ReceiptState.accepted:
        case ReceiptState.duplicate:
          _slot.sessions.apply(
            _ref,
            (meta) => GoalChanged(
              meta: meta,
              observation: GoalObservation(
                SessionGoal(
                  id: 'claude:${_slot.now().microsecondsSinceEpoch}',
                  objective: text,
                  status: const OpenValue.known(GoalStatus.active),
                  updatedAt: _slot.now().toUtc(),
                ),
              ),
            ),
          );
          _slot.publish(_ref);
          return SessionGoalOutcome.done;
        case ReceiptState.rejected:
          return SessionGoalOutcome.rejected;
        case ReceiptState.uncertain:
          return SessionGoalOutcome.uncertain;
        case ReceiptState.unavailable:
        case ReceiptState.unknown:
        case null:
          return SessionGoalOutcome.unavailable;
      }
    } on Object {
      return SessionGoalOutcome.uncertain;
    } finally {
      _busy = false;
    }
  }

  @override
  Future<void> refresh() async {
    _slot.ensureGoalObserved(_ref);
  }
}
