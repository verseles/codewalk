import 'package:codewalk_core/codewalk_core.dart';

import 'claude_json.dart';
import 'claude_transcript_parser.dart';

/// The goal Claude Code last reported in a transcript, or null when the
/// conversation carries none.
///
/// `/goal` writes a `goal_status` attachment with `sentinel: true` and
/// `met: false`; each Stop-hook check writes another, `met: false` while the
/// condition still fails and `met: true` once it holds (the CLI then clears the
/// goal). These attachments never reach the stream-json output, so the
/// transcript is the only place the goal's progress can be read.
///
/// [entries] are the parsed lines in file order and [chain] the main
/// conversation built from them, oldest first. An attachment counts when it
/// sits on that chain or hangs off its newest message, as the check after the
/// last answer does; one on a rewound branch never counts.
SessionGoal? claudeTranscriptGoal(
  List<ClaudeTranscriptEntry> entries,
  List<ClaudeTranscriptEntry> chain,
) {
  final position = {for (var i = 0; i < chain.length; i++) chain[i].uuid: i};
  final newest = chain.lastIndexWhere(
    (entry) => entry.type == 'user' || entry.type == 'assistant',
  );
  final byUuid = {for (final entry in entries) entry.uuid: entry};
  bool onConversation(ClaudeTranscriptEntry entry) {
    if (chain.isEmpty || position.containsKey(entry.uuid)) return true;
    final seen = <String>{};
    ClaudeTranscriptEntry? current = entry;
    while (current != null && seen.add(current.uuid)) {
      final at = position[current.uuid];
      if (at != null) return at >= newest;
      final parent = claudeTranscriptChainParent(current);
      current = parent == null ? null : byUuid[parent];
    }
    return false;
  }

  ClaudeJson? status(ClaudeTranscriptEntry entry) {
    if (entry.type != 'attachment' || entry.json['isSidechain'] == true) {
      return null;
    }
    final attachment = object(entry.json['attachment']);
    if (attachment['type'] != 'goal_status') return null;
    return nonempty(attachment['condition']) == null ? null : attachment;
  }

  for (var i = entries.length - 1; i >= 0; i--) {
    final entry = entries[i];
    final attachment = status(entry);
    if (attachment == null || !onConversation(entry)) continue;
    final condition = nonempty(attachment['condition'])!;
    // The goal is named after the attachment that set it, so every later
    // check of the same goal keeps one id.
    var origin = entry;
    for (var j = i; j >= 0; j--) {
      final earlier = status(entries[j]);
      if (earlier == null || earlier['condition'] != condition) continue;
      origin = entries[j];
      if (earlier['sentinel'] == true) break;
    }
    final reason = nonempty(attachment['reason']);
    final rounds = indexOf(attachment['iterations']);
    return SessionGoal(
      id: 'claude:goal:${origin.uuid}',
      objective: safeText(condition, 4000),
      status: OpenValue.known(
        attachment['met'] == true ? GoalStatus.complete : GoalStatus.active,
      ),
      reason: reason == null ? null : safeText(reason, 2000),
      rounds: rounds,
      updatedAt: entry.timestamp?.toUtc(),
    );
  }
  return null;
}
