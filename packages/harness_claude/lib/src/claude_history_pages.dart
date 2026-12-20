import 'package:codewalk_core/codewalk_core.dart';

/// One page of a Claude Code session's history.
///
/// The items are canonical timeline items, oldest first, carrying the ids the
/// live reducer gives the same entries (the user's uuid, the assistant message
/// id and block, the tool_use_id), so a page and a live log merge without
/// duplicates.
final class ClaudeHistoryPage {
  const ClaudeHistoryPage({
    required this.items,
    this.directory,
    this.olderCursor,
    this.skippedLines = 0,
    this.plan,
    this.goal,
    this.title,
  });

  final List<TimelineItem> items;
  final String? directory;

  /// The task plan rebuilt from the transcript's TaskCreate/TaskUpdate
  /// results, when the transcript carries one.
  final PlanSnapshot? plan;

  /// The goal the newest page's transcript last reported; null when it
  /// reports none or the page is an older one.
  final SessionGoal? goal;

  /// The session's title as the session list derives it from the transcript;
  /// null when unknown or the page is an older one.
  final String? title;

  /// Where the page before this one starts; null when this page reaches the
  /// start of the session.
  final HistoryCursor? olderCursor;

  /// Transcript lines that could not be read, such as a partial last line.
  final int skippedLines;
}

/// The history of Claude Code sessions, read from their transcripts.
///
/// Live sessions depend only on this seam; the transcript reader implements
/// it, and tests can stand in for it.
abstract interface class ClaudeHistoryPages {
  /// The newest page of [sessionId]; null when it has no transcript yet.
  Future<ClaudeHistoryPage?> newest(String sessionId);

  /// The page that ends where [cursor] points.
  Future<ClaudeHistoryPage> older(String sessionId, HistoryCursor cursor);
}
