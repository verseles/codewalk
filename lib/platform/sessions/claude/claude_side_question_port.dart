import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../../shared/sessions/session_side_question.dart';
import 'claude_slot.dart';

/// Side questions answered by a copy of the conversation that Claude Code
/// never writes (#728).
final class ClaudeSideQuestionPort implements SessionSideQuestionPort {
  ClaudeSideQuestionPort(this._slot, this._session, this._usable);

  final ClaudeSlot _slot;
  final SessionRef _session;
  final bool Function() _usable;

  @override
  Object get scope => _slot.server.data;

  @override
  bool get canAsk => _usable() && _slot.directoryOf(_session) != null;

  @override
  Future<SessionSideAnswer> ask(String question) async {
    final directory = _slot.directoryOf(_session);
    if (!canAsk || directory == null) {
      return (outcome: SessionSideQuestionOutcome.unavailable, text: null);
    }
    final answer = await askClaudeSideQuestion(
      _slot.server.runs.shell,
      claudePath: _slot.sessions.claudePath,
      sessionId: _session.nativeId,
      projectDir: directory,
      question: question,
      // Not picked here, it is Claude Code's own choice, as in a run.
      model: _slot.sessions.selection(_session).modelId,
    );
    return (
      outcome: switch (answer.failure) {
        null => SessionSideQuestionOutcome.answered,
        ClaudeSideFailure.notFound => SessionSideQuestionOutcome.notFound,
        ClaudeSideFailure.unavailable => SessionSideQuestionOutcome.unavailable,
        ClaudeSideFailure.failed => SessionSideQuestionOutcome.failed,
      },
      text: answer.text,
    );
  }
}
