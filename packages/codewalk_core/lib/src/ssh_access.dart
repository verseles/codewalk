import 'dart:convert';

/// How to reach a server over SSH: who signs in and how, and what the user
/// confirmed that server to be. A saved server keeps it whole as its secret,
/// so nothing of it is ever part of a message or a log.
final class SshAccess {
  const SshAccess.password({
    required this.user,
    required String this.password,
    this.identity,
  }) : privateKey = null,
       passphrase = null;

  const SshAccess.privateKey({
    required this.user,
    required String this.privateKey,
    this.passphrase,
    this.identity,
  }) : password = null;

  final String user;
  final String? password;

  /// The whole PEM text.
  final String? privateKey;
  final String? passphrase;

  /// `EndpointIdentity.proof` of the server the user confirmed; null before.
  final String? identity;

  /// Reads [encode]'s text; a [FormatException] never quotes it.
  /// The sign-in saved in [secret] for [endpoint]; null for this computer,
  /// which has none.
  static SshAccess? forEndpoint(Uri endpoint, String secret) =>
      endpoint.scheme == 'local' ? null : SshAccess.decode(secret);

  factory SshAccess.decode(String secret) {
    Object? data;
    try {
      data = jsonDecode(secret);
    } on FormatException {
      data = null;
    }
    String? text(String key) =>
        data is Map && data[key] is String ? data[key] as String : null;
    final user = text('user');
    if (data is Map && data['version'] == 1 && user != null) {
      if (text('privateKey') case final key?) {
        return SshAccess.privateKey(
          user: user,
          privateKey: key,
          passphrase: text('passphrase'),
          identity: text('identity'),
        );
      }
      if (text('password') case final password?) {
        return SshAccess.password(
          user: user,
          password: password,
          identity: text('identity'),
        );
      }
    }
    throw const FormatException('Unreadable SSH sign-in.');
  }

  String encode() => jsonEncode({
    'version': 1,
    'user': user,
    'password': ?password,
    'privateKey': ?privateKey,
    'passphrase': ?passphrase,
    'identity': ?identity,
  });

  SshAccess confirm(String identity) => privateKey == null
      ? SshAccess.password(user: user, password: password!, identity: identity)
      : SshAccess.privateKey(
          user: user,
          privateKey: privateKey!,
          passphrase: passphrase,
          identity: identity,
        );

  @override
  String toString() => 'SshAccess(redacted)';
}
