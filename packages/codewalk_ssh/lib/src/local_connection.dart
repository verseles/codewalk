import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'byte_channel.dart';
import 'host_connection.dart';
import 'local_environment.dart';
import 'ssh_connection.dart' show SshException, SshFailure, SshRunResult;

/// This computer, without SSH. Closing it ends what only this app reads, never
/// a run that a script detached.
final class LocalHostConnection implements HostConnection {
  LocalHostConnection(this.environment);

  static Future<LocalHostConnection> open({bool refresh = false}) async =>
      LocalHostConnection(await LocalEnvironment.load(refresh: refresh));

  final LocalEnvironment environment;
  final _closed = Completer<void>();
  final _pending = <Completer<SshRunResult>>{};
  final _processes = <Process>{};
  final _sockets = <Socket>{};

  static const _gone = SshException(SshFailure.disconnected);

  @override
  Future<void> get done => _closed.future;

  @override
  Future<void> close() async {
    if (_closed.isCompleted) return;
    _closed.complete();
    for (final pending in _pending.toList()) {
      if (!pending.isCompleted) pending.completeError(_gone);
    }
    _pending.clear();
    for (final process in _processes.toList()) {
      process.kill(ProcessSignal.sigkill);
    }
    for (final socket in _sockets.toList()) {
      socket.destroy();
    }
  }

  Future<Process> _spawn(List<String> arguments) async {
    if (_closed.isCompleted) throw _gone;
    try {
      return await Process.start(
        '/bin/sh',
        arguments,
        environment: environment.variables,
        includeParentEnvironment: false,
        // Where sshd starts a command too.
        workingDirectory: Directory(environment.home).existsSync()
            ? environment.home
            : null,
      );
    } on Object {
      throw _gone;
    }
  }

  @override
  Future<SshRunResult> run(
    String command, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    final process = await _spawn(['-c', command]);
    if (_closed.isCompleted) {
      // Already started: stop waiting for it, drain its pipes, and let it run.
      unawaited(process.stdin.close().catchError((Object _) {}));
      unawaited(process.stdout.drain<void>());
      unawaited(process.stderr.drain<void>());
      throw _gone;
    }
    final input = _LocalStdin(process.stdin);
    final stdout = BytesBuilder(copy: false);
    final stderr = BytesBuilder(copy: false);
    Future<SshRunResult> collect() async {
      if (stdin != null) input.add(stdin);
      final closing = input.close();
      await Future.wait([
        process.stdout.forEach(stdout.add),
        process.stderr.forEach(stderr.add),
      ]);
      final code = await process.exitCode;
      await closing;
      return SshRunResult(
        stdout: stdout.takeBytes(),
        stderr: stderr.takeBytes(),
        exitCode: code < 0 ? null : code,
      );
    }

    // A command in progress may be starting a run: closing stops waiting for
    // it, as over SSH, and lets it finish.
    final result = Completer<SshRunResult>();
    _pending.add(result);
    unawaited(
      collect().then(
        (value) {
          _pending.remove(result);
          if (!result.isCompleted) result.complete(value);
        },
        onError: (Object _) {
          _pending.remove(result);
          if (!result.isCompleted) result.completeError(_gone);
        },
      ),
    );
    if (timeout == null) return result.future;
    return result.future.timeout(
      timeout,
      onTimeout: () {
        _pending.remove(result);
        process.kill(ProcessSignal.sigkill);
        throw TimeoutException('Local command timed out', timeout);
      },
    );
  }

  /// Unlike a channel of SSH, a pipe does not end with the app: a quiet
  /// `tail -f` would stay for ever. A watcher ends it soon after the app.
  static const _watched =
      r'(while kill -0 "$1" 2>/dev/null && kill -0 "$$" 2>/dev/null; do sleep 5; done; kill "$$" 2>/dev/null) </dev/null >/dev/null 2>&1 & exec /bin/sh -c "$2"';

  @override
  Future<HostProcess> start(String command) async {
    final process = await _spawn(['-c', _watched, 'sh', '$pid', command]);
    if (_closed.isCompleted) {
      process.kill(ProcessSignal.sigkill);
      throw _gone;
    }
    _processes.add(process);
    unawaited(process.exitCode.then((_) => _processes.remove(process)));
    return _LocalProcess(process);
  }

  @override
  Future<ByteChannel> forwardLocalUnix(String path) async {
    if (_closed.isCompleted) throw _gone;
    final Socket socket;
    try {
      socket = await Socket.connect(
        InternetAddress(path, type: InternetAddressType.unix),
        0,
        timeout: const Duration(seconds: 15),
      );
    } on Object {
      throw const SshException(SshFailure.channelRefused);
    }
    if (_closed.isCompleted) {
      socket.destroy();
      throw _gone;
    }
    _sockets.add(socket);
    unawaited(
      socket.done
          .then<void>((_) {}, onError: (Object _) {})
          .whenComplete(() => _sockets.remove(socket)),
    );
    return _LocalChannel(socket);
  }
}

final class _LocalProcess implements HostProcess {
  _LocalProcess(this._process) : stdin = _LocalStdin(_process.stdin);

  final Process _process;

  @override
  final HostStdin stdin;
  @override
  Stream<List<int>> get stdout => _process.stdout;
  @override
  Stream<List<int>> get stderr => _process.stderr;
  @override
  late final Future<int?> exitCode = _process.exitCode.then(
    (code) => code < 0 ? null : code,
  );
  @override
  void kill() => _process.kill(ProcessSignal.sigkill);
  @override
  void close() => kill();
}

final class _LocalStdin implements HostStdin {
  _LocalStdin(this._sink) {
    // The command may end without reading its input.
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
      await _sink.close();
    } on Object {
      // Same: the other side may already be gone.
    }
  }
}

final class _LocalChannel implements ByteChannel {
  _LocalChannel(this._socket);
  final Socket _socket;

  @override
  Stream<List<int>> get input => _socket;
  @override
  void add(List<int> bytes) => _socket.add(bytes);
  @override
  Future<void> close() async => _socket.destroy();
}
