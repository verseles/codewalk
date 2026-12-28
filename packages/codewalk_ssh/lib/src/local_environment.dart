import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// What commands on this computer run with. An app opened from a menu lacks
/// what the user's terminal has, so it comes from their login shell, once.
/// Its values are secrets: never log them or put them on a command line.
final class LocalEnvironment {
  LocalEnvironment({
    required Map<String, String> login,
    required this.stateHome,
    this.scope,
  }) : home = login['HOME'] ?? '/',
       variables = Map.unmodifiable({
         ...login,
         'CODEWALK_LOCAL': '1',
         'CODEWALK_STATE_HOME': stateHome,
         'CODEWALK_SCOPE': ?scope,
       });

  /// The login environment, plus what CodeWalk's own scripts read. Those take
  /// the `CODEWALK_` names away before they start an agent.
  final Map<String, String> variables;
  final String home;

  /// Where CodeWalk keeps runs and locks: the place its scripts find when they
  /// come over SSH, so both ways see the same runs and never write at once.
  final String stateHome;

  /// The command prefix that takes a process out of the app's control group,
  /// which the desktop may end together with the app. Null when the system has
  /// none; a new session then has to do.
  final String? scope;

  static Future<LocalEnvironment>? _known;

  /// The environment of this app run. [refresh] reads it again, as after the
  /// user installed a program.
  static Future<LocalEnvironment> load({bool refresh = false}) {
    if (!refresh) {
      if (_known case final known?) return known;
    }
    return _known = read(Platform.environment);
  }

  static Future<LocalEnvironment> read(
    Map<String, String> process, {
    Duration timeout = const Duration(seconds: 5),
    String systemEnvironment = '/etc/environment',
  }) async {
    final inherited = _inherited(process);
    final shell = switch (process['SHELL']) {
      final path? when path.startsWith('/') => path,
      _ => '/bin/sh',
    };
    final loginFuture = _login(shell, inherited, timeout);
    final stateFuture = _sshStateHome(
      shell,
      inherited,
      timeout,
      systemEnvironment,
    );
    final login = await loginFuture ?? inherited;
    return LocalEnvironment(
      login: login,
      stateHome: await stateFuture,
      scope: await _scope(login),
    );
  }

  /// [process] without what only concerns how the app itself was started: an
  /// AppImage's libraries would break other programs, and a leftover SSH
  /// variable would tell an agent that it runs over SSH. The user's ssh-agent
  /// stays: an agent pushes with it as their terminal does.
  static Map<String, String> _inherited(Map<String, String> process) {
    final image = process['APPDIR'];
    final result = <String, String>{};
    for (final MapEntry(:key, :value) in process.entries) {
      if (key.startsWith('CODEWALK_') ||
          (key.startsWith('SSH_') && key != 'SSH_AUTH_SOCK')) {
        continue;
      }
      if (image == null || image.isEmpty) {
        result[key] = value;
        continue;
      }
      if (const {
        'APPDIR',
        'APPIMAGE',
        'ARGV0',
        'OWD',
        'LD_LIBRARY_PATH',
        'LD_PRELOAD',
      }.contains(key)) {
        continue;
      }
      if (!value.contains(image)) {
        result[key] = value;
        continue;
      }
      final kept = value.split(':').where((part) => !part.startsWith(image));
      if (kept.isNotEmpty) result[key] = kept.join(':');
    }
    return result;
  }

  static Future<Map<String, String>?> _login(
    String shell,
    Map<String, String> inherited,
    Duration timeout,
  ) async {
    for (final flags in ['-ilc', '-lc']) {
      final dump = await _between(
        [shell, flags],
        // macOS before 13 has no `env -0`.
        r'env -0 2>/dev/null || perl -e "print map { qq(\$_=\$ENV{\$_}\0) } keys %ENV"',
        inherited,
        timeout,
      );
      if (dump == null) continue;
      final found = <String, String>{};
      for (final entry in dump.split('\u0000')) {
        final at = entry.indexOf('=');
        if (at > 0) found[entry.substring(0, at)] = entry.substring(at + 1);
      }
      if (found['PATH'] == null) continue;
      for (final own in ['_', 'SHLVL', 'PWD', 'OLDPWD']) {
        found.remove(own);
      }
      return found;
    }
    return null;
  }

  /// `XDG_STATE_HOME` as a command over SSH sees it. sshd runs the shell
  /// neither as a login shell nor with the desktop's variables, but bash reads
  /// its startup file for it: it knows sshd by `SSH_CLIENT` or by an input that
  /// is a socket, so this gives it both.
  static Future<String> _sshStateHome(
    String shell,
    Map<String, String> inherited,
    Duration timeout,
    String systemEnvironment,
  ) async {
    final home = inherited['HOME'] ?? '/';
    final user = inherited['USER'] ?? inherited['LOGNAME'];
    final value = await _between(
      [shell, '-c'],
      r'printf "%s" "${XDG_STATE_HOME-}"',
      {
        'HOME': home,
        'USER': ?user,
        'LOGNAME': ?user,
        'SHELL': shell,
        'PATH': '/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin',
        'SSH_CLIENT': '127.0.0.1 0 22',
        'SSH_CONNECTION': '127.0.0.1 0 127.0.0.1 22',
        // PAM gives it to every session, the ones of sshd too.
        'XDG_STATE_HOME': ?await _systemStateHome(systemEnvironment),
      },
      timeout,
      socketInput: true,
    );
    return value != null && value.startsWith('/')
        ? value
        : home == '/'
        ? '/.local/state'
        : '$home/.local/state';
  }

  static Future<String?> _systemStateHome(String path) async {
    try {
      String? found;
      for (final line in await File(path).readAsLines()) {
        final match = RegExp(
          r'''^\s*(?:export\s+)?XDG_STATE_HOME=(["']?)(.*)\1\s*$''',
        ).firstMatch(line);
        if (match != null) found = match[2];
      }
      return found;
    } on Object {
      return null;
    }
  }

  static Future<String?> _scope(Map<String, String> environment) async {
    if (!Platform.isLinux) return null;
    const base = 'systemd-run --user --scope --collect --quiet';
    // systemd-run would read the scripts' own `$` as names to replace. One too
    // old for the option does not touch them.
    for (final command in ['$base --expand-environment=no', base]) {
      if (await _keepsArguments(command, environment)) return command;
    }
    return null;
  }

  static Future<bool> _keepsArguments(
    String command,
    Map<String, String> environment,
  ) async {
    const sample = r'$$ ${HOME} $HOME %h 100%';
    try {
      final process = await Process.start(
        '/bin/sh',
        ['-c', 'exec $command printf %s "\$1"', 'sh', sample],
        environment: environment,
        includeParentEnvironment: false,
      );
      unawaited(process.stdin.close().catchError((Object _) {}));
      unawaited(process.stderr.drain<void>());
      final output = process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      final code = await process.exitCode.timeout(
        const Duration(seconds: 3),
        onTimeout: () {
          process.kill(ProcessSignal.sigkill);
          return -1;
        },
      );
      return code == 0 && await output == sample;
    } on Object {
      return false;
    }
  }

  /// What the `sh` [script] prints when [shell] runs it, apart from whatever
  /// its startup files print; null when it gave no whole answer in [timeout].
  static Future<String?> _between(
    List<String> shell,
    String script,
    Map<String, String> environment,
    Duration timeout, {
    bool socketInput = false,
  }) async {
    final random = Random.secure();
    final mark = [
      for (var i = 0; i < 4; i++)
        random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0'),
    ].join();
    final command =
        "/bin/sh -c 'printf \"%s\" \"$mark\"; $script; printf \"%s\" \"$mark\"'";
    final Process process;
    try {
      // In a session of its own: an interactive shell would otherwise take
      // the terminal the app was started from.
      process = await Process.start(
        '/bin/sh',
        [
          '-c',
          socketInput
              ? r'''command -v perl >/dev/null 2>&1 || exec "$@"
exec perl -MPOSIX -MSocket -e 'POSIX::setsid(); socketpair(A, B, AF_UNIX, SOCK_STREAM, PF_UNSPEC) and open(STDIN, "<&", \*A); shutdown(B, 1); exit(system(@ARGV) >> 8)' -- "$@"'''
              : r'''if command -v setsid >/dev/null 2>&1; then exec setsid "$@"; fi
command -v perl >/dev/null 2>&1 || exec "$@"
exec perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV or exit 127' -- "$@"''',
          'sh',
          ...shell,
          command,
        ],
        environment: environment,
        includeParentEnvironment: false,
        workingDirectory: _directory(environment['HOME']),
      );
    } on Object {
      return null;
    }
    unawaited(process.stdin.close().catchError((Object _) {}));
    final errors = process.stderr.listen((_) {}, onError: (Object _) {});
    final answer = Completer<String?>();
    final seen = StringBuffer();
    // The answer ends at the mark, not with the stream: a program left behind
    // by the startup files may keep that open.
    final output = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(
          (piece) {
            if (answer.isCompleted) return;
            seen.write(piece);
            if (seen.length > 4 * 1024 * 1024) return answer.complete(null);
            final text = seen.toString();
            final start = text.indexOf(mark);
            if (start < 0) return;
            final end = text.indexOf(mark, start + mark.length);
            if (end < 0) return;
            answer.complete(text.substring(start + mark.length, end));
          },
          onError: (Object _) {
            if (!answer.isCompleted) answer.complete(null);
          },
          onDone: () {
            if (!answer.isCompleted) answer.complete(null);
          },
        );
    final found = await answer.future.timeout(timeout, onTimeout: () => null);
    if (found == null) {
      Process.killPid(-process.pid, ProcessSignal.sigkill);
      process.kill(ProcessSignal.sigkill);
    }
    unawaited(output.cancel());
    unawaited(errors.cancel());
    return found;
  }

  static String? _directory(String? path) =>
      path != null && Directory(path).existsSync() ? path : null;
}
