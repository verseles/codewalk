/// The harnesses this build reaches over SSH (ADR-072, ADR-073, ADR-074). Routers
/// switch over it exhaustively, so a new one cannot fall into another's
/// adapter unnoticed.
enum SshHarness { codex, claude, antigravity }

/// The harness an SSH server's saved [kind] speaks. Profiles without a kind
/// predate the choice and are Codex's, the first harness reached over SSH;
/// a kind this build does not know (for example from a newer build) reaches
/// none.
SshHarness? sshHarnessOf(String? kind) => switch (kind) {
  'claude' => SshHarness.claude,
  'antigravity' => SshHarness.antigravity,
  'codex' || null => SshHarness.codex,
  _ => null,
};
