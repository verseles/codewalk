import 'dart:async';

import 'package:flutter/foundation.dart';

import 'audio_playback.dart';
import 'cue_sound.dart';

typedef AudioPlayerMedia = ({Uint8List bytes, String mimeType});

/// Whose turn it is among the players of one port, which play one at a time;
/// [M] is what a read gives it to play. It tells of each Play.
abstract interface class MediaTurn<M> implements Listenable {
  AudioPlaybackState get current;

  /// Each change of [current]; null when the turn itself tells of them.
  Stream<AudioPlaybackState>? get updates;

  /// Whether [id] is read to play now.
  bool isReading(String id);

  /// Pauses or resumes [id], or plays it with what [load] gives. False when
  /// there was nothing to play.
  Future<bool> toggle(String id, Future<M?> Function() load);
  Future<void> stop({String? id});
}

/// The last sound the app's players asked of one [AudioPlaybackPort] (#732):
/// which one it is, its read under way and its bytes. All players ask here, so
/// a later Play always wins over an earlier one, however slowly either is read
/// or starts, and only one sound is held in memory.
final class LastSound extends ChangeNotifier
    implements MediaTurn<AudioPlayerMedia> {
  LastSound._(this._playback);

  factory LastSound.of(AudioPlaybackPort playback) =>
      _sounds[playback] ??= LastSound._(playback);

  static final _sounds = Expando<LastSound>('last sounds');

  final AudioPlaybackPort _playback;

  /// The cards that show each sound now, and every sound asked for here.
  final _cards = <String, int>{};
  final _asked = <String>{};
  final _titles = <String, String>{};

  /// Changes with each Play: a read that ends under another is let go.
  Object? _request;
  String? _id;
  bool _reading = false;
  // Keeps the pending card visible to MediaControlsCoordinator across the gap
  // between load completion and AudioPlaybackPort entering loading (#756).
  String? _handing;
  AudioPlayerMedia? _media;

  /// Waits until what sounds outside this player is quiet, before a Play.
  Future<void>? Function()? quieten;

  /// How many times a sound was asked for.
  int get asks => _asks;
  int _asks = 0;

  @override
  AudioPlaybackState get current => _playback.current;

  @override
  Stream<AudioPlaybackState> get updates => _playback.updates;

  @override
  Future<void> stop({String? id}) async {
    if ((_reading || _handing != null) && (id == null || id == _id)) {
      _forget();
      notifyListeners();
    }
    await _playback.stop(id: id);
  }

  /// The card audio currently being loaded before it reaches the player (#756).
  String? get loadingId =>
      (_reading || (_handing != null && _handing == _id)) ? _id : null;

  /// Whether a card asked for [id], and not a reading aloud or a cue.
  bool asked(String id) => _asked.contains(id);

  /// What a card calls [id]; null once no card shows it.
  String? titleOf(String id) => _titles[id];

  /// A card of [id] has another name now.
  void retitle(String id, String? title) {
    if (_titles[id] == title) return;
    title == null ? _titles.remove(id) : _titles[id] = title;
    scheduleMicrotask(notifyListeners);
  }

  /// The audio the system's controls paused, whose line at the top of its
  /// conversation stays (#750).
  String? get pausedOutside => _pausedOutside;
  String? _pausedOutside;

  /// Whether [id] was paused so, told once: its card then holds the line, and
  /// lets it go as after a pause from there.
  bool takePausedOutside(String id) {
    if (_pausedOutside != id) return false;
    _pausedOutside = null;
    return true;
  }

  /// Pauses [id] if it plays; for the system's media controls.
  void pause(String id) {
    final now = _playback.current;
    if (!now.isActive(id) || now.status != AudioPlaybackStatus.playing) return;
    _pausedOutside = id;
    unawaited(_hand(id));
  }

  /// Goes on with [id] if it is paused midway, and reads nothing.
  void resume(String id) {
    final now = _playback.current;
    if (!now.isActive(id) ||
        now.status != AudioPlaybackStatus.paused ||
        now.completed) {
      return;
    }
    unawaited(toggle(id, () async => null));
  }

  Future<void> seek(String id, Duration position) async {
    if (_playback.current.isActive(id)) await _playback.seek(position);
  }

  /// Something else is to be heard: a read under way is dropped and what
  /// plays stops.
  Future<void> silence() async {
    if (_id != null) {
      _forget();
      notifyListeners();
    }
    if (_playback.current.activeId != null || _asked.isNotEmpty) {
      await _playback.stop();
    }
  }

  @override
  bool isReading(String id) => _reading && _id == id;

  /// A card shows [id]; the one that takes its place does so before it leaves.
  void enter(String id, {String? title}) {
    _cards[id] = (_cards[id] ?? 0) + 1;
    if (title != null) _titles[id] = title;
  }

  /// A card of [id] is gone; with the last of them goes its read.
  void leave(String id) {
    final left = (_cards[id] ?? 0) - 1;
    if (left > 0) {
      _cards[id] = left;
      return;
    }
    _cards.remove(id);
    _titles.remove(id);
    if (_id == id) {
      final hadPending = _reading || _handing == id;
      _forget();
      if (hadPending) scheduleMicrotask(notifyListeners);
    }
  }

  void _forget() {
    _request = null;
    _id = null;
    _reading = false;
    _handing = null;
    _media = null;
  }

  /// Pauses or resumes [id] when the player has it, reading nothing; else
  /// plays it from the start, with the bytes of [load] unless they are here.
  /// False when there were none to play.
  @override
  Future<bool> toggle(
    String id,
    Future<AudioPlayerMedia?> Function() load,
  ) async {
    _pausedOutside = null;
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
    _asks++;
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
      if (media == null || overtaken) {
        _forget();
      } else {
        _handing = id;
      }
      _media = overtaken ? null : media;
      notifyListeners();
      if (overtaken) return true;
      if (media == null) return false;
      // Playing already: handing it over again would pause it.
      if (now == id &&
          _playback.current.status == AudioPlaybackStatus.playing) {
        _handing = null;
        notifyListeners();
        return true;
      }
    }
    try {
      if (quieten?.call() case final quiet?) {
        await quiet;
      }
      // Another one was asked for or stopped while the last one went quiet.
      if (!identical(_request, request)) return true;
      await _hand(id);
    } finally {
      if (identical(_request, request) && _handing == id) {
        _handing = null;
        notifyListeners();
      }
    }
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
