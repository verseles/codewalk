import 'dart:convert';

import 'claude_mutation_scripts.dart';
import 'claude_runs.dart';
import 'claude_scripts.dart';

enum ClaudeMutationOutcome { applied, notFound, inUse, unavailable, refused }

/// Changes transcript metadata only when no live Claude process holds it.
final class ClaudeSessionMutations {
  const ClaudeSessionMutations({required this.runs, required this.claudePath});

  final ClaudeRuns runs;
  final String claudePath;

  Future<ClaudeMutationOutcome> rename(String sessionId, String title) {
    final trimmed = title.trim();
    if (trimmed.isEmpty || utf8.encode(trimmed).length > 4096) {
      return Future.value(ClaudeMutationOutcome.refused);
    }
    return _mutate(
      sessionId,
      'rename',
      jsonEncode({
        'type': 'custom-title',
        'customTitle': trimmed,
        'sessionId': sessionId,
      }),
    );
  }

  Future<ClaudeMutationOutcome> delete(String sessionId) =>
      _mutate(sessionId, 'delete', '');

  Future<ClaudeMutationOutcome> _mutate(
    String sessionId,
    String operation,
    String entry,
  ) async {
    if (!isClaudeUuid(sessionId)) return ClaudeMutationOutcome.refused;
    final result = await runs.shell.run(claudeMutateTranscriptScript, [
      claudePath,
      sessionId,
      operation,
      entry,
    ]);
    return switch (result.exitCode) {
      0 => ClaudeMutationOutcome.applied,
      4 => ClaudeMutationOutcome.notFound,
      5 => ClaudeMutationOutcome.inUse,
      6 => ClaudeMutationOutcome.unavailable,
      64 => ClaudeMutationOutcome.refused,
      _ => throw ClaudeRunException(
        'transcript $operation failed',
        exitCode: result.exitCode,
        stderr: result.stderrText,
      ),
    };
  }
}
