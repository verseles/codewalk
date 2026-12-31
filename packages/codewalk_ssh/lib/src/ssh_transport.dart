import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:dartssh2/dartssh2.dart';

import 'ssh_connection.dart';
import 'ssh_dial.dart' if (dart.library.io) 'ssh_dial_io.dart';
import 'ssh_observer.dart';

/// Low-level authenticated SSH transport shared by one or more leases.
abstract interface class SshTransport {
  Future<void> get done;
  Future<void> close();
  Future<void> verify(Duration timeout);

  int get openChannels;

  Future<SSHSession> execute(String command, {SSHPtyConfig? pty});
  Future<SSHSession> shell({required SSHPtyConfig pty});
  Future<SSHForwardChannel> forwardLocalUnix(String path);
  Future<SftpClient> sftp();
}

/// Opens a raw [SshTransport], splitting key parsing, TCP dial, and SSH
/// handshake/auth timings when [observer] is enabled.
Future<SshTransport> connectSshTransport({
  required String host,
  required int port,
  required SshAccess login,
  Duration timeout = const Duration(seconds: 15),
  Future<SSHSocket> Function(String host, int port, Duration timeout)? dial,
  SshObserver? observer,
  int? link,
}) async {
  final activeObserver = observer != null && observer.enabled ? observer : null;
  final linkGen = activeObserver?.generation ?? -1;
  bool sameGen() =>
      activeObserver != null &&
      activeObserver.enabled &&
      activeObserver.generation == linkGen;
  final keyWatch = activeObserver != null && login.privateKey != null
      ? (Stopwatch()..start())
      : null;
  final List<SSHKeyPair>? identities;
  try {
    identities = parseSshIdentities(login);
    if (keyWatch != null && sameGen()) {
      keyWatch.stop();
      activeObserver!.onEvent(
        SshKeyParseEvent(
          outcome: SshEventOutcome.success,
          severity: SshEventSeverity.info,
          elapsedMs: keyWatch.elapsedMilliseconds,
        ),
      );
    }
  } on Object {
    if (keyWatch != null && sameGen()) {
      keyWatch.stop();
      activeObserver!.onEvent(
        SshKeyParseEvent(
          outcome: SshEventOutcome.failure,
          severity: SshEventSeverity.warning,
          elapsedMs: keyWatch.elapsedMilliseconds,
        ),
      );
    }
    rethrow;
  }

  final identity = login.identity;
  final confirmed = identity == null ? null : SshHostKey.parse(identity);
  final resolvedLink = link ?? activeObserver?.nextLink();

  final dialWatch = activeObserver != null ? (Stopwatch()..start()) : null;
  final SSHSocket socket;
  try {
    socket =
        await (dial?.call(host, port, timeout) ?? dialSsh(host, port, timeout));
    if (dialWatch != null && sameGen()) {
      dialWatch.stop();
      activeObserver!.onEvent(
        SshConnectEvent(
          outcome: SshEventOutcome.success,
          severity: SshEventSeverity.info,
          elapsedMs: dialWatch.elapsedMilliseconds,
          link: resolvedLink,
        ),
      );
    }
  } on Object {
    if (dialWatch != null && sameGen()) {
      dialWatch.stop();
      activeObserver!.onEvent(
        SshConnectEvent(
          outcome: SshEventOutcome.failure,
          severity: SshEventSeverity.warning,
          elapsedMs: dialWatch.elapsedMilliseconds,
          link: resolvedLink,
        ),
      );
    }
    throw const SshException(SshFailure.unreachable);
  }

  SshException? refused;
  final client = SSHClient(
    socket,
    username: login.user,
    algorithms: SSHAlgorithms(hostkey: hostKeyOrder(confirmed)),
    handshakeTimeout: timeout,
    authTimeout: timeout,
    identities: identities,
    onPasswordRequest: login.password == null ? null : () => login.password,
    // Servers that ask for the password as a question (PAM).
    onUserInfoRequest: login.password == null
        ? null
        : (request) => [
            for (final prompt in request.prompts)
              prompt.echo ? '' : login.password!,
          ],
    onVerifyHostKeyBlob: (type, fingerprint, blob) {
      final key = SshHostKey(type: type, key: base64.encode(blob));
      if (key == confirmed) return true;
      refused = SshException(
        identity == null
            ? SshFailure.unknownHostKey
            : SshFailure.changedHostKey,
        hostKey: key,
        fingerprint: utf8.decode(fingerprint, allowMalformed: true),
      );
      return false;
    },
  );
  final transport = DartSshTransport(client);
  unawaited(transport.done);
  final authWatch = activeObserver != null ? (Stopwatch()..start()) : null;
  try {
    await client.authenticated;
    if (authWatch != null && sameGen()) {
      authWatch.stop();
      activeObserver!.onEvent(
        SshHandshakeEvent(
          outcome: SshEventOutcome.success,
          severity: SshEventSeverity.info,
          elapsedMs: authWatch.elapsedMilliseconds,
          link: resolvedLink,
        ),
      );
    }
    return transport;
  } on Object catch (error) {
    if (authWatch != null && sameGen()) {
      authWatch.stop();
      activeObserver!.onEvent(
        SshHandshakeEvent(
          outcome: SshEventOutcome.failure,
          severity: error is SSHAuthFailError
              ? SshEventSeverity.warning
              : SshEventSeverity.error,
          elapsedMs: authWatch.elapsedMilliseconds,
          link: resolvedLink,
        ),
      );
    }
    unawaited(transport.close().then((_) {}, onError: (Object _) {}));
    throw refused ??
        SshException(
          // Any other end, before or during the sign-in, says nothing of
          // the password or the key.
          error is SSHAuthFailError
              ? SshFailure.refusedLogin
              : SshFailure.unreachable,
        );
  }
}

final class DartSshTransport implements SshTransport {
  DartSshTransport(this._client);

  final SSHClient _client;
  Future<void>? _verifying;
  bool _closed = false;
  int _openChannels = 0;

  @override
  int get openChannels => _openChannels;

  void _trackOpen() => _openChannels++;
  void _trackClosed() {
    if (_openChannels > 0) _openChannels--;
  }

  @override
  late final Future<void> done = _client.done.then(
    (_) {
      _closed = true;
    },
    onError: (Object _) {
      _closed = true;
    },
  );

  @override
  Future<void> close() {
    _closed = true;
    return _client.close();
  }

  /// Single-flight keepalive ping bounded by [timeout]. dartssh2's own
  /// `ping()` has no timeout, so a half-open socket would hang forever without
  /// this guard. On failure the transport is closed immediately.
  @override
  Future<void> verify(Duration timeout) {
    if (_closed) {
      return Future.error(const SshException(SshFailure.disconnected));
    }
    return _verifying ??= _runVerify(timeout).whenComplete(() {
      _verifying = null;
    });
  }

  Future<void> _runVerify(Duration timeout) async {
    try {
      await _client.ping().timeout(timeout);
    } on Object {
      unawaited(close().then((_) {}, onError: (Object _) {}));
      throw const SshException(SshFailure.disconnected);
    }
  }

  @override
  Future<SSHSession> execute(String command, {SSHPtyConfig? pty}) async {
    final session = await _client.execute(command, pty: pty);
    _trackOpen();
    unawaited(
      session.done.then((_) => _trackClosed(), onError: (_) => _trackClosed()),
    );
    return session;
  }

  @override
  Future<SSHSession> shell({required SSHPtyConfig pty}) async {
    final session = await _client.shell(pty: pty);
    _trackOpen();
    unawaited(
      session.done.then((_) => _trackClosed(), onError: (_) => _trackClosed()),
    );
    return session;
  }

  @override
  Future<SSHForwardChannel> forwardLocalUnix(String path) async {
    final channel = await _client.forwardLocalUnix(path);
    _trackOpen();
    unawaited(
      channel.done.then((_) => _trackClosed(), onError: (_) => _trackClosed()),
    );
    return channel;
  }

  @override
  Future<SftpClient> sftp() => _client.sftp();
}
