import 'package:codewalk_core/codewalk_core.dart';

import '../../../shared/sessions/session_actions.dart';
import 'claude_servers.dart';

/// What the list can do with Claude Code sessions. Mutations (rename, delete)
/// arrive in C10 and "Continue in a copy" needs a detached run, so every
/// action answers unavailable and the list offers none of them yet.
final class ClaudeActionSource implements SessionActionSource {
  ClaudeActionSource(
    EndpointProfile profile,
    EndpointCredential credential, {
    ClaudeServers? servers,
    this.onDeleted,
  }) : harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)) {
    try {
      _lease = (servers ?? ClaudeServers.shared).acquire(profile, credential);
    } on FormatException {
      _lease = null;
    }
  }

  @override
  final HarnessRef harness;
  final void Function(SessionRef session)? onDeleted;
  late final ClaudeLease? _lease;
  bool _closed = false;

  SessionActionSupport _refusal(ClaudeServer server) =>
      SessionActionSupport(switch (server.assessment?.status) {
        EndpointStatus.authenticationRequired ||
        EndpointStatus.credentialUnusable ||
        EndpointStatus.identityUnconfirmed ||
        EndpointStatus.identityChanged ||
        EndpointStatus.harnessSignedOut =>
          SessionActionReason.authenticationRequired,
        EndpointStatus.unsupportedPlatform || EndpointStatus.sshUnsupported =>
          SessionActionReason.unsupportedPlatform,
        _ => SessionActionReason.versionUnverified,
      });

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
      case ClaudeServerPhase.live:
        return const SessionActionSupport(
          SessionActionReason.versionUnverified,
        );
      case ClaudeServerPhase.connecting:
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
        return const SessionActionSupport(
          SessionActionReason.versionUnverified,
        );
      case ClaudeServerPhase.waiting:
      case ClaudeServerPhase.refused:
        return _refusal(server);
      case ClaudeServerPhase.closed:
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
  Future<SessionCreateResult> fork(
    SessionSummary row, {
    ItemId? before,
  }) async => const SessionCreateResult(SessionActionOutcome.unavailable);

  @override
  Future<SessionActionOutcome> markViewed(SessionSummary row) async =>
      SessionActionOutcome.unavailable;

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _lease?.release();
  }
}
