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

  /// The fixed command; a server without the CLI exits 127.
  static const command = 'agy usage --json';

  /// Runs the command and returns its output after cleanup. Shell failures
  /// throw an [OpenCodeFixedShellException].
  Future<OpenCodeFixedShellRun> run({RequestCancellation? cancellation}) =>
      _shell.run(cancellation: cancellation);
}
