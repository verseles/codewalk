import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:harness_opencode/harness_opencode.dart';
import 'endpoint_transport.dart';
import 'probe_factory_connected.dart';

/// [browser], [blockedByBrowser] and [reachProbe] are replaceable so tests
/// can stand in for a browser page. A browser checks reach first and makes
/// the redeem itself need a CORS preflight; a native app checks only a link
/// that offers several addresses.
EndpointPairing createEndpointPairing({
  bool browser = kIsWeb,
  bool Function(Uri endpoint) blockedByBrowser = endpointBlockedByBrowser,
  EndpointProber? reachProbe,
}) => _ReachablePairing(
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
  browser || reachProbe != null,
  blockedByBrowser,
  reachProbe ?? createEndpointProber(),
);

/// Finds out where the one-time code can be spent before spending it. A server
/// this secure page could only reach as blocked mixed content is refused
/// before any request, so the result names the real cause instead of
/// reporting a code that might have been spent.
final class _ReachablePairing implements EndpointPairing {
  _ReachablePairing(
    this._pairing,
    this._alwaysCheck,
    this._blocked,
    this._reach,
  );
  final EndpointPairing _pairing;
  final bool _alwaysCheck;
  final bool Function(Uri endpoint) _blocked;
  final EndpointProber _reach;
  @override
  PairingCandidate? parse(String input) => _pairing.parse(input);
  @override
  PairingTask redeem(PairingCandidate candidate) {
    final open = [
      for (final endpoint in candidate.endpoints)
        if (!_blocked(endpoint)) endpoint,
    ];
    if (open.isEmpty) return const _Blocked();
    if (!_alwaysCheck && open.length == 1) {
      return _pairing.redeem(candidate.at(open.single));
    }
    return _CheckedRedeem(
      open,
      // Any password will do: an Authorization header forces the preflight,
      // and a refusal of it still shows the server answers. An empty one is
      // refused by the header builder before anything is sent.
      (endpoint) => _reach.start(
        endpoint,
        _reachCheckSecret,
        connectionTimeout: open.length == 1 ? null : _checkLimit,
      ),
      (endpoint) => _pairing.redeem(candidate.at(endpoint)),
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

/// How long one of several addresses may take to answer, and how much longer
/// a preferred one is waited for once another did. An address of a network the
/// device is not on often answers nothing at all.
const _checkLimit = Duration(seconds: 5);
const _preferredGrace = Duration(seconds: 1);

/// In a browser the one-time code is redeemed by a plain GET, which needs no
/// CORS preflight: a server that does not allow this site would still spend
/// the code while the browser hides its answer. An authenticated check,
/// which does need the preflight, finds out first whether the server
/// answers this site at all; a wrong password there is expected.
///
/// With several addresses the same check picks where to redeem: the first one,
/// in the order they were offered, where an OpenCode server answers. The code
/// is never sent to an address that did not.
final class _CheckedRedeem implements PairingTask {
  _CheckedRedeem(
    this._endpoints,
    EndpointProbeTask Function(Uri endpoint) check,
    PairingTask Function(Uri endpoint) redeem,
  ) : _checks = [for (final endpoint in _endpoints) check(endpoint)] {
    result = () async {
      final (index, reach) = _checks.length == 1
          ? await _only(_checks.single)
          : await _pick();
      for (final check in _checks) {
        check.cancel();
      }
      if (_cancelled) return const PairingResult(PairingStatus.cancelled);
      if (index == null) {
        return PairingResult(PairingStatus.unreachable, assessment: reach);
      }
      final endpoint = _endpoints[index];
      final redeemed = await (_task = redeem(endpoint)).result;
      return PairingResult(
        redeemed.status,
        credential: redeemed.credential,
        assessment: redeemed.assessment,
        endpoint: endpoint,
      );
    }();
  }

  final List<Uri> _endpoints;
  final List<EndpointProbeTask> _checks;
  PairingTask? _task;
  bool _cancelled = false;
  @override
  late final Future<PairingResult> result;
  @override
  void cancel() {
    _cancelled = true;
    for (final check in _checks) {
      check.cancel();
    }
    _task?.cancel();
  }

  /// The only address: whatever answers there is what the user confirmed.
  static Future<(int?, EndpointAssessment)> _only(
    EndpointProbeTask check,
  ) async {
    final reach = await check.result;
    return switch (reach.status) {
      EndpointStatus.unreachable || EndpointStatus.cancelled => (null, reach),
      _ => (0, reach),
    };
  }

  Future<(int?, EndpointAssessment)> _pick() async {
    final answers = List<EndpointAssessment?>.filled(_checks.length, null);
    final picked = Completer<int?>();
    Timer? grace;
    var waited = false;
    void settle() {
      if (picked.isCompleted) return;
      final first = answers.indexWhere(_isServer);
      final pending = answers.indexWhere((answer) => answer == null);
      if (first >= 0 && (waited || pending < 0 || pending > first)) {
        picked.complete(first);
      } else if (first >= 0) {
        grace ??= Timer(_preferredGrace, () {
          waited = true;
          settle();
        });
      } else if (pending < 0) {
        picked.complete(null);
      }
    }

    for (final (index, check) in _checks.indexed) {
      unawaited(
        check.result
            .timeout(
              _checkLimit,
              onTimeout: () =>
                  const EndpointAssessment(EndpointStatus.unreachable),
            )
            .then((answer) {
              answers[index] = answer;
              settle();
            }),
      );
    }
    final index = await picked.future;
    grace?.cancel();
    return (
      index,
      // When nothing usable answered, an answer says more than a silence.
      index != null
          ? answers[index]!
          : answers.nonNulls.firstWhere(
              (answer) =>
                  answer.status != EndpointStatus.unreachable &&
                  answer.status != EndpointStatus.cancelled,
              orElse: () => answers.first!,
            ),
    );
  }

  /// An OpenCode server refuses the password in its own words; a gateway or
  /// another device at that address may refuse it too, and gets no code.
  static bool _isServer(EndpointAssessment? answer) =>
      answer != null &&
      (answer.canUse ||
          (answer.status == EndpointStatus.authenticationRequired &&
              answer.fromHarness));
}
