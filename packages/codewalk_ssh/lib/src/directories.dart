import 'dart:convert';

import 'host_connection.dart';
import 'shell_command.dart';

/// The real path of the directory [path] on the machine of [connection], or
/// null when it is not one the user can enter.
///
/// One command: SFTP opens a channel of its own for each look, five round
/// trips in all (#760).
Future<String?> resolveDirectory(HostConnection connection, String path) async {
  if (!path.startsWith('/') || path.contains('\u0000')) return null;
  final result = await connection.run(
    shellCommand(r'cd -P -- "$1" && pwd -P', [path]),
    timeout: const Duration(seconds: 15),
  );
  if (result.exitCode != 0) return null;
  final text = utf8.decode(result.stdout);
  // Only the last line break is of the command, not of the name.
  final real = text.endsWith('\n') ? text.substring(0, text.length - 1) : text;
  return real.startsWith('/') ? real : null;
}
