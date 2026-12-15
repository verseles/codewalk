import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/sessions/session_side_question.dart';

/// Side questions backed by OpenCode v2 `POST /api/session/:id/generate`
/// (#617).
final class OpenCodeSideQuestionPort implements SessionSideQuestionPort {
  OpenCodeSideQuestionPort({
    required OpenCodeSessionGenerateClient client,
    required SessionRef session,
    required bool Function() usable,
    required bool Function() currentBinding,
    required this.scope,
  }) : _client = client,
       _session = session,
       _usable = usable,
       _currentBinding = currentBinding;

  final OpenCodeSessionGenerateClient _client;
  final SessionRef _session;
  final bool Function() _usable;
  final bool Function() _currentBinding;

  @override
  final Object scope;

  @override
  bool get canAsk => _currentBinding() && _usable();

  @override
  Future<SessionSideAnswer> ask(String question) async {
    if (!canAsk) {
      return (outcome: SessionSideQuestionOutcome.unavailable, text: null);
    }
    final answer = await _client.ask(session: _session, question: question);
    return (
      outcome: switch (answer.outcome) {
        OpenCodeSideQuestionOutcome.answered =>
          SessionSideQuestionOutcome.answered,
        OpenCodeSideQuestionOutcome.notFound =>
          SessionSideQuestionOutcome.notFound,
        OpenCodeSideQuestionOutcome.rejected =>
          SessionSideQuestionOutcome.rejected,
        OpenCodeSideQuestionOutcome.unavailable =>
          SessionSideQuestionOutcome.unavailable,
        OpenCodeSideQuestionOutcome.failed => SessionSideQuestionOutcome.failed,
        OpenCodeSideQuestionOutcome.authRequired =>
          SessionSideQuestionOutcome.authRequired,
        OpenCodeSideQuestionOutcome.cancelled =>
          SessionSideQuestionOutcome.cancelled,
      },
      text: answer.text,
    );
  }
}
