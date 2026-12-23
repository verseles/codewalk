import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/sessions/command_ids.dart';
import '../../shared/sessions/session_actions.dart';
import '../endpoints/endpoint_transport.dart';

SessionActionSource createSessionActionSource(
  EndpointProfile profile,
  EndpointCredential credential,
  EndpointProber prober, {
  void Function(SessionRef session)? onDeleted,
}) => _NativeSource(profile, credential, prober, onDeleted);

/// The session actions of one connected OpenCode endpoint.
///
/// The authorization is the endpoint's own contract: the version was probed
/// and observed, the profile's credential authenticates the request and the
/// row belongs to the current authoritative read. The ownership of a session
/// is evidence, not permission, and the OpenCode endpoint reports it as
/// unknown, so it is never consulted here.
final class _NativeSource implements SessionActionSource {
  _NativeSource(
    EndpointProfile profile,
    EndpointCredential credential,
    this._prober,
    this._onDeleted,
  ) : harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)) {
    _endpoint = profile.endpoint;
    _secret = credential.secret;
    _transport = createEndpointTransport(
      endpoint: profile.endpoint,
      headers: basicEndpointHeaders(
        endpoint: profile.endpoint,
        username: 'opencode',
        secret: () => credential.secret,
      ),
    );
    _reader = OpenCodeSessionReader(_transport, harness: harness);
  }

  @override
  final HarnessRef harness;
  late final Uri _endpoint;
  late final String _secret;
  late final EndpointHttpTransport _transport;
  late final OpenCodeSessionReader _reader;

  /// The profile's own prober: the version is observed, never assumed.
  final EndpointProber _prober;
  final void Function(SessionRef session)? _onDeleted;
  SessionActionSupport? _support;
  Future<SessionActionSupport>? _probing;
  EndpointProbeTask? _probeTask;

  /// Whether the last probe settled on a definitive answer. A transient
  /// state is probed again instead of disabling the actions for good.
  bool _definitive = false;
  String? _version;
  bool _closed = false;

  static final _capabilities = {
    for (final key in SessionActionCapabilities.keys)
      key: Capability(
        support: const OpenValue.known(Support.native),
        verified: true,
      ),
  };

  @override
  Map<String, Capability> get actionCapabilities => _capabilities;

  @override
  Future<SessionActionSupport> support() async {
    final known = _support;
    if (known != null && _definitive) return known;
    final pending = _probing;
    if (pending != null) return pending;
    final future = _probeSupport();
    _probing = future;
    try {
      final support = await future;
      if (_definitive) _support = support;
      return support;
    } finally {
      _probing = null;
    }
  }

  /// The endpoint's own contract decides: the commands of the version the
  /// profile's probe observed, and nothing else.
  ///
  /// The probe is read-only and it is the profile's own, so a capability is
  /// never discovered by trying a mutation.
  Future<SessionActionSupport> _probeSupport() async {
    final task = _prober.start(_endpoint, _secret);
    _probeTask = task;
    try {
      final assessment = await task.result;
      if (assessment.status == EndpointStatus.authenticationRequired) {
        _definitive = true;
        return const SessionActionSupport(
          SessionActionReason.authenticationRequired,
        );
      }
      if (assessment.status == EndpointStatus.unsupportedPlatform) {
        // This page can never reach the endpoint; retrying changes nothing.
        _definitive = true;
        return const SessionActionSupport(
          SessionActionReason.unsupportedPlatform,
        );
      }
      final version = assessment.version;
      if (version == null || !assessment.canUse) {
        // A transient state: the next request observes the endpoint again.
        _definitive = false;
        return const SessionActionSupport(
          SessionActionReason.versionUnverified,
        );
      }
      _definitive = true;
      if (!OpenCodeCompatibility.supportsV2(version)) {
        // The runtime does not admit this version of the v2 protocol.
        return const SessionActionSupport(
          SessionActionReason.versionUnverified,
        );
      }
      _version = version;
      return const SessionActionSupport(SessionActionReason.none);
    } finally {
      _probeTask = null;
    }
  }

  /// The client, once the endpoint's version was verified.
  OpenCodeSessionLifecycleClient? _client() {
    final version = _version;
    if (version == null) return null;
    return OpenCodeSessionLifecycleClient(
      _transport,
      harness: harness,
      connectedVersion: version,
    );
  }

  SessionActionOutcome _outcome(CommandReceipt receipt) =>
      switch (receipt.state.known) {
        ReceiptState.accepted => SessionActionOutcome.accepted,
        ReceiptState.rejected => SessionActionOutcome.rejected,
        ReceiptState.uncertain => SessionActionOutcome.uncertain,
        _ => SessionActionOutcome.unavailable,
      };

  @override
  SessionViewState viewState(SessionSummary row) {
    final marker = row.view;
    if (marker == null) return SessionViewState.unknown;
    return marker.unread ? SessionViewState.unread : SessionViewState.read;
  }

  @override
  Future<int?> childCount(SessionSummary row) async {
    try {
      final children = await _reader.listChildSessions(row.info.ref);
      return children.length;
    } on Object {
      return null;
    }
  }

  @override
  Future<SessionCreateResult> create({
    required String directory,
    String? title,
    Selection? initialSelection,
  }) async {
    final client = _client();
    if (client == null) {
      return const SessionCreateResult(SessionActionOutcome.unavailable);
    }
    try {
      final attempt = await client.create(
        id: mintCommandId(),
        directory: directory,
        title: title,
        initialSelection: initialSelection,
      );
      final outcome = _outcome(attempt.receipt);
      final ref = attempt.session?.info.ref;
      return SessionCreateResult(outcome, ref);
    } on ArgumentError {
      // A local refusal, such as a path over the bound.
      return const SessionCreateResult(SessionActionOutcome.unavailable);
    }
  }

  @override
  Future<SessionActionOutcome> rename(SessionSummary row, String title) async {
    final client = _client();
    if (client == null) return SessionActionOutcome.unavailable;
    final attempt = await client.rename(
      session: row.info.ref,
      id: mintCommandId(),
      title: title,
    );
    return _outcome(attempt.receipt);
  }

  @override
  Future<SessionActionOutcome> delete(SessionSummary row) async {
    final client = _client();
    if (client == null) return SessionActionOutcome.unavailable;
    final attempt = await client.delete(
      session: row.info.ref,
      id: mintCommandId(),
    );
    final outcome = _outcome(attempt.receipt);
    if (outcome == SessionActionOutcome.accepted) {
      _onDeleted?.call(row.info.ref);
    }
    return outcome;
  }

  @override
  Future<SessionCreateResult> fork(SessionSummary row, {ItemId? before}) async {
    final client = _client();
    if (client == null) {
      return const SessionCreateResult(SessionActionOutcome.unavailable);
    }
    String? boundary;
    if (before != null) {
      // A position the endpoint cannot name is refused before any send.
      boundary = openCodeMessageIdOf(before, row.info.ref);
      if (boundary == null) {
        return const SessionCreateResult(SessionActionOutcome.unavailable);
      }
    }
    try {
      final attempt = await client.fork(
        session: row.info.ref,
        id: mintCommandId(),
        before: boundary,
      );
      return SessionCreateResult(
        _outcome(attempt.receipt),
        attempt.session?.info.ref,
      );
    } on ArgumentError {
      return const SessionCreateResult(SessionActionOutcome.unavailable);
    }
  }

  @override
  Future<SessionActionOutcome> markViewed(SessionSummary row) async {
    final marker = row.view;
    final idle = marker?.idleAt;
    if (idle == null) return SessionActionOutcome.unavailable;
    final client = _client();
    if (client == null) return SessionActionOutcome.unavailable;
    final attempt = await client.markViewed(
      session: row.info.ref,
      id: mintCommandId(),
      idle: idle.millisecondsSinceEpoch,
    );
    return _outcome(attempt.receipt);
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _probeTask?.cancel();
    _probeTask = null;
    _reader.dispose();
    _transport.close();
  }
}
