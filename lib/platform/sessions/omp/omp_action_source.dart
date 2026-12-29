import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_omp/harness_omp.dart';

import '../../../shared/l10n/l10n_bridge.dart';
import '../../../shared/sessions/session_actions.dart';
import '../../../shared/sessions/session_title.dart';
import '../host/host_failures.dart';
import '../host/host_servers.dart';
import 'omp_servers.dart';

/// List actions for OMP sessions: continue in a copy (`--fork` on first send).
/// Rename and delete are unavailable (#761).
final class OmpActionSource implements SessionActionSource {
  OmpActionSource(
    EndpointProfile profile,
    EndpointCredential credential, {
    OmpServers? servers,
    this.onDeleted,
    L10nBridge? localizations,
  }) : harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)),
       _l10n = localizations ?? L10nBridge() {
    try {
      _lease = (servers ?? OmpServers.shared).acquire(profile, credential);
    } on FormatException {
      _lease = null;
    }
  }

  @override
  final HarnessRef harness;
  final void Function(SessionRef session)? onDeleted;
  final L10nBridge _l10n;
  late final OmpLease? _lease;
  bool _closed = false;

  @override
  Map<String, Capability> get actionCapabilities => const {};

  SessionActionSupport _refusal(OmpServer server) =>
      SessionActionSupport(hostActionRefusal(server.assessment?.status));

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
      case HostServerPhase.live:
        return server.assessment?.canUse == true
            ? const SessionActionSupport(SessionActionReason.none)
            : _refusal(server);
      case HostServerPhase.connecting:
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
        return server.assessment?.canUse == true && server.ompPath != null
            ? const SessionActionSupport(SessionActionReason.none)
            : _refusal(server);
      case HostServerPhase.waiting:
      case HostServerPhase.refused:
        return _refusal(server);
      case HostServerPhase.closed:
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
    final lease = _lease;
    if (lease == null || _closed) {
      return const SessionCreateResult(SessionActionOutcome.unavailable);
    }
    final server = lease.server;
    try {
      await server.ready();
    } on Object {
      return const SessionCreateResult(SessionActionOutcome.unavailable);
    }
    if (_closed || server.phase != HostServerPhase.live) {
      return const SessionCreateResult(SessionActionOutcome.unavailable);
    }
    final path = server.ompPath;
    final directory =
        row.info.project?.canonicalDirectory ??
        server.data.listed(row.info.ref.nativeId)?.directory;
    if (path == null || directory == null || !directory.startsWith('/')) {
      return const SessionCreateResult(SessionActionOutcome.unavailable);
    }
    try {
      final newId = ompNewSessionId();
      await server.runs.own(
        path,
        newId,
        directory,
        sourceSession: row.info.ref.nativeId,
      );
      final ref = SessionRef(harness.host, harness.harness, newId);
      final now = DateTime.now();
      final base = row.info.title.trim();
      final seed = base.isEmpty ? _l10n.current.sessionExportUntitled : base;
      server.data.created[newId] = SessionSummary(
        info: SessionInfo(
          ref: ref,
          title: _l10n.current.sessionCopyTitle(seed),
          project: ProjectRef(harness.host, directory),
          ownership: OwnershipInfo.known(
            OwnershipKind.hostOwned,
            proof: OwnershipProof(source: 'omp-owned', observedAt: now),
          ),
        ),
        updatedAt: now,
        createdAt: now,
      );
      server.data.changed();
      return SessionCreateResult(SessionActionOutcome.accepted, ref);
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
    _lease?.release();
  }
}
