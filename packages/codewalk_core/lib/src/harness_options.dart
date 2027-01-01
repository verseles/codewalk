import 'endpoints.dart';
import 'ssh_access.dart';

/// Whether a harness can be chosen when adding a server.
enum HarnessAvailability {
  available,
  comingSoon,

  /// The installed app offers it; this browser cannot reach it.
  notInBrowser,
}

/// The ways a harness lets a server be added.
enum HarnessConnectMethod {
  /// On the computer the app runs on, with no address or sign-in.
  local,
  pairingLink,
  manualPassword,

  /// An address, a user, and a password or private key, with the server's
  /// identity confirmed by the user ([SshAccess]).
  ssh,
}

/// One harness the add-server flow can offer (#504). Widgets read its
/// availability and methods, never its kind, to decide what to show.
final class HarnessOption {
  const HarnessOption({
    required this.kind,
    required this.displayName,
    required this.availability,
    this.methods = const {},
    this.pairingCommand,
    this.minimumVersion,
    this.installCommand,
    this.updateCommand,
    this.localInstallCommand,
    this.localUpdateCommand,
    this.loginCommand,
    this.setupHelpUrl,
    this.runsProjectHooks = false,
  });

  /// The key stored in [EndpointProfile.harnessKind].
  final String kind;

  /// The product name, shown as is in every language.
  final String displayName;
  final HarnessAvailability availability;
  final Set<HarnessConnectMethod> methods;

  /// What the user runs on the server to get a pairing link and its QR code;
  /// null when there is no such command to name.
  final String? pairingCommand;

  /// The oldest version this build works with.
  final String? minimumVersion;

  /// What the vendor documents to install it in a terminal of the machine it
  /// runs on, and to update it; null when there is no such command to name.
  final String? installCommand;
  final String? updateCommand;

  /// The same on the computer the app runs on, where they differ because of
  /// its system; a server reached from it keeps the others.
  final String? localInstallCommand;
  final String? localUpdateCommand;

  /// Vendor guidance for a person working in a terminal on the target.
  /// These values are shown as text or links, not run by the app.
  final String? loginCommand;
  final String? setupHelpUrl;

  /// Whether the commands a project sets as hooks run with its conversations
  /// without anyone being asked, here or by the harness.
  final bool runsProjectHooks;

  bool get selectable =>
      availability == HarnessAvailability.available && methods.isNotEmpty;
}

/// The harnesses this build offers, in display order, with the one that
/// profiles saved before the choice existed belong to.
final class HarnessOptions {
  HarnessOptions(
    Iterable<HarnessOption> options, {
    required this.defaultKind,
    this.sshDefaultKind,
  }) : options = List.unmodifiable(options) {
    final kinds = this.options.map((option) => option.kind).toSet();
    if (kinds.length != this.options.length ||
        !kinds.every(EndpointProfile.isHarnessKind) ||
        !(resolve(defaultKind)?.selectable ?? false) ||
        (sshDefaultKind != null && !kinds.contains(sshDefaultKind))) {
      throw ArgumentError('Harness options need unique kinds and a default.');
    }
  }

  final List<HarnessOption> options;
  final String defaultKind;

  /// The kind SSH profiles saved without one belong to; null when they
  /// belong to [defaultKind] like the others.
  final String? sshDefaultKind;

  /// The option for [profile]'s saved kind, minding that a profile reached
  /// over SSH without a kind belongs to [sshDefaultKind].
  HarnessOption? resolveProfile(EndpointProfile profile) => resolve(
    profile.harnessKind ??
        (profile.endpoint.scheme == 'ssh' ? sshDefaultKind : null),
  );

  HarnessOption get defaultOption => resolve(defaultKind)!;

  /// The option for a saved kind; null kinds belong to [defaultKind] and an
  /// unknown kind (for example from a newer build) has no option.
  HarnessOption? resolve(String? kind) {
    final key = kind ?? defaultKind;
    for (final option in options) {
      if (option.kind == key) return option;
    }
    return null;
  }
}
