import 'dart:convert';
import 'dart:math';

import 'claude_runs.dart';
import 'claude_session_scripts.dart';
import 'claude_session_support.dart';
import 'claude_shell.dart';

/// Small reads of the runs' files; one that fails tells nothing.
extension ClaudeRunReads on ClaudeRuns {
  Future<String> tail(String runDir) async {
    try {
      final result = await shell.run(claudeTailScript, [
        runDir,
        '$idleTailBytes',
      ]);
      return result.exitCode == 0 ? result.stdoutText : '';
    } on Object {
      return '';
    }
  }

  Future<bool> isOlderThan(String runDir, Duration limit) async {
    final minutes = limit <= Duration.zero
        ? 0
        : max(1, (limit.inSeconds / 60).ceil());
    try {
      final result = await shell.run(claudeOutOlderScript, [
        runDir,
        '$minutes',
      ]);
      if (result.exitCode != 0) return false;
      final decoded = jsonDecode(result.stdoutText.trim());
      return decoded is Map && decoded['old'] == true;
    } on Object {
      return false;
    }
  }

  /// Whether [run] took the message [uuid], or null when that was not read,
  /// within [timeout] and with the wait for the connection.
  Future<bool?> hasUuid(ClaudeRun run, String uuid, {Duration? timeout}) async {
    try {
      final result = await shell.runWithin(timeout, claudeLogHasScript, [
        run.runDir,
        uuid,
      ]);
      return switch (result.exitCode) {
        0 => true,
        1 => false,
        _ => null,
      };
    } on Object {
      return null;
    }
  }
}
