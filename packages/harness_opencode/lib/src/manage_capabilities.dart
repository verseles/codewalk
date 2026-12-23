import 'package:codewalk_core/codewalk_core.dart';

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
  };
}
