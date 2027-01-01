import 'package:codewalk_net/codewalk_net.dart';

import 'fixed_shell_client.dart';

/// Why the Claude usage command gave no output to read.
typedef OpenCodeClaudeUsageFailure = OpenCodeFixedShellFailure;

/// A failure to run or read the Claude usage command.
final class OpenCodeClaudeUsageException implements Exception {
  const OpenCodeClaudeUsageException(this.failure);

  final OpenCodeClaudeUsageFailure failure;

  @override
  String toString() => 'OpenCodeClaudeUsageException(${failure.name})';
}

/// The Claude usage command's exit code and combined output.
typedef OpenCodeClaudeUsageRun = OpenCodeFixedShellRun;

/// Asks Claude Code on the OpenCode server for its plan's usage.
///
/// The command runs outside any session and no token crosses the connection
/// (#616, ADR-066 amendment).
final class OpenCodeClaudeUsageClient {
  OpenCodeClaudeUsageClient(
    EndpointHttpTransport transport, {
    Duration deadline = OpenCodeFixedShellClient.defaultDeadline,
    Duration poll = OpenCodeFixedShellClient.defaultPoll,
    int maxOutputBytes = OpenCodeFixedShellClient.defaultMaxOutputBytes,
  }) : _shell = OpenCodeFixedShellClient(
         transport,
         command: command,
         boundsLabel: 'Claude usage',
         deadline: deadline,
         poll: poll,
         maxOutputBytes: maxOutputBytes,
       );

  final OpenCodeFixedShellClient _shell;
  EndpointHttpTransport get transport => _shell.transport;
  Duration get deadline => _shell.deadline;
  Duration get poll => _shell.poll;
  int get maxOutputBytes => _shell.maxOutputBytes;

  /// The fixed command, which starts no MCP server and saves no session. It
  /// asks for the limits alone: `/usage` also reads every transcript of the
  /// last week, which takes longer than a read may on a busy server (#779).
  /// `echo` and single quotes mean the same to PowerShell.
  static const command =
      'echo \'{"type":"control_request","request_id":"codewalk",'
      '"request":{"subtype":"get_usage","skip_behaviors":true}}\' | '
      'claude -p --input-format stream-json --output-format stream-json '
      '--verbose --no-session-persistence --strict-mcp-config';

  /// Runs the command and returns its output or throws a
  /// [OpenCodeClaudeUsageException] after cleanup.
  Future<OpenCodeClaudeUsageRun> run({
    RequestCancellation? cancellation,
  }) async {
    try {
      return await _shell.run(cancellation: cancellation);
    } on OpenCodeFixedShellException catch (error, stackTrace) {
      Error.throwWithStackTrace(
        OpenCodeClaudeUsageException(error.failure),
        stackTrace,
      );
    }
  }
}
