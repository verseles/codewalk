import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:dartssh2/dartssh2.dart' show SSHSocket;

import 'codex_json.dart';

enum CodexSshFailure {
  unreachable,

  /// Nobody confirmed this server yet; the exception carries its key.
  unknownHostKey,

  /// The server is not the one that was confirmed. Never bypassed.
  changedHostKey,
  invalidPrivateKey,
  passphraseNeeded,
  refusedLogin,
  codexNotFound,
  daemonFailed,

  /// The server lets nobody open the daemon's socket.
  socketRefused,
  disconnected,
}

final class CodexSshException implements Exception {
  const CodexSshException(
    this.failure, {
    this.hostKey,
    this.fingerprint,
    this.message,
  });
  final CodexSshFailure failure;
  final SshHostKey? hostKey;

  /// `SHA256:…`, as `ssh` shows it.
  final String? fingerprint;

  /// The end of what Codex said, without credentials.
  final String? message;
  @override
  String toString() => 'CodexSshException(${failure.name})';
}

typedef SshConnectionOpener =
    Future<SshConnection> Function({
      required String host,
      required int port,
      required SshAccess login,
      required Duration timeout,
    });

/// What depends on the machine Codex runs on. Everything it cannot do is a
/// [CodexSshException].
abstract interface class CodexMachine {
  Future<void> get done;

  /// Starts the daemon the terminal uses, or finds it running.
  Future<void> startDaemon();

  /// A new channel to the daemon that [startDaemon] left running.
  Future<ByteChannel> openChannel();

  Future<String> runIcons(List<String> roots, Duration timeout);

  Future<void> close();
}

/// One connection to the machine Codex runs on, over SSH or on this computer;
/// each [open] is one channel to the daemon the terminal uses too.
final class CodexSsh {
  CodexSsh.on(this._machine);

  /// Wraps an already-authenticated (possibly pooled) connection.
  factory CodexSsh.fromConnection(
    HostConnection connection, {
    String startCommand = daemonStart,
    Duration timeout = const Duration(seconds: 15),
  }) => CodexSsh.on(_PosixMachine(connection, startCommand, timeout));

  static Future<CodexSsh> connect({
    required String host,
    required int port,
    required SshAccess login,
    Duration timeout = const Duration(seconds: 15),
    String startCommand = daemonStart,
    Future<SSHSocket> Function(String host, int port, Duration timeout)? dial,
    SshConnectionOpener? open,
  }) async {
    try {
      final connection = open != null
          ? await open(host: host, port: port, login: login, timeout: timeout)
          : await SshConnection.connect(
              host: host,
              port: port,
              login: login,
              timeout: timeout,
              dial: dial,
            );
      return CodexSsh.on(_PosixMachine(connection, startCommand, timeout));
    } on SshException catch (error) {
      throw _codexFailure(error);
    }
  }

  final CodexMachine _machine;
  bool _started = false;

  /// Starts the daemon the terminal uses, or finds it running. The login
  /// shell gives the user's `PATH`; `sh` then reads the same line whatever
  /// that shell is, and adds the places Codex installs itself to.
  static const daemonStart =
      r'''"$SHELL" -lc 'exec /bin/sh -c "PATH=\"\$PATH:\$HOME/.local/bin:\$HOME/.codex/bin:/opt/homebrew/bin:/usr/local/bin\"; exec codex app-server daemon start"' ''';

  /// Reports the version of the server's CLI and starts nothing.
  static const cliVersion =
      r'''"$SHELL" -lc 'exec /bin/sh -c "PATH=\"\$PATH:\$HOME/.local/bin:\$HOME/.codex/bin:/opt/homebrew/bin:/usr/local/bin\"; exec codex --version"' ''';

  /// The same on this computer, whose connection already has the environment
  /// of the login shell. The daemon outlives the app, so it leaves the app's
  /// control group, and knows nothing of what CodeWalk tells its scripts.
  static const localDaemonStart =
      _localCodex + r'exec $scope codex app-server daemon start';

  /// Tells of a running daemon like [localDaemonStart], and starts none.
  static const localDaemonStatus =
      '${_localCodex}exec codex app-server daemon version';

  /// Reports the local CLI version without checking or starting the daemon.
  static const localCliVersion = '${_localCodex}exec codex --version';

  static const _localCodex =
      r'PATH="$PATH:$HOME/.local/bin:$HOME/.codex/bin:/opt/homebrew/bin:/usr/local/bin"; '
      r'scope=${CODEWALK_SCOPE-}; unset CODEWALK_LOCAL CODEWALK_STATE_HOME CODEWALK_SCOPE; '
      'command -v codex >/dev/null 2>&1 || exit 127; ';

  Future<void> get done => _machine.done;

  /// A new channel to the app-server, which may start it first.
  Future<ByteChannel> open() async {
    if (_started) {
      try {
        return await _machine.openChannel();
      } on CodexSshException {
        // The daemon may have been restarted at another place.
        _started = false;
      }
    }
    await _machine.startDaemon();
    final channel = await _machine.openChannel();
    _started = true;
    return channel;
  }

  Future<void> close() => _machine.close();

  Future<String> runIcons(List<String> roots, Duration timeout) =>
      _machine.runIcons(roots, timeout);
}

/// A machine with a POSIX shell, whose daemon listens on a Unix socket.
final class _PosixMachine implements CodexMachine {
  _PosixMachine(this._connection, this._start, this._timeout);

  final HostConnection _connection;
  final String _start;
  final Duration _timeout;
  String _socketPath = '';

  @override
  Future<void> get done => _connection.done;

  @override
  Future<void> close() => _connection.close();

  @override
  Future<String> runIcons(List<String> roots, Duration timeout) async {
    final result = await _connection.run(
      shellCommand(projectIconsScript, roots),
      timeout: timeout,
    );
    return utf8.decode(result.stdout, allowMalformed: true);
  }

  @override
  Future<ByteChannel> openChannel() async {
    try {
      return await _connection.forwardLocalUnix(_socketPath);
    } on SshException catch (error) {
      throw _codexFailure(error);
    }
  }

  @override
  Future<void> startDaemon() async {
    final SshRunResult result;
    try {
      // The first start after an update may download the new version.
      result = await _connection.run(_start, timeout: _timeout * 4);
    } on TimeoutException {
      throw const CodexSshException(CodexSshFailure.daemonFailed);
    } on SshException {
      throw const CodexSshException(CodexSshFailure.disconnected);
    }
    final path = codexSocketPath(
      utf8.decode(result.stdout, allowMalformed: true),
    );
    if (path != null) {
      _socketPath = path;
      return;
    }
    throw CodexSshException(
      result.exitCode == 127
          ? CodexSshFailure.codexNotFound
          : CodexSshFailure.daemonFailed,
      message: result.exitCode == 127
          ? null
          : harnessMessage(utf8.decode(result.stderr, allowMalformed: true)),
    );
  }
}

CodexSshException _codexFailure(SshException error) => CodexSshException(
  switch (error.failure) {
    SshFailure.unreachable => CodexSshFailure.unreachable,
    SshFailure.unknownHostKey => CodexSshFailure.unknownHostKey,
    SshFailure.changedHostKey => CodexSshFailure.changedHostKey,
    SshFailure.invalidPrivateKey => CodexSshFailure.invalidPrivateKey,
    SshFailure.passphraseNeeded => CodexSshFailure.passphraseNeeded,
    SshFailure.refusedLogin => CodexSshFailure.refusedLogin,
    SshFailure.channelRefused => CodexSshFailure.socketRefused,
    SshFailure.disconnected => CodexSshFailure.disconnected,
  },
  hostKey: error.hostKey,
  fingerprint: error.fingerprint,
);

/// The installed CLI's version, independent of the running app-server.
String? codexCliVersion(String output) => RegExp(
  r'^codex(?:-cli)?[ \t]+(\S+)$',
  multiLine: true,
).firstMatch(output.replaceAll('\r\n', '\n').trim())?.group(1);

/// The version of the running app-server in the answer of
/// `codex app-server daemon version`; null when none runs.
String? codexRunningVersion(String output) => _told(output, 'appServerVersion');

/// The daemon's own copy of Codex in the answer of
/// `codex app-server daemon start`.
String? codexManagedPath(String output) => _told(output, 'managedCodexPath');

String? _told(String output, String name) {
  final start = output.indexOf('{');
  final end = output.lastIndexOf('}');
  if (start < 0 || end < start) return null;
  try {
    final told = jsonDecode(output.substring(start, end + 1));
    return told is Json ? jsonText(told[name]) : null;
  } on FormatException {
    return null;
  }
}

/// The socket in the answer of `codex app-server daemon start`, which a login
/// shell may precede with a greeting.
String? codexSocketPath(String output) {
  for (
    var at = output.indexOf('{');
    at >= 0;
    at = output.indexOf('{', at + 1)
  ) {
    final end = output.lastIndexOf('}');
    if (end < at) return null;
    try {
      if (jsonDecode(output.substring(at, end + 1)) case {
        'socketPath': final String path,
      } when path.startsWith('/')) {
        return path;
      }
    } on FormatException {
      continue;
    }
  }
  return null;
}
