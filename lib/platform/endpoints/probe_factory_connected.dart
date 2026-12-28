import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/diagnostics/diagnostics_controller.dart';
import 'endpoint_transport.dart';
import 'ssh_prober_stub.dart' if (dart.library.io) 'ssh_prober_io.dart' as ssh;

/// [blockedByBrowser] is replaceable so tests can stand in for a secure page.
EndpointProber createEndpointProber({
  bool Function(Uri endpoint) blockedByBrowser = endpointBlockedByBrowser,
  bool fresh = false,
  DiagnosticsController? diagnostics,
}) => _Prober(blockedByBrowser, fresh: fresh, diagnostics: diagnostics);

final class _Prober implements EndpointProber {
  _Prober(this.blockedByBrowser, {required this.fresh, this.diagnostics});
  final bool Function(Uri endpoint) blockedByBrowser;
  final bool fresh;
  final DiagnosticsController? diagnostics;
  @override
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
    String? harnessKind,
  }) => endpoint.scheme == 'ssh'
      // A browser opens no SSH connection.
      ? ssh
                .createSshProber(fresh: fresh, diagnostics: diagnostics)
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
      return await OpenCodeEndpointProbe(_transport)
          .detect(cancellation: _cancellation);
    } finally {
      _transport.close();
    }
  }

  @override
  void cancel() => _cancellation.cancel();
}
