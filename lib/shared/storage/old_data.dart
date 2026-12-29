enum OldDataOutcome {
  /// Nothing is left to bring.
  settled,

  /// The user started without it: it waits, untouched.
  waiting,
  failed,
}

/// What a build that kept its data elsewhere left there: on macOS, the
/// container of the sandboxed ones (#249).
abstract interface class OldDataPort {
  /// Copies it, never over something newer. Runs before any storage is read.
  Future<OldDataOutcome> bring();

  /// Starts without it, and leaves it waiting.
  Future<void> startWithout();

  /// Copies it at the next start.
  Future<void> bringAtNextStart();
}

/// Old data the user started without, for Settings to offer again.
final class WaitingOldData {
  WaitingOldData(this.port);
  final OldDataPort port;
  bool retryScheduled = false;
}
