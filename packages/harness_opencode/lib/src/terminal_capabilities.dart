import 'package:codewalk_core/codewalk_core.dart';

import 'version_policy.dart';

/// Canonical terminal and composer `!` shell-run capabilities for an OpenCode
/// v2 endpoint (#291, v2-plan §6.7).
///
/// Unknown or unsupported versions stay unverified (unavailable).
Map<String, Capability> openCodeTerminalCapabilities(
  String? connectedVersion, {
  bool ptySupported = true,
}) {
  final verified =
      connectedVersion != null &&
      OpenCodeCompatibility.supportsV2(connectedVersion);
  return {
    TerminalCapabilities.pty: Capability(
      support: ptySupported
          ? const OpenValue.known(Support.native)
          : const OpenValue.known(Support.unavailable),
      verified: verified && ptySupported,
      reason: !ptySupported
          ? 'transportUnavailable'
          : verified
          ? null
          : 'unverifiedVersion',
      semantics:
          'OpenCode PTY via one-time ticket WebSocket scoped to '
          'location[directory]',
    ),
    TerminalCapabilities.persistent: Capability(
      support: ptySupported
          ? const OpenValue.known(Support.native)
          : const OpenValue.known(Support.unavailable),
      verified: verified && ptySupported,
      reason: !ptySupported
          ? 'transportUnavailable'
          : verified
          ? null
          : 'unverifiedVersion',
      semantics:
          'server-hosted PTY survives client detach and minimize until '
          'explicitly closed',
    ),
    TerminalCapabilities.userShell: Capability(
      support: const OpenValue.known(Support.native),
      verified: verified,
      reason: verified ? null : 'unverifiedVersion',
      semantics:
          'one-shot composer ! shell command via POST /api/session/:id/shell, '
          'separate from the prompt outbox',
    ),
  };
}
