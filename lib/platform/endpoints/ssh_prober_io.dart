import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import '../sessions/codex/codex_servers.dart';

/// What answers over SSH today is Codex (ADR-072).
EndpointProber? createSshProber() => const _SshProber();

final class _SshProber implements EndpointProber {
  const _SshProber();

  @override
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
  }) => switch (CodexServers.shared.known(endpoint, secret)) {
    // The open connection already tells.
    final known? => _Known(known),
    null => _Check(
      endpoint,
      secret,
      CodexEndpointProber(
        clientVersion: '2',
      ).start(endpoint, secret, connectionTimeout: connectionTimeout),
    ),
  };
}

final class _Known implements EndpointProbeTask {
  const _Known(this._assessment);
  final EndpointAssessment _assessment;
  @override
  Future<EndpointAssessment> get result => Future.value(_assessment);
  @override
  void cancel() {}
}

/// A check that also brings back the connection it found the way for.
final class _Check implements EndpointProbeTask {
  _Check(Uri endpoint, String secret, this._probe)
    : result = _probe.result.then((found) {
        if (found.canUse) CodexServers.shared.recovered(endpoint, secret);
        return found;
      });
  final EndpointProbeTask _probe;
  @override
  final Future<EndpointAssessment> result;
  @override
  void cancel() => _probe.cancel();
}
