import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:harness_opencode/harness_opencode.dart';
import 'endpoint_transport.dart';
import 'probe_factory_connected.dart';

/// [browser], [blockedByBrowser] and [reachProbe] are replaceable so tests
/// can stand in for a browser page. A browser checks reach first and makes
/// the redeem itself need a CORS preflight; a native app does neither.
EndpointPairing createEndpointPairing({
  bool browser = kIsWeb,
  bool Function(Uri endpoint) blockedByBrowser = endpointBlockedByBrowser,
  EndpointProber? reachProbe,
}) => _BrowserAwarePairing(
  OpenCodePairing(
    (endpoint, secret) => createEndpointTransport(
      endpoint: endpoint,
      headers: secret != null
          ? basicEndpointHeaders(
              endpoint: endpoint,
              username: 'opencode',
              secret: () => secret,
            )
          // A plain GET needs no preflight, so a route the server does not
          // open to this site would still spend the code; a custom header
          // makes the browser ask first and send nothing if refused.
          : browser
          ? (_) => const {'X-CodeWalk-Pairing': '1'}
          : null,
    ),
  ),
  blockedByBrowser,
  reachProbe ?? (browser ? createEndpointProber() : null),
);

/// A server this secure page could only reach as blocked mixed content is
/// refused before any request, so the result names the real cause instead
/// of reporting a one-time code that might have been spent.
final class _BrowserAwarePairing implements EndpointPairing {
  _BrowserAwarePairing(this._pairing, this._blocked, this._reach);
  final EndpointPairing _pairing;
  final bool Function(Uri endpoint) _blocked;
  final EndpointProber? _reach;
  @override
  PairingCandidate? parse(String input) => _pairing.parse(input);
  @override
  PairingTask redeem(PairingCandidate candidate) {
    if (_blocked(candidate.endpoint)) return const _Blocked();
    final reach = _reach;
    if (reach == null) return _pairing.redeem(candidate);
    return _CheckedRedeem(
      // Any password will do: an Authorization header forces the preflight,
      // and a refusal of it still shows the server answers. An empty one is
      // refused by the header builder before anything is sent.
      reach.start(candidate.endpoint, _reachCheckSecret),
      () => _pairing.redeem(candidate),
    );
  }

  @override
  PairingTask renew(Uri endpoint, EndpointCredential credential) =>
      _blocked(endpoint)
      ? const _Blocked()
      : _pairing.renew(endpoint, credential);
}

final class _Blocked implements PairingTask {
  const _Blocked();
  @override
  Future<PairingResult> get result => Future.value(
    const PairingResult(
      PairingStatus.unsupportedPlatform,
      assessment: EndpointAssessment(EndpointStatus.unsupportedPlatform),
    ),
  );
  @override
  void cancel() {}
}

const _reachCheckSecret = 'codewalk-reach-check';

/// In a browser the one-time code is redeemed by a plain GET, which needs no
/// CORS preflight: a server that does not allow this site would still spend
/// the code while the browser hides its answer. An authenticated check,
/// which does need the preflight, finds out first whether the server
/// answers this site at all; a wrong password there is expected.
final class _CheckedRedeem implements PairingTask {
  _CheckedRedeem(this._check, PairingTask Function() redeem) {
    result = () async {
      final reach = await _check.result;
      if (_cancelled || reach.status == EndpointStatus.cancelled) {
        return const PairingResult(PairingStatus.cancelled);
      }
      if (reach.status == EndpointStatus.unreachable) {
        return PairingResult(PairingStatus.unreachable, assessment: reach);
      }
      return (_task = redeem()).result;
    }();
  }

  final EndpointProbeTask _check;
  PairingTask? _task;
  bool _cancelled = false;
  @override
  late final Future<PairingResult> result;
  @override
  void cancel() {
    _cancelled = true;
    _check.cancel();
    _task?.cancel();
  }
}
