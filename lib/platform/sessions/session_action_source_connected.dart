import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/sessions/command_ids.dart';
import '../../shared/sessions/session_actions.dart';
import '../../shared/sessions/session_title.dart';
import '../endpoints/endpoint_transport.dart';
import 'opencode_session_titles.dart';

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
final class _NativeSource implements SessionActionSource, SessionMoveSource {
  _NativeSource(
    EndpointProfile profile,
    EndpointCredential credential,
    this._prober,
    this._onDeleted,
  ) : harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)) {
    _endpoint = profile.endpoint;
    _secret = credential.secret;
    _headers = basicEndpointHeaders(
      endpoint: profile.endpoint,
      username: 'opencode',
      secret: () => credential.secret,
    );
    _transport = createEndpointTransport(
      endpoint: profile.endpoint,
      headers: _headers,
    );
    _reader = OpenCodeSessionReader(_transport, harness: harness);
  }

  @override
  final HarnessRef harness;
  late final Uri _endpoint;
  late final String _secret;
  late final EndpointHeaders _headers;
  late final EndpointHttpTransport _transport;

  /// For the one request the server answers only after its model did, longer
  /// than the other transport waits for an answer to start.
  EndpointHttpTransport? _slowTransport;
  late final OpenCodeSessionReader _reader;
  late final _titles = OpenCodeSessionTitles(
    reader: OpenCodeSessionTitleClient(_transport, harness: harness),
    client: _client,
    generator: () => _closed
        ? null
        : _client(
            _slowTransport ??= createEndpointTransport(
              endpoint: _endpoint,
              headers: _headers,
              headerTimeout: openCodeTitleDeadline + const Duration(seconds: 5),
            ),
          ),
  );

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
    for (final key in [
      ...SessionActionCapabilities.keys,
      ...SessionTitleCapabilities.keys,
      ...SessionMoveCapabilities.keys,
    ])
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
  OpenCodeSessionLifecycleClient? _client([EndpointHttpTransport? transport]) {
    final version = _version;
    if (version == null) return null;
    return OpenCodeSessionLifecycleClient(
      transport ?? _transport,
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
        // Only a session nobody titled may have its title renewed by itself.
        metadata: title == null ? openCodeTitleStamp : null,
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
    final receipt = await _titles.rename(row.info.ref, title);
    return receipt == null
        ? SessionActionOutcome.unavailable
        : _outcome(receipt);
  }

  @override
  SessionTitleSource get titleSource => _titles;

  @override
  SessionMoveSource get moveSource => this;

  @override
  Future<SessionMoveReadiness> readiness(SessionSummary row) async =>
      switch (await readOpenCodeMoveReadiness(_reader, row.info.ref)) {
        OpenCodeMoveReadiness.ready => SessionMoveReadiness.ready,
        OpenCodeMoveReadiness.busy => SessionMoveReadiness.busy,
        OpenCodeMoveReadiness.queued => SessionMoveReadiness.queued,
        OpenCodeMoveReadiness.moving => SessionMoveReadiness.moving,
        OpenCodeMoveReadiness.unknown => SessionMoveReadiness.unknown,
      };

  @override
  Future<SessionActionOutcome> move(
    SessionSummary row,
    String directory,
  ) async {
    final client = _client();
    if (client == null) return SessionActionOutcome.unavailable;
    try {
      final attempt = await client.move(
        session: row.info.ref,
        id: mintCommandId(),
        directory: directory,
      );
      final outcome = _outcome(attempt.receipt);
      // A refused login or a rate limit says nothing about the folder.
      return outcome == SessionActionOutcome.rejected &&
              !const {
                'InvalidRequestError',
                'SessionNotFoundError',
              }.contains(attempt.receipt.error?.rawType)
          ? SessionActionOutcome.unavailable
          : outcome;
    } on ArgumentError {
      return SessionActionOutcome.unavailable;
    }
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
    _titles.close();
    _transport.close();
    _slowTransport?.close();
  }
}
