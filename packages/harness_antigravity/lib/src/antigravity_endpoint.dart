import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';

import 'antigravity_probe.dart';
import 'antigravity_runs.dart';
import 'antigravity_shell.dart';

typedef AntigravitySshConnector =
    Future<HostConnection> Function(Uri endpoint, SshAccess? access);
typedef AntigravityProbeAdopt =
    void Function(
      HostConnection connection,
      EndpointAssessment assessment,
      AntigravityProbe probe,
    );

Future<SshConnection> connectAntigravitySsh(
  Uri endpoint,
  SshAccess access, {
  Duration timeout = const Duration(seconds: 15),
}) => SshConnection.connect(
  host: endpoint.host,
  port: endpoint.port,
  login: access,
  timeout: timeout,
);

CapabilitySet antigravityCapabilities(HarnessRef harness, String version) =>
    CapabilitySet(
      {
        for (final key in [
          UsageCapabilities.tokens,
          UsageCapabilities.context,
          ComposerCapabilities.commands,
        ])
          key: Capability(
            support: const OpenValue.known(Support.native),
            verified: true,
          ),
        // Files, terminal and @ mentions are owned by the app, not the harness.
        SessionListCapabilities.search: Capability(
          support: const OpenValue.known(Support.unavailable),
          verified: true,
          reason: 'noServerSearch',
          semantics:
              'Antigravity lists sessions only per project directory; '
              'titles are filtered locally',
          constraints: const {'localFilter': true, 'archive': false},
        ),
      },
      harness: harness,
      connectedVersion: version,
    );

EndpointAssessment antigravitySshAssessment(SshException error) {
  final identity = switch (error) {
    SshException(:final hostKey?, :final fingerprint?) => EndpointIdentity(
      fingerprint: fingerprint,
      proof: '$hostKey',
    ),
    _ => null,
  };
  return EndpointAssessment(switch (error.failure) {
    SshFailure.unreachable ||
    SshFailure.disconnected => EndpointStatus.unreachable,
    SshFailure.unknownHostKey => EndpointStatus.identityUnconfirmed,
    SshFailure.changedHostKey => EndpointStatus.identityChanged,
    SshFailure.invalidPrivateKey ||
    SshFailure.passphraseNeeded => EndpointStatus.credentialUnusable,
    SshFailure.refusedLogin => EndpointStatus.authenticationRequired,
    SshFailure.channelRefused => EndpointStatus.serviceUnavailable,
  }, identity: identity);
}

EndpointAssessment antigravityAssessment(
  AntigravityProbe probe,
  AntigravityLogin login,
) {
  final version = probe.version;
  EndpointAssessment status(EndpointStatus value, [EndpointDetail? detail]) =>
      EndpointAssessment(value, version: version, detail: detail);
  if (probe.agyPath == null) {
    return const EndpointAssessment(EndpointStatus.harnessMissing);
  }
  if (version == null || !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) {
    return const EndpointAssessment(EndpointStatus.unrecognized);
  }
  if (!probe.compatible) return status(EndpointStatus.belowMinimum);
  if (!probe.supportedSystem) {
    return status(
      EndpointStatus.unsupportedPlatform,
      EndpointDetail.unsupportedSystem,
    );
  }
  if (!probe.canKeepRunning) {
    return status(
      EndpointStatus.unsupportedPlatform,
      EndpointDetail.cannotKeepRunning,
    );
  }
  return status(switch (login) {
    AntigravityLogin.signedIn => EndpointStatus.compatible,
    AntigravityLogin.signedOut => EndpointStatus.harnessSignedOut,
    AntigravityLogin.failed => EndpointStatus.unrecognized,
  });
}

final class AntigravityEndpointProber implements EndpointProber {
  const AntigravityEndpointProber({this.connector, this.shell, this.adopt});
  final AntigravitySshConnector? connector;
  final AntigravityShell? shell;
  final AntigravityProbeAdopt? adopt;
  @override
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
    String? harnessKind,
  }) {
    final task = _Probe();
    unawaited(
      task.run(
        endpoint,
        secret,
        shell,
        connector ??
            (uri, access) => connectAntigravitySsh(
              uri,
              access!,
              timeout: connectionTimeout ?? const Duration(seconds: 15),
            ),
        adopt,
      ),
    );
    return task;
  }
}

final class _Probe implements EndpointProbeTask {
  final _result = Completer<EndpointAssessment>();
  HostConnection? _ssh;
  @override
  Future<EndpointAssessment> get result => _result.future;
  void _finish(EndpointAssessment assessment) {
    if (!_result.isCompleted) _result.complete(assessment);
    final connection = _ssh;
    _ssh = null;
    if (connection != null) {
      unawaited(connection.close().catchError((Object _) {}));
    }
  }

  @override
  void cancel() => _finish(const EndpointAssessment(EndpointStatus.cancelled));

  Future<void> run(
    Uri endpoint,
    String secret,
    AntigravityShell? local,
    AntigravitySshConnector connect,
    AntigravityProbeAdopt? adopt,
  ) async {
    final SshAccess? access;
    try {
      access = SshAccess.forEndpoint(endpoint, secret);
    } on FormatException {
      _finish(const EndpointAssessment(EndpointStatus.credentialUnusable));
      return;
    }
    try {
      final shell =
          local ?? SshAntigravityShell(_ssh = await connect(endpoint, access));
      if (_result.isCompleted) return cancel();
      final probe = await runAntigravityProbe(shell);
      if (_result.isCompleted) return;
      final login = probe.compatible && probe.canKeepRunning
          ? await probe.checkLogin(shell)
          : AntigravityLogin.failed;
      if (_result.isCompleted) return;
      final assessment = antigravityAssessment(probe, login);
      if (assessment.canUse && _ssh != null && adopt != null) {
        adopt(_ssh!, assessment, probe);
        _ssh = null;
      }
      _finish(assessment);
    } on SshException catch (error) {
      _finish(antigravitySshAssessment(error));
    } on TimeoutException {
      _finish(const EndpointAssessment(EndpointStatus.unreachable));
    } on Object {
      _finish(const EndpointAssessment(EndpointStatus.unrecognized));
    }
  }
}
