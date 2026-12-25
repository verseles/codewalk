import 'package:codewalk_core/codewalk_core.dart';
import 'package:pub_semver/pub_semver.dart';

import 'version_policy.dart';

/// What an OpenCode server of [connectedVersion] lets a person manage outside
/// a conversation. Only the version decides: no route is found out by trying
/// it, and an unknown version has none.
Map<String, Capability> openCodeManageCapabilities(String? connectedVersion) {
  final verified =
      connectedVersion != null &&
      OpenCodeCompatibility.supportsV2(connectedVersion);
  return {
    ManageCapabilities.savedApprovals: Capability(
      support: const OpenValue.known(Support.native),
      verified: verified,
      reason: verified ? null : 'unverifiedVersion',
      semantics: 'GET and DELETE /api/permission/saved, by project',
    ),
    ManageCapabilities.mcp: _since(
      connectedVersion,
      OpenCodeCompatibility.minimum,
      'GET /api/mcp and /api/integration; connecting is experimental and lasts '
      'until the server restarts; a sign-in stays on the server (ADR-078)',
    ),
    ManageCapabilities.mcpEvents: _since(
      connectedVersion,
      OpenCodeCompatibility.minimum,
      'mcp.status.changed',
    ),
    ManageCapabilities.automations: _since(
      connectedVersion,
      _automations,
      'experimental /api/experimental/automation, of the whole server',
    ),
  };
}

/// The routes exist since 2.3.1, behind an opt-in; from here on they are on
/// unless the configuration turns them off.
final _automations = Version(2, 4, 0);
final _automationRun = Version(2, 4, 5);

/// Whether an automation of [connectedVersion] can be started on request.
bool openCodeRunsAutomationsNow(String? connectedVersion) =>
    _reaches(connectedVersion, _automationRun);

bool _reaches(String? connectedVersion, Version minimum) =>
    connectedVersion != null &&
    OpenCodeCompatibility.supportsV2(connectedVersion) &&
    OpenCodeCompatibility.parse(connectedVersion)! >= minimum;

Capability _since(String? connectedVersion, Version minimum, String semantics) {
  final verified = _reaches(connectedVersion, minimum);
  return Capability(
    support: const OpenValue.known(Support.experimental),
    verified: verified,
    reason: verified ? null : 'unverifiedVersion',
    semantics: semantics,
  );
}
