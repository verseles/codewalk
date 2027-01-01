import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

/// The systems whose app runs harnesses on its own computer (#763, #249).
/// Most need POSIX scripts, so Windows has only OpenCode and Codex, which have
/// a service of their own there; Antigravity stays Linux-only because its
/// scripts read `/proc`.
const _localSystems = {
  TargetPlatform.linux,
  TargetPlatform.macOS,
  TargetPlatform.windows,
};

/// Whether this app runs harnesses on its own computer. Elsewhere none is
/// offered, and a saved one is not even looked for.
bool runsHarnessesHere({bool browser = kIsWeb, TargetPlatform? platform}) =>
    !browser && _localSystems.contains(platform ?? defaultTargetPlatform);

/// Whether [harnessKind] may run locally on this system (#763, #249).
bool isLocalHarnessAllowed(
  String? harnessKind, {
  bool browser = kIsWeb,
  TargetPlatform? platform,
}) {
  if (!runsHarnessesHere(browser: browser, platform: platform)) return false;
  final option = createConnectOptions(
    browser: browser,
    platform: platform,
  ).resolve(harnessKind);
  return option?.methods.contains(HarnessConnectMethod.local) ?? false;
}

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
  final windows = !browser && system == TargetPlatform.windows;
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
        // Its missing program is only noticed on this computer.
        installCommand: windows
            ? 'winget install --id Anomaly.OpenCode --exact'
            : 'curl -fsSL https://opencode.ai/v2/install | bash',
        updateCommand: 'opencode upgrade',
        setupHelpUrl: 'https://opencode.ai/v2/docs/',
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
        // The package that OpenAI's own release publishes to WinGet.
        localInstallCommand: windows
            ? 'winget install --id OpenAI.Codex --exact'
            : null,
        localUpdateCommand: windows
            ? 'winget upgrade --id OpenAI.Codex --exact'
            : null,
        setupHelpUrl: 'https://learn.chatgpt.com/docs/codex/cli',
      ),
      HarnessOption(
        kind: 'claude',
        displayName: 'Claude Code',
        // Reached over SSH (ADR-073), which a browser cannot open.
        availability: browser
            ? HarnessAvailability.notInBrowser
            : HarnessAvailability.available,
        methods: {
          if (local && !windows) HarnessConnectMethod.local,
          HarnessConnectMethod.ssh,
        },
        minimumVersion: '2.1.322',
        installCommand: 'curl -fsSL https://claude.ai/install.sh | bash',
        updateCommand: 'claude update',
        loginCommand: 'claude auth login',
        runsProjectHooks: true,
        setupHelpUrl: 'https://code.claude.com/docs/en/setup',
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
        loginCommand: 'agy login',
        runsProjectHooks: true,
        setupHelpUrl: 'https://antigravity.google/docs/getting-started/',
      ),
      HarnessOption(
        kind: 'omp',
        displayName: 'OMP',
        // Reached over SSH, which a browser cannot open.
        availability: browser
            ? HarnessAvailability.notInBrowser
            : HarnessAvailability.available,
        methods: {
          // Local run scripts follow Linux shell/lease checks, like Antigravity.
          if (local && system == TargetPlatform.linux)
            HarnessConnectMethod.local,
          HarnessConnectMethod.ssh,
        },
        minimumVersion: '19.8.15',
        installCommand: 'curl -fsSL https://omp.sh/install | sh',
        updateCommand: 'omp update',
        setupHelpUrl: 'https://github.com/can1357/oh-my-pi#readme',
      ),
    ],
    defaultKind: 'opencode',
    // SSH profiles saved before a harness was chosen are Codex's (ADR-072).
    sshDefaultKind: 'codex',
  );
}
