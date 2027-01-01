import 'package:codewalk_core/codewalk_core.dart';

import 'claude_fork_scripts.dart';
import 'claude_fork_transform.dart';
import 'claude_runs.dart' show claudeNewId;
import 'claude_shell.dart';

/// Outcome of copying one transcript through the server scripts.
final class ClaudeForkFileOutcome {
  const ClaudeForkFileOutcome.written({
    required String this.sessionId,
    required this.byteCount,
    this.sourceCwd,
  }) : code = null,
       message = null;

  const ClaudeForkFileOutcome.failed({
    required String this.code,
    required String this.message,
  }) : sessionId = null,
       byteCount = 0,
       sourceCwd = null;

  final String? sessionId;
  final int byteCount;
  final String? sourceCwd;
  final String? code;
  final String? message;

  bool get ok => code == null;
}

/// Reads the source transcript, transforms it in Dart and writes the copy
/// next to it. No Claude process runs and the source file is only read.
Future<bool> claudeRemoveForkedTranscript(
  ClaudeShell shell,
  String sessionId,
) async {
  try {
    final result = await shell.run(claudeForkRemoveScript, [sessionId]);
    return result.exitCode == 0;
  } on Object {
    return false;
  }
}

Future<bool> claudeRemoveForkedUploads(
  ClaudeShell shell,
  String sessionId,
) async {
  try {
    final result = await shell.run(claudeForkRemoveUploadsScript, [sessionId]);
    return result.exitCode == 0;
  } on Object {
    return false;
  }
}

Future<ClaudeForkFileOutcome> claudeForkTranscriptFile({
  required ClaudeShell shell,
  required HarnessRef harness,
  required String version,
  required String sourceSessionId,
  required String title,
  String? directory,
  ItemId? upTo,
  DateTime? now,
  String Function()? newUuid,
}) async {
  final read = await shell.run(claudeForkReadScript, [sourceSessionId]);
  if (read.exitCode == 4) {
    return const ClaudeForkFileOutcome.failed(
      code: 'notFound',
      message: 'The session transcript was not found',
    );
  }
  if (read.exitCode == 64) {
    return const ClaudeForkFileOutcome.failed(
      code: 'refused',
      message: 'The source transcript was refused',
    );
  }
  if (read.exitCode != 0) {
    final detail = read.stderrText.trim();
    return ClaudeForkFileOutcome.failed(
      code: 'readFailed',
      message: detail.isEmpty
          ? 'The source transcript could not be read'
          : detail,
    );
  }
  final sourceBytes = read.stdout;
  if (sourceBytes.isEmpty) {
    return const ClaudeForkFileOutcome.failed(
      code: 'notFound',
      message: 'The session transcript was not found',
    );
  }
  final sourceCwd = claudeForkTranscriptCwd(sourceBytes);
  final projectDir = directory ?? sourceCwd;
  if (projectDir == null ||
      !claudeIsAbsolute(projectDir) ||
      projectDir.contains('\u0000')) {
    return const ClaudeForkFileOutcome.failed(
      code: 'sourceUnavailable',
      message: 'The session project directory is unavailable',
    );
  }
  String? upToUuid;
  if (upTo != null) {
    upToUuid = claudeForkEntryUuid(
      sourceBytes,
      itemId: upTo,
      harness: harness,
      version: version,
    );
    if (upToUuid == null) {
      return const ClaudeForkFileOutcome.failed(
        code: 'notFound',
        message: 'The selected message was not found',
      );
    }
  }
  final ClaudeForkTranscript transcript;
  try {
    transcript = claudeForkTranscript(
      sourceBytes,
      sourceSessionId: sourceSessionId,
      title: title,
      upToUuid: upToUuid,
      now: now,
      newUuid: newUuid ?? claudeNewId,
    );
  } on ClaudeForkException catch (error) {
    return ClaudeForkFileOutcome.failed(
      code: error.code,
      message: error.message,
    );
  }
  final write = await shell.run(claudeForkWriteScript, [
    sourceSessionId,
    transcript.sessionId,
    '${transcript.bytes.length}',
  ], stdin: transcript.bytes);
  if (write.exitCode == 4) {
    return const ClaudeForkFileOutcome.failed(
      code: 'notFound',
      message: 'The source transcript disappeared',
    );
  }
  if (write.exitCode == 64) {
    return const ClaudeForkFileOutcome.failed(
      code: 'writeRefused',
      message: 'The copy transcript could not be created',
    );
  }
  if (write.exitCode != 0) {
    final detail = write.stderrText.trim();
    return ClaudeForkFileOutcome.failed(
      code: 'writeFailed',
      message: detail.isEmpty
          ? 'The copy transcript could not be written'
          : detail,
    );
  }
  final uploads = await shell.run(claudeForkUploadsScript, [
    sourceSessionId,
    transcript.sessionId,
  ]);
  if (uploads.exitCode != 0) {
    await claudeRemoveForkedTranscript(shell, transcript.sessionId);
    final detail = uploads.stderrText.trim();
    return ClaudeForkFileOutcome.failed(
      code: 'writeFailed',
      message: detail.isEmpty
          ? 'The copied attachments could not be written'
          : detail,
    );
  }
  return ClaudeForkFileOutcome.written(
    sessionId: transcript.sessionId,
    byteCount: transcript.bytes.length,
    sourceCwd: sourceCwd,
  );
}
