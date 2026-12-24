import 'package:codewalk_core/codewalk_core.dart';

import 'version_policy.dart';

/// OpenCode v2 canonical file capabilities: copies streamed over
/// `GET /api/fs/read/*` (#692), guarded experimental writes (#290, ADR-067) and
/// the project's changes over `GET /api/vcs/*` (#694).
///
/// Writes are advertised as experimental for supported OpenCode v2 server versions.
/// Upstream `POST /api/experimental/fs/write` is not server-confined; the
/// client enforces lexical checks, a confined `GET /api/fs/read/*` pre-check,
/// binding/lease checks, and lexical validation of the returned resolved path
/// without claiming server-side physical symlink/TOCTOU confinement.
Map<String, Capability> openCodeFileCapabilities(String? connectedVersion) {
  final verified =
      connectedVersion != null &&
      OpenCodeCompatibility.supportsV2(connectedVersion);
  return {
    FileCapabilities.export: Capability(
      support: const OpenValue.known(Support.native),
      verified: verified,
      reason: verified ? null : 'unverifiedVersion',
    ),
    ChangeCapabilities.read: Capability(
      support: const OpenValue.known(Support.native),
      verified: verified,
      reason: verified ? null : 'unverifiedVersion',
    ),
    FileCapabilities.write: Capability(
      support: const OpenValue.known(Support.experimental),
      verified: verified,
      reason: verified ? null : 'unverifiedVersion',
      semantics:
          'experimental POST /api/experimental/fs/write guarded by lexical checks '
          'and confined GET /api/fs/read pre-check; no server physical '
          'symlink/TOCTOU confinement (ADR-067)',
    ),
  };
}

/// The files the agent's work produced (#695): pictures come inside a tool's
/// result, and the notice of a generation names what it saved.
Map<String, Capability> openCodeMediaCapabilities(String? connectedVersion) {
  final verified =
      connectedVersion != null &&
      OpenCodeCompatibility.supportsV2(connectedVersion);
  return {
    MediaCapabilities.output: Capability(
      support: const OpenValue.known(Support.native),
      verified: verified,
      reason: verified ? null : 'unverifiedVersion',
    ),
  };
}
