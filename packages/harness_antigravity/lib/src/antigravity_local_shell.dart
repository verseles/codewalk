import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'antigravity_shell.dart';

/// Test runner for the same fixed scripts and argument vectors sent over SSH.
final class LocalAntigravityShell implements AntigravityShell {
  LocalAntigravityShell({
    this.environment = const {},
    this.sh = 'sh',
    this.workingDirectory,
    this.includeParentEnvironment = true,
  });
  final Map<String, String> environment;
  final String sh;
  final String? workingDirectory;
  final bool includeParentEnvironment;

  @override
  Future<AntigravityProcess> start(String script, List<String> args) async {
    final p = await Process.start(
      sh,
      ['-c', script, 'sh', ...args],
      environment: environment,
      workingDirectory: workingDirectory,
      includeParentEnvironment: includeParentEnvironment,
    );
    return AntigravityProcess(
      stdout: p.stdout,
      stderr: p.stderr,
      write: p.stdin.add,
      closeInput: () async {
        await p.stdin.close();
      },
      exitCode: p.exitCode,
      kill: () => p.kill(),
    );
  }

  @override
  Future<AntigravityShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    final p = await start(script, args);
    Future<AntigravityShellResult> collect() async {
      final out = BytesBuilder(copy: false);
      final err = BytesBuilder(copy: false);
      final done = Future.wait([
        p.stdout.forEach(out.add),
        p.stderr.forEach(err.add),
      ]);
      try {
        if (stdin != null) p.write(stdin);
        await p.closeInput();
      } on IOException {
        // Argument rejection can close the pipe before the write finishes.
      }
      await done;
      return AntigravityShellResult(
        exitCode: await p.exitCode,
        stdout: out.takeBytes(),
        stderr: err.takeBytes(),
      );
    }

    if (timeout == null) return collect();
    return collect().timeout(
      timeout,
      onTimeout: () {
        p.kill();
        throw TimeoutException('Local script timed out', timeout);
      },
    );
  }
}
