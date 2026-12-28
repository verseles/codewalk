/// What another app's sound does to the one held.
enum SpeechFocusChange {
  /// Another sound took over for a moment: a direction or a brief call.
  lost,

  /// Another app took the sound for good; do not resume automatically.
  lostPermanent,

  /// The sound that interrupted ended, and this one may go on.
  regained,
}

/// The device's sound, held while a message is read in the car and voice
/// mode (#667), so other audio lowers meanwhile and a reading never starts
/// over a call.
abstract interface class SpeechFocus {
  /// Asks for the sound; false when the device refuses it, as during a call.
  /// Asking again while it is held answers true.
  Future<bool> take();
  Future<void> release();
  Stream<SpeechFocusChange> get changes;
}
