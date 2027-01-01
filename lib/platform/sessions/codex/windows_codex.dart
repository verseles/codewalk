import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/local.dart';
import 'package:harness_codex/harness_codex.dart';

typedef ProgramFinder = Future<String?> Function(String name);
typedef ProgramRunner =
    Future<SshRunResult> Function(
      String program,
      List<String> arguments, {
      Duration timeout,
    });
typedef ProgramStarter =
    Future<Process> Function(String program, List<String> arguments);

/// Codex for Windows itself on this computer, run without a shell. Its daemon
/// listens on a Unix socket that Dart cannot open there, so Codex's own relay
/// stands in between (ADR-072); one inside WSL is another computer's.
final class WindowsCodex implements CodexMachine {
  WindowsCodex({
    required ProgramFinder find,
    required ProgramRunner run,
    required ProgramStarter start,
  }) : _find = find,
       _run = run,
       _startProgram = start;

  /// The one of this computer; null where a POSIX shell runs Codex.
  static WindowsCodex? here() {
    if (!Platform.isWindows) return null;
    final host = WindowsHost();
    return WindowsCodex(find: host.find, run: host.run, start: host.start);
  }

  static const cliVersion = ['--version'];

  /// Tells of a running daemon, and starts none.
  static const daemonStatus = ['app-server', 'daemon', 'version'];
  static const daemonStart = ['app-server', 'daemon', 'start'];
  static const relay = ['app-server', 'proxy'];

  /// The first start copies the whole package of the CLI.
  static const startTimeout = Duration(minutes: 3);

  final ProgramFinder _find;
  final ProgramRunner _run;
  final ProgramStarter _startProgram;
  final _closed = Completer<void>();
  final _channels = <ProcessChannel>{};

  /// The daemon's own copy of Codex. The relay runs from it, because Windows
  /// replaces no program that is running and the user's is theirs to update.
  String? _managed;

  static const _gone = CodexSshException(CodexSshFailure.disconnected);

  @override
  Future<void> get done => _closed.future;

  /// Runs the user's `codex`; the exit code is 127 when there is none.
  Future<SshRunResult> run(
    List<String> arguments, {
    required Duration timeout,
  }) async {
    final program = await _find('codex');
    return program == null
        ? const SshRunResult(stdout: [], stderr: [], exitCode: 127)
        : _run(program, arguments, timeout: timeout);
  }

  @override
  Future<void> startDaemon() async {
    if (_closed.isCompleted) throw _gone;
    final SshRunResult result;
    try {
      // A start goes on without the app: closing only stops waiting for it.
      result = await Future.any([
        run(daemonStart, timeout: startTimeout),
        done.then((_) => throw _gone),
      ]);
    } on CodexSshException {
      rethrow;
    } on Object {
      // Too slow, or Windows refused to run it.
      throw const CodexSshException(CodexSshFailure.daemonFailed);
    }
    if (result.exitCode == 0) {
      _managed = codexManagedPath(
        utf8.decode(result.stdout, allowMalformed: true),
      );
      return;
    }
    if (result.exitCode == 127) {
      throw const CodexSshException(CodexSshFailure.codexNotFound);
    }
    throw CodexSshException(
      CodexSshFailure.daemonFailed,
      message: harnessMessage(utf8.decode(result.stderr, allowMalformed: true)),
    );
  }

  @override
  Future<ByteChannel> openChannel() async {
    final channel = ProcessChannel(await _startRelay());
    if (_closed.isCompleted) {
      unawaited(channel.close());
      throw _gone;
    }
    _channels.add(channel);
    unawaited(channel.exitCode.then((_) => _channels.remove(channel)));
    return channel;
  }

  Future<Process> _startRelay() async {
    if (_closed.isCompleted) throw _gone;
    if (_managed case final managed?) {
      try {
        return await _startProgram(managed, relay);
      } on Object {
        // Moved or removed meanwhile.
        _managed = null;
      }
    }
    final program = await _find('codex');
    if (program == null) {
      throw const CodexSshException(CodexSshFailure.codexNotFound);
    }
    if (_closed.isCompleted) throw _gone;
    try {
      return await _startProgram(program, relay);
    } on Object {
      throw const CodexSshException(CodexSshFailure.socketRefused);
    }
  }

  /// None: they are read with a POSIX script.
  @override
  Future<String> runIcons(List<String> roots, Duration timeout) async => '';

  @override
  Future<void> close() async {
    if (_closed.isCompleted) return;
    _closed.complete();
    await Future.wait([for (final channel in _channels) channel.close()]);
  }
}
