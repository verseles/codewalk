import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'claude_shell.dart';

/// Runs the scripts with the local `sh`. Also serves tests and CI through
/// `tool/claude/fake_claude.py`.
final class LocalClaudeShell implements ClaudeShell {
  LocalClaudeShell({
    this.environment = const {},
    this.sh = 'sh',
    this.workingDirectory,
  });

  /// Environment overrides merged over the parent environment.
  final Map<String, String> environment;

  /// The shell binary, overridden by tests to run under `dash` or `bash`.
  final String sh;
  final String? workingDirectory;

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    final process = await _start(script, args);
    final out = BytesBuilder(copy: false);
    final err = BytesBuilder(copy: false);
    final stdoutDone = process.stdout.listen(out.add).asFuture<void>();
    final stderrDone = process.stderr.listen(err.add).asFuture<void>();
    try {
      if (stdin != null) {
        try {
          process.stdin.add(stdin);
        } on Object {
          // The script may refuse arguments before reading stdin.
        }
      }
      try {
        await process.stdin.close();
      } on Object {
        // Same: the other side may already be gone.
      }
      final code = timeout == null
          ? await process.exitCode
          : await process.exitCode.timeout(
              timeout,
              onTimeout: () {
                process.kill();
                throw TimeoutException('local script timed out', timeout);
              },
            );
      await Future.wait([stdoutDone, stderrDone]);
      return ClaudeShellResult(
        exitCode: code,
        stdout: out.takeBytes(),
        stderr: err.takeBytes(),
      );
    } on TimeoutException {
      try {
        process.kill();
      } on Object {
        // Already dead.
      }
      await Future.wait([
        stdoutDone,
        stderrDone,
      ]).timeout(const Duration(seconds: 2), onTimeout: () => const <void>[]);
      rethrow;
    }
  }

  @override
  Future<ClaudeProcess> start(String script, List<String> args) async {
    final process = await _start(script, args);
    return _LocalClaudeProcess(process);
  }

  Future<Process> _start(String script, List<String> args) => Process.start(
    sh,
    ['-c', script, 'sh', ...args],
    environment: environment.isEmpty ? null : environment,
    includeParentEnvironment: true,
    workingDirectory: workingDirectory,
  );
}

final class _LocalClaudeProcess implements ClaudeProcess {
  _LocalClaudeProcess(this._process)
    : stdin = _LocalClaudeStdin(_process.stdin);

  final Process _process;

  @override
  final ClaudeStdin stdin;
  @override
  Stream<List<int>> get stdout => _process.stdout;
  @override
  Stream<List<int>> get stderr => _process.stderr;
  @override
  Future<int?> get exitCode => _process.exitCode.then((code) => code);
  @override
  void kill() => _process.kill(ProcessSignal.sigkill);
}

final class _LocalClaudeStdin implements ClaudeStdin {
  _LocalClaudeStdin(this._sink) {
    // The process may end without reading its input; a failed write is told
    // only here, and the exit code says why.
    unawaited(_sink.done.then<void>((_) {}, onError: (Object _) {}));
  }

  final IOSink _sink;
  bool _closed = false;

  @override
  void add(List<int> bytes) {
    if (!_closed) _sink.add(bytes);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      // Writes what is left first. A flush would never end after a failed write.
      await _sink.close();
    } on Object {
      // The process may have closed its input early.
    }
  }
}
