import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:pub_semver/pub_semver.dart';

import 'app_server_client.dart';
import 'codex_ssh.dart';

/// The oldest Codex whose app-server the adapter was tested with (ADR-072).
final codexMinimumVersion = Version(0, 166, 0);

typedef CodexSshConnector =
    Future<CodexSsh> Function(Uri endpoint, SshAccess? access);

Future<CodexSsh> connectCodexSsh(
  Uri endpoint,
  SshAccess access, {
  Duration timeout = const Duration(seconds: 15),
  SshConnectionOpener? open,
}) => CodexSsh.connect(
  host: endpoint.host,
  port: endpoint.port,
  login: access,
  timeout: timeout,
  open: open,
);

/// Checks that a Codex the app can use answers at an SSH address.
final class CodexEndpointProber implements EndpointProber {
  CodexEndpointProber({required this.clientVersion, this.connector});
  final String clientVersion;
  final CodexSshConnector? connector;

  @override
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
    String? harnessKind,
  }) => _Probe(
    endpoint,
    secret,
    clientVersion,
    connector ??
        (endpoint, access) => connectCodexSsh(
          endpoint,
          access!,
          timeout: connectionTimeout ?? const Duration(seconds: 15),
        ),
  );
}

final class _Probe implements EndpointProbeTask {
  _Probe(this._endpoint, this._secret, this._version, this._connect) {
    unawaited(
      _run().then((found) {
        if (!_result.isCompleted) _result.complete(found);
      }),
    );
  }

  final Uri _endpoint;
  final String _secret;
  final String _version;
  final CodexSshConnector _connect;
  final _result = Completer<EndpointAssessment>();

  @override
  Future<EndpointAssessment> get result => _result.future;

  @override
  void cancel() {
    if (_result.isCompleted) return;
    _result.complete(const EndpointAssessment(EndpointStatus.cancelled));
    _hangUp();
  }

  CodexSsh? _ssh;

  /// Ends what still runs for this check, whatever it waits for.
  void _hangUp() {
    final ssh = _ssh;
    _ssh = null;
    if (ssh != null) {
      unawaited(ssh.close().then((_) {}, onError: (Object _) {}));
    }
  }

  Future<EndpointAssessment> _run() async {
    try {
      final ssh = _ssh = await _connect(
        _endpoint,
        SshAccess.forEndpoint(_endpoint, _secret),
      );
      if (_result.isCompleted) {
        return const EndpointAssessment(EndpointStatus.cancelled);
      }
      final client = await CodexAppServerClient.connect(
        await ssh.open(),
        clientVersion: _version,
      );
      final found = client.serverVersion;
      await client.close();
      return codexAssessment(found);
    } on CodexSshException catch (error) {
      return codexSshAssessment(error);
    } on FormatException {
      return const EndpointAssessment(EndpointStatus.credentialUnusable);
    } on Object {
      return const EndpointAssessment(EndpointStatus.unrecognized);
    } finally {
      // The result never waits for the goodbye.
      _hangUp();
    }
  }
}

EndpointAssessment codexAssessment(String? version) {
  final Version parsed;
  try {
    parsed = Version.parse(version ?? '');
  } on FormatException {
    return const EndpointAssessment(EndpointStatus.unrecognized);
  }
  return EndpointAssessment(
    parsed < codexMinimumVersion
        ? EndpointStatus.belowMinimum
        : EndpointStatus.compatible,
    version: version,
  );
}

EndpointAssessment codexSshAssessment(CodexSshException error) {
  final identity = switch (error) {
    CodexSshException(:final hostKey?, :final fingerprint?) => EndpointIdentity(
      fingerprint: fingerprint,
      proof: '$hostKey',
    ),
    _ => null,
  };
  return EndpointAssessment(
    switch (error.failure) {
      CodexSshFailure.unreachable ||
      CodexSshFailure.disconnected => EndpointStatus.unreachable,
      CodexSshFailure.unknownHostKey => EndpointStatus.identityUnconfirmed,
      CodexSshFailure.changedHostKey => EndpointStatus.identityChanged,
      CodexSshFailure.invalidPrivateKey ||
      CodexSshFailure.passphraseNeeded => EndpointStatus.credentialUnusable,
      CodexSshFailure.refusedLogin => EndpointStatus.authenticationRequired,
      CodexSshFailure.codexNotFound => EndpointStatus.harnessMissing,
      CodexSshFailure.daemonFailed => EndpointStatus.serviceFailed,
      CodexSshFailure.socketRefused => EndpointStatus.serviceUnavailable,
    },
    identity: identity,
    message: error.message,
  );
}
