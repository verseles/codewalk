/// What installing a harness on this computer will do (#765). The user reviews
/// it, and only what it says is installed.
final class HarnessInstallPlan {
  const HarnessInstallPlan({
    required this.kind,
    required this.computer,
    required this.source,
    required this.version,
    required this.bytes,
    required this.sha256,
    required this.destination,
  });

  final String kind;

  /// The name of the computer it goes to.
  final String computer;
  final Uri source;
  final String version;

  /// The size and digest the download must have.
  final int bytes;
  final String sha256;

  /// The program file it creates.
  final String destination;
}

enum HarnessInstallFailure {
  /// The harness, something of an earlier installation or another
  /// installation in progress is there. Nothing is replaced.
  notFresh,

  /// The program does not run on this computer.
  unsupported,
  network,

  /// What was downloaded is not what the plan says.
  integrity,
  storage,

  /// Given up before the program was in place.
  cancelled,
}

final class HarnessInstallException implements Exception {
  const HarnessInstallException(this.failure);
  final HarnessInstallFailure failure;

  @override
  String toString() => 'HarnessInstallException(${failure.name})';
}

final class HarnessInstalled {
  const HarnessInstalled({this.pathCommand});

  /// The line that lets the user's terminal find the program; null when it
  /// already does. It is shown, never applied.
  final String? pathCommand;
}

/// Installs a harness on the computer the app runs on, after the user agreed
/// to a [HarnessInstallPlan]. It starts, updates and replaces nothing.
abstract interface class HarnessInstaller {
  /// Whether this build can install [kind] here. Elsewhere the vendor's
  /// command is shown instead.
  bool installs(String kind);

  /// Looks, and changes nothing. A new plan voids the one before.
  Future<HarnessInstallPlan> plan(String kind);

  /// Carries out the latest [plan], once. [onProgress] gets the downloaded
  /// fraction, then null while the program is checked. [isCancelled] counts
  /// until the program is in place.
  Future<HarnessInstalled> install(
    HarnessInstallPlan plan, {
    required void Function(double? progress) onProgress,
    required bool Function() isCancelled,
  });
}
