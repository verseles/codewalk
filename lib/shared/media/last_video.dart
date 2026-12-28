import 'dart:async';

import 'package:flutter/foundation.dart';

import 'audio_playback.dart';
import 'cue_sound.dart';
import 'last_sound.dart';
import 'video_playback.dart';

/// One video asked for.
class _Video {
  _Video(this.id);
  final String id;

  /// Reads the copy; null once the read began.
  Future<StagedVideo?> Function()? load;

  /// Answers the Play: false when there was nothing to play.
  Completer<bool>? answer;
  bool reading = true;
  double? progress;
  StagedVideo? copy;
  VideoPlayerHandle? player;
  VideoState seen = const VideoState();

  /// Whether somebody sees it, and so its player may be open.
  bool wanted = true;
  bool failed = false;

  /// Whether another sound took its turn since its last Play.
  bool yielded = false;

  /// Whether it sounded, or was about to, when that sound took its turn.
  bool cut = false;

  /// Whether its last Play came from the system's controls, which open
  /// nothing again.
  bool outside = false;

  /// What its player is still to be told, the last word of each.
  bool? play;
  Duration? seek;
  bool muted = false;
  bool mutedTold = false;

  /// A Play whose turn the other sound has not given yet.
  bool silence = false;

  /// The player open now was made after a refusal, for a tap to play.
  bool refused = false;
}

/// The last video asked of one [VideoPlaybackPort] (#736), which takes turns
/// with the app's audio: a Play of either silences the other.
///
/// What people and other sounds ask only changes, at once, what is wanted of
/// [_video]; [_work] alone acts on players, copies and the other sound, one
/// step at a time, and looks again at what is wanted after each. A video is
/// read, then closed with its copy here, opening, paused or playing, or
/// failed; another one opens only after the one before is closed and gone.
/// What ends late writes to its own [_Video], never to a newer one.
final class LastVideo extends ChangeNotifier implements MediaTurn<StagedVideo> {
  LastVideo._(this._port, AudioPlaybackPort? audio)
    : _sound = audio == null ? null : LastSound.of(audio) {
    _sound
      ?..addListener(_soundAsked)
      ..quieten = quiet;
    // It lives as long as the app, as its ports do.
    audio?.updates.listen(_soundChanged);
  }

  factory LastVideo.of(VideoPlaybackPort port, AudioPlaybackPort? audio) =>
      _videos[port] ??= LastVideo._(port, audio);

  static final _videos = Expando<LastVideo>('last videos');

  final VideoPlaybackPort _port;
  final LastSound? _sound;

  /// Ends, at each Play, the sounds outside the app's audio player.
  Future<void> Function()? onPlay;

  final _cards = <String, int>{};
  final _titles = <String, String>{};
  _Video? _video;

  /// The one whose player is open; [_video] or one to be closed.
  _Video? _open;
  final _gone = <_Video>[];
  bool _working = false;

  /// The step [_work] waits for.
  Future<void>? _doing;
  int _soundAsks = 0;

  /// The sound a Play is ending, which may still tell that it plays.
  String? _silencing;
  String? _whole;

  /// Runs while a picture that plays changes place, to play on after it; any
  /// pause, other sound or end meanwhile stops it.
  Timer? _moving;

  static bool _shown(_Video? video) =>
      video != null && video.wanted && !video.failed && video.player != null;

  AudioPlaybackStatus get _status => switch (_video) {
    null => AudioPlaybackStatus.idle,
    final video when video.failed => AudioPlaybackStatus.error,
    final video when video.reading || !video.wanted => AudioPlaybackStatus.idle,
    final video when video.player == null => AudioPlaybackStatus.loading,
    final video =>
      video.seen.playing
          ? AudioPlaybackStatus.playing
          : AudioPlaybackStatus.paused,
  };

  @override
  AudioPlaybackState get current {
    final seen = _video?.seen ?? const VideoState();
    return AudioPlaybackState(
      activeId: _video?.id,
      status: _status,
      position: seen.position,
      duration: seen.duration,
      completed: seen.completed,
    );
  }

  @override
  Stream<AudioPlaybackState>? get updates => null;

  @override
  bool isReading(String id) =>
      _video?.id == id && _video!.reading && !_video!.failed;

  bool get playing => _status == AudioPlaybackStatus.playing;

  /// Whether it sounds or is about to, so that nothing else may.
  bool get holdsSound {
    final video = _video;
    // One that is closing sounds until it is closed.
    if (_open?.seen.playing ?? false) return true;
    return video != null &&
        !video.failed &&
        ((_moving?.isActive ?? false) ||
            (video.wanted && (video.play ?? false)));
  }

  /// How much of the one being read is here; null when unknown.
  double? get progress => _video?.progress;
  set progress(double? value) {
    // Told for every piece; a hundredth is all that shows.
    int? shown(double? part) => part == null ? null : (part * 100).floor();
    final video = _video;
    if (video == null || shown(value) == shown(video.progress)) return;
    video.progress = value;
    notifyListeners();
  }

  bool get muted => _video?.muted ?? false;
  double get aspectRatio => _video?.seen.aspectRatio ?? 16 / 9;

  /// The player of [id]; null while it is not open.
  VideoPlayerHandle? playerOf(String id) =>
      _video?.id == id && _shown(_video) ? _video!.player : null;

  /// The video that fills the screen, whose place in a list must stay.
  String? get whole => _whole;
  set whole(String? id) {
    if (_whole == id) return;
    _whole = id;
    if (playing && _port.pausesWhenMoved) {
      final video = _video!;
      _moving?.cancel();
      _moving = Timer(const Duration(milliseconds: 400), () {
        if (identical(_video, video) &&
            _status == AudioPlaybackStatus.paused &&
            !video.seen.completed) {
          video.play = true;
          _wake();
        }
      });
    }
    notifyListeners();
  }

  /// A card shows [id]; the one that takes its place does so before it leaves.
  void enter(String id, {String? title}) {
    _cards[id] = (_cards[id] ?? 0) + 1;
    if (title != null) _titles[id] = title;
  }

  /// What a card calls [id]; null once no card shows it.
  String? titleOf(String id) => _titles[id];

  /// A card of [id] has another name now.
  void retitle(String id, String title) {
    if (_titles[id] == title) return;
    _titles[id] = title;
    _notifyLater();
  }

  /// The video the system's controls paused, whose line at the top of its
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

  /// Pauses [id] if it plays, or is about to; for the system's media controls.
  void pause(String id) {
    final video = _video;
    if (video == null || video.id != id || !_shown(video)) return;
    if (!playing && !(video.play ?? false)) return;
    _moving?.cancel();
    _pausedOutside = id;
    video.play = false;
    _wake();
  }

  /// Goes on with [id] if its player is open and paused midway: nothing is
  /// read or opened.
  void resume(String id) {
    final video = _video;
    if (video == null || video.id != id || !_shown(video)) return;
    if (playing || video.seen.completed) return;
    unawaited(toggle(id, () async => null, outside: true));
  }

  /// A card of [id] is gone; with the last of them goes the video.
  void leave(String id) {
    final left = (_cards[id] ?? 0) - 1;
    if (left > 0) {
      _cards[id] = left;
      return;
    }
    _cards.remove(id);
    _titles.remove(id);
    unawaited(stop(id: id));
  }

  /// For changes made while widgets are built or removed.
  void _notifyLater() => scheduleMicrotask(notifyListeners);

  @override
  Future<bool> toggle(
    String id,
    Future<StagedVideo?> Function() load, {
    bool outside = false,
  }) {
    _pausedOutside = null;
    var video = _video;
    if (video?.id == id) {
      _moving?.cancel();
      if (playing && video!.play != false) {
        video.play = false;
        _wake();
        return Future.value(true);
      }
      // On its way already: its read and its opening have one owner.
      if (video!.wanted && !video.failed && (video.play ?? false)) {
        return Future.value(true);
      }
    } else {
      _drop();
      video = _video = _Video(id);
    }
    // Only a player that is open now can be ready for this tap.
    if (!_shown(video)) video.refused = false;
    video
      ..wanted = true
      ..failed = false
      ..yielded = false
      ..cut = false
      ..outside = outside
      ..play = true
      ..silence = true;
    if (video.copy == null && video.answer == null) {
      video
        ..reading = true
        ..load = load;
    }
    final played = video.copy == null
        ? (video.answer ??= Completer<bool>()).future
        : Future.value(true);
    notifyListeners();
    _wake();
    return played;
  }

  void _wake() {
    if (_working) return;
    _working = true;
    unawaited(_work());
  }

  /// Does what there is to do, one thing at a time, until all of it is done.
  Future<void> _work() async {
    while (true) {
      final step = _doing = _next();
      if (step == null) break;
      await step;
    }
    _working = false;
  }

  /// Starts the next thing there is to do; null when there is none.
  Future<void>? _next() {
    final video = _video;
    final open = _open;
    if (open != null &&
        (!identical(open, video) ||
            !_shown(open) ||
            open.player!.state.value.failed)) {
      return _close(open);
    }
    if (_gone.isNotEmpty) return _discard(_gone.removeLast());
    if (video == null || video.failed) return null;
    if (video.silence) return _silence(video);
    if (video.load case final load?) {
      video.load = null;
      // Beside the other steps: it is long, and another Play goes before it.
      unawaited(_read(video, load));
    }
    final copy = video.copy;
    if (copy == null || !video.wanted) return null;
    final player = video.player;
    if (player == null) return _openPlayer(video, copy);
    return video.seek != null ||
            video.muted != video.mutedTold ||
            video.play != null
        ? _tell(video, player)
        : null;
  }

  /// Waits, when a player is open or closing, until it is quiet: the sound
  /// that made it yield starts only then.
  Future<void>? quiet() => _open == null || !_working ? null : _quiet();

  Future<void> _quiet() async {
    while (_open != null && _working) {
      await _doing;
    }
  }

  Future<void> _discard(_Video video) async {
    try {
      await video.copy?.discard();
    } on Object {
      // The next start sweeps it.
    }
  }

  /// Whether [video] is still the one asked to play: another video, a pause
  /// or a newer sound may come while a step waits.
  bool _asked(_Video video) =>
      identical(_video, video) && (video.play ?? false);

  /// Ends the other sounds, and waits until they did.
  Future<void> _silence(_Video video) async {
    video.silence = false;
    _silencing = _sound?.current.activeId;
    for (final end in [onPlay, _sound?.silence]) {
      if (!_asked(video)) break;
      try {
        await end?.call();
      } on Object {
        // The video plays all the same.
      }
    }
    _silencing = null;
  }

  Future<void> _read(_Video video, Future<StagedVideo?> Function() load) async {
    StagedVideo? copy;
    try {
      copy = await load();
    } on Object {
      copy = null;
    }
    video.copy = copy;
    video.reading = false;
    if (!identical(_video, video)) {
      _gone.add(video);
      _wake();
      return;
    }
    if (copy == null) {
      _drop(played: false);
    } else {
      _answer(video, true);
    }
    _wake();
    notifyListeners();
  }

  void _answer(_Video video, bool played) {
    video.answer?.complete(played);
    video.answer = null;
  }

  Future<void> _openPlayer(_Video video, StagedVideo copy) async {
    notifyListeners();
    final place = video.seen.completed ? Duration.zero : video.seen.position;
    try {
      final player = await _port.open(copy);
      // To be closed, whatever was asked meanwhile.
      _open = video
        ..player = player
        ..mutedTold = false;
      if (place > Duration.zero) await player.seek(place);
      player.state.addListener(_follow);
      _follow();
    } on Object {
      video.failed = true;
    }
    notifyListeners();
  }

  /// Tells [player] one thing [video] was asked.
  Future<void> _tell(_Video video, VideoPlayerHandle player) async {
    final play = video.play;
    try {
      if (video.seek case final seek?) {
        video.seek = null;
        await player.seek(seek);
      } else if (video.muted != video.mutedTold) {
        await player.setMuted(video.mutedTold = video.muted);
      } else if (play!) {
        if (video.seen.completed) await player.seek(Duration.zero);
        if (!_asked(video)) return;
        // A cue may have started before this Play was asked.
        if (_cue(_sound?.current.activeId)) await _sound!.silence();
        if (!_asked(video) || video.silence || !_shown(video)) return;
        await player.play();
        video.refused = false;
        if (video.play == play) video.play = null;
      } else {
        await player.pause();
        if (video.play == play) video.play = null;
      }
    } on VideoPlayRefused {
      if (video.play == play) video.play = null;
      if (video.outside) {
        // A refused player is of no more use. Its copy and its place wait for
        // a tap in the app, which opens another.
        video.wanted = false;
        await _close(video);
      } else if (video.refused) {
        // Refused to a tap that found it ready, it cannot play at all.
        video.failed = true;
      } else {
        // Open again and paused, the next tap plays it at once.
        await _close(video);
        video.refused = video.wanted && video.play == null;
      }
    } on Object {
      video.failed = true;
    }
    notifyListeners();
  }

  Future<void> _close(_Video video) async {
    final player = video.player;
    player?.state.removeListener(_follow);
    video.player = null;
    try {
      await player?.dispose();
    } on Object {
      // Its copy goes all the same.
    }
    if (identical(_open, video)) _open = null;
  }

  void _follow() {
    final video = _open;
    final state = video?.player?.state.value;
    if (video == null || state == null || !_shown(video)) return;
    if (state.failed) {
      _moving?.cancel();
      video.failed = true;
      _wake();
    } else if (state == video.seen) {
      return;
    } else {
      video.seen = state;
    }
    if (identical(video, _video)) notifyListeners();
  }

  void _drop({bool played = true}) {
    _moving?.cancel();
    final video = _video;
    _video = null;
    if (video == null) return;
    _answer(video, played);
    // One still read goes when its read ends.
    if (!video.reading || video.load != null) _gone.add(video);
    _wake();
  }

  /// Nobody sees [id] now: its player goes, its copy and place stay for the
  /// next Play.
  void release(String id) {
    final video = _video;
    if (video == null || video.id != id || !video.wanted) return;
    _moving?.cancel();
    video
      ..wanted = false
      ..play = null;
    _wake();
    _notifyLater();
  }

  /// Another sound was asked for: a read under way is dropped, and a video
  /// that plays, or is about to, pauses.
  void yieldSound() {
    final video = _video;
    if (video == null) return;
    video
      ..cut = holdsSound || (video.play ?? false)
      ..yielded = true;
    _moving?.cancel();
    if (video.reading) {
      _drop();
    } else {
      video
        ..silence = false
        ..play = false;
      _wake();
    }
    _notifyLater();
  }

  /// Whether [id] made way for another sound, and nobody played it since.
  bool yielded(String id) => _video?.id == id && _video!.yielded;

  /// Whether another sound made [id] stop, and nobody played it since. One
  /// that was paused already is only [yielded].
  bool cut(String id) => _video?.id == id && _video!.cut;

  static bool _cue(String? id) => id?.startsWith(CuePlayer.prefix) ?? false;

  void _soundAsked() {
    final asks = _sound!.asks;
    if (asks == _soundAsks) return;
    _soundAsks = asks;
    yieldSound();
  }

  void _soundChanged(AudioPlaybackState state) {
    final id = state.activeId;
    final sounds =
        state.status == AudioPlaybackStatus.playing ||
        state.status == AudioPlaybackStatus.loading;
    if (!sounds || id == null || _cue(id)) return;
    // One this Play is to silence, or is silencing, says so until it stops.
    if (id == _silencing || (_video?.silence ?? false)) return;
    if (holdsSound) yieldSound();
  }

  Future<void> seek(Duration position) async {
    final video = _video;
    if (!_shown(video)) return;
    video!.seek = position;
    _wake();
  }

  Future<void> setMuted(bool muted) async {
    final video = _video;
    if (video == null) return;
    video.muted = muted;
    notifyListeners();
    _wake();
  }

  @override
  Future<void> stop({String? id}) async {
    if (_video == null || (id != null && id != _video!.id)) return;
    _drop();
    _notifyLater();
  }
}
