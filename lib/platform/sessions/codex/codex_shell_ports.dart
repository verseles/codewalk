import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../shared/sessions/session_shells.dart';
import '../../../shared/sessions/session_terminal.dart';
import 'codex_slot.dart';

/// The commands a thread left running in the background.
final class CodexShellPort implements SessionShellPort {
  CodexShellPort(this._slot, this._ref, this._open);
  final CodexSlot _slot;
  final SessionRef _ref;
  final bool Function() _open;

  SessionState? get _state => _slot.sessions.store.peek(_ref);

  @override
  bool get canObserve => _open() && (_state?.shellsObserved ?? false);
  @override
  bool get canStop => canObserve && _slot.isLive(_ref);
  @override
  bool isStopping(String shellId) =>
      _slot.stoppingShells.contains((_ref, shellId));
  @override
  Future<void> refresh() => _slot.sessions.refreshShells(_ref);

  /// Codex gives the output of a command when it ends, not before.
  @override
  Future<ShellOutputPage?> readOutput(
    String shellId, {
    int? cursor,
    int limit = 16 * 1024,
    SessionShellCancellation? cancellation,
  }) async {
    final state = _state;
    if (state == null) return null;
    final call = state.timeline
        .whereType<ToolCall>()
        .where((item) => item.runFacts?.shellId == shellId)
        .lastOrNull;
    final running = state.shells.any((shell) => shell.id == shellId);
    if (call == null && !running) return null;
    final output = switch (call?.output?.value) {
      final String text => text,
      _ => '',
    };
    final from = (cursor ?? 0).clamp(0, output.length);
    final to = (from + limit).clamp(from, output.length);
    return ShellOutputPage(
      output: output.substring(from, to),
      cursor: to,
      size: output.length,
      truncated: false,
    );
  }

  @override
  Future<SessionShellStopOutcome> stop(String shellId, {CommandId? id}) async {
    if (!canStop || !_slot.stoppingShells.add((_ref, shellId))) {
      return SessionShellStopOutcome.unavailable;
    }
    _slot.publish(_ref);
    try {
      final answer = await _slot.server.link.call(
        'thread/backgroundTerminals/terminate',
        {'threadId': _ref.nativeId, 'processId': shellId},
      );
      await refresh();
      return answer['terminated'] == true
          ? SessionShellStopOutcome.accepted
          : SessionShellStopOutcome.notFound;
    } on CodexCallException catch (error) {
      return switch (error.failure) {
        CodexCallFailure.unanswered => SessionShellStopOutcome.uncertain,
        CodexCallFailure.disconnected => SessionShellStopOutcome.unavailable,
        _ => SessionShellStopOutcome.rejected,
      };
    } finally {
      _slot.stoppingShells.remove((_ref, shellId));
      _slot.publish(_ref);
    }
  }
}

/// One command of the user, run by Codex in the thread's directory and kept
/// in the conversation.
final class CodexShellRunPort implements SessionShellRunPort {
  CodexShellRunPort(this._slot, this._ref, this._open);
  final CodexSlot _slot;
  final SessionRef _ref;
  final bool Function() _open;

  @override
  bool get canRun => _open() && _slot.isLive(_ref);

  @override
  Future<SessionShellRunOutcome> run(String command) async {
    if (!canRun || command.trim().isEmpty) {
      return SessionShellRunOutcome.unavailable;
    }
    try {
      await _slot.server.link.call('thread/shellCommand', {
        'threadId': _ref.nativeId,
        'command': command,
      });
      return SessionShellRunOutcome.accepted;
    } on CodexCallException catch (error) {
      return switch (error.failure) {
        CodexCallFailure.refused => SessionShellRunOutcome.rejected,
        CodexCallFailure.unsupported => SessionShellRunOutcome.notFound,
        CodexCallFailure.disconnected => SessionShellRunOutcome.unavailable,
        CodexCallFailure.unanswered => SessionShellRunOutcome.uncertain,
      };
    }
  }
}
