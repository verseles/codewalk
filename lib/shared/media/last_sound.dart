import 'dart:async';

import 'package:flutter/foundation.dart';

import 'audio_playback.dart';
import 'cue_sound.dart';

typedef AudioPlayerMedia = ({Uint8List bytes, String mimeType});

/// The last sound the app's players asked of one [AudioPlaybackPort] (#732):
/// which one it is, its read under way and its bytes. All players ask here, so
/// a later Play always wins over an earlier one, however slowly either is read
/// or starts, and only one sound is held in memory.
final class LastSound extends ChangeNotifier {
  LastSound._(this._playback);

  factory LastSound.of(AudioPlaybackPort playback) =>
      _sounds[playback] ??= LastSound._(playback);

  static final _sounds = Expando<LastSound>('last sounds');

  final AudioPlaybackPort _playback;

  /// The cards that show each sound now, and every sound asked for here.
  final _cards = <String, int>{};
  final _asked = <String>{};

  /// Changes with each Play: a read that ends under another is let go.
  Object? _request;
  String? _id;
  bool _reading = false;
  AudioPlayerMedia? _media;

  /// Whether the sound [id] is read to play now.
  bool isReading(String id) => _reading && _id == id;

  /// A card shows [id]; the one that takes its place does so before it leaves.
  void enter(String id) => _cards[id] = (_cards[id] ?? 0) + 1;

  /// A card of [id] is gone; with the last of them goes its read.
  void leave(String id) {
    final left = (_cards[id] ?? 0) - 1;
    if (left > 0) {
      _cards[id] = left;
      return;
    }
    _cards.remove(id);
    if (_id == id) _forget();
  }

  void _forget() {
    _request = null;
    _id = null;
    _reading = false;
    _media = null;
  }

  /// Pauses or resumes [id] when the player has it, reading nothing; else
  /// plays it from the start, with the bytes of [load] unless they are here.
  /// False when there were none to play.
  Future<bool> toggle(
    String id,
    Future<AudioPlayerMedia?> Function() load,
  ) async {
    final before = _playback.current;
    if (before.isActive(id) && before.status == AudioPlaybackStatus.playing) {
      // Another one being read still plays when it arrives.
      await _hand(id);
      return true;
    }
    final request = _request = Object();
    if (_id != id) {
      _media = null;
      _id = id;
    }
    _asked.add(id);
    final held =
        before.isActive(id) && before.status == AudioPlaybackStatus.paused;
    _reading = !held && _media == null;
    notifyListeners();
    if (_reading) {
      AudioPlayerMedia? media;
      try {
        media = await load();
      } on Object {
        media = null;
      }
      if (!identical(_request, request)) return true;
      _reading = false;
      if (media != null && media.bytes.isEmpty) media = null;
      // A sound of an earlier Play may only start now; one that started
      // elsewhere meanwhile, as a reading aloud, is newer than this. A cue
      // nobody asked for counts for nothing.
      final now = _playback.current.activeId;
      final overtaken =
          now != null &&
          now != before.activeId &&
          !now.startsWith(CuePlayer.prefix) &&
          !_asked.contains(now);
      if (media == null || overtaken) _forget();
      _media = overtaken ? null : media;
      notifyListeners();
      if (overtaken) return true;
      if (media == null) return false;
      // Playing already: handing it over again would pause it.
      if (now == id &&
          _playback.current.status == AudioPlaybackStatus.playing) {
        return true;
      }
    }
    await _hand(id);
    return true;
  }

  /// The player takes no bytes for a sound it already has.
  Future<void> _hand(String id) {
    final media = _id == id ? _media : null;
    return _playback.togglePlay(
      id: id,
      bytes: media?.bytes ?? Uint8List(0),
      mimeType: media?.mimeType ?? '',
    );
  }
}
