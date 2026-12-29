import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';

import '../../../shared/sessions/session_actions.dart';
import '../../../shared/sessions/session_catalog_source.dart';
import '../../../shared/sessions/session_history_source.dart';
import '../../../shared/sessions/session_live_source.dart';
import 'host_files.dart';
import 'host_servers.dart';

/// What a failure of the scripts or connection of a harness means to the
/// catalog and history surfaces, which share the same finite vocabulary.
enum HostFailureKind {
  authenticationRequired,
  connection,
  incompatibleResponse,
  unsupportedPlatform,
  unavailable,
  notFound,
  timeout,
  cancelled,
}

SessionLiveFailure hostLiveFailure(HostFailureKind kind) => switch (kind) {
  HostFailureKind.authenticationRequired =>
    SessionLiveFailure.authenticationRequired,
  HostFailureKind.connection => SessionLiveFailure.connection,
  HostFailureKind.incompatibleResponse =>
    SessionLiveFailure.incompatibleResponse,
  HostFailureKind.unsupportedPlatform => SessionLiveFailure.unsupportedPlatform,
  HostFailureKind.unavailable => SessionLiveFailure.unavailable,
  HostFailureKind.notFound => SessionLiveFailure.notFound,
  HostFailureKind.timeout => SessionLiveFailure.timeout,
  HostFailureKind.cancelled => SessionLiveFailure.cancelled,
};

SessionLiveFailure hostLiveRefusal(HostServer server) =>
    server.assessment?.status == EndpointStatus.harnessSignedOut
    ? SessionLiveFailure.harnessSignedOut
    : hostLiveFailure(hostAssessmentFailure(server.assessment?.status));

HostFailureKind hostFailureKind(Object error, HostServer? server) {
  if (error is SessionCatalogException) {
    return switch (error.failure) {
      SessionCatalogFailure.authenticationRequired =>
        HostFailureKind.authenticationRequired,
      SessionCatalogFailure.connection => HostFailureKind.connection,
      SessionCatalogFailure.incompatibleResponse =>
        HostFailureKind.incompatibleResponse,
      SessionCatalogFailure.unsupportedPlatform =>
        HostFailureKind.unsupportedPlatform,
      SessionCatalogFailure.unavailable => HostFailureKind.unavailable,
      SessionCatalogFailure.notFound => HostFailureKind.notFound,
      SessionCatalogFailure.timeout => HostFailureKind.timeout,
      SessionCatalogFailure.cancelled => HostFailureKind.cancelled,
      SessionCatalogFailure.rateLimited ||
      SessionCatalogFailure.invalidCursor => HostFailureKind.unavailable,
    };
  }
  if (error is SessionHistoryException) {
    return switch (error.failure) {
      SessionHistoryFailure.authenticationRequired =>
        HostFailureKind.authenticationRequired,
      SessionHistoryFailure.connection => HostFailureKind.connection,
      SessionHistoryFailure.incompatibleResponse =>
        HostFailureKind.incompatibleResponse,
      SessionHistoryFailure.unsupportedPlatform =>
        HostFailureKind.unsupportedPlatform,
      SessionHistoryFailure.unavailable => HostFailureKind.unavailable,
      SessionHistoryFailure.notFound => HostFailureKind.notFound,
      SessionHistoryFailure.timeout => HostFailureKind.timeout,
      SessionHistoryFailure.cancelled => HostFailureKind.cancelled,
      SessionHistoryFailure.rateLimited ||
      SessionHistoryFailure.invalidCursor ||
      SessionHistoryFailure.sourceChanged => HostFailureKind.unavailable,
    };
  }
  if (error is TimeoutException) return HostFailureKind.timeout;
  if (error is FormatException) {
    return HostFailureKind.incompatibleResponse;
  }
  if (error is SshException) {
    return switch (error.failure) {
      SshFailure.refusedLogin ||
      SshFailure.unknownHostKey ||
      SshFailure.changedHostKey ||
      SshFailure.invalidPrivateKey ||
      SshFailure.passphraseNeeded => HostFailureKind.authenticationRequired,
      SshFailure.unreachable ||
      SshFailure.channelRefused ||
      SshFailure.disconnected => HostFailureKind.connection,
    };
  }
  if (server?.failureOf(error) case final own?) return own;
  if (error is HostPickerException) {
    return switch (error.kind) {
      HostPickerFailure.missing => HostFailureKind.notFound,
      HostPickerFailure.connection => HostFailureKind.connection,
      HostPickerFailure.incompatible => HostFailureKind.incompatibleResponse,
    };
  }
  return HostFailureKind.incompatibleResponse;
}

HostFailureKind hostAssessmentFailure(EndpointStatus? status) =>
    switch (status) {
      EndpointStatus.authenticationRequired ||
      EndpointStatus.credentialUnusable ||
      EndpointStatus.identityUnconfirmed ||
      EndpointStatus.identityChanged ||
      EndpointStatus.harnessSignedOut => HostFailureKind.authenticationRequired,
      EndpointStatus.belowMinimum ||
      EndpointStatus.harnessMissing ||
      EndpointStatus.unrecognized ||
      EndpointStatus.legacyServer => HostFailureKind.incompatibleResponse,
      EndpointStatus.unsupportedPlatform ||
      EndpointStatus.sshUnsupported => HostFailureKind.unsupportedPlatform,
      _ => HostFailureKind.connection,
    };

SessionCatalogException hostCatalogException(Object error, HostServer? server) {
  final kind = hostFailureKind(error, server);
  return SessionCatalogException(switch (kind) {
    HostFailureKind.authenticationRequired =>
      SessionCatalogFailure.authenticationRequired,
    HostFailureKind.connection => SessionCatalogFailure.connection,
    HostFailureKind.incompatibleResponse =>
      SessionCatalogFailure.incompatibleResponse,
    HostFailureKind.unsupportedPlatform =>
      SessionCatalogFailure.unsupportedPlatform,
    HostFailureKind.unavailable => SessionCatalogFailure.unavailable,
    HostFailureKind.notFound => SessionCatalogFailure.notFound,
    HostFailureKind.timeout => SessionCatalogFailure.timeout,
    HostFailureKind.cancelled => SessionCatalogFailure.cancelled,
  });
}

SessionHistoryException hostHistoryException(Object error, HostServer? server) {
  final kind = hostFailureKind(error, server);
  return SessionHistoryException(switch (kind) {
    HostFailureKind.authenticationRequired =>
      SessionHistoryFailure.authenticationRequired,
    HostFailureKind.connection => SessionHistoryFailure.connection,
    HostFailureKind.incompatibleResponse =>
      SessionHistoryFailure.incompatibleResponse,
    HostFailureKind.unsupportedPlatform =>
      SessionHistoryFailure.unsupportedPlatform,
    HostFailureKind.unavailable => SessionHistoryFailure.unavailable,
    HostFailureKind.notFound => SessionHistoryFailure.notFound,
    HostFailureKind.timeout => SessionHistoryFailure.timeout,
    HostFailureKind.cancelled => SessionHistoryFailure.cancelled,
  });
}

/// The failure of a server that is not live yet, without waiting out its
/// reconnect backoff.
SessionCatalogException hostServerUnavailable(HostServer server) {
  if (server.phase == HostServerPhase.closed) {
    return const SessionCatalogException(SessionCatalogFailure.cancelled);
  }
  final kind = hostAssessmentFailure(server.assessment?.status);
  return SessionCatalogException(switch (kind) {
    HostFailureKind.authenticationRequired =>
      SessionCatalogFailure.authenticationRequired,
    HostFailureKind.incompatibleResponse =>
      SessionCatalogFailure.incompatibleResponse,
    HostFailureKind.unsupportedPlatform =>
      SessionCatalogFailure.unsupportedPlatform,
    HostFailureKind.unavailable => SessionCatalogFailure.unavailable,
    _ => SessionCatalogFailure.connection,
  });
}

SessionHistoryException hostServerHistoryUnavailable(HostServer server) {
  if (server.phase == HostServerPhase.closed) {
    return const SessionHistoryException(SessionHistoryFailure.cancelled);
  }
  final kind = hostAssessmentFailure(server.assessment?.status);
  return SessionHistoryException(switch (kind) {
    HostFailureKind.authenticationRequired =>
      SessionHistoryFailure.authenticationRequired,
    HostFailureKind.incompatibleResponse =>
      SessionHistoryFailure.incompatibleResponse,
    HostFailureKind.unsupportedPlatform =>
      SessionHistoryFailure.unsupportedPlatform,
    HostFailureKind.unavailable => SessionHistoryFailure.unavailable,
    _ => SessionHistoryFailure.connection,
  });
}

/// The list action support implied by an observed endpoint assessment, with
/// versionUnverified reserved for a version that was not genuinely observed.
SessionActionReason hostActionRefusal(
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

/// Why a session cannot be created, reusing the action refusal
/// mapping; versionUnverified stays only for an unknown or unrecognized
/// version.
SessionActionReason hostCreationReason(
  EndpointStatus? status,
  SessionLiveFailure failure,
) {
  if (status != null) return hostActionRefusal(status);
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
