import 'dart:async';
import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:dartssh2/dartssh2.dart';

import 'byte_channel.dart';
import 'host_connection.dart';
import 'ssh_observer.dart';
import 'ssh_ready_shells.dart';
import 'ssh_transport.dart';

/// The public key a server proves to own, as in `known_hosts`.
final class SshHostKey {
  const SshHostKey({required this.type, required this.key});

  /// Reads what [toString] wrote.
  static SshHostKey? parse(String text) => switch (text.split(' ')) {
    [final type, final key] when type.isNotEmpty && key.isNotEmpty =>
      SshHostKey(type: type, key: key),
    _ => null,
  };

  final String type;

  /// The key blob, in base64.
  final String key;

  @override
  bool operator ==(Object other) => other is SshHostKey && key == other.key;
  @override
  int get hashCode => key.hashCode;
  @override
  String toString() => '$type $key';
}

enum SshFailure {
  unreachable,

  /// Nobody confirmed this server yet; the exception carries its key.
  unknownHostKey,

  /// The server is not the one that was confirmed. Never bypassed.
  changedHostKey,
  invalidPrivateKey,
  passphraseNeeded,
  refusedLogin,
  channelRefused,
  disconnected,
}

final class SshException implements Exception {
  const SshException(this.failure, {this.hostKey, this.fingerprint});
  final SshFailure failure;
  final SshHostKey? hostKey;

  /// `SHA256:…`, as `ssh` shows it.
  final String? fingerprint;
  @override
  String toString() => 'SshException(${failure.name})';
}

/// The separate output streams and reported exit status of a remote command.
final class SshRunResult {
  const SshRunResult({
    required this.stdout,
    required this.stderr,
    required this.exitCode,
  });

  final List<int> stdout;
  final List<int> stderr;
  final int? exitCode;
}

/// A remote command or shell. Read both streams and close stdin to send EOF.
final class SshProcess implements HostProcess {
  SshProcess._(this._session) : stdin = SshStdin._(_session.stdin);

  final SSHSession _session;
  @override
  final SshStdin stdin;

  @override
  Stream<List<int>> get stdout => _session.stdout;
  @override
  Stream<List<int>> get stderr => _session.stderr;
  @override
  Future<int?> get exitCode => _session.waitForExit();

  @override
  void kill() => _session.kill(SSHSignal.KILL);
  @override
  void close() => _session.close();
  void resize(int width, int height) => _session.resizeTerminal(width, height);
}

/// A remote process's writable input. Closing it sends EOF.
final class SshStdin implements HostStdin {
  SshStdin._(this._sink);

  final StreamSink<Uint8List> _sink;

  @override
  void add(List<int> bytes) => _sink.add(_bytes(bytes));
  @override
  Future<void> close() async {
    await _sink.close();
  }
}

/// An authenticated SSH connection multiplexing commands, shells and channels.
abstract interface class SshConnection implements HostConnection {
  static Future<SshConnection> connect({
    required String host,
    required int port,
    required SshAccess login,
    Duration timeout = const Duration(seconds: 15),
    Future<SSHSocket> Function(String host, int port, Duration timeout)? dial,
    SshObserver? observer,
  }) async {
    final initialLink = observer != null && observer.enabled
        ? observer.nextLink()
        : null;
    final initialGen = observer != null && observer.enabled
        ? observer.generation
        : -1;
    var cachedLink = initialLink;
    var cachedGen = initialGen;
    final transport = await connectSshTransport(
      host: host,
      port: port,
      login: login,
      timeout: timeout,
      dial: dial,
      observer: observer,
      link: initialLink,
    );
    return DartSshConnection.view(
      transport,
      timeout,
      getObserver: observer == null ? null : () => observer,
      getLink: observer == null
          ? null
          : () {
              if (!observer.enabled) return null;
              if (cachedLink == null || cachedGen != observer.generation) {
                cachedGen = observer.generation;
                cachedLink = observer.nextLink();
              }
              return cachedLink;
            },
      closeTransport: true,
    );
  }

  @override
  Future<SshProcess> start(String command);
  Future<SftpClient> sftp();

  /// Starts an interactive shell or runs [command] with a pseudo-terminal.
  Future<SshProcess> shell({
    required int width,
    required int height,
    String? command,
  });
}

/// Per-channel lease on an overflow transport. Releasing it never touches the
/// caller's primary lease or its `done` future.
typedef SshOverflowHandle = ({
  SshTransport transport,
  int? Function() link,
  void Function() release,
});

/// Callback returning a per-channel overflow handle after a pre-command
/// `SSHChannelOpenError`, or null when overflow is unavailable or capped.
typedef SshOverflowOpener =
    Future<SshOverflowHandle?> Function(SshTransport refused);

final class DartSshConnection implements SshConnection {
  DartSshConnection(SSHClient client, this._timeout)
    : _transport = DartSshTransport(client),
      _getObserver = null,
      _getLink = null,
      _closeTransport = true,
      _onRefusedRetry = null,
      _onExecTimeout = null,
      _onClose = null,
      _externalDone = null,
      _ready = null;

  DartSshConnection.view(
    this._transport,
    this._timeout, {
    SshObserver? Function()? getObserver,
    int? Function()? getLink,
    bool closeTransport = false,
    SshOverflowOpener? onRefusedRetry,
    void Function(SshTransport transport)? onExecTimeout,
    Future<void> Function()? onClose,
    Future<void>? externalDone,
    SshReadyShells? ready,
  }) : _getObserver = getObserver,
       _getLink = getLink,
       _closeTransport = closeTransport,
       _onRefusedRetry = onRefusedRetry,
       _onExecTimeout = onExecTimeout,
       _onClose = onClose,
       _externalDone = externalDone,
       _ready = ready;

  final SshTransport _transport;
  final Duration _timeout;
  final SshObserver? Function()? _getObserver;
  final int? Function()? _getLink;
  final bool _closeTransport;
  final SshOverflowOpener? _onRefusedRetry;
  final void Function(SshTransport transport)? _onExecTimeout;
  final Future<void> Function()? _onClose;
  final Future<void>? _externalDone;
  final SshReadyShells? _ready;

  final _sessions = <SSHSession>{};
  final _forwards = <SSHForwardChannel>{};
  final _sftpClients = <SftpClient>{};
  final _overflowReleases = <void Function()>{};
  final _closedCompleter = Completer<void>();
  bool _closed = false;

  SshObserver? get _observer {
    final obs = _getObserver?.call();
    return obs != null && obs.enabled ? obs : null;
  }

  @override
  late final Future<void> done = Future.any([
    _closedCompleter.future,
    (_externalDone ?? _transport.done).then((_) {}, onError: (Object _) {}),
  ]);

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final session in _sessions.toList()) {
      _sessions.remove(session);
      try {
        session.channel.destroy();
      } on Object {
        // Already closed.
      }
    }
    for (final forward in _forwards.toList()) {
      _forwards.remove(forward);
      try {
        forward.destroy();
      } on Object {
        // Already closed.
      }
    }
    for (final sftp in _sftpClients.toList()) {
      _sftpClients.remove(sftp);
      unawaited(sftp.close().then((_) {}, onError: (Object _) {}));
    }
    for (final release in _overflowReleases.toList()) {
      _overflowReleases.remove(release);
      release();
    }
    if (!_closedCompleter.isCompleted) _closedCompleter.complete();
    final onClose = _onClose;
    if (onClose != null) {
      await onClose();
    } else if (_closeTransport) {
      await _transport.close();
    }
  }

  void _trackSession(SSHSession session, {void Function()? onRelease}) {
    _sessions.add(session);
    if (onRelease != null) _overflowReleases.add(onRelease);
    void cleanup() {
      _sessions.remove(session);
      if (onRelease != null && _overflowReleases.remove(onRelease)) {
        onRelease();
      }
    }

    unawaited(session.done.then((_) => cleanup(), onError: (_) => cleanup()));
  }

  void _trackForward(SSHForwardChannel forward) {
    _forwards.add(forward);
    unawaited(
      forward.done.then(
        (_) => _forwards.remove(forward),
        onError: (Object _) => _forwards.remove(forward),
      ),
    );
  }

  /// Starts [command] in a shell that waits for one, or in a channel of its
  /// own when there is none or [direct] asks for it. [abandoned] tells that
  /// nobody waits for it anymore, and then it does not start. Returns the
  /// shell too when one took it.
  Future<(SSHSession, SshReadyShell?)> _execute(
    SshTransport transport,
    String command, {
    required bool Function() abandoned,
    bool direct = false,
  }) async {
    final ready =
        !direct &&
            identical(transport, _transport) &&
            SshReadyShells.takes(command)
        ? _ready
        : null;
    final waiting = await ready?.take();
    if (abandoned()) {
      waiting?.session.channel.destroy();
      throw const SshException(SshFailure.disconnected);
    }
    if (waiting != null) {
      final session = waiting.session;
      session.stdin.add(SshReadyShells.request(command));
      return (session, waiting);
    }
    final session = await transport.execute(command);
    if (abandoned()) {
      session.channel.destroy();
      throw const SshException(SshFailure.disconnected);
    }
    ready?.fill();
    return (session, null);
  }

  @override
  Future<SshRunResult> run(
    String command, {
    List<int>? stdin,
    Duration? timeout,
  }) {
    SSHSession? session;
    SshTransport usedTransport = _transport;
    int? Function()? usedLink = _getLink;
    var expired = false;
    final execWatch = _observer != null ? (Stopwatch()..start()) : null;
    // Null when the shell that took the command says that it did not start.
    Future<SshRunResult?> attempt({bool direct = false}) async {
      SshReadyShell? shell;
      try {
        final opened = await _openChannel(
          SshChannelKind.exec,
          allowOverflow: true,
          isExpired: () => expired,
          open: (transport, onOverflowRelease) async {
            if (_closed || expired) {
              throw const SshException(SshFailure.disconnected);
            }
            usedTransport = transport;
            final (created, waited) = await _execute(
              transport,
              command,
              abandoned: () => _closed || expired,
              direct: direct,
            );
            shell = waited;
            _trackSession(created, onRelease: onOverflowRelease);
            return created;
          },
          onOverflowSelected: (handle) {
            usedTransport = handle.transport;
            usedLink = handle.link;
          },
        );
        session = opened;
        final stdout = BytesBuilder(copy: false);
        final stderr = BytesBuilder(copy: false);
        try {
          if (stdin != null) opened.stdin.add(_bytes(stdin));
          await Future.wait([
            opened.stdout.forEach(stdout.add),
            opened.stderr.forEach(stderr.add),
            opened.done,
            if (stdin != null) opened.stdin.close(),
          ], eagerError: true);
          final errors = stderr.takeBytes();
          if (shell?.ranNothing(opened.exitCode, errors) ?? false) return null;
          if (!expired) {
            _emitExec(
              execWatch,
              SshEventOutcome.success,
              SshEventSeverity.info,
              count: usedTransport.openChannels,
              link: usedLink?.call(),
            );
          }
          return SshRunResult(
            stdout: stdout.takeBytes(),
            stderr: errors,
            exitCode: opened.exitCode,
          );
        } on Object {
          opened.channel.destroy();
          rethrow;
        }
      } on SshException catch (error) {
        if (!expired) {
          _emitExec(
            execWatch,
            SshEventOutcome.failure,
            SshEventSeverity.warning,
            disconnected: error.failure == SshFailure.disconnected,
            count: usedTransport.openChannels,
            link: usedLink?.call(),
          );
        }
        rethrow;
      } on Object {
        if (!expired) {
          _emitExec(
            execWatch,
            SshEventOutcome.failure,
            SshEventSeverity.warning,
            disconnected: true,
            count: usedTransport.openChannels,
            link: usedLink?.call(),
          );
        }
        throw const SshException(SshFailure.disconnected);
      }
    }

    final result = attempt().then(
      (done) async => done ?? (await attempt(direct: true))!,
    );
    if (timeout == null) return result;
    return result.timeout(
      timeout,
      onTimeout: () {
        expired = true;
        session?.channel.destroy();
        _onExecTimeout?.call(usedTransport);
        _emitExec(
          execWatch,
          SshEventOutcome.failure,
          SshEventSeverity.warning,
          timedOut: true,
          count: usedTransport.openChannels,
          link: usedLink?.call(),
        );
        throw TimeoutException('SSH command timed out', timeout);
      },
    );
  }

  @override
  Future<SshProcess> start(String command) => _openChannel(
    SshChannelKind.start,
    allowOverflow: true,
    open: (transport, onOverflowRelease) async {
      final (session, _) = await _execute(
        transport,
        command,
        abandoned: () => _closed,
      );
      _trackSession(session, onRelease: onOverflowRelease);
      return SshProcess._(session);
    },
  );

  @override
  Future<ByteChannel> forwardLocalUnix(String path) => _openChannel(
    SshChannelKind.forward,
    allowOverflow: false,
    open: (transport, _) {
      var expired = false;
      final opened = transport.forwardLocalUnix(path).then((channel) {
        if (_closed || expired) {
          try {
            channel.destroy();
          } on Object {
            // Already closed.
          }
          throw const SshException(SshFailure.disconnected);
        }
        _trackForward(channel);
        return _ForwardedChannel(channel);
      });
      return opened.timeout(
        _timeout,
        onTimeout: () {
          expired = true;
          throw const SshException(SshFailure.disconnected);
        },
      );
    },
  );

  @override
  Future<SftpClient> sftp() => _openChannel(
    SshChannelKind.sftp,
    allowOverflow: true,
    open: (transport, onOverflowRelease) async {
      final client = await transport.sftp();
      if (_closed) {
        unawaited(client.close().then((_) {}, onError: (Object _) {}));
        throw const SshException(SshFailure.disconnected);
      }
      _sftpClients.add(client);
      if (onOverflowRelease != null) _overflowReleases.add(onOverflowRelease);
      return client;
    },
  );

  @override
  Future<SshProcess> shell({
    required int width,
    required int height,
    String? command,
  }) => _openChannel(
    SshChannelKind.shell,
    allowOverflow: true,
    open: (transport, onOverflowRelease) async {
      final pty = SSHPtyConfig(width: width, height: height);
      final session = await (command == null
          ? transport.shell(pty: pty)
          : transport.execute(command, pty: pty));
      if (_closed) {
        session.channel.destroy();
        throw const SshException(SshFailure.disconnected);
      }
      _trackSession(session, onRelease: onOverflowRelease);
      return SshProcess._(session);
    },
  );

  Future<T> _openChannel<T>(
    SshChannelKind kind, {
    required bool allowOverflow,
    bool Function()? isExpired,
    void Function(SshOverflowHandle handle)? onOverflowSelected,
    required Future<T> Function(
      SshTransport transport,
      void Function()? onOverflowRelease,
    )
    open,
  }) async {
    if (_closed || (isExpired?.call() ?? false)) {
      throw const SshException(SshFailure.disconnected);
    }
    final watch = _observer != null ? (Stopwatch()..start()) : null;
    try {
      final value = await open(_transport, null);
      _emitChannelOpen(
        watch,
        kind,
        SshEventOutcome.success,
        SshEventSeverity.info,
        count: _transport.openChannels,
        link: _getLink?.call(),
      );
      return value;
    } on SshException {
      _emitChannelOpen(
        watch,
        kind,
        SshEventOutcome.failure,
        SshEventSeverity.warning,
        count: _transport.openChannels,
        link: _getLink?.call(),
      );
      rethrow;
    } on SSHChannelOpenError {
      // The shells that wait may hold the channels that are missing.
      if (await _ready?.stop() ?? false) {
        return _openChannel(
          kind,
          allowOverflow: allowOverflow,
          isExpired: isExpired,
          onOverflowSelected: onOverflowSelected,
          open: open,
        );
      }
      final retried = await _tryOverflow(
        kind,
        allowOverflow,
        _transport,
        open,
        watch,
        isExpired: isExpired,
        onOverflowSelected: onOverflowSelected,
      );
      if (retried != null) return retried;
      throw const SshException(SshFailure.channelRefused);
    } on SSHChannelRequestError {
      // Request setup failed after the session channel already opened; report
      // refusal stage without retrying on overflow.
      _emitChannelOpen(
        watch,
        kind,
        SshEventOutcome.failure,
        SshEventSeverity.warning,
        refusalStage: SshRefusalStage.request,
        count: _transport.openChannels,
        link: _getLink?.call(),
      );
      throw const SshException(SshFailure.channelRefused);
    } on Object {
      _emitChannelOpen(
        watch,
        kind,
        SshEventOutcome.failure,
        SshEventSeverity.warning,
        count: _transport.openChannels,
        link: _getLink?.call(),
      );
      throw const SshException(SshFailure.disconnected);
    }
  }

  Future<T?> _tryOverflow<T>(
    SshChannelKind kind,
    bool allowOverflow,
    SshTransport refused,
    Future<T> Function(
      SshTransport transport,
      void Function()? onOverflowRelease,
    )
    open,
    Stopwatch? watch, {
    bool Function()? isExpired,
    void Function(SshOverflowHandle handle)? onOverflowSelected,
  }) async {
    _emitChannelOpen(
      watch,
      kind,
      SshEventOutcome.failure,
      SshEventSeverity.warning,
      refusalStage: SshRefusalStage.open,
      count: refused.openChannels,
      link: _getLink?.call(),
    );
    final opener = _onRefusedRetry;
    if (!allowOverflow ||
        opener == null ||
        _closed ||
        (isExpired?.call() ?? false)) {
      return null;
    }
    final handle = await opener(refused);
    if (handle == null) return null;
    if (_closed || (isExpired?.call() ?? false)) {
      handle.release();
      throw const SshException(SshFailure.disconnected);
    }
    onOverflowSelected?.call(handle);
    var released = false;
    void releaseOnce() {
      if (released) return;
      released = true;
      _overflowReleases.remove(releaseOnce);
      handle.release();
    }

    // Register before awaiting open() so a lease close during a stalled open
    // still releases the overflow hold.
    _overflowReleases.add(releaseOnce);

    final retryWatch = _observer != null ? (Stopwatch()..start()) : null;
    try {
      final value = await open(handle.transport, releaseOnce);
      _emitChannelOpen(
        retryWatch,
        kind,
        SshEventOutcome.success,
        SshEventSeverity.info,
        count: handle.transport.openChannels,
        link: handle.link(),
      );
      return value;
    } on SSHChannelOpenError {
      releaseOnce();
      _emitChannelOpen(
        retryWatch,
        kind,
        SshEventOutcome.failure,
        SshEventSeverity.warning,
        refusalStage: SshRefusalStage.open,
        count: handle.transport.openChannels,
        link: handle.link(),
      );
      throw const SshException(SshFailure.channelRefused);
    } on SSHChannelRequestError {
      releaseOnce();
      _emitChannelOpen(
        retryWatch,
        kind,
        SshEventOutcome.failure,
        SshEventSeverity.warning,
        refusalStage: SshRefusalStage.request,
        count: handle.transport.openChannels,
        link: handle.link(),
      );
      throw const SshException(SshFailure.channelRefused);
    } on SshException {
      releaseOnce();
      rethrow;
    } on Object {
      releaseOnce();
      throw const SshException(SshFailure.disconnected);
    }
  }

  void _emitChannelOpen(
    Stopwatch? watch,
    SshChannelKind kind,
    SshEventOutcome outcome,
    SshEventSeverity severity, {
    SshRefusalStage? refusalStage,
    required int count,
    required int? link,
  }) {
    if (watch == null) return;
    watch.stop();
    final observer = _observer;
    if (observer == null) return;
    observer.onEvent(
      SshChannelOpenEvent(
        kind: kind,
        refusalStage: refusalStage,
        outcome: outcome,
        severity: severity,
        elapsedMs: watch.elapsedMilliseconds,
        count: count,
        link: link,
      ),
    );
  }

  void _emitExec(
    Stopwatch? watch,
    SshEventOutcome outcome,
    SshEventSeverity severity, {
    bool timedOut = false,
    bool disconnected = false,
    required int count,
    required int? link,
  }) {
    if (watch == null) return;
    watch.stop();
    final observer = _observer;
    if (observer == null) return;
    observer.onEvent(
      SshExecEvent(
        timedOut: timedOut,
        disconnected: disconnected,
        outcome: outcome,
        severity: severity,
        elapsedMs: watch.elapsedMilliseconds,
        count: count,
        link: link,
      ),
    );
  }
}

/// The confirmed key type first, as OpenSSH does.
List<SSHHostkeyType> hostKeyOrder(SshHostKey? confirmed) {
  final usual = const SSHAlgorithms().hostkey;
  final type = confirmed?.type;
  if (type == null) return usual;
  bool same(SSHHostkeyType offered) =>
      offered.name == type ||
      (type.contains('rsa') && offered.name.startsWith('rsa-sha2-'));
  return [...usual.where(same), ...usual.where((type) => !same(type))];
}

List<SSHKeyPair>? parseSshIdentities(SshAccess login) {
  final pem = login.privateKey;
  if (pem == null) return null;
  try {
    final passphrase = login.passphrase;
    if (SSHKeyPair.isEncryptedPem(pem) && (passphrase ?? '').isEmpty) {
      throw const SshException(SshFailure.passphraseNeeded);
    }
    return SSHKeyPair.fromPem(
      pem,
      SSHKeyPair.isEncryptedPem(pem) ? passphrase : null,
    );
  } on SshException {
    rethrow;
  } on SSHKeyDecryptError {
    throw const SshException(SshFailure.passphraseNeeded);
  } on Object {
    throw const SshException(SshFailure.invalidPrivateKey);
  }
}

Uint8List _bytes(List<int> bytes) =>
    bytes is Uint8List ? bytes : Uint8List.fromList(bytes);

final class _ForwardedChannel implements ByteChannel {
  _ForwardedChannel(this._channel);
  final SSHForwardChannel _channel;

  @override
  Stream<List<int>> get input => _channel.stream;
  @override
  void add(List<int> bytes) => _channel.sink.add(_bytes(bytes));
  @override
  Future<void> close() async {
    try {
      _channel.destroy();
    } on Object {
      // Already closed.
    }
  }
}
