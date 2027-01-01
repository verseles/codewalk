import 'package:codewalk_net/codewalk_net.dart';

import 'fixed_shell_client.dart';

/// Asks the Antigravity CLI on the OpenCode server for its account's quota
/// (#566). It starts no turn and keeps the Google login on the server.
final class OpenCodeAntigravityUsageClient {
  OpenCodeAntigravityUsageClient(EndpointHttpTransport transport)
    : _shell = OpenCodeFixedShellClient(
        transport,
        command: command,
        boundsLabel: 'Antigravity usage',
      );

  final OpenCodeFixedShellClient _shell;

  /// The fixed command; a server without the CLI exits 127. It runs under
  /// `sh` whatever the user's shell.
  ///
  /// The CLI finds a login kept in a file only under `SSH_CONNECTION`, which a
  /// server started as a service does not have, so a call that fails without
  /// it is made once more with one (#782, ADR-074). That is for this read
  /// alone. When both fail, the exit status is the first one's, and with an
  /// API-key login in the environment (no usage for those, and the same
  /// sign-in message as when signed out) it adds `codewalk:api-key-login`.
  static const command =
      r"sh -c 'agy usage --json || { s=$?; "
      r'[ $s -ne 127 ] && [ -z "${SSH_CONNECTION:-}" ] && '
      'SSH_CONNECTION="127.0.0.1 0 127.0.0.1 22" agy usage --json && exit 0; '
      r'[ -n "${GEMINI_API_KEY:-}${GOOGLE_API_KEY:-}${GOOGLE_GENAI_USE_VERTEXAI:-}" ]'
      r" && echo codewalk:api-key-login; exit $s; }'";

  /// Runs the command and returns its output after cleanup. Shell failures
  /// throw an [OpenCodeFixedShellException].
  Future<OpenCodeFixedShellRun> run({RequestCancellation? cancellation}) =>
      _shell.run(cancellation: cancellation);
}
