import 'package:codewalk_core/codewalk_core.dart';

/// The harnesses this build reaches over SSH (ADR-072, ADR-073, ADR-074), and
/// the same way on this computer, without SSH (#763). Routers
/// switch over it exhaustively, so a new one cannot fall into another's
/// adapter unnoticed.
enum SshHarness { codex, claude, antigravity, omp }

/// The harness an SSH server's saved [kind] speaks. Profiles without a kind
/// predate the choice and are Codex's, the first harness reached over SSH;
/// a kind this build does not know (for example from a newer build) reaches
/// none.
SshHarness? sshHarnessOf(String? kind) => switch (kind) {
  'claude' => SshHarness.claude,
  'antigravity' => SshHarness.antigravity,
  'omp' => SshHarness.omp,
  'codex' || null => SshHarness.codex,
  _ => null,
};

/// Whether [profile] is a harness the app runs on the machine itself, over SSH
/// or on this computer, rather than a server it speaks HTTP to: OpenCode on
/// this computer is still one of those.
bool runsOnHost(EndpointProfile profile) =>
    profile.endpoint.scheme == 'ssh' ||
    (profile.isLocal && (profile.harnessKind ?? 'opencode') != 'opencode');
