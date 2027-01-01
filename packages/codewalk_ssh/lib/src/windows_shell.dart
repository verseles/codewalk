import 'dart:async';
import 'dart:io';

import 'byte_channel.dart';
import 'host_connection.dart';
import 'local_process.dart';
import 'local_windows.dart';
import 'ssh_connection.dart' show SshException, SshFailure, SshRunResult;

/// This computer on Windows, through the small POSIX [shell] that the app
/// carries (busybox-w32). Closing it ends what only this app reads, never a run
/// that a script left behind.
final class WindowsShellConnection implements ThisComputer, ScriptHost {
  /// [more] is what the scripts of one harness read besides.
  WindowsShellConnection({
    required this.shell,
    WindowsHost? host,
    Map<String, String> more = const {},
  }) : _host = host ?? WindowsHost() {
    _environment = _variables(_host, more);
  }

  /// The absolute path of `busybox64u.exe`.
  final String shell;
  final WindowsHost _host;
  late final Map<String, String> _environment;
  final _closed = Completer<void>();
  final _processes = <Process>{};

  static const _gone = SshException(SshFailure.disconnected);

  /// The scripts take paths with `/`. The user's own variables keep their `\`,
  /// which is what `-X` is for.
  static Map<String, String> _variables(
    WindowsHost host,
    Map<String, String> more,
  ) {
    final home = host.home?.replaceAll(r'\', '/');
    final state = host.variable('XDG_STATE_HOME')?.replaceAll(r'\', '/');
    final own = {
      'PATH': host.searchPath.join(';'),
      'HOME': ?home,
      'CODEWALK_USER_HOME': ?host.variable('HOME'),
      'CODEWALK_LOCAL': '1',
      if (state != null && RegExp('^[A-Za-z]:/').hasMatch(state))
        'CODEWALK_STATE_HOME': state
      else if (home != null)
        'CODEWALK_STATE_HOME': '$home/.local/state',
      // Or an argument such as `*` would become the files of a folder.
      'BB_GLOBBING': '0',
      ...more,
    };
    return {
      for (final MapEntry(:key, :value) in host.variables.entries)
        if (!own.containsKey(key.toUpperCase())) key: value,
      ...own,
    };
  }

  @override
  String get home => _host.home ?? r'C:\';

  @override
  Future<void> get done => _closed.future;

  @override
  Future<void> close() async {
    if (_closed.isCompleted) return;
    _closed.complete();
    for (final process in _processes.toList()) {
      WindowsHost.endTree(process.pid);
    }
  }

  /// For commands that are a text already. A shell started by [command] has no
  /// `-X`, so a harness gives its scripts to [runScript].
  @override
  Future<SshRunResult> run(
    String command, {
    List<int>? stdin,
    Duration? timeout,
  }) => _run(['-c', command], stdin, timeout);

  @override
  Future<SshRunResult> runScript(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) => _run(['-c', script, 'sh', ...args], stdin, timeout);

  Future<SshRunResult> _run(
    List<String> arguments,
    List<int>? stdin,
    Duration? timeout,
  ) async {
    if (_closed.isCompleted) throw _gone;
    try {
      // A command in progress may be starting a run: closing stops waiting for
      // it, as over SSH, and lets it finish.
      return await Future.any([
        _host.run(
          shell,
          ['sh', '-X', ...arguments],
          stdin: stdin,
          timeout: timeout,
          environment: _environment,
          // The shell stays between the app and the program it runs.
          whole: true,
        ),
        done.then((_) => throw _gone),
      ]);
    } on TimeoutException {
      rethrow;
    } on SshException {
      rethrow;
    } on Object {
      throw _gone;
    }
  }

  @override
  Future<HostProcess> start(String command) => _start(['-c', command]);

  @override
  Future<HostProcess> startScript(String script, List<String> args) =>
      _start(['-c', script, 'sh', ...args]);

  Future<HostProcess> _start(List<String> arguments) async {
    if (_closed.isCompleted) throw _gone;
    final Process process;
    try {
      process = await _host.start(shell, [
        'sh',
        '-X',
        ...arguments,
      ], environment: _environment);
    } on Object {
      throw _gone;
    }
    if (_closed.isCompleted) {
      WindowsHost.endTree(process.pid);
      throw _gone;
    }
    _processes.add(process);
    unawaited(process.exitCode.then((_) => _processes.remove(process)));
    return LocalProcess(
      process,
      // The shell stays between the app and the program it runs.
      kill: () => WindowsHost.endTree(process.pid),
    );
  }

  /// Dart opens no Unix socket on Windows.
  @override
  Future<ByteChannel> forwardLocalUnix(String path) async =>
      throw const SshException(SshFailure.channelRefused);
}
