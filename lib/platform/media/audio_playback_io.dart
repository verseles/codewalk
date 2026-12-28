import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../shared/media/audio_playback.dart';
import '../../shared/media/cue_sound.dart';
import '../../shared/voice/speech_focus.dart';
import 'private_media_folder.dart';

AudioPlaybackPort createAudioPlaybackPort({Object? playbackFocus}) =>
    _NativeAudioPlayback(
      playbackFocus: playbackFocus is SpeechFocus ? playbackFocus : null,
    );

/// Single active inline audio player backed by `audioplayers`.
final class _NativeAudioPlayback implements AudioPlaybackPort {
  _NativeAudioPlayback({SpeechFocus? playbackFocus})
    : _playbackFocus = playbackFocus {
    _focusSub = _playbackFocus?.changes.listen(_onFocusChanged);
  }

  final SpeechFocus? _playbackFocus;
  StreamSubscription<SpeechFocusChange>? _focusSub;
  AudioPlayer? _player;
  final _updates = StreamController<AudioPlaybackState>.broadcast();
  final _subscriptions = <StreamSubscription<Object?>>[];
  AudioPlaybackState _state = const AudioPlaybackState();
  bool _disposed = false;
  bool _unsupportedRuntime = false;
  bool _audioContextSet = false;
  bool _externalFocusHeld = false;
  bool _holdingPlaybackFocus = false;
  bool _yieldedFocus = false;
  bool _lostDuringLoad = false;
  int _focusOp = 0;

  // Where the player plays from a file (iOS, macOS, Linux): the one file of
  // the audio now loaded, removed once another takes its place or playback
  // stops, so audio never piles up in the temporary folder (#541).
  File? _file;
  int _files = 0;
  final _folder = PrivateMediaFolder('codewalk_audio_');

  // The id of a start still under way, which a stop for another id spares.
  String? _starting;

  // Each start, stop or disposal supersedes the starts still under way.
  int _op = 0;

  @override
  bool get supported => !_unsupportedRuntime;

  @override
  bool get tracksHidden => !kIsWeb && Platform.isAndroid;

  @override
  AudioPlaybackState get current => _state;

  @override
  Stream<AudioPlaybackState> get updates => Stream.multi((listener) {
    listener.add(_state);
    final sub = _updates.stream.listen(listener.add, onDone: listener.close);
    listener.onCancel = sub.cancel;
  });

  static bool _isCue(String id) => id.startsWith(CuePlayer.prefix);

  bool _usesAppFocus(String id, {required bool focusHeld}) =>
      !kIsWeb &&
      Platform.isAndroid &&
      !focusHeld &&
      !_isCue(id) &&
      _playbackFocus != null;

  void _onFocusChanged(SpeechFocusChange change) {
    final activeId = _state.activeId;
    if (_disposed ||
        activeId == null ||
        _externalFocusHeld ||
        _isCue(activeId)) {
      return;
    }
    switch (change) {
      case SpeechFocusChange.lost:
        if (_state.status == AudioPlaybackStatus.loading) {
          _lostDuringLoad = true;
          _yieldedFocus = true;
        } else if (_state.status == AudioPlaybackStatus.playing) {
          _yieldedFocus = true;
          unawaited(_player?.pause());
        }
      case SpeechFocusChange.lostPermanent:
        _yieldedFocus = false;
        _holdingPlaybackFocus = false;
        if (_state.status == AudioPlaybackStatus.loading) {
          _lostDuringLoad = true;
        } else if (_state.status == AudioPlaybackStatus.playing) {
          unawaited(_player?.pause());
        }
      case SpeechFocusChange.regained:
        if (_yieldedFocus &&
            _state.status == AudioPlaybackStatus.loading &&
            _lostDuringLoad) {
          _yieldedFocus = false;
          _lostDuringLoad = false;
        } else if (_yieldedFocus &&
            _state.status == AudioPlaybackStatus.paused &&
            !_state.completed) {
          _yieldedFocus = false;
          unawaited(_player?.resume());
        }
    }
  }

  Future<bool> _takePlaybackFocus(int op) async {
    final focus = _playbackFocus;
    if (focus == null) return true;
    final granted = await focus.take();
    if (!granted) return false;
    if (op != _op || _disposed) {
      // Cancelled while awaiting the focus reply: release unless superseded.
      await focus.release();
      return false;
    }
    _holdingPlaybackFocus = true;
    _focusOp = op;
    return true;
  }

  Future<void> _releasePlaybackFocus({int? forOp}) async {
    if (forOp != null && _focusOp != forOp) return;
    _yieldedFocus = false;
    _lostDuringLoad = false;
    if (!_holdingPlaybackFocus) return;
    _holdingPlaybackFocus = false;
    await _playbackFocus?.release();
  }

  AudioPlayer _ensurePlayer() {
    final existing = _player;
    if (existing != null) return existing;
    final player = AudioPlayer();
    if (tracksHidden) {
      // FramePositionUpdater stops ticking when the app draws no frames;
      // TimerPositionUpdater keeps progress accurate with the screen off (#756).
      player.positionUpdater = TimerPositionUpdater(
        interval: const Duration(milliseconds: 500),
        getPosition: player.getCurrentPosition,
      );
    }
    _player = player;
    _subscriptions.addAll([
      player.onDurationChanged.listen((duration) {
        _emit(_state.copyWith(duration: duration));
      }),
      player.onPositionChanged.listen((position) {
        _emit(_state.copyWith(position: position));
      }),
      player.onPlayerStateChanged.listen((playerState) {
        if (_state.activeId == null) return;
        switch (playerState) {
          case PlayerState.playing:
            _emit(_state.copyWith(status: AudioPlaybackStatus.playing));
          case PlayerState.paused:
            _emit(_state.copyWith(status: AudioPlaybackStatus.paused));
          case PlayerState.stopped:
            if (!_externalFocusHeld) {
              unawaited(_releasePlaybackFocus(forOp: _op));
            }
            _emit(
              _state.copyWith(
                status: AudioPlaybackStatus.idle,
                position: Duration.zero,
              ),
            );
          case PlayerState.completed:
            if (!_externalFocusHeld) {
              unawaited(_releasePlaybackFocus(forOp: _op));
            }
            _emit(
              _state.copyWith(
                status: AudioPlaybackStatus.paused,
                position: _state.duration,
                completed: true,
              ),
            );
          case PlayerState.disposed:
            break;
        }
      }),
    ]);
    return player;
  }

  void _emit(AudioPlaybackState next) {
    if (_disposed || next == _state) return;
    _state = next;
    _updates.add(next);
  }

  @override
  Future<void> togglePlay({
    required String id,
    required Uint8List bytes,
    required String mimeType,
    bool focusHeld = false,
  }) async {
    if (_disposed || _unsupportedRuntime) return;
    final op = ++_op;
    File? mine;
    _starting = id;
    try {
      final player = _ensurePlayer();
      if (_state.activeId == id) {
        if (_state.status == AudioPlaybackStatus.playing) {
          _yieldedFocus = false;
          await player.pause();
          await _releasePlaybackFocus();
          return;
        }
        if (_state.status == AudioPlaybackStatus.paused) {
          _yieldedFocus = false;
          _lostDuringLoad = false;
          _externalFocusHeld = focusHeld;
          if (focusHeld) {
            // Ownership transferred to the caller; do not abandon its focus.
            _holdingPlaybackFocus = false;
          } else if (_usesAppFocus(id, focusHeld: false) &&
              !await _takePlaybackFocus(op)) {
            return;
          }
          if (op != _op || _disposed) return;
          if (_state.duration > Duration.zero &&
              _state.position >= _state.duration) {
            await player.seek(Duration.zero);
          }
          await player.resume();
          return;
        }
      }
      if (focusHeld) {
        // Ownership transferred before stopping the prior card audio so
        // PlayerState.stopped never releases the caller's newly acquired focus.
        _holdingPlaybackFocus = false;
        _externalFocusHeld = true;
      }
      await player.stop();
      // A later start or stop owns the player, and maybe a file, by now.
      if (op != _op) return;
      await _release();
      if (op != _op) return;
      _yieldedFocus = false;
      _lostDuringLoad = false;
      _externalFocusHeld = focusHeld;
      _emit(
        AudioPlaybackState(activeId: id, status: AudioPlaybackStatus.loading),
      );
      final (source, file) = await _source(bytes, mimeType);
      mine = file;
      // Stopped, replaced or disposed meanwhile: this audio never plays.
      if (op != _op || _disposed) {
        await _delete(file);
        return;
      }
      _file = file;
      await _ensureNoPluginFocus(player);
      if (op != _op || _disposed) return;
      if (focusHeld) {
        _holdingPlaybackFocus = false;
      } else if (_usesAppFocus(id, focusHeld: false)) {
        if (!await _takePlaybackFocus(op)) {
          if (op == _op) await _failed(op, id, mine);
          return;
        }
      } else {
        await _releasePlaybackFocus();
      }
      if (op != _op || _disposed) return;
      if (_lostDuringLoad) {
        await player.setSource(source);
        if (op != _op || _disposed) return;
        _emit(_state.copyWith(status: AudioPlaybackStatus.paused));
        return;
      }
      await player.play(source);
      if (op == _op && _lostDuringLoad) {
        await player.pause();
      }
    } on MissingPluginException {
      _unsupportedRuntime = true;
      await _failed(op, id, mine);
    } on Object {
      // Audio that cannot play leaves no file behind.
      await _failed(op, id, mine);
    } finally {
      if (op == _op) _starting = null;
    }
  }

  /// On Android the app owns audio focus via `SpeechFocusBridge`, so
  /// `audioplayers` must never ask for focus of its own (#667, #756).
  Future<void> _ensureNoPluginFocus(AudioPlayer player) async {
    if (kIsWeb || !Platform.isAndroid || _audioContextSet) return;
    try {
      await player.setAudioContext(
        AudioContext(
          android: const AudioContextAndroid(
            audioFocus: AndroidAudioFocus.none,
          ),
        ),
      );
      _audioContextSet = true;
    } on Object {
      // The audio plays with the context it had.
    }
  }

  /// Reports start [op] of [id] as failed, unless a later start or stop
  /// owns the player by then: its state and file are left alone.
  Future<void> _failed(int op, String id, File? mine) async {
    if (op != _op) return _delete(mine);
    await _releasePlaybackFocus();
    await _release();
    if (op != _op) return;
    _emit(AudioPlaybackState(activeId: id, status: AudioPlaybackStatus.error));
  }

  @override
  Future<void> seek(Duration position) async {
    if (_disposed || _player == null || _state.activeId == null) return;
    try {
      await _player!.seek(position);
      _emit(_state.copyWith(position: position));
    } on Object {
      // Ignore seek errors on unsupported streams.
    }
  }

  /// The player's source for [bytes]: the bytes themselves where the
  /// platform takes them, else a file of this app's own, which audioplayers
  /// would otherwise write and never remove.
  Future<(Source, File?)> _source(Uint8List bytes, String mimeType) async {
    if (kIsWeb || !(Platform.isIOS || Platform.isMacOS || Platform.isLinux)) {
      return (BytesSource(bytes, mimeType: mimeType), null);
    }
    final folder = await _folder.open();
    final extension = switch (mimeType) {
      'audio/wav' || 'audio/x-wav' => 'wav',
      'audio/ogg' => 'ogg',
      'audio/aac' => 'aac',
      'audio/flac' => 'flac',
      'audio/mp4' || 'audio/m4a' => 'm4a',
      _ => 'mp3',
    };
    final file = File(
      '${folder.path}${Platform.pathSeparator}play-${_files++}.$extension',
    );
    try {
      await file.writeAsBytes(bytes, flush: true);
    } on Object {
      // A file written in part goes too.
      await _delete(file);
      rethrow;
    }
    return (DeviceFileSource(file.path, mimeType: mimeType), file);
  }

  Future<void> _release() {
    final file = _file;
    _file = null;
    return _delete(file);
  }

  static Future<void> _delete(File? file) async {
    if (file == null) return;
    try {
      await file.delete();
    } on FileSystemException {
      // Gone already, or removed with the folder.
    }
  }

  @override
  Future<void> stop({String? id}) async {
    if (_disposed) return;
    // Only that audio: the one starting, or the one playing when nothing
    // starts in its place.
    if (id != null &&
        _starting != id &&
        (_starting != null || _state.activeId != id)) {
      return;
    }
    final op = ++_op;
    _starting = null;
    await _releasePlaybackFocus();
    try {
      await _player?.stop();
    } on Object {
      // Best-effort stop.
    }
    // A start made meanwhile owns the player and its file.
    if (op != _op) return;
    await _release();
    if (op != _op) return;
    _emit(const AudioPlaybackState());
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _op++;
    await _focusSub?.cancel();
    _focusSub = null;
    await _releasePlaybackFocus();
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
    try {
      await _player?.dispose();
    } on Object {
      // Best-effort dispose.
    }
    _player = null;
    await _release();
    await _folder.remove();
    await _updates.close();
  }
}
