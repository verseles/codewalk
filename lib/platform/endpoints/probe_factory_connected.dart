import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/diagnostics/diagnostics_controller.dart';
import 'connect_options.dart';
import 'endpoint_transport.dart';
import 'local_prober_stub.dart'
    if (dart.library.io) 'local_prober_io.dart'
    as local;
import 'ssh_prober_stub.dart' if (dart.library.io) 'ssh_prober_io.dart' as ssh;

/// [blockedByBrowser] and [createLocal] are replaceable so tests can stand in
/// for a secure page and for this computer.
EndpointProber createEndpointProber({
  bool Function(Uri endpoint) blockedByBrowser = endpointBlockedByBrowser,
  bool fresh = false,
  bool startServices = true,
  EndpointProber? Function({bool fresh, bool startServices}) createLocal =
      local.createLocalProber,
  DiagnosticsController? diagnostics,
}) => _Prober(
  blockedByBrowser,
  createLocal,
  fresh: fresh,
  startServices: startServices,
  diagnostics: diagnostics,
);

/// Starts a local harness's background service when the user explicitly opens
/// its server. Never called during restore, background health or history reads.
Future<EndpointAssessment?> prepareLocalEndpoint(
  EndpointProfile profile,
) async {
  if (!profile.isLocal || !isLocalHarnessAllowed(profile.harnessKind)) {
    return null;
  }
  return local.prepareLocalEndpoint(profile);
}

final class _Prober implements EndpointProber {
  _Prober(
    this.blockedByBrowser,
    this.createLocal, {
    required this.fresh,
    required this.startServices,
    this.diagnostics,
  });
  final bool Function(Uri endpoint) blockedByBrowser;
  final EndpointProber? Function({bool fresh, bool startServices}) createLocal;
  final bool fresh;
  final bool startServices;
  final DiagnosticsController? diagnostics;
  @override
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
    String? harnessKind,
  }) =>
      endpoint == EndpointProfile.localEndpoint &&
          !isLocalHarnessAllowed(harnessKind)
      ? const _Settled(
          EndpointAssessment(
            EndpointStatus.unsupportedPlatform,
            detail: EndpointDetail.unsupportedSystem,
          ),
        )
      : endpoint == EndpointProfile.localEndpoint
      ? createLocal(fresh: fresh, startServices: startServices)?.start(
              endpoint,
              secret,
              connectionTimeout: connectionTimeout,
              harnessKind: harnessKind,
            ) ??
            const _Settled(EndpointAssessment(EndpointStatus.sshUnsupported))
      : endpoint.scheme == 'ssh'
      // A browser opens no SSH connection.
      ? ssh
                .createSshProber(
                  fresh: fresh,
                  startServices: startServices,
                  diagnostics: diagnostics,
                )
                ?.start(
                  endpoint,
                  secret,
                  connectionTimeout: connectionTimeout,
                  harnessKind: harnessKind,
                ) ??
            const _Settled(EndpointAssessment(EndpointStatus.sshUnsupported))
      : blockedByBrowser(endpoint)
      // Nothing is sent: the browser would refuse it as mixed content.
      ? const _Settled(EndpointAssessment(EndpointStatus.unsupportedPlatform))
      : _ProbeTask(endpoint, secret, connectionTimeout: connectionTimeout);
}

final class _Settled implements EndpointProbeTask {
  const _Settled(this.assessment);
  final EndpointAssessment assessment;
  @override
  Future<EndpointAssessment> get result => Future.value(assessment);
  @override
  void cancel() {}
}

final class _ProbeTask implements EndpointProbeTask {
  _ProbeTask(Uri endpoint, String secret, {Duration? connectionTimeout}) {
    _transport = createEndpointTransport(
      endpoint: endpoint,
      connectionTimeout: connectionTimeout ?? const Duration(seconds: 15),
      headers: basicEndpointHeaders(
        endpoint: endpoint,
        username: 'opencode',
        secret: () => secret,
      ),
    );
    result = _detect();
  }
  late final EndpointHttpTransport _transport;
  final _cancellation = RequestCancellation();
  @override
  late final Future<EndpointAssessment> result;
  Future<EndpointAssessment> _detect() async {
    try {
      return await OpenCodeEndpointProbe(
        _transport,
      ).detect(cancellation: _cancellation);
    } finally {
      _transport.close();
    }
  }

  @override
  void cancel() => _cancellation.cancel();
}
