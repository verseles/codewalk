import 'dart:convert';
import 'dart:io';

import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/local.dart';

import 'connect_options.dart';

enum OpenCodeProcess { openCode, otherOrDead, unknown }

/// What the system of this computer tells about its OpenCode: the only part
/// that differs between them (#763).
abstract interface class LocalOpenCodeHost {
  /// Where OpenCode registers its service.
  File get registration;

  /// Runs the user's `opencode`; the exit code is 127 when there is none.
  Future<SshRunResult> openCode(List<String> arguments, {Duration timeout});

  /// Starts its service, which goes on without the app.
  Future<SshRunResult> startService();

  /// Whether process [pid] is OpenCode.
  Future<OpenCodeProcess> look(int pid);

  /// [look] and [started], of the same process where the system can tell.
  Future<({OpenCodeProcess state, String? started})> inspect(int pid);

  /// What tells process [pid] from a later one with its number; null when it
  /// ended or nothing is told.
  Future<String?> started(int pid);

  Future<void> close();
}

final class PosixOpenCodeHost implements LocalOpenCodeHost {
  PosixOpenCodeHost(this._host);

  final LocalHostConnection _host;

  static const _prefix =
      r'PATH="$PATH:$HOME/.opencode/bin:$HOME/.local/bin:$HOME/.bun/bin:/opt/homebrew/bin:/usr/local/bin"; '
      r'scope=${CODEWALK_SCOPE-}; unset CODEWALK_LOCAL CODEWALK_STATE_HOME CODEWALK_SCOPE; '
      'command -v opencode >/dev/null 2>&1 || exit 127; ';

  @override
  File get registration {
    final state = _host.environment.variables['XDG_STATE_HOME'];
    return File(
      '${state == null || state.isEmpty ? '${_host.environment.home}/.local/state' : state}'
      '/opencode/service.json',
    );
  }

  @override
  Future<SshRunResult> openCode(
    List<String> arguments, {
    Duration timeout = const Duration(seconds: 15),
  }) => _host.run(
    '${_prefix}exec opencode ${arguments.join(' ')}',
    timeout: timeout,
  );

  @override
  Future<SshRunResult> startService() => _host.run(
    '${_prefix}exec \$scope opencode service start',
    timeout: const Duration(seconds: 60),
  );

  @override
  Future<OpenCodeProcess> look(int pid) async {
    final result = await _host.run(
      'ps -o args= -p $pid',
      timeout: const Duration(seconds: 5),
    );
    if (result.exitCode == 0) {
      return utf8
              .decode(result.stdout, allowMalformed: true)
              .toLowerCase()
              .contains('opencode')
          ? OpenCodeProcess.openCode
          : OpenCodeProcess.otherOrDead;
    }
    if (result.exitCode == 1 &&
        result.stdout.isEmpty &&
        result.stderr.isEmpty) {
      return OpenCodeProcess.otherOrDead;
    }
    return OpenCodeProcess.unknown;
  }

  @override
  Future<({OpenCodeProcess state, String? started})> inspect(int pid) async {
    final state = await look(pid);
    return (
      state: state,
      started: state == OpenCodeProcess.openCode ? await started(pid) : null,
    );
  }

  @override
  Future<String?> started(int pid) => openCodeProcessStart(pid, host: _host);

  @override
  Future<void> close() => _host.close();
}

/// OpenCode for Windows itself; one inside WSL is another computer's.
final class WindowsOpenCodeHost implements LocalOpenCodeHost {
  WindowsOpenCodeHost(this._host);

  static Future<LocalOpenCodeHost> open({bool refresh = false}) async =>
      runsHarnessesHere()
      ? WindowsOpenCodeHost(WindowsHost())
      : throw const SshException(SshFailure.unreachable);

  final WindowsHost _host;

  /// Whether the program is here, without running it.
  Future<bool> installed() async => await _host.find('opencode') != null;

  @override
  File get registration => File(
    '${_host.variable('XDG_STATE_HOME') ?? '${_host.home ?? ''}\\.local\\state'}'
    '\\opencode\\service.json',
  );

  @override
  Future<SshRunResult> openCode(
    List<String> arguments, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final program = await _host.find('opencode');
    return program == null
        ? const SshRunResult(stdout: [], stderr: [], exitCode: 127)
        : _host.run(program, arguments, timeout: timeout);
  }

  @override
  Future<SshRunResult> startService() =>
      openCode(['service', 'start'], timeout: const Duration(seconds: 60));

  @override
  Future<OpenCodeProcess> look(int pid) async => (await inspect(pid)).state;

  @override
  Future<({OpenCodeProcess state, String? started})> inspect(int pid) async {
    final found = WindowsHost.process(pid);
    final name = found.image?.split(r'\').last.toLowerCase() ?? '';
    return (
      state: !found.known
          ? OpenCodeProcess.unknown
          : !name.contains('opencode')
          ? OpenCodeProcess.otherOrDead
          // Somebody else's: it cannot be told from a later one.
          : found.started == null
          ? OpenCodeProcess.unknown
          : OpenCodeProcess.openCode,
      started: found.started,
    );
  }

  @override
  Future<String?> started(int pid) => openCodeProcessStart(pid);

  @override
  Future<void> close() async {}
}

/// Fixed locale and time zone so login-shell and GUI-app `ps lstart` tokens
/// always match on macOS (#249).
const macPidStartEnv = {'LC_ALL': 'C', 'TZ': 'UTC'};

/// Parses `ps -o state=,lstart= -p <pid>` output into a start token, or null
/// when unavailable, malformed, or a zombie (`Z*`).
String? parseMacPidStart(String output) {
  final split = RegExp(r'^(\S+)\s+(.+)$').firstMatch(output.trim());
  if (split == null || split.group(1)!.startsWith('Z')) return null;
  return split.group(2)!.trim();
}

/// Process start identity while the process is not a zombie: Linux reads
/// `/proc/<pid>/stat` (field 22) and Windows asks its kernel, both without a
/// subprocess; macOS reads `/bin/ps -o state=,lstart= -p <pid>` under
/// [macPidStartEnv]. Null when unavailable, zombie or gone.
Future<String?> openCodeProcessStart(
  int pid, {
  LocalHostConnection? host,
}) async {
  if (pid <= 1) return null;
  if (Platform.isWindows) return WindowsHost.process(pid).started;
  if (Platform.isLinux) {
    try {
      final stat = File('/proc/$pid/stat').readAsStringSync();
      final close = stat.lastIndexOf(')');
      if (close < 0 || close + 2 >= stat.length) return null;
      final fields = stat.substring(close + 2).split(' ');
      if (fields.length <= 19 || fields[0] == 'Z') return null;
      return fields[19];
    } on FileSystemException {
      return null;
    }
  }
  try {
    final String output;
    if (host != null) {
      final result = await host.run(
        'LC_ALL=C TZ=UTC /bin/ps -o state=,lstart= -p $pid',
        timeout: const Duration(seconds: 5),
      );
      if (result.exitCode != 0) return null;
      output = utf8.decode(result.stdout, allowMalformed: true);
    } else {
      final result = await Process.run(
        '/bin/ps',
        ['-o', 'state=,lstart=', '-p', '$pid'],
        environment: macPidStartEnv,
        includeParentEnvironment: false,
      ).timeout(const Duration(seconds: 5));
      if (result.exitCode != 0) return null;
      output = '${result.stdout}';
    }
    return parseMacPidStart(output);
  } on Object {
    return null;
  }
}
