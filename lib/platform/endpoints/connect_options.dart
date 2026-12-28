import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

/// The systems whose app runs harnesses on its own computer (#763), by POSIX
/// scripts and Unix sockets. macOS is ready for it and waits for the app to
/// leave the sandbox (#249): adding it here turns it on.
const _localSystems = {TargetPlatform.linux};

/// Whether this app runs harnesses on its own computer. Elsewhere none is
/// offered, and a saved one is not even looked for.
bool runsHarnessesHere({bool browser = kIsWeb, TargetPlatform? platform}) =>
    !browser && _localSystems.contains(platform ?? defaultTargetPlatform);

/// The harnesses this build offers when adding a server (#504). Concrete
/// harness keys live here, at the platform seam, never in features.
///
/// Each one names what its vendor documents to install and to update it.
HarnessOptions createConnectOptions({
  bool browser = kIsWeb,
  TargetPlatform? platform,
}) {
  final system = platform ?? defaultTargetPlatform;
  final local = runsHarnessesHere(browser: browser, platform: system);
  return HarnessOptions(
    [
      HarnessOption(
        kind: 'opencode',
        displayName: 'OpenCode',
        availability: HarnessAvailability.available,
        methods: {
          if (local) HarnessConnectMethod.local,
          HarnessConnectMethod.pairingLink,
          HarnessConnectMethod.manualPassword,
        },
        pairingCommand: 'opencode pair',
        minimumVersion: '2.0.20',
        installCommand: 'curl -fsSL https://opencode.ai/v2/install | bash',
        updateCommand: 'opencode upgrade',
      ),
      HarnessOption(
        kind: 'codex',
        displayName: 'Codex',
        // Reached over SSH (ADR-072), which a browser cannot open.
        availability: browser
            ? HarnessAvailability.notInBrowser
            : HarnessAvailability.available,
        methods: {
          if (local) HarnessConnectMethod.local,
          HarnessConnectMethod.ssh,
        },
        minimumVersion: '0.166.0',
        installCommand: 'curl -fsSL https://chatgpt.com/codex/install.sh | sh',
        updateCommand: 'curl -fsSL https://chatgpt.com/codex/install.sh | sh',
      ),
      HarnessOption(
        kind: 'claude',
        displayName: 'Claude Code',
        // Reached over SSH (ADR-073), which a browser cannot open.
        availability: browser
            ? HarnessAvailability.notInBrowser
            : HarnessAvailability.available,
        methods: {
          if (local) HarnessConnectMethod.local,
          HarnessConnectMethod.ssh,
        },
        minimumVersion: '2.1.322',
        installCommand: 'curl -fsSL https://claude.ai/install.sh | bash',
        updateCommand: 'claude update',
      ),
      HarnessOption(
        kind: 'antigravity',
        displayName: 'Antigravity',
        // ADR-074 rollback flag: change available back to comingSoon to disable it.
        // Reached over SSH, which a browser cannot open.
        availability: browser
            ? HarnessAvailability.notInBrowser
            : HarnessAvailability.available,
        methods: {
          // Its scripts read /proc, so not on a Mac.
          if (local && system == TargetPlatform.linux)
            HarnessConnectMethod.local,
          HarnessConnectMethod.ssh,
        },
        minimumVersion: '1.6.1',
        installCommand:
            'curl -fsSL https://antigravity.google/cli/install.sh | bash',
        updateCommand: 'agy update',
      ),
    ],
    defaultKind: 'opencode',
    // SSH profiles saved before a harness was chosen are Codex's (ADR-072).
    sshDefaultKind: 'codex',
  );
}
