import 'package:flutter/services.dart';

import 'audio_playback.dart';

/// The car and voice mode's sounds (#667): a message the harness took, and
/// something that failed.
enum CueSound { sent, failed }

/// Plays them through the app's one player, without taking the sound from
/// other apps. A cue never interrupts: with anything playing, paused or being
/// prepared there, it stays silent.
final class CuePlayer {
  CuePlayer(this._player, {required this.reading, AssetBundle? bundle})
    : _bundle = bundle;

  /// Starts the id of every cue.
  static const prefix = 'cue:';

  final AudioPlaybackPort? _player;
  final AssetBundle? _bundle;

  /// Whether a message is being read, or prepared to be.
  final bool Function() reading;
  int _played = 0;

  Future<void> play(CueSound cue) async {
    final player = _player;
    if (player == null || !player.supported || !_free(player.current)) return;
    try {
      final data = await (_bundle ?? rootBundle).load(
        'assets/sounds/${cue.name}.wav',
      );
      if (!_free(player.current)) return;
      await player.togglePlay(
        id: '$prefix${cue.name}#${++_played}',
        bytes: data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        mimeType: 'audio/wav',
        focusHeld: true,
      );
    } on Object {
      // A sound that cannot play is missed, never told.
    }
  }

  bool _free(AudioPlaybackState state) {
    if (reading()) return false;
    final id = state.activeId;
    return id == null ||
        id.startsWith(prefix) ||
        id.startsWith('read-aloud:') ||
        switch (state.status) {
          AudioPlaybackStatus.idle || AudioPlaybackStatus.error => true,
          AudioPlaybackStatus.paused =>
            state.completed ||
                (state.duration > Duration.zero &&
                    state.position >= state.duration),
          _ => false,
        };
  }
}
