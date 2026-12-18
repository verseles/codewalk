import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

/// Claude Code's server option is enabled in C12; tests override it.
const claudeCodeReady = false;

/// The harnesses this build offers when adding a server (#504). Concrete
/// harness keys live here, at the platform seam, never in features.
HarnessOptions createConnectOptions({
  bool browser = kIsWeb,
  bool claudeReady = claudeCodeReady,
}) => HarnessOptions([
  const HarnessOption(
    kind: 'opencode',
    displayName: 'OpenCode',
    availability: HarnessAvailability.available,
    methods: {
      HarnessConnectMethod.pairingLink,
      HarnessConnectMethod.manualPassword,
    },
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
        : (claudeReady
              ? HarnessAvailability.available
              : HarnessAvailability.comingSoon),
    methods: const {HarnessConnectMethod.ssh},
  ),
], defaultKind: 'opencode');
