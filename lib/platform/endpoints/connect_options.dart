import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

/// The harnesses this build offers when adding a server (#504). Concrete
/// harness keys live here, at the platform seam, never in features.
HarnessOptions createConnectOptions({bool browser = kIsWeb}) => HarnessOptions(
  [
    const HarnessOption(
      kind: 'opencode',
      displayName: 'OpenCode',
      availability: HarnessAvailability.available,
      methods: {
        HarnessConnectMethod.pairingLink,
        HarnessConnectMethod.manualPassword,
      },
      pairingCommand: 'opencode pair',
    ),
    HarnessOption(
      kind: 'codex',
      displayName: 'Codex',
      // Reached over SSH (ADR-072), which a browser cannot open.
      availability: browser
          ? HarnessAvailability.notInBrowser
          : HarnessAvailability.available,
      methods: const {HarnessConnectMethod.ssh},
    ),
    HarnessOption(
      kind: 'claude',
      displayName: 'Claude Code',
      // Reached over SSH (ADR-073), which a browser cannot open.
      availability: browser
          ? HarnessAvailability.notInBrowser
          : HarnessAvailability.available,
      methods: const {HarnessConnectMethod.ssh},
    ),
    HarnessOption(
      kind: 'antigravity',
      displayName: 'Antigravity',
      // ADR-074 rollback flag: change available back to comingSoon to disable it.
      // Reached over SSH, which a browser cannot open.
      availability: browser
          ? HarnessAvailability.notInBrowser
          : HarnessAvailability.available,
      methods: const {HarnessConnectMethod.ssh},
    ),
  ],
  defaultKind: 'opencode',
  // SSH profiles saved before a harness was chosen are Codex's (ADR-072).
  sshDefaultKind: 'codex',
);
