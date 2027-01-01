import 'dart:async';
import 'dart:convert';
import 'package:codewalk_ssh/codewalk_ssh.dart';

import 'claude_paths.dart';
import 'claude_file_log.dart';
import 'claude_scripts.dart';
import 'claude_windows_scripts.dart';

const claudeShellQuote = shellQuote;
const claudeShellCommand = shellCommand;

/// Whether [path] is absolute, on a POSIX system or on a drive of Windows.
bool claudeIsAbsolute(String path) =>
    path.startsWith('/') || claudeIsWindowsPath(path);

Future<Map<String, Uri>> claudeProjectIcons(
  ClaudeShell shell,
  Iterable<String> projects,
) => readProjectIcons((roots, timeout) async {
  final result = await shell.run(projectIconsScript, roots, timeout: timeout);
  return result.stdoutText;
}, projects);

/// The separate output streams and exit status of one script run.
final class ClaudeShellResult {
  const ClaudeShellResult({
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

/// A process's writable input. Closing it sends EOF.
abstract interface class ClaudeStdin {
  void add(List<int> bytes);
  Future<void> close();
}

/// A started script process with byte streams, input, exit status and kill.
abstract interface class ClaudeProcess {
  Stream<List<int>> get stdout;
  Stream<List<int>> get stderr;
  ClaudeStdin get stdin;
  Future<int?> get exitCode;
  void kill();
}

/// Where CodeWalk's fixed `sh` scripts run: locally or on an SSH server.
abstract interface class ClaudeShell {
  /// Runs [script] with [args] as `sh -c <script> sh <args...>`.
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  });

  /// Starts [script] with [args] and streams its output until it ends.
  Future<ClaudeProcess> start(String script, List<String> args);
}

/// Runs the scripts over a connection to the machine, SSH or this computer. A
/// [ScriptHost] is Windows, which has its own form of each script.
final class SshClaudeShell implements ClaudeShell {
  SshClaudeShell(this.connection);

  final HostConnection connection;

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    final result = await switch (connection) {
      final ScriptHost host => host.runScript(
        claudeWindowsScript(script),
        claudeScriptArguments(args),
        stdin: stdin,
        timeout: timeout,
      ),
      final host => host.run(
        claudeShellCommand(script, args),
        stdin: stdin,
        timeout: timeout,
      ),
    };
    return ClaudeShellResult(
      exitCode: result.exitCode,
      stdout: result.stdout,
      stderr: result.stderr,
    );
  }

  @override
  Future<ClaudeProcess> start(String script, List<String> args) async {
    if (connection is! ScriptHost) {
      return _SshClaudeProcess(
        await connection.start(claudeShellCommand(script, args)),
      );
    }
    // The run's files are of this computer, so no process has to read them.
    if (script == claudeFollowScript && connection is ThisComputer) {
      return ClaudeFileLog(claudeScriptArguments(args));
    }
    return _SshClaudeProcess(
      await (connection as ScriptHost).startScript(
        claudeWindowsScript(script),
        claudeScriptArguments(args),
      ),
    );
  }
}

final class _SshClaudeProcess implements ClaudeProcess {
  _SshClaudeProcess(this._process) : stdin = _SshClaudeStdin(_process.stdin);

  final HostProcess _process;

  @override
  final ClaudeStdin stdin;
  @override
  Stream<List<int>> get stdout => _process.stdout;
  @override
  Stream<List<int>> get stderr => _process.stderr;
  @override
  Future<int?> get exitCode => _process.exitCode;
  @override
  void kill() {
    _process.kill();
    // OpenSSH may ignore the signal; closing the channel ends the command.
    _process.close();
  }
}

final class _SshClaudeStdin implements ClaudeStdin {
  _SshClaudeStdin(this._stdin);

  final HostStdin _stdin;
  @override
  void add(List<int> bytes) => _stdin.add(bytes);
  @override
  Future<void> close() => _stdin.close();
}

extension ClaudeTimedShell on ClaudeShell {
  /// Runs [script] and gives up on the whole call after [limit], when there is
  /// one: a shell counts its own timeout only once it has a connection.
  Future<ClaudeShellResult> runWithin(
    Duration? limit,
    String script,
    List<String> args,
  ) {
    final result = run(script, args, timeout: limit);
    return limit == null ? result : result.timeout(limit);
  }
}
