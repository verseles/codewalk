import 'dart:async';

import 'driving_sensors.dart';

/// Decides from the device's signs whether the user is driving (#667). A
/// single doubtful one does not count, and a stop at a light is still a trip.
class DrivingWatch {
  DrivingWatch(this._onChanged, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  /// How long a trip lasts after its last sign.
  static const afterglow = Duration(minutes: 5);

  /// The least confidence an activity counts with, in percent.
  static const confidence = 75;

  /// The least speed that counts, in meters per second: about 25 km/h.
  static const speed = 7.0;

  final void Function() _onChanged;
  final DateTime Function() _now;

  bool _car = false;
  int _rides = 0;
  int _fast = 0;
  DateTime? _last;
  Timer? _end;

  bool get driving => _car || _last != null;

  void add(DrivingSign sign) {
    switch (sign) {
      case CarSign(:final connected):
        if (connected == _car) return;
        final was = driving;
        // Held before it is let go of, so the trip has no gap.
        if (!connected) hold();
        _car = connected;
        if (!was) _onChanged();
      case ActivitySign(:final inVehicle, confidence: final sure):
        _rides = inVehicle && sure >= confidence ? _rides + 1 : 0;
        if (_rides > 1) hold();
      case SpeedSign(:final metersPerSecond):
        _fast = metersPerSecond >= speed ? _fast + 1 : 0;
        if (_fast > 1) hold();
    }
  }

  /// Counts as a sign seen now.
  void hold() {
    final was = driving;
    _last = _now();
    _end?.cancel();
    _end = Timer(afterglow, _expire);
    if (!was) _onChanged();
  }

  /// No sign comes for now.
  void pause() {
    _rides = _fast = 0;
    add(const CarSign(false));
  }

  /// Signs come again: a timer may have slept with the app.
  void resume() {
    final last = _last;
    if (last != null && _now().difference(last) >= afterglow) _expire();
  }

  void _expire() {
    _end?.cancel();
    final was = driving;
    _last = null;
    if (was && !driving) _onChanged();
  }

  void dispose() => _end?.cancel();
}
