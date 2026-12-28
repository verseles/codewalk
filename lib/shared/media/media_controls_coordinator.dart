import 'dart:async';

import 'package:flutter/widgets.dart';

import 'audio_playback.dart';
import 'cue_sound.dart';
import 'last_sound.dart';
import 'last_video.dart';
import 'media_controls.dart';

/// Shows the system what plays, and obeys its media controls (#750).
///
/// Controls appear once an audio or a video a card asked for plays, stay while
/// it is paused, and go when it ends, stops, fails or yields the player. They
/// act only on what is loaded: nothing is read, opened or started from them.
final class MediaControlsCoordinator {
  MediaControlsCoordinator(
    this._port, {
    this.sound,
    this.video,
    required this.fallbackTitle,
    required this.stopLabel,
    required this.hideTitles,
    required this.reading,
    this.alsoFollow,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    sound?.addListener(_look);
    video?.addListener(_look);
    alsoFollow?.addListener(_look);
    _updates = sound?.updates.listen((_) => _look());
    _commands = _port.commands.listen(_obey);
    unawaited(
      _port.start().catchError((Object _) => null).then((sdk) {
        _sdk = sdk;
        _look();
      }),
    );
  }

  final MediaControlsPort _port;
  final LastSound? sound;
  final LastVideo? video;

  /// The title of a [video], or an audio, without one to show.
  final String Function(bool video) fallbackTitle;
  final String Function() stopLabel;

  /// Whether names stay out of what the system shows.
  final bool Function() hideTitles;

  /// Whether a text is read aloud, which may be outside the audio player.
  final bool Function() reading;

  /// What else changes the answers above.
  final Listenable? alsoFollow;
  final DateTime Function() _clock;

  /// Between two tellings of a position that goes on as expected.
  static const _every = Duration(seconds: 5);
  static const _drift = Duration(milliseconds: 1500);

  /// Android's notification goes by itself in case the app was killed; one
  /// that is paused is told again before.
  static const _lease = Duration(minutes: 4);

  /// Android plays no sound of an app out of sight without a service of a
  /// kind this app has none of: from [_silent] on; from [_deaf] on it only
  /// refuses to start one.
  static const _silent = 37;
  static const _deaf = 35;

  StreamSubscription<AudioPlaybackState>? _updates;
  StreamSubscription<MediaCommand>? _commands;
  int? _sdk;
  bool _hidden = false;
  bool _disposed = false;
  int _token = 0;

  /// What the controls are for.
  ({bool video, String id, String? title})? _source;
  NowPlaying? _shown;
  DateTime _shownAt = DateTime(0);
  Future<void> _sending = Future.value();
  Timer? _again;

  AudioPlaybackState? _stateOf(bool video) =>
      video ? this.video?.current : sound?.current;

  static bool _plays(AudioPlaybackState? state) =>
      state?.activeId != null && state!.status == AudioPlaybackStatus.playing;

  ({bool video, String id, String? title})? _pick() {
    final now = _source;
    ({bool video, String id, String? title}) of(bool video, String id) {
      final title = video ? this.video?.titleOf(id) : sound?.titleOf(id);
      return (
        video: video,
        id: id,
        // An audio goes on without its card, and keeps its name.
        title:
            title ??
            (now != null && now.video == video && now.id == id
                ? now.title
                : null),
      );
    }

    final heard = sound?.current;
    final moving = video?.current;
    if (_plays(moving)) return of(true, moving!.activeId!);
    if (_plays(heard)) {
      final id = heard!.activeId!;
      if (sound!.asked(id)) return of(false, id);
      if (!id.startsWith(CuePlayer.prefix)) return null;
    }
    if (now == null) return null;
    final state = _stateOf(now.video);
    final stays =
        state != null &&
        state.isActive(now.id) &&
        !state.completed &&
        // It made way for a sound that is still being read.
        !(now.video && video!.cut(now.id)) &&
        (state.status == AudioPlaybackStatus.paused ||
            state.status == AudioPlaybackStatus.loading);
    return stays ? of(now.video, now.id) : null;
  }

  void _look() {
    if (_disposed) return;
    if (reading()) {
      // What is paused has its controls back afterwards.
      if (_shown != null) _send(null);
      return;
    }
    final before = _source;
    final source = _source = _pick();
    if (source == null) {
      if (_shown != null) _send(null);
      return;
    }
    if (before?.id != source.id || before?.video != source.video) _token++;
    final state = _stateOf(source.video)!;
    final playing = _plays(state);
    if (_hidden && playing && !source.video && (_sdk ?? 0) >= _silent) {
      // It would go on unheard.
      sound!.pause(source.id);
      return;
    }
    final next = NowPlaying(
      token: _token,
      title:
          (hideTitles() ? null : mediaControlsTitle(source.title)) ??
          fallbackTitle(source.video),
      stopLabel: stopLabel(),
      video: source.video,
      playing: playing,
      canPlay: !(_hidden && (_sdk ?? 0) >= _deaf),
      position: state.position,
      duration: state.duration,
    );
    if (_worthTelling(next)) _send(next);
  }

  bool _worthTelling(NowPlaying next) {
    final last = _shown;
    if (last == null ||
        last.token != next.token ||
        last.title != next.title ||
        last.stopLabel != next.stopLabel ||
        last.playing != next.playing ||
        last.canPlay != next.canPlay ||
        last.duration != next.duration) {
      return true;
    }
    // Nothing goes on while paused: any move is a seek.
    if (!next.playing) return next.position != last.position;
    final since = _clock().difference(_shownAt);
    final expected = last.position + since;
    return (next.position - expected).abs() > _drift || since >= _every;
  }

  /// One at a time, so a late showing never brings back what is gone.
  void _send(NowPlaying? now) {
    _shown = now;
    _shownAt = _clock();
    _again?.cancel();
    _again = now == null || now.playing
        ? null
        : Timer(_lease, () => _send(now));
    _sending = _sending.then((_) async {
      try {
        if (now == null) return await _port.clear();
        // A newer one waits already.
        if (identical(_shown, now)) await _port.show(now);
      } on Object {
        // The next one is still told.
      }
    });
  }

  void _obey(MediaCommand command) {
    final source = _source;
    if (_disposed || source == null || command.token != _token) return;
    if (reading()) return;
    final (:video, :id, title: _) = source;
    final playing = _plays(_stateOf(video));
    final play = switch (command.action) {
      MediaAction.play => true,
      MediaAction.pause => false,
      MediaAction.toggle => !playing,
      MediaAction.stop || MediaAction.seek => null,
    };
    if (play != null) {
      if (play && (playing || !(_shown?.canPlay ?? false))) return;
      if (video) {
        play ? this.video!.resume(id) : this.video!.pause(id);
      } else {
        play ? sound!.resume(id) : sound!.pause(id);
      }
      return;
    }
    if (command.action == MediaAction.stop) {
      unawaited(video ? this.video!.stop(id: id) : sound!.stop(id: id));
      return;
    }
    final duration = _stateOf(video)!.duration;
    var to = command.position;
    if (to == null || duration <= Duration.zero) return;
    if (to < Duration.zero) to = Duration.zero;
    if (to > duration) to = duration;
    unawaited(video ? this.video!.seek(to) : sound!.seek(id, to));
  }

  void lifecycle(AppLifecycleState state) {
    final hidden =
        state != AppLifecycleState.resumed &&
        // Another window, or the shade, is over it.
        state != AppLifecycleState.inactive;
    if (hidden == _hidden) return;
    _hidden = hidden;
    _look();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _again?.cancel();
    sound?.removeListener(_look);
    video?.removeListener(_look);
    alsoFollow?.removeListener(_look);
    unawaited(_updates?.cancel());
    unawaited(_commands?.cancel());
    unawaited(_sending.then((_) => _port.dispose()));
  }
}
