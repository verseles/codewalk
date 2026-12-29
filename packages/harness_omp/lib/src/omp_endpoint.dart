import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/detached.dart';

import 'omp_probe.dart';
import 'omp_runs.dart';

typedef OmpConnector =
    Future<HostConnection> Function(Uri endpoint, SshAccess? access);
typedef OmpProbeAdopt =
    void Function(
      HostConnection connection,
      EndpointAssessment assessment,
      OmpProbe probe,
    );

Future<SshConnection> connectOmpSsh(
  Uri endpoint,
  SshAccess access, {
  Duration timeout = const Duration(seconds: 15),
}) => SshConnection.connect(
  host: endpoint.host,
  port: endpoint.port,
  login: access,
  timeout: timeout,
);

CapabilitySet ompCapabilities(HarnessRef harness, String version) =>
    CapabilitySet(
      {
        for (final key in [
          UsageCapabilities.tokens,
          UsageCapabilities.cost,
          UsageCapabilities.context,
        ])
          key: Capability(
            support: const OpenValue.known(Support.native),
            verified: true,
          ),
        SessionListCapabilities.search: Capability(
          support: const OpenValue.known(Support.unavailable),
          verified: true,
          reason: 'noServerSearch',
          semantics:
              'omp lists sessions by scanning session files; '
              'titles are filtered locally',
          constraints: const {'localFilter': true, 'archive': false},
        ),
      },
      harness: harness,
      connectedVersion: version,
    );

const ompSshAssessment = sshAssessment;

EndpointAssessment ompAssessment(OmpProbe probe) {
  final version = probe.version;
  EndpointAssessment status(EndpointStatus value, [EndpointDetail? detail]) =>
      EndpointAssessment(value, version: version, detail: detail);
  if (probe.ompPath == null) {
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
  // omp has no login probe or daemon health check without opening an RPC run.
  return status(EndpointStatus.compatible);
}

final class OmpEndpointProber implements EndpointProber {
  const OmpEndpointProber({this.connector, this.shell, this.adopt});
  final OmpConnector? connector;
  final HostShell? shell;
  final OmpProbeAdopt? adopt;

  @override
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
    String? harnessKind,
  }) {
    final task = _OmpProbeTask();
    unawaited(
      task.run(
        endpoint,
        secret,
        shell,
        connector ??
            (uri, access) => connectOmpSsh(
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

final class _OmpProbeTask implements EndpointProbeTask {
  final _result = Completer<EndpointAssessment>();
  HostConnection? _connection;

  @override
  Future<EndpointAssessment> get result => _result.future;

  void _finish(EndpointAssessment assessment) {
    if (!_result.isCompleted) _result.complete(assessment);
    final connection = _connection;
    _connection = null;
    if (connection != null) {
      unawaited(connection.close().catchError((Object _) {}));
    }
  }

  @override
  void cancel() => _finish(const EndpointAssessment(EndpointStatus.cancelled));

  Future<void> run(
    Uri endpoint,
    String secret,
    HostShell? local,
    OmpConnector connect,
    OmpProbeAdopt? adopt,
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
          local ?? SshHostShell(_connection = await connect(endpoint, access));
      if (_result.isCompleted) return cancel();
      final probe = await runOmpProbe(shell);
      if (_result.isCompleted) return;
      final assessment = ompAssessment(probe);
      if (assessment.canUse && _connection != null && adopt != null) {
        adopt(_connection!, assessment, probe);
        _connection = null;
      }
      _finish(assessment);
    } on SshException catch (error) {
      _finish(ompSshAssessment(error));
    } on TimeoutException {
      _finish(const EndpointAssessment(EndpointStatus.unreachable));
    } on Object {
      _finish(const EndpointAssessment(EndpointStatus.unrecognized));
    }
  }
}
