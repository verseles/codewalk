import 'package:codewalk_core/codewalk_core.dart';

import '../../../shared/sessions/command_ids.dart';
import '../../../shared/sessions/session_work_stop.dart';
import 'claude_slot.dart';

/// Stops one running background task through Claude Code's `stop_task`.
final class ClaudeWorkStopPort implements SessionWorkStopPort {
  ClaudeWorkStopPort(this._slot, this._ref, this._open);
  final ClaudeSlot _slot;
  final SessionRef _ref;
  final bool Function() _open;

  @override
  bool isStopping(WorkId work) => _slot.stoppingWork.contains((_ref, work));

  @override
  Future<SessionWorkStopOutcome> stop(WorkId work, {CommandId? id}) async {
    if (!_open() || !_slot.isLive(_ref)) {
      return SessionWorkStopOutcome.unavailable;
    }
    final key = (_ref, work);
    if (!_slot.stoppingWork.add(key)) {
      return SessionWorkStopOutcome.unavailable;
    }
    _slot.publish(_ref);
    try {
      final item = _slot.sessions.store
          .peek(_ref)
          ?.work
          .where((candidate) => candidate.id == work)
          .firstOrNull;
      if (item == null || item.canStop != true) {
        return SessionWorkStopOutcome.rejected;
      }
      final receipt = await _slot.sessions.stopTask(
        _ref,
        id ?? mintCommandId(),
        work,
      );
      return switch (receipt.state.known) {
        ReceiptState.accepted ||
        ReceiptState.duplicate => SessionWorkStopOutcome.accepted,
        ReceiptState.rejected => SessionWorkStopOutcome.rejected,
        ReceiptState.uncertain => SessionWorkStopOutcome.uncertain,
        ReceiptState.unavailable when receipt.reason == 'taskNotRunning' =>
          SessionWorkStopOutcome.rejected,
        _ => SessionWorkStopOutcome.unavailable,
      };
    } on Object {
      return SessionWorkStopOutcome.unavailable;
    } finally {
      _slot.stoppingWork.remove(key);
      if (!_slot.closed) _slot.publish(_ref);
    }
  }
}
