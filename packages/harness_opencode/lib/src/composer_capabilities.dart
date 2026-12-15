import 'package:codewalk_core/codewalk_core.dart';

import 'version_policy.dart';

/// Canonical composer command, skill, and structured `@` mention capabilities
/// for an OpenCode v2 endpoint (#292, v2-plan §6.7).
///
/// Unknown or unsupported versions stay unverified (unavailable).
Map<String, Capability> openCodeComposerCapabilities(String? connectedVersion) {
  final verified =
      connectedVersion != null &&
      OpenCodeCompatibility.supportsV2(connectedVersion);
  Capability native(String semantics) => Capability(
    support: const OpenValue.known(Support.native),
    verified: verified,
    reason: verified ? null : 'unverifiedVersion',
    semantics: semantics,
  );
  return {
    ComposerCapabilities.commands: native(
      'OpenCode slash commands via GET /api/command and one-shot '
      'POST /api/session/:id/command',
    ),
    ComposerCapabilities.skills: native(
      'OpenCode skills via GET /api/skill and structured skills[] prompt input',
    ),
    ComposerCapabilities.mentionFiles: native(
      'OpenCode project file mentions via GET /api/fs/find and file:// URI '
      'files[] prompt input',
    ),
    ComposerCapabilities.mentionAgents: native(
      'OpenCode subagent mentions via GET /api/agent and agents[] prompt input',
    ),
    ComposerCapabilities.sideQuestion: native(
      'OpenCode side questions via POST /api/session/:id/generate {prompt}, '
      'answered once and kept out of the session history (#617)',
    ),
  };
}
