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
  final _pending = <Completer<SshRunResult>>{};

  static const _gone = SshException(SshFailure.disconnected);

  /// As the scripts compare them: with `/`, and the drive in upper case.
  static String? _path(String? path) => path
      ?.replaceAll(r'\', '/')
      .replaceFirstMapped(
        RegExp('^[a-z]:'),
        (drive) => drive[0]!.toUpperCase(),
      );

  /// The scripts take paths with `/`. The user's own variables keep their `\`,
  /// which is what `-X` is for.
  static Map<String, String> _variables(
    WindowsHost host,
    Map<String, String> more,
  ) {
    final home = _path(host.home);
    final state = _path(host.variable('XDG_STATE_HOME'));
    final own = {
      'PATH': host.searchPath.join(';'),
      'HOME': ?home,
      'CODEWALK_USER_HOME': ?host.variable('HOME'),
      'CODEWALK_LOCAL': '1',
      if (state != null && RegExp('^[A-Z]:/').hasMatch(state))
        'CODEWALK_STATE_HOME': state
      else if (home != null)
        'CODEWALK_STATE_HOME': '$home/.local/state',
      // Or an argument such as `*` would become the files of a folder.
      'BB_GLOBBING': '0',
      ...more,
    };
    return {
      for (final MapEntry(:key, :value) in host.variables.entries)
        // The second would put programs of the path before the shell's own.
        if (!own.containsKey(key.toUpperCase()) &&
            key.toUpperCase() != 'BB_OVERRIDE_APPLETS')
          key: value,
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
    for (final result in _pending.toList()) {
      if (!result.isCompleted) result.completeError(_gone);
    }
    _pending.clear();
    for (final process in _processes.toList()) {
      WindowsHost.endTree(process.pid);
    }
  }

  static Never _text() => throw UnsupportedError(
    'A command in one text is for a POSIX system. This computer runs Windows, '
    'which takes the form of a script made for it, through ScriptHost.',
  );

  /// Refused: see [runScript].
  @override
  Future<SshRunResult> run(
    String command, {
    List<int>? stdin,
    Duration? timeout,
  }) async => _text();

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
    // A command in progress may be starting a run: closing stops waiting for
    // it, as over SSH, and lets it finish.
    final result = Completer<SshRunResult>();
    _pending.add(result);
    unawaited(
      _host
          .run(
            shell,
            ['sh', '-X', ...arguments],
            stdin: stdin,
            timeout: timeout,
            environment: _environment,
            // The shell stays between the app and the program it runs.
            whole: true,
          )
          .then(
            (value) {
              if (!result.isCompleted) result.complete(value);
            },
            onError: (Object error) {
              if (result.isCompleted) return;
              result.completeError(error is TimeoutException ? error : _gone);
            },
          )
          .whenComplete(() => _pending.remove(result)),
    );
    return result.future;
  }

  @override
  Future<HostProcess> start(String command) async => _text();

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
      // Once it ended, its number may be of another program.
      kill: () {
        if (_processes.contains(process)) WindowsHost.endTree(process.pid);
      },
    );
  }

  /// Dart opens no Unix socket on Windows.
  @override
  Future<ByteChannel> forwardLocalUnix(String path) async =>
      throw const SshException(SshFailure.channelRefused);
}
