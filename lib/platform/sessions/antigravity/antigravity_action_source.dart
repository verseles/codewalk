import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

import '../../../shared/l10n/l10n_bridge.dart';
import '../../../shared/sessions/session_actions.dart';
import '../../../shared/sessions/session_live_source.dart';
import '../../../shared/sessions/session_title.dart';
import 'antigravity_servers.dart';
import 'antigravity_support.dart';

/// The list action support implied by an observed endpoint assessment, with
/// versionUnverified reserved for a version that was not genuinely observed.
SessionActionReason antigravityActionRefusal(
  EndpointStatus? status,
) => switch (status) {
  EndpointStatus.authenticationRequired ||
  EndpointStatus.credentialUnusable ||
  EndpointStatus.identityUnconfirmed ||
  EndpointStatus.identityChanged ||
  EndpointStatus.harnessSignedOut => SessionActionReason.authenticationRequired,
  EndpointStatus.unsupportedPlatform ||
  EndpointStatus.sshUnsupported ||
  EndpointStatus.belowMinimum ||
  EndpointStatus.legacyServer ||
  EndpointStatus.harnessMissing => SessionActionReason.unsupportedPlatform,
  EndpointStatus.serviceStarting ||
  EndpointStatus.serviceStopping ||
  EndpointStatus.serviceFailed ||
  EndpointStatus.serviceUnavailable ||
  EndpointStatus.unreachable ||
  EndpointStatus.cancelled ||
  EndpointStatus.compatible => SessionActionReason.unavailable,
  EndpointStatus.unrecognized || null => SessionActionReason.versionUnverified,
};

/// Why an Antigravity session cannot be created, reusing the action refusal
/// mapping; versionUnverified stays only for an unknown or unrecognized
/// version.
SessionActionReason antigravityCreationReason(
  EndpointStatus? status,
  SessionLiveFailure failure,
) {
  if (status != null) return antigravityActionRefusal(status);
  return switch (failure) {
    SessionLiveFailure.authenticationRequired ||
    SessionLiveFailure.harnessSignedOut =>
      SessionActionReason.authenticationRequired,
    SessionLiveFailure.unsupportedPlatform =>
      SessionActionReason.unsupportedPlatform,
    SessionLiveFailure.incompatibleResponse =>
      SessionActionReason.versionUnverified,
    _ => SessionActionReason.unavailable,
  };
}

/// What the list can do with Antigravity sessions: continue in a copy
/// (`session/fork`). Rename and delete have no ACP method and are unavailable.
final class AntigravityActionSource implements SessionActionSource {
  AntigravityActionSource(
    EndpointProfile profile,
    EndpointCredential credential, {
    AntigravityServers? servers,
    this.onDeleted,
    L10nBridge? localizations,
  }) : harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)),
       _l10n = localizations ?? L10nBridge() {
    try {
      _lease = (servers ?? AntigravityServers.shared).acquire(
        profile,
        credential,
      );
    } on FormatException {
      _lease = null;
    }
  }

  @override
  final HarnessRef harness;
  final void Function(SessionRef session)? onDeleted;
  final L10nBridge _l10n;
  late final AntigravityLease? _lease;
  AntigravitySessions? _sessionsInstance;
  bool _closed = false;

  /// ACP has no method to rename or delete a session.
  @override
  Map<String, Capability> get actionCapabilities => const {};

  SessionActionSupport _refusal(AntigravityServer server) =>
      SessionActionSupport(antigravityActionRefusal(server.assessment?.status));

  @override
  Future<SessionActionSupport> support() async {
    final lease = _lease;
    if (lease == null || _closed) {
      return const SessionActionSupport(
        SessionActionReason.authenticationRequired,
      );
    }
    final server = lease.server;
    switch (server.phase) {
      case AntigravityServerPhase.live:
        return server.assessment?.canUse == true
            ? const SessionActionSupport(SessionActionReason.none)
            : _refusal(server);
      case AntigravityServerPhase.connecting:
        try {
          await server.ready();
        } on Object {
          if (_closed) {
            return const SessionActionSupport(
              SessionActionReason.authenticationRequired,
            );
          }
          return _refusal(server);
        }
        if (_closed) {
          return const SessionActionSupport(
            SessionActionReason.authenticationRequired,
          );
        }
        return server.assessment?.canUse == true && server.agyPath != null
            ? const SessionActionSupport(SessionActionReason.none)
            : _refusal(server);
      case AntigravityServerPhase.waiting:
      case AntigravityServerPhase.refused:
        return _refusal(server);
      case AntigravityServerPhase.closed:
        return const SessionActionSupport(
          SessionActionReason.authenticationRequired,
        );
    }
  }

  @override
  SessionViewState viewState(SessionSummary row) => switch (row.view) {
    null => SessionViewState.unknown,
    final view when view.unread => SessionViewState.unread,
    _ => SessionViewState.read,
  };

  @override
  Future<int?> childCount(SessionSummary row) async => null;

  AntigravitySessions? _sessions(AntigravityServer server) {
    if (_closed) return null;
    if (server.data.liveSessions case final live?) return live;
    final existing = _sessionsInstance;
    if (existing != null) return existing;
    final path = server.agyPath;
    if (path == null) return null;
    return _sessionsInstance = AntigravitySessions(
      runs: server.runs,
      harness: server.harness,
      agyPath: path,
      version: antigravityVersion(server),
      // A copy never starts a run; the row's directory was already listed.
      resolveLaunchDirectory: (directory) async => directory,
      now: DateTime.now,
      startTimers: false,
    );
  }

  Future<AntigravitySessions?> _readySessions() async {
    final lease = _lease;
    if (lease == null) return null;
    try {
      await lease.server.ready();
    } on Object {
      return null;
    }
    if (_closed || lease.server.phase != AntigravityServerPhase.live) {
      return null;
    }
    return _sessions(lease.server);
  }

  @override
  Future<SessionCreateResult> create({
    required String directory,
    String? title,
    Selection? initialSelection,
  }) async => const SessionCreateResult(SessionActionOutcome.unavailable);

  @override
  Future<SessionActionOutcome> rename(SessionSummary row, String title) async =>
      SessionActionOutcome.unavailable;

  @override
  Future<SessionActionOutcome> delete(SessionSummary row) async =>
      SessionActionOutcome.unavailable;

  @override
  Future<SessionCreateResult> fork(SessionSummary row, {ItemId? before}) async {
    if (before != null) {
      return const SessionCreateResult(SessionActionOutcome.unavailable);
    }
    final sessions = await _readySessions();
    if (sessions == null) {
      return const SessionCreateResult(SessionActionOutcome.unavailable);
    }
    final base = row.info.title.trim();
    final seed = base.isEmpty ? _l10n.current.sessionExportUntitled : base;
    final title = _l10n.current.sessionCopyTitle(seed);
    try {
      final result = await sessions.fork(
        row.info.ref,
        title: title,
        directory: row.info.project?.canonicalDirectory,
      );
      final known = result.receipt.state.known;
      final outcome = switch (known) {
        ReceiptState.accepted ||
        ReceiptState.duplicate => SessionActionOutcome.accepted,
        ReceiptState.uncertain => SessionActionOutcome.uncertain,
        ReceiptState.rejected => SessionActionOutcome.rejected,
        _ => SessionActionOutcome.unavailable,
      };
      if (outcome == SessionActionOutcome.accepted) {
        sessions.unwatch(result.ref);
      }
      if (outcome == SessionActionOutcome.accepted ||
          outcome == SessionActionOutcome.uncertain) {
        _lease?.server.data.changed();
      }
      return SessionCreateResult(
        outcome,
        outcome == SessionActionOutcome.accepted ? result.ref : null,
      );
    } on Object {
      return const SessionCreateResult(SessionActionOutcome.unavailable);
    }
  }

  @override
  Future<SessionActionOutcome> markViewed(SessionSummary row) async =>
      SessionActionOutcome.unavailable;

  @override
  SessionTitleSource? get titleSource => null;

  @override
  SessionMoveSource? get moveSource => null;

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    final sessions = _sessionsInstance;
    _sessionsInstance = null;
    if (sessions != null) unawaited(sessions.close());
    _lease?.release();
  }
}
