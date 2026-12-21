import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

import '../../../shared/sessions/session_catalog_source.dart';
import '../../../shared/sessions/session_history_source.dart';
import '../../../shared/sessions/session_live_source.dart';
import 'antigravity_files.dart';
import 'antigravity_servers.dart';

/// What a failure of the Antigravity scripts or connection means to the
/// catalog and history surfaces, which share the same finite vocabulary.
enum AntigravityFailureKind {
  authenticationRequired,
  connection,
  incompatibleResponse,
  unsupportedPlatform,
  unavailable,
  notFound,
  timeout,
  cancelled,
}

SessionLiveFailure antigravityLiveFailure(AntigravityFailureKind kind) =>
    switch (kind) {
      AntigravityFailureKind.authenticationRequired =>
        SessionLiveFailure.authenticationRequired,
      AntigravityFailureKind.connection => SessionLiveFailure.connection,
      AntigravityFailureKind.incompatibleResponse =>
        SessionLiveFailure.incompatibleResponse,
      AntigravityFailureKind.unsupportedPlatform =>
        SessionLiveFailure.unsupportedPlatform,
      AntigravityFailureKind.unavailable => SessionLiveFailure.unavailable,
      AntigravityFailureKind.notFound => SessionLiveFailure.notFound,
      AntigravityFailureKind.timeout => SessionLiveFailure.timeout,
      AntigravityFailureKind.cancelled => SessionLiveFailure.cancelled,
    };

SessionLiveFailure antigravityLiveRefusal(AntigravityServer server) =>
    server.assessment?.status == EndpointStatus.harnessSignedOut
    ? SessionLiveFailure.harnessSignedOut
    : antigravityLiveFailure(
        antigravityAssessmentFailure(server.assessment?.status),
      );

AntigravityFailureKind antigravityFailureKind(
  Object error,
  AntigravityServer? server,
) {
  if (error is SessionCatalogException) {
    return switch (error.failure) {
      SessionCatalogFailure.authenticationRequired =>
        AntigravityFailureKind.authenticationRequired,
      SessionCatalogFailure.connection => AntigravityFailureKind.connection,
      SessionCatalogFailure.incompatibleResponse =>
        AntigravityFailureKind.incompatibleResponse,
      SessionCatalogFailure.unsupportedPlatform =>
        AntigravityFailureKind.unsupportedPlatform,
      SessionCatalogFailure.unavailable => AntigravityFailureKind.unavailable,
      SessionCatalogFailure.notFound => AntigravityFailureKind.notFound,
      SessionCatalogFailure.timeout => AntigravityFailureKind.timeout,
      SessionCatalogFailure.cancelled => AntigravityFailureKind.cancelled,
      SessionCatalogFailure.rateLimited ||
      SessionCatalogFailure.invalidCursor => AntigravityFailureKind.unavailable,
    };
  }
  if (error is SessionHistoryException) {
    return switch (error.failure) {
      SessionHistoryFailure.authenticationRequired =>
        AntigravityFailureKind.authenticationRequired,
      SessionHistoryFailure.connection => AntigravityFailureKind.connection,
      SessionHistoryFailure.incompatibleResponse =>
        AntigravityFailureKind.incompatibleResponse,
      SessionHistoryFailure.unsupportedPlatform =>
        AntigravityFailureKind.unsupportedPlatform,
      SessionHistoryFailure.unavailable => AntigravityFailureKind.unavailable,
      SessionHistoryFailure.notFound => AntigravityFailureKind.notFound,
      SessionHistoryFailure.timeout => AntigravityFailureKind.timeout,
      SessionHistoryFailure.cancelled => AntigravityFailureKind.cancelled,
      SessionHistoryFailure.rateLimited ||
      SessionHistoryFailure.invalidCursor ||
      SessionHistoryFailure.sourceChanged => AntigravityFailureKind.unavailable,
    };
  }
  if (error is TimeoutException) return AntigravityFailureKind.timeout;
  if (error is FormatException) {
    return AntigravityFailureKind.incompatibleResponse;
  }
  if (error is SshException) {
    return switch (error.failure) {
      SshFailure.refusedLogin ||
      SshFailure.unknownHostKey ||
      SshFailure.changedHostKey ||
      SshFailure.invalidPrivateKey ||
      SshFailure.passphraseNeeded =>
        AntigravityFailureKind.authenticationRequired,
      SshFailure.unreachable ||
      SshFailure.channelRefused ||
      SshFailure.disconnected => AntigravityFailureKind.connection,
    };
  }
  if (error is AntigravityRunException) {
    if (error.exitCode == AcpError.authenticationRequired) {
      return AntigravityFailureKind.authenticationRequired;
    }
    if (error.exitCode == AcpError.sessionNotFound) {
      return AntigravityFailureKind.notFound;
    }
    if (error.exitCode == 124) return AntigravityFailureKind.timeout;
    if (error.exitCode == 64) {
      return AntigravityFailureKind.incompatibleResponse;
    }
    if (server != null && server.phase != AntigravityServerPhase.live) {
      return antigravityAssessmentFailure(server.assessment?.status);
    }
    return AntigravityFailureKind.unavailable;
  }
  if (error is AntigravityFileException) {
    return switch (error.kind) {
      AntigravityFileFailure.missing => AntigravityFailureKind.notFound,
      AntigravityFileFailure.connection => AntigravityFailureKind.connection,
      AntigravityFileFailure.incompatible =>
        AntigravityFailureKind.incompatibleResponse,
    };
  }
  return AntigravityFailureKind.incompatibleResponse;
}

AntigravityFailureKind antigravityAssessmentFailure(EndpointStatus? status) =>
    switch (status) {
      EndpointStatus.authenticationRequired ||
      EndpointStatus.credentialUnusable ||
      EndpointStatus.identityUnconfirmed ||
      EndpointStatus.identityChanged ||
      EndpointStatus.harnessSignedOut =>
        AntigravityFailureKind.authenticationRequired,
      EndpointStatus.belowMinimum ||
      EndpointStatus.harnessMissing ||
      EndpointStatus.unrecognized ||
      EndpointStatus.legacyServer =>
        AntigravityFailureKind.incompatibleResponse,
      EndpointStatus.unsupportedPlatform || EndpointStatus.sshUnsupported =>
        AntigravityFailureKind.unsupportedPlatform,
      _ => AntigravityFailureKind.connection,
    };

SessionCatalogException antigravityCatalogException(
  Object error,
  AntigravityServer? server,
) {
  final kind = antigravityFailureKind(error, server);
  return SessionCatalogException(switch (kind) {
    AntigravityFailureKind.authenticationRequired =>
      SessionCatalogFailure.authenticationRequired,
    AntigravityFailureKind.connection => SessionCatalogFailure.connection,
    AntigravityFailureKind.incompatibleResponse =>
      SessionCatalogFailure.incompatibleResponse,
    AntigravityFailureKind.unsupportedPlatform =>
      SessionCatalogFailure.unsupportedPlatform,
    AntigravityFailureKind.unavailable => SessionCatalogFailure.unavailable,
    AntigravityFailureKind.notFound => SessionCatalogFailure.notFound,
    AntigravityFailureKind.timeout => SessionCatalogFailure.timeout,
    AntigravityFailureKind.cancelled => SessionCatalogFailure.cancelled,
  });
}

SessionHistoryException antigravityHistoryException(
  Object error,
  AntigravityServer? server,
) {
  final kind = antigravityFailureKind(error, server);
  return SessionHistoryException(switch (kind) {
    AntigravityFailureKind.authenticationRequired =>
      SessionHistoryFailure.authenticationRequired,
    AntigravityFailureKind.connection => SessionHistoryFailure.connection,
    AntigravityFailureKind.incompatibleResponse =>
      SessionHistoryFailure.incompatibleResponse,
    AntigravityFailureKind.unsupportedPlatform =>
      SessionHistoryFailure.unsupportedPlatform,
    AntigravityFailureKind.unavailable => SessionHistoryFailure.unavailable,
    AntigravityFailureKind.notFound => SessionHistoryFailure.notFound,
    AntigravityFailureKind.timeout => SessionHistoryFailure.timeout,
    AntigravityFailureKind.cancelled => SessionHistoryFailure.cancelled,
  });
}

/// The failure of a server that is not live yet, without waiting out its
/// reconnect backoff.
SessionCatalogException antigravityServerUnavailable(AntigravityServer server) {
  if (server.phase == AntigravityServerPhase.closed) {
    return const SessionCatalogException(SessionCatalogFailure.cancelled);
  }
  final kind = antigravityAssessmentFailure(server.assessment?.status);
  return SessionCatalogException(switch (kind) {
    AntigravityFailureKind.authenticationRequired =>
      SessionCatalogFailure.authenticationRequired,
    AntigravityFailureKind.incompatibleResponse =>
      SessionCatalogFailure.incompatibleResponse,
    AntigravityFailureKind.unsupportedPlatform =>
      SessionCatalogFailure.unsupportedPlatform,
    AntigravityFailureKind.unavailable => SessionCatalogFailure.unavailable,
    _ => SessionCatalogFailure.connection,
  });
}

SessionHistoryException antigravityServerHistoryUnavailable(
  AntigravityServer server,
) {
  if (server.phase == AntigravityServerPhase.closed) {
    return const SessionHistoryException(SessionHistoryFailure.cancelled);
  }
  final kind = antigravityAssessmentFailure(server.assessment?.status);
  return SessionHistoryException(switch (kind) {
    AntigravityFailureKind.authenticationRequired =>
      SessionHistoryFailure.authenticationRequired,
    AntigravityFailureKind.incompatibleResponse =>
      SessionHistoryFailure.incompatibleResponse,
    AntigravityFailureKind.unsupportedPlatform =>
      SessionHistoryFailure.unsupportedPlatform,
    AntigravityFailureKind.unavailable => SessionHistoryFailure.unavailable,
    _ => SessionHistoryFailure.connection,
  });
}

/// The canonical version of the live server, for the projector's provenance.
String antigravityVersion(AntigravityServer server) {
  final known = server.assessment?.version;
  if (known != null && known.trim().isNotEmpty) return known;
  final raw = server.probe?.version ?? '';
  final first = raw.trim().split(RegExp(r'\s+')).first;
  return first.isEmpty ? 'unreported' : first;
}

/// The server's CodeWalk state root, as the probe reported it. It must be
/// absolute; project files hide it when it exists.
String antigravityConfigRoot(AntigravityServer server) {
  final root = server.probe?.stateRoot ?? '';
  if (!root.startsWith('/')) {
    throw const FormatException('Antigravity state root is not absolute');
  }
  return root;
}
