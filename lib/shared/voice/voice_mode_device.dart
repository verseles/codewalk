/// What the car and voice mode asks of the device (#667).
abstract interface class VoiceModeDevice {
  /// Keeps the screen on while [on].
  Future<void> keepAwake(bool on);
}
