import 'dart:async';

import 'package:flutter/widgets.dart';

import 'audio_playback.dart';
import 'cue_sound.dart';
import 'last_sound.dart';
import 'last_video.dart';
import 'media_controls.dart';

enum _SourceKind { audio, video, reading }

/// Shows the system what plays, and obeys its media controls (#750, #756).
///
/// Controls appear once an audio, read aloud (where supported), or video
/// starts, stay while paused, and go when it ends, stops, fails or yields the
/// player. They act only on what is loaded: nothing is read, opened or started
/// from them except resuming the current item.
final class MediaControlsCoordinator {
  MediaControlsCoordinator(
    this._port, {
    this.sound,
    this.video,
    required this.fallbackTitle,
    required this.stopLabel,
    required this.hideTitles,
    this.reader,
    this.readingTitle,
    this.readingStopLabel,
    this.reading,
    this.focusLostPermanent,
    this.onBackgroundFailed,
    this.alsoFollow,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    sound?.addListener(_look);
    video?.addListener(_look);
    reader?.addListener(_look);
    alsoFollow?.addListener(_look);
    _updates = sound?.updates.listen((_) => _look());
    _commands = _port.commands.listen(_obey);
    _serviceEvents = _port.serviceEvents.listen(_serviceChanged);
    _focusLossSub = focusLostPermanent?.listen((_) {
      if (_source != null) _lostPermanentToken = _token;
      _look();
    });
    unawaited(
      _port.start().catchError((Object _) => null).then((_) => _look()),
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

  /// Optional read-aloud seam used on platforms with [MediaControlsPort.controlsReadAloud].
  final ReadingControls? reader;
  final String Function(bool preparing)? readingTitle;
  final String Function()? readingStopLabel;

  /// Legacy predicate used when [reader] is omitted in callers or tests.
  final bool Function()? reading;

  /// Stream that emits when Android reports permanent `AUDIOFOCUS_LOSS`.
  final Stream<void>? focusLostPermanent;

  /// Notifies read aloud when Android refuses or stops its foreground service.
  final void Function()? onBackgroundFailed;

  /// Optional cleanup invoked when this coordinator disposes.
  void Function()? onDispose;

  /// What else changes the answers above.
  final Listenable? alsoFollow;
  final DateTime Function() _clock;

  /// Between two tellings of a position that goes on as expected.
  static const _every = Duration(seconds: 5);
  static const _drift = Duration(milliseconds: 1500);

  /// Non-foreground paused notifications expire after 10 min on Android, so
  /// they are refreshed before that when not held by the foreground service.
  static const _lease = Duration(minutes: 4);

  StreamSubscription<AudioPlaybackState>? _updates;
  StreamSubscription<MediaCommand>? _commands;
  StreamSubscription<MediaServiceEvent>? _serviceEvents;
  StreamSubscription<void>? _focusLossSub;
  bool _hidden = false;
  bool _disposed = false;
  int _token = 0;

  /// Tracks Android foreground-service state for the current [_token].
  int? _heldToken;
  int? _refusedToken;
  int? _lostPermanentToken;
  int? _holdEndedToken;
  bool _starting = false;

  /// Whether the Android foreground service currently holds or is starting
  /// for the active item (#756).
  bool get holding => _heldToken == _token || _starting;

  /// Whether read-aloud system controls run on this platform.
  bool get controlsReadAloud => _port.controlsReadAloud;

  /// What the controls are for.
  ({_SourceKind kind, String id, String? title})? _source;
  NowPlaying? _shown;
  DateTime _shownAt = DateTime(0);
  Future<void> _sending = Future.value();
  Timer? _again;

  AudioPlaybackState? _stateOf(_SourceKind kind) => switch (kind) {
    _SourceKind.video => video?.current,
    _SourceKind.audio => sound?.current,
    _SourceKind.reading => null,
  };

  static bool _plays(AudioPlaybackState? state) =>
      state?.activeId != null && state!.status == AudioPlaybackStatus.playing;

  bool get _readingActive {
    final controls = reader;
    if (controls != null) {
      return controls.active != null && controls.phase != ReadingPhase.idle;
    }
    return reading?.call() ?? false;
  }

  ({_SourceKind kind, String id, String? title})? _pick() {
    final now = _source;
    ({_SourceKind kind, String id, String? title}) of(
      _SourceKind kind,
      String id,
    ) {
      final title = switch (kind) {
        _SourceKind.video => video?.titleOf(id),
        _SourceKind.audio => sound?.titleOf(id),
        _SourceKind.reading => null,
      };
      return (
        kind: kind,
        id: id,
        // An audio goes on without its card, and keeps its name.
        title:
            title ??
            (now != null && now.kind == kind && now.id == id
                ? now.title
                : null),
      );
    }

    if (_readingActive && _port.controlsReadAloud && reader?.active != null) {
      return of(_SourceKind.reading, 'read-aloud:${reader!.active}');
    }
    final heard = sound?.current;
    final moving = video?.current;
    if (_plays(moving)) return of(_SourceKind.video, moving!.activeId!);
    if (_port.controlsReadAloud) {
      if (sound?.loadingId case final loadingId? when sound!.asked(loadingId)) {
        return of(_SourceKind.audio, loadingId);
      }
    }
    if (_plays(heard)) {
      final id = heard!.activeId!;
      if (sound!.asked(id)) return of(_SourceKind.audio, id);
      if (!id.startsWith(CuePlayer.prefix)) return null;
    }
    if (_port.controlsReadAloud &&
        heard?.activeId != null &&
        heard!.status == AudioPlaybackStatus.loading &&
        sound!.asked(heard.activeId!)) {
      return of(_SourceKind.audio, heard.activeId!);
    }
    if (now == null || now.kind == _SourceKind.reading) return null;
    final state = _stateOf(now.kind);
    final stays =
        state != null &&
        state.isActive(now.id) &&
        !state.completed &&
        // It made way for a sound that is still being read.
        !(now.kind == _SourceKind.video && video!.cut(now.id)) &&
        (state.status == AudioPlaybackStatus.paused ||
            state.status == AudioPlaybackStatus.loading);
    return stays ? of(now.kind, now.id) : null;
  }

  void _serviceChanged(MediaServiceEvent event) {
    if (_disposed || event.token != _token) return;
    switch (event.state) {
      case MediaServiceState.foreground:
        _starting = false;
        _heldToken = event.token;
        if (_refusedToken == event.token) _refusedToken = null;
        _look();
      case MediaServiceState.stopped:
        _starting = false;
        if (_heldToken == event.token) _heldToken = null;
        if (event.reason == 'expired' || event.reason == 'dismissed') {
          _holdEndedToken = event.token;
        }
        _look();
      case MediaServiceState.failed:
        _starting = false;
        if (_heldToken == event.token) _heldToken = null;
        _refusedToken = event.token;
        final source = _source;
        if (_hidden && source != null && source.kind != _SourceKind.video) {
          if (source.kind == _SourceKind.reading) {
            final phase = reader?.phase;
            if (phase == ReadingPhase.playing ||
                phase == ReadingPhase.preparing) {
              unawaited(reader?.pause());
            }
            onBackgroundFailed?.call();
          } else {
            final state = sound?.current;
            if (sound?.loadingId == source.id) {
              unawaited(sound!.stop(id: source.id));
            } else if (_plays(state) && state!.isActive(source.id)) {
              sound!.pause(source.id);
            }
          }
        }
        _look();
    }
  }

  void _look() {
    if (_disposed) return;
    if (_readingActive && !_port.controlsReadAloud) {
      // On platforms without read-aloud controls, clear until reading ends.
      if (_shown != null) _send(null);
      return;
    }
    final before = _source;
    final source = _source = _pick();
    if (source == null) {
      _starting = false;
      _heldToken = null;
      _lostPermanentToken = null;
      _holdEndedToken = null;
      if (_shown != null) _send(null);
      return;
    }
    if (before?.id != source.id || before?.kind != source.kind) {
      _token++;
      _starting = false;
      _heldToken = null;
      _lostPermanentToken = null;
      _holdEndedToken = null;
      if (_refusedToken != null && _refusedToken != _token) {
        _refusedToken = null;
      }
    }

    final bool playing;
    final bool preparing;
    final bool holdForeground;
    final Duration position;
    final Duration duration;
    final String title;
    final String stop;

    if (source.kind == _SourceKind.reading) {
      final phase = reader!.phase;
      playing = phase == ReadingPhase.playing;
      preparing = phase == ReadingPhase.preparing;
      final resumed =
          (playing || preparing) &&
          (_shown?.token != _token || (!_shown!.playing && !_shown!.preparing));
      if (resumed) {
        _lostPermanentToken = null;
        _holdEndedToken = null;
      }
      final holdBlocked =
          _lostPermanentToken == _token || _holdEndedToken == _token;
      holdForeground =
          _port.controlsReadAloud &&
          (playing ||
              preparing ||
              (phase == ReadingPhase.paused && !holdBlocked));
      position = Duration.zero;
      duration = Duration.zero;
      title = readingTitle?.call(preparing) ?? fallbackTitle(false);
      stop = readingStopLabel?.call() ?? stopLabel();
    } else {
      final isVideo = source.kind == _SourceKind.video;
      final state = _stateOf(source.kind);
      final settled =
          state != null &&
          state.isActive(source.id) &&
          (state.status == AudioPlaybackStatus.playing ||
              state.status == AudioPlaybackStatus.paused);
      final loadingCard = !isVideo && !settled && sound?.loadingId == source.id;
      playing = !loadingCard && _plays(state);
      preparing =
          loadingCard ||
          (state != null &&
              state.isActive(source.id) &&
              state.status == AudioPlaybackStatus.loading);
      final resumed =
          (playing || preparing) &&
          (_shown?.token != _token || (!_shown!.playing && !_shown!.preparing));
      if (resumed) {
        _lostPermanentToken = null;
        _holdEndedToken = null;
      }
      final holdBlocked =
          _lostPermanentToken == _token || _holdEndedToken == _token;
      final paused =
          !playing &&
          !preparing &&
          state != null &&
          state.isActive(source.id) &&
          state.status == AudioPlaybackStatus.paused;
      // Video never uses the Android foreground service.
      holdForeground =
          _port.controlsReadAloud &&
          !isVideo &&
          (playing || preparing || (paused && !holdBlocked));
      position = loadingCard
          ? Duration.zero
          : (state?.position ?? Duration.zero);
      duration = loadingCard
          ? Duration.zero
          : (state?.duration ?? Duration.zero);
      title =
          (hideTitles() ? null : mediaControlsTitle(source.title)) ??
          fallbackTitle(isVideo);
      stop = stopLabel();
    }

    final canPlay = !(_hidden && _refusedToken == _token);
    if (holdForeground && _heldToken != _token && _refusedToken != _token) {
      _starting = true;
    } else if (!holdForeground) {
      _starting = false;
    }

    final next = NowPlaying(
      token: _token,
      title: title,
      stopLabel: stop,
      video: source.kind == _SourceKind.video,
      playing: playing,
      preparing: preparing,
      holdForeground: holdForeground,
      canPlay: canPlay,
      position: position,
      duration: duration,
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
        last.preparing != next.preparing ||
        last.holdForeground != next.holdForeground ||
        last.canPlay != next.canPlay ||
        last.duration != next.duration) {
      return true;
    }
    // Nothing goes on while paused or preparing: any move is a seek.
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
    // Foreground notifications never expire while held; ordinary paused
    // notifications renew before Android's 10-minute timeout.
    _again = now == null || now.playing || now.preparing || now.holdForeground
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
    if (_readingActive && !_port.controlsReadAloud) return;
    if (source.kind == _SourceKind.reading) {
      final controls = reader;
      if (controls == null) return;
      final active =
          controls.phase == ReadingPhase.playing ||
          controls.phase == ReadingPhase.preparing;
      final play = switch (command.action) {
        MediaAction.play => true,
        MediaAction.pause => false,
        MediaAction.toggle => !active,
        MediaAction.stop || MediaAction.seek => null,
      };
      if (play != null) {
        if (play && (active || !(_shown?.canPlay ?? false))) return;
        if (play) {
          _lostPermanentToken = null;
          _holdEndedToken = null;
        }
        unawaited(play ? controls.resume() : controls.pause());
        return;
      }
      if (command.action == MediaAction.stop) {
        unawaited(controls.stop());
      }
      // Seek is intentionally ignored for read aloud (#756).
      return;
    }

    final isVideo = source.kind == _SourceKind.video;
    final id = source.id;
    final state = _stateOf(source.kind);
    final loadingCard = !isVideo && sound?.loadingId == id;
    final playing = !loadingCard && _plays(state);
    final play = switch (command.action) {
      MediaAction.play => true,
      MediaAction.pause => false,
      MediaAction.toggle => !playing && !loadingCard,
      MediaAction.stop || MediaAction.seek => null,
    };
    if (play != null) {
      if (play && (playing || loadingCard || !(_shown?.canPlay ?? false))) {
        return;
      }
      if (loadingCard) {
        unawaited(sound!.stop(id: id));
        return;
      }
      if (play) {
        _lostPermanentToken = null;
        _holdEndedToken = null;
      }
      if (isVideo) {
        play ? video!.resume(id) : video!.pause(id);
      } else {
        play ? sound!.resume(id) : sound!.pause(id);
      }
      return;
    }
    if (command.action == MediaAction.stop) {
      unawaited(isVideo ? video!.stop(id: id) : sound!.stop(id: id));
      return;
    }
    if (loadingCard) return;
    final duration = state?.duration ?? Duration.zero;
    var to = command.position;
    if (to == null || duration <= Duration.zero) return;
    if (to < Duration.zero) to = Duration.zero;
    if (to > duration) to = duration;
    unawaited(isVideo ? video!.seek(to) : sound!.seek(id, to));
  }

  void lifecycle(AppLifecycleState state) {
    final hidden =
        state != AppLifecycleState.resumed &&
        // Another window, or the shade, is over it.
        state != AppLifecycleState.inactive;
    if (hidden == _hidden) return;
    _hidden = hidden;
    if (!hidden && _refusedToken != null) _refusedToken = null;
    _look();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _again?.cancel();
    sound?.removeListener(_look);
    video?.removeListener(_look);
    reader?.removeListener(_look);
    alsoFollow?.removeListener(_look);
    unawaited(_updates?.cancel());
    unawaited(_commands?.cancel());
    unawaited(_serviceEvents?.cancel());
    unawaited(_focusLossSub?.cancel());
    onDispose?.call();
    onDispose = null;
    unawaited(_sending.then((_) => _port.dispose()));
  }
}
