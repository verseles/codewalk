import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../../shared/sessions/session_shells.dart';
import '../../../shared/sessions/session_work_stop.dart';
import 'claude_slot.dart';

/// What a background command prints, read from the file Claude Code keeps it
/// in, while the command runs and after (#730). Its ids are those of the work.
final class ClaudeWorkOutputPort implements SessionShellPort {
  ClaudeWorkOutputPort(this._slot, this._ref, this._open, this._stop);

  final ClaudeSlot _slot;
  final SessionRef _ref;
  final bool Function() _open;
  final SessionWorkStopPort? Function() _stop;

  @override
  bool get canObserve => _open();

  @override
  bool get canStop => _stop() != null;

  @override
  bool isStopping(String shellId) =>
      _stop()?.isStopping(WorkId(shellId)) ?? false;

  @override
  Future<void> refresh() async {}

  @override
  Future<ShellOutputPage?> readOutput(
    String shellId, {
    int? cursor,
    int limit = 16 * 1024,
    SessionShellCancellation? cancellation,
  }) async {
    if (!canObserve || (cancellation?.isCancelled ?? false)) return null;
    final path = _slot.sessions.taskOutput(_ref, shellId);
    if (path == null) return null;
    return readClaudeTaskOutput(
      _slot.server.runs.shell,
      path,
      cursor: cursor ?? 0,
      limit: limit,
    );
  }

  @override
  Future<SessionShellStopOutcome> stop(String shellId, {CommandId? id}) async =>
      switch (await _stop()?.stop(WorkId(shellId), id: id)) {
        SessionWorkStopOutcome.accepted => SessionShellStopOutcome.accepted,
        SessionWorkStopOutcome.notFound => SessionShellStopOutcome.notFound,
        SessionWorkStopOutcome.rejected => SessionShellStopOutcome.rejected,
        SessionWorkStopOutcome.uncertain => SessionShellStopOutcome.uncertain,
        SessionWorkStopOutcome.unavailable ||
        null => SessionShellStopOutcome.unavailable,
      };
}
