import 'package:codewalk_core/codewalk_core.dart';

/// One prompt of the conversation and where its harness finds it again.
typedef SessionListedPrompt = ({UserInput prompt, Object at});

/// Prompts, newest first; [next] continues to older ones, null at the end.
typedef SessionPromptPage = ({List<SessionListedPrompt> prompts, Object? next});

/// Contiguous items of the conversation, oldest first, and what continues
/// them at each end; null where nothing follows.
typedef SessionStretch = ({
  List<TimelineItem> items,
  Object? older,
  Object? newer,
});

/// Every prompt of a conversation and the messages around one, loaded or not
/// (#675). Failures are [SessionLiveException].
abstract interface class SessionPromptIndexPort {
  Future<SessionPromptPage> prompts({Object? from});

  /// The messages around [prompt]: contiguous stretches, oldest first, the
  /// last of which starts at it. Empty when it left the conversation.
  Future<List<SessionStretch>> around(SessionListedPrompt prompt);

  /// What continues a stretch from one of its ends.
  Future<SessionStretch> more(Object from, {required bool older});
}

/// Implemented by live handles whose harness has `history.promptIndex`; the
/// others list only the prompts loaded here.
abstract interface class SessionPromptIndexSource {
  /// Null while it cannot be read.
  SessionPromptIndexPort? get promptIndex;
}
