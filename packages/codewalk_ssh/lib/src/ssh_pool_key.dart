import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:crypto/crypto.dart';

import 'ssh_connection.dart';

/// Secret-free identity key for pooling authenticated SSH transports.
///
/// Raw passwords, private keys, passphrases, and host-key blobs are hashed
/// with length-prefixed UTF-8 framing and never retained on this object.
final class SshPoolKey {
  const SshPoolKey._({
    required this.host,
    required this.port,
    required this.digest,
  });

  /// Normalized host (lowercased ASCII DNS form; no DNS resolution).
  final String host;

  /// Effective TCP port (22 when omitted on `ssh://`).
  final int port;

  /// Opaque SHA-256 hex digest covering user, credential material, and
  /// confirmed host-key type/blob. Never serialized or exposed in logs.
  final String digest;

  /// Returns a pool key when [login] carries a valid confirmed host key;
  /// returns null for unconfirmed/malformed identities, which must never pool.
  static SshPoolKey? tryFrom({
    required String host,
    required int port,
    required SshAccess login,
  }) {
    final identity = login.identity;
    if (identity == null) return null;
    final confirmed = SshHostKey.parse(identity);
    if (confirmed == null) return null;
    final normalizedHost = host.toLowerCase();
    final effectivePort = port == 0 ? 22 : port;
    final builder = BytesBuilder(copy: false);
    void writeField(String? value) {
      if (value == null) {
        builder.add(const [0, 0, 0, 0, 0]);
        return;
      }
      final bytes = utf8.encode(value);
      final len = ByteData(4)..setUint32(0, bytes.length);
      builder
        ..add(const [1])
        ..add(len.buffer.asUint8List())
        ..add(bytes);
    }

    writeField(normalizedHost);
    writeField('$effectivePort');
    writeField(login.user);
    writeField(login.password != null ? 'password' : 'key');
    writeField(login.password);
    writeField(login.privateKey);
    writeField(login.passphrase);
    writeField(confirmed.type);
    writeField(confirmed.key);
    final hash = sha256.convert(builder.takeBytes()).toString();
    return SshPoolKey._(
      host: normalizedHost,
      port: effectivePort,
      digest: hash,
    );
  }

  /// Helper for `EndpointProfile` + `EndpointCredential` callers.
  static SshPoolKey? tryFromEndpoint(Uri endpoint, SshAccess login) {
    final validated = EndpointProfile.validateEndpoint(endpoint);
    return tryFrom(
      host: validated.host,
      port: validated.hasPort ? validated.port : 22,
      login: login,
    );
  }

  /// Secret-free digest key for per-harness server registries, including
  /// unconfirmed test credentials. Does NOT authorize connection pooling.
  static String registryDigest(Uri endpoint, String secret) {
    final validated = EndpointProfile.validateEndpoint(endpoint);
    final builder = BytesBuilder(copy: false);
    for (final field in [
      validated.host.toLowerCase(),
      '${validated.hasPort ? validated.port : 22}',
      secret,
    ]) {
      final bytes = utf8.encode(field);
      final len = ByteData(4)..setUint32(0, bytes.length);
      builder
        ..add(len.buffer.asUint8List())
        ..add(bytes);
    }
    return sha256.convert(builder.takeBytes()).toString();
  }

  bool matchesHostPort(String otherHost, int otherPort) =>
      host == otherHost.toLowerCase() &&
      port == (otherPort == 0 ? 22 : otherPort);

  @override
  bool operator ==(Object other) =>
      other is SshPoolKey &&
      host == other.host &&
      port == other.port &&
      digest == other.digest;

  @override
  int get hashCode => Object.hash(host, port, digest);

  @override
  String toString() => 'SshPoolKey(redacted)';
}
