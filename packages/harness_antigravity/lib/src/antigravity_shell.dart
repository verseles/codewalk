import 'dart:convert';

import 'package:codewalk_ssh/codewalk_ssh.dart';

Future<Map<String, Uri>> antigravityProjectIcons(
  AntigravityShell shell,
  Iterable<String> projects,
) => readProjectIcons(
  (roots, timeout) async =>
      (await shell.run(projectIconsScript, roots, timeout: timeout)).stdoutText,
  projects,
);

final class AntigravityShellResult {
  const AntigravityShellResult({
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
final class AntigravityProcess {
  const AntigravityProcess({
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

abstract interface class AntigravityShell {
  Future<AntigravityShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  });
  Future<AntigravityProcess> start(String script, List<String> args);
}

/// Runs the scripts over a connection to the machine, SSH or this computer.
final class SshAntigravityShell implements AntigravityShell {
  SshAntigravityShell(this.connection);
  final HostConnection connection;

  @override
  Future<AntigravityShellResult> run(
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
    return AntigravityShellResult(
      exitCode: result.exitCode,
      stdout: result.stdout,
      stderr: result.stderr,
    );
  }

  @override
  Future<AntigravityProcess> start(String script, List<String> args) async {
    final p = await connection.start(shellCommand(script, args));
    return AntigravityProcess(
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
