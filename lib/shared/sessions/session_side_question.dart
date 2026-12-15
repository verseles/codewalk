/// Why a side question got no answer, or that it got one (#617).
enum SessionSideQuestionOutcome {
  answered,
  notFound,
  rejected,
  unavailable,
  failed,
  authRequired,
  cancelled,
}

/// One answer to a side question; [text] only when answered.
typedef SessionSideAnswer = ({
  SessionSideQuestionOutcome outcome,
  String? text,
});

/// Asks a quick question about one live session (#617): answered once, with
/// the conversation as context, and never added to its history.
abstract interface class SessionSideQuestionPort {
  bool get canAsk;

  /// The server binding it asks, so side questions kept for a conversation
  /// never show under another server reached at the same address.
  Object get scope;

  Future<SessionSideAnswer> ask(String question);
}

/// Implemented by live session handles whose harness answers side questions.
abstract interface class SessionSideQuestionSource {
  SessionSideQuestionPort? get sideQuestions;
}
