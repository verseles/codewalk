import 'dart:convert';

import '../host_connection.dart';
import '../shell_command.dart';

final class HostShellResult {
  const HostShellResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });
  final int? exitCode;
  final List<int> stdout;
  final List<int> stderr;
  String get stdoutText => utf8.decode(stdout, allowMalformed: true);
  String get stderrText => utf8.decode(stderr, allowMalformed: true);
}

/// A streaming command. Consume both streams before waiting for exit.
final class HostShellProcess {
  const HostShellProcess({
    required this.stdout,
    required this.stderr,
    required this.write,
    required this.closeInput,
    required this.exitCode,
    required this.kill,
  });
  final Stream<List<int>> stdout;
  final Stream<List<int>> stderr;
  final void Function(List<int>) write;
  final Future<void> Function() closeInput;
  final Future<int?> exitCode;
  final void Function() kill;
}

abstract interface class HostShell {
  Future<HostShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  });
  Future<HostShellProcess> start(String script, List<String> args);
}

/// Runs the scripts over a connection to the machine, SSH or this computer.
final class SshHostShell implements HostShell {
  SshHostShell(this.connection);
  final HostConnection connection;

  @override
  Future<HostShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    final result = await connection.run(
      shellCommand(script, args),
      stdin: stdin,
      timeout: timeout,
    );
    return HostShellResult(
      exitCode: result.exitCode,
      stdout: result.stdout,
      stderr: result.stderr,
    );
  }

  @override
  Future<HostShellProcess> start(String script, List<String> args) async {
    final p = await connection.start(shellCommand(script, args));
    return HostShellProcess(
      stdout: p.stdout,
      stderr: p.stderr,
      write: p.stdin.add,
      closeInput: p.stdin.close,
      exitCode: p.exitCode,
      kill: () {
        try {
          p.kill();
        } finally {
          p.close();
        }
      },
    );
  }
}
