import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:dartssh2/dartssh2.dart';

import 'byte_channel.dart';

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
final class SshProcess {
  SshProcess._(this._session) : stdin = SshStdin._(_session.stdin);

  final SSHSession _session;
  final SshStdin stdin;

  Stream<List<int>> get stdout => _session.stdout;
  Stream<List<int>> get stderr => _session.stderr;
  Future<int?> get exitCode => _session.waitForExit();

  void kill() => _session.kill(SSHSignal.KILL);
  void close() => _session.close();
  void resize(int width, int height) => _session.resizeTerminal(width, height);
}

/// A remote process's writable input. Closing it sends EOF.
final class SshStdin {
  SshStdin._(this._sink);

  final StreamSink<Uint8List> _sink;

  void add(List<int> bytes) => _sink.add(_bytes(bytes));
  Future<void> close() async {
    await _sink.close();
  }
}

/// An authenticated SSH connection multiplexing commands, shells and channels.
abstract interface class SshConnection {
  static Future<SshConnection> connect({
    required String host,
    required int port,
    required SshAccess login,
    Duration timeout = const Duration(seconds: 15),
    Future<SSHSocket> Function(String host, int port, Duration timeout)? dial,
  }) async {
    final identities = _identities(login);
    final identity = login.identity;
    final confirmed = identity == null ? null : SshHostKey.parse(identity);
    final SSHSocket socket;
    try {
      socket =
          await (dial?.call(host, port, timeout) ??
              SSHSocket.connect(host, port, timeout: timeout));
    } on Object {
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
    final connection = DartSshConnection(client, timeout);
    unawaited(connection.done);
    try {
      await client.authenticated;
      return connection;
    } on Object catch (error) {
      unawaited(connection.close().then((_) {}, onError: (Object _) {}));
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

  Future<void> get done;
  Future<void> close();

  /// Collects both output streams and exit status. When [stdin] is supplied,
  /// sends those bytes and EOF; an empty list sends just EOF.
  /// Throws [TimeoutException] if the optional command deadline expires.
  Future<SshRunResult> run(
    String command, {
    List<int>? stdin,
    Duration? timeout,
  });

  Future<SshProcess> start(String command);
  Future<ByteChannel> forwardLocalUnix(String path);
  Future<SftpClient> sftp();

  /// Starts an interactive shell or runs [command] with a pseudo-terminal.
  Future<SshProcess> shell({
    required int width,
    required int height,
    String? command,
  });
}

final class DartSshConnection implements SshConnection {
  DartSshConnection(this._client, this._timeout);

  final SSHClient _client;
  final Duration _timeout;

  @override
  late final Future<void> done = _client.done.then(
    (_) {},
    onError: (Object _) {},
  );

  @override
  Future<void> close() => _client.close();

  @override
  Future<SshRunResult> run(
    String command, {
    List<int>? stdin,
    Duration? timeout,
  }) {
    SSHSession? session;
    var expired = false;
    final result = _channel(() async {
      final opened = session = await _client.execute(command);
      if (expired) {
        opened.channel.destroy();
        throw const SshException(SshFailure.disconnected);
      }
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
        return SshRunResult(
          stdout: stdout.takeBytes(),
          stderr: stderr.takeBytes(),
          exitCode: opened.exitCode,
        );
      } on Object {
        opened.channel.destroy();
        rethrow;
      }
    });
    if (timeout == null) return result;
    return result.timeout(
      timeout,
      onTimeout: () {
        expired = true;
        session?.channel.destroy();
        throw TimeoutException('SSH command timed out', timeout);
      },
    );
  }

  @override
  Future<SshProcess> start(String command) =>
      _channel(() async => SshProcess._(await _client.execute(command)));

  @override
  Future<ByteChannel> forwardLocalUnix(String path) => _channel(() {
    var expired = false;
    final opened = _client.forwardLocalUnix(path).then((channel) async {
      final forwarded = _ForwardedChannel(channel);
      if (expired) await forwarded.close();
      return forwarded;
    });
    return opened.timeout(
      _timeout,
      onTimeout: () {
        expired = true;
        throw const SshException(SshFailure.disconnected);
      },
    );
  });

  @override
  Future<SftpClient> sftp() => _channel(_client.sftp);

  @override
  Future<SshProcess> shell({
    required int width,
    required int height,
    String? command,
  }) => _channel(() async {
    final pty = SSHPtyConfig(width: width, height: height);
    return SshProcess._(
      await (command == null
          ? _client.shell(pty: pty)
          : _client.execute(command, pty: pty)),
    );
  });

  Future<T> _channel<T>(Future<T> Function() open) async {
    try {
      return await open();
    } on SshException {
      rethrow;
    } on SSHChannelOpenError {
      throw const SshException(SshFailure.channelRefused);
    } on SSHChannelRequestError {
      throw const SshException(SshFailure.channelRefused);
    } on Object {
      throw const SshException(SshFailure.disconnected);
    }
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

List<SSHKeyPair>? _identities(SshAccess login) {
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
  Future<void> close() => _channel.close().then((_) {}, onError: (Object _) {});
}
