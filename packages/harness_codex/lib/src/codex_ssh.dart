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
  const CodexSshException(this.failure, {this.hostKey, this.fingerprint});
  final CodexSshFailure failure;
  final SshHostKey? hostKey;

  /// `SHA256:…`, as `ssh` shows it.
  final String? fingerprint;
  @override
  String toString() => 'CodexSshException(${failure.name})';
}

/// One SSH connection to the machine Codex runs on; each [open] is one
/// channel to the daemon the terminal uses too.
final class CodexSsh {
  CodexSsh._(this._client, this._start, this._timeout);

  static Future<CodexSsh> connect({
    required String host,
    required int port,
    required SshAccess login,
    Duration timeout = const Duration(seconds: 15),
    String startCommand = daemonStart,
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
      throw const CodexSshException(CodexSshFailure.unreachable);
    }
    CodexSshException? refused;
    final client = SSHClient(
      socket,
      username: login.user,
      algorithms: SSHAlgorithms(hostkey: _hostKeyOrder(confirmed)),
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
        refused = CodexSshException(
          identity == null
              ? CodexSshFailure.unknownHostKey
              : CodexSshFailure.changedHostKey,
          hostKey: key,
          fingerprint: utf8.decode(fingerprint, allowMalformed: true),
        );
        return false;
      },
    );
    unawaited(client.done.then((_) {}, onError: (Object _) {}));
    try {
      await client.authenticated;
      return CodexSsh._(client, startCommand, timeout);
    } on Object catch (error) {
      unawaited(client.close().then((_) {}, onError: (Object _) {}));
      throw refused ??
          CodexSshException(
            // Any other end, before or during the sign-in, says nothing of
            // the password or the key.
            error is SSHAuthFailError
                ? CodexSshFailure.refusedLogin
                : CodexSshFailure.unreachable,
          );
    }
  }

  final SSHClient _client;
  final String _start;
  final Duration _timeout;
  String? _socketPath;

  /// Starts the daemon the terminal uses, or finds it running. The login
  /// shell gives the user's `PATH`; `sh` then reads the same line whatever
  /// that shell is, and adds the places Codex installs itself to.
  static const daemonStart =
      r'''"$SHELL" -lc 'exec /bin/sh -c "PATH=\"\$PATH:\$HOME/.local/bin:\$HOME/.codex/bin:/opt/homebrew/bin:/usr/local/bin\"; exec codex app-server daemon start"' ''';

  Future<void> get done => _client.done.then((_) {}, onError: (Object _) {});

  /// A new channel to the app-server, which may start it first.
  Future<ByteChannel> open() async {
    final known = _socketPath;
    if (known != null) {
      try {
        return await _channel(known);
      } on CodexSshException {
        // The daemon may have been restarted at another place.
        _socketPath = null;
      }
    }
    final path = await _startDaemon();
    final channel = await _channel(path);
    _socketPath = path;
    return channel;
  }

  Future<void> close() => _client.close();

  Future<ByteChannel> _channel(String path) async {
    try {
      return _ForwardedChannel(
        await _client.forwardLocalUnix(path).timeout(_timeout),
      );
    } on SSHChannelOpenError {
      throw const CodexSshException(CodexSshFailure.socketRefused);
    } on Object {
      throw const CodexSshException(CodexSshFailure.disconnected);
    }
  }

  Future<String> _startDaemon() async {
    final SSHRunResult result;
    try {
      // The first start after an update may download the new version.
      result = await _client.runWithResult(_start).timeout(_timeout * 4);
    } on TimeoutException {
      throw const CodexSshException(CodexSshFailure.daemonFailed);
    } on Object {
      throw const CodexSshException(CodexSshFailure.disconnected);
    }
    final path = codexSocketPath(
      utf8.decode(result.stdout, allowMalformed: true),
    );
    if (path != null) return path;
    throw CodexSshException(
      result.exitCode == 127
          ? CodexSshFailure.codexNotFound
          : CodexSshFailure.daemonFailed,
    );
  }

  /// The type of the [confirmed] key first, as OpenSSH does: a server that
  /// gained a key of another type is still the same server.
  static List<SSHHostkeyType> _hostKeyOrder(SshHostKey? confirmed) {
    final usual = const SSHAlgorithms().hostkey;
    final type = confirmed?.type;
    if (type == null) return usual;
    bool same(SSHHostkeyType offered) =>
        offered.name == type ||
        (type.contains('rsa') && offered.name.startsWith('rsa-sha2-'));
    return [...usual.where(same), ...usual.where((type) => !same(type))];
  }

  static List<SSHKeyPair>? _identities(SshAccess login) {
    final pem = login.privateKey;
    if (pem == null) return null;
    try {
      final passphrase = login.passphrase;
      if (SSHKeyPair.isEncryptedPem(pem) && (passphrase ?? '').isEmpty) {
        throw const CodexSshException(CodexSshFailure.passphraseNeeded);
      }
      return SSHKeyPair.fromPem(
        pem,
        SSHKeyPair.isEncryptedPem(pem) ? passphrase : null,
      );
    } on CodexSshException {
      rethrow;
    } on SSHKeyDecryptError {
      throw const CodexSshException(CodexSshFailure.passphraseNeeded);
    } on Object {
      throw const CodexSshException(CodexSshFailure.invalidPrivateKey);
    }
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

final class _ForwardedChannel implements ByteChannel {
  _ForwardedChannel(this._channel);
  final SSHForwardChannel _channel;

  @override
  Stream<List<int>> get input => _channel.stream;
  @override
  void add(List<int> bytes) =>
      _channel.sink.add(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
  @override
  Future<void> close() => _channel.close().then((_) {}, onError: (Object _) {});
}
