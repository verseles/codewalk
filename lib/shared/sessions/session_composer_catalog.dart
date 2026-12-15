import 'package:codewalk_core/codewalk_core.dart';

export 'session_side_question.dart';

/// Finite outcome of one harness `/` slash command run (#292).
///
/// Separate from `PromptOutbox`: uncertain outcomes are never automatically
/// replayed because the server may have already executed the command.
enum SessionCommandOutcome {
  accepted,
  notFound,
  rejected,
  unavailable,
  uncertain,
  authRequired,
  cancelled,
}

/// Harness-neutral one-shot `/` slash command runner for one live session
/// (#292).
abstract interface class SessionCommandPort {
  bool get canRun;

  Future<SessionCommandOutcome> run({
    required String name,
    String arguments = '',
    Delivery? delivery,
    List<MentionRef> mentions = const [],
  });
}

/// Implemented by live session handles that expose harness slash commands.
abstract interface class SessionCommandSource {
  SessionCommandPort? get commands;
}

/// Harness-neutral composer catalog reader for slash commands, skills, and
/// mentionable subagents scoped to a project directory (#292).
abstract interface class SessionComposerCatalog {
  Map<String, Capability> composerCapabilities({String? connectedVersion});

  Future<List<CatalogEntry>> readCommands(String directory);
  Future<List<CatalogEntry>> readSkills(String directory);
  Future<List<CatalogEntry>> readMentionAgents(String directory);
  Future<List<String>> findFiles(
    String directory,
    String query, {
    int limit = 20,
  });
}

/// Implemented by catalog or live sources that expose composer capabilities
/// and directory-scoped command/skill/subagent listings.
abstract interface class SessionComposerCatalogSource {
  SessionComposerCatalog? get composerCatalog;
}
