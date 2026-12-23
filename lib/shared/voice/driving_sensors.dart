/// Whether the device lets the app use one way of noticing a car (#667).
enum DrivingAccess {
  granted,

  /// The user can still be asked.
  ask,

  /// Refused for good: only the system's own settings change it.
  blocked,

  /// The device has no such thing.
  unavailable,
}

/// One thing the device noticed.
sealed class DrivingSign {
  const DrivingSign();
}

/// Android Auto, or the audio device chosen as the user's car.
final class CarSign extends DrivingSign {
  const CarSign(this.connected);

  final bool connected;
}

/// What the device thinks its user is doing.
final class ActivitySign extends DrivingSign {
  const ActivitySign({required this.inVehicle, required this.confidence});

  final bool inVehicle;

  /// From 0 to 100.
  final int confidence;
}

final class SpeedSign extends DrivingSign {
  const SpeedSign(this.metersPerSecond);

  final double metersPerSecond;
}

/// The device's ways of noticing that its user is in a car (#667). A phone
/// only; nothing they tell is kept or leaves the device.
abstract interface class DrivingSensors {
  /// Physical activity. It asks the user nothing.
  Future<DrivingAccess> activityAccess();

  /// Asks the user, who was told why.
  Future<DrivingAccess> requestActivity();

  /// Asks the user, who was told why, for the precise location.
  Future<DrivingAccess> requestLocation();

  /// Opens the app's page in the system's settings.
  Future<void> openSettings();

  /// The names of the Bluetooth audio devices connected now.
  Future<List<String>> carAudio();

  Stream<DrivingSign> get signs;

  /// Starts telling [signs], replacing an earlier watch: always of Android
  /// Auto, and of the rest as asked, where the user allowed it. It asks the
  /// user nothing.
  Future<void> watch({
    required bool activity,
    required bool speed,
    required String? car,
  });
  Future<void> unwatch();
}
