import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../../shared/sessions/session_catalog_source.dart';
import '../../../shared/sessions/session_history_source.dart';
import '../../../shared/sessions/session_live_source.dart';
import 'claude_files.dart';
import 'claude_servers.dart';

/// What a failure of the Claude Code scripts or connection means to the
/// catalog and history surfaces, which share the same finite vocabulary.
enum ClaudeFailureKind {
  authenticationRequired,
  connection,
  incompatibleResponse,
  unsupportedPlatform,
  unavailable,
  notFound,
  timeout,
  cancelled,
}

SessionLiveFailure claudeLiveFailure(ClaudeFailureKind kind) => switch (kind) {
  ClaudeFailureKind.authenticationRequired =>
    SessionLiveFailure.authenticationRequired,
  ClaudeFailureKind.connection => SessionLiveFailure.connection,
  ClaudeFailureKind.incompatibleResponse =>
    SessionLiveFailure.incompatibleResponse,
  ClaudeFailureKind.unsupportedPlatform =>
    SessionLiveFailure.unsupportedPlatform,
  ClaudeFailureKind.unavailable => SessionLiveFailure.unavailable,
  ClaudeFailureKind.notFound => SessionLiveFailure.notFound,
  ClaudeFailureKind.timeout => SessionLiveFailure.timeout,
  ClaudeFailureKind.cancelled => SessionLiveFailure.cancelled,
};

SessionLiveFailure claudeLiveRefusal(ClaudeServer server) =>
    server.assessment?.status == EndpointStatus.harnessSignedOut
    ? SessionLiveFailure.harnessSignedOut
    : claudeLiveFailure(claudeAssessmentFailure(server.assessment?.status));

ClaudeFailureKind claudeFailureKind(Object error, ClaudeServer? server) {
  if (error is SessionCatalogException) {
    return switch (error.failure) {
      SessionCatalogFailure.authenticationRequired =>
        ClaudeFailureKind.authenticationRequired,
      SessionCatalogFailure.connection => ClaudeFailureKind.connection,
      SessionCatalogFailure.incompatibleResponse =>
        ClaudeFailureKind.incompatibleResponse,
      SessionCatalogFailure.unsupportedPlatform =>
        ClaudeFailureKind.unsupportedPlatform,
      SessionCatalogFailure.unavailable => ClaudeFailureKind.unavailable,
      SessionCatalogFailure.notFound => ClaudeFailureKind.notFound,
      SessionCatalogFailure.timeout => ClaudeFailureKind.timeout,
      SessionCatalogFailure.cancelled => ClaudeFailureKind.cancelled,
      SessionCatalogFailure.rateLimited ||
      SessionCatalogFailure.invalidCursor => ClaudeFailureKind.unavailable,
    };
  }
  if (error is SessionHistoryException) {
    return switch (error.failure) {
      SessionHistoryFailure.authenticationRequired =>
        ClaudeFailureKind.authenticationRequired,
      SessionHistoryFailure.connection => ClaudeFailureKind.connection,
      SessionHistoryFailure.incompatibleResponse =>
        ClaudeFailureKind.incompatibleResponse,
      SessionHistoryFailure.unsupportedPlatform =>
        ClaudeFailureKind.unsupportedPlatform,
      SessionHistoryFailure.unavailable => ClaudeFailureKind.unavailable,
      SessionHistoryFailure.notFound => ClaudeFailureKind.notFound,
      SessionHistoryFailure.timeout => ClaudeFailureKind.timeout,
      SessionHistoryFailure.cancelled => ClaudeFailureKind.cancelled,
      SessionHistoryFailure.rateLimited ||
      SessionHistoryFailure.invalidCursor ||
      SessionHistoryFailure.sourceChanged => ClaudeFailureKind.unavailable,
    };
  }
  if (error is TimeoutException) return ClaudeFailureKind.timeout;
  if (error is FormatException) return ClaudeFailureKind.incompatibleResponse;
  if (error is SshException) {
    return switch (error.failure) {
      SshFailure.refusedLogin ||
      SshFailure.unknownHostKey ||
      SshFailure.changedHostKey ||
      SshFailure.invalidPrivateKey ||
      SshFailure.passphraseNeeded => ClaudeFailureKind.authenticationRequired,
      SshFailure.unreachable ||
      SshFailure.channelRefused ||
      SshFailure.disconnected => ClaudeFailureKind.connection,
    };
  }
  if (error is ClaudeTranscriptException) {
    if (error.exitCode == 4) return ClaudeFailureKind.notFound;
    if (error.exitCode == 64) return ClaudeFailureKind.incompatibleResponse;
    return ClaudeFailureKind.unavailable;
  }
  if (error is ClaudeRunException) {
    if (server == null) return ClaudeFailureKind.connection;
    if (server.phase != ClaudeServerPhase.live) {
      return claudeAssessmentFailure(server.assessment?.status);
    }
    return ClaudeFailureKind.unavailable;
  }
  if (error is ClaudeFileException) {
    return switch (error.kind) {
      ClaudeFileFailure.missing => ClaudeFailureKind.notFound,
      ClaudeFileFailure.connection => ClaudeFailureKind.connection,
      ClaudeFileFailure.incompatible => ClaudeFailureKind.incompatibleResponse,
    };
  }
  return ClaudeFailureKind.incompatibleResponse;
}

ClaudeFailureKind claudeAssessmentFailure(EndpointStatus? status) =>
    switch (status) {
      EndpointStatus.authenticationRequired ||
      EndpointStatus.credentialUnusable ||
      EndpointStatus.identityUnconfirmed ||
      EndpointStatus.identityChanged ||
      EndpointStatus.harnessSignedOut =>
        ClaudeFailureKind.authenticationRequired,
      EndpointStatus.belowMinimum ||
      EndpointStatus.harnessMissing ||
      EndpointStatus.unrecognized ||
      EndpointStatus.legacyServer => ClaudeFailureKind.incompatibleResponse,
      EndpointStatus.unsupportedPlatform ||
      EndpointStatus.sshUnsupported => ClaudeFailureKind.unsupportedPlatform,
      _ => ClaudeFailureKind.connection,
    };

SessionCatalogException claudeCatalogException(
  Object error,
  ClaudeServer? server,
) {
  final kind = claudeFailureKind(error, server);
  return SessionCatalogException(switch (kind) {
    ClaudeFailureKind.authenticationRequired =>
      SessionCatalogFailure.authenticationRequired,
    ClaudeFailureKind.connection => SessionCatalogFailure.connection,
    ClaudeFailureKind.incompatibleResponse =>
      SessionCatalogFailure.incompatibleResponse,
    ClaudeFailureKind.unsupportedPlatform =>
      SessionCatalogFailure.unsupportedPlatform,
    ClaudeFailureKind.unavailable => SessionCatalogFailure.unavailable,
    ClaudeFailureKind.notFound => SessionCatalogFailure.notFound,
    ClaudeFailureKind.timeout => SessionCatalogFailure.timeout,
    ClaudeFailureKind.cancelled => SessionCatalogFailure.cancelled,
  });
}

SessionHistoryException claudeHistoryException(
  Object error,
  ClaudeServer? server,
) {
  final kind = claudeFailureKind(error, server);
  return SessionHistoryException(switch (kind) {
    ClaudeFailureKind.authenticationRequired =>
      SessionHistoryFailure.authenticationRequired,
    ClaudeFailureKind.connection => SessionHistoryFailure.connection,
    ClaudeFailureKind.incompatibleResponse =>
      SessionHistoryFailure.incompatibleResponse,
    ClaudeFailureKind.unsupportedPlatform =>
      SessionHistoryFailure.unsupportedPlatform,
    ClaudeFailureKind.unavailable => SessionHistoryFailure.unavailable,
    ClaudeFailureKind.notFound => SessionHistoryFailure.notFound,
    ClaudeFailureKind.timeout => SessionHistoryFailure.timeout,
    ClaudeFailureKind.cancelled => SessionHistoryFailure.cancelled,
  });
}

/// The failure of a server that is not live yet, without waiting out its
/// reconnect backoff.
SessionCatalogException claudeServerUnavailable(ClaudeServer server) {
  if (server.phase == ClaudeServerPhase.closed) {
    return const SessionCatalogException(SessionCatalogFailure.cancelled);
  }
  final kind = claudeAssessmentFailure(server.assessment?.status);
  return SessionCatalogException(switch (kind) {
    ClaudeFailureKind.authenticationRequired =>
      SessionCatalogFailure.authenticationRequired,
    ClaudeFailureKind.incompatibleResponse =>
      SessionCatalogFailure.incompatibleResponse,
    ClaudeFailureKind.unsupportedPlatform =>
      SessionCatalogFailure.unsupportedPlatform,
    ClaudeFailureKind.unavailable => SessionCatalogFailure.unavailable,
    _ => SessionCatalogFailure.connection,
  });
}

SessionHistoryException claudeServerHistoryUnavailable(ClaudeServer server) {
  if (server.phase == ClaudeServerPhase.closed) {
    return const SessionHistoryException(SessionHistoryFailure.cancelled);
  }
  final kind = claudeAssessmentFailure(server.assessment?.status);
  return SessionHistoryException(switch (kind) {
    ClaudeFailureKind.authenticationRequired =>
      SessionHistoryFailure.authenticationRequired,
    ClaudeFailureKind.incompatibleResponse =>
      SessionHistoryFailure.incompatibleResponse,
    ClaudeFailureKind.unsupportedPlatform =>
      SessionHistoryFailure.unsupportedPlatform,
    ClaudeFailureKind.unavailable => SessionHistoryFailure.unavailable,
    _ => SessionHistoryFailure.connection,
  });
}

/// The canonical version of the live server, for the projector's provenance.
String claudeVersion(ClaudeServer server) {
  final known = server.assessment?.version;
  if (known != null && known.trim().isNotEmpty) return known;
  final raw = server.probe?.version ?? '';
  final first = raw.trim().split(RegExp(r'\s+')).first;
  return first.isEmpty ? 'unreported' : first;
}

/// The config directory the probe found, where transcripts live under
/// `projects/`. It must be absolute, as the transcript scripts require.
String claudeConfigRoot(ClaudeServer server) {
  final root = server.probe?.configRoot ?? '';
  if (!claudeIsAbsolute(root)) {
    throw const FormatException('Claude Code config root is not absolute');
  }
  return root;
}
