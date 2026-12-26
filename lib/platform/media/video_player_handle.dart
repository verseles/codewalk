import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';

import '../../shared/media/video_playback.dart';

/// A `video_player` controller of a copy made here.
final class VideoPluginHandle implements VideoPlayerHandle {
  VideoPluginHandle._(this._controller, this._mayBeRefused) {
    _controller.addListener(_changed);
    _changed();
  }

  /// Opens [controller]; one that fails leaves nothing behind.
  static Future<VideoPlayerHandle> open(
    VideoPlayerController controller, {
    bool playMayBeRefused = false,
  }) async {
    try {
      await controller.initialize().timeout(const Duration(seconds: 30));
      // Windows tells a video it cannot open this way, and fails nothing.
      if (!controller.value.isInitialized || controller.value.hasError) {
        throw StateError('The video did not open');
      }
      return VideoPluginHandle._(controller, playMayBeRefused);
    } on Object {
      await _end(controller);
      rethrow;
    }
  }

  /// A controller that was never created does not end its disposal.
  static Future<void> _end(VideoPlayerController controller) async {
    try {
      await controller.dispose().timeout(const Duration(seconds: 5));
    } on Object {
      // Its player is gone, or never was.
    }
  }

  final VideoPlayerController _controller;
  final _state = ValueNotifier(const VideoState());
  bool _disposed = false;

  /// A browser's refusal to play reaches the controller as any other error
  /// does, and ends it; one that comes with a Play is taken for a refusal.
  final bool _mayBeRefused;
  bool _starting = false;

  void _changed() {
    final value = _controller.value;
    if (value.hasError && _starting) return;
    _state.value = VideoState(
      playing: value.isPlaying,
      position: value.position,
      duration: value.duration,
      // Only sound, or a size not told, has none.
      aspectRatio: value.size.isEmpty ? 16 / 9 : value.aspectRatio,
      completed: value.isCompleted,
      failed: value.hasError,
    );
  }

  @override
  ValueListenable<VideoState> get state => _state;

  @override
  Widget view() => VideoPlayer(_controller);

  @override
  Future<void> play() async {
    _starting = _mayBeRefused;
    try {
      await _controller.play();
      // The error comes as an event of its own.
      if (_starting) await Future<void>.delayed(Duration.zero);
    } on Object {
      // Some browsers throw what others tell as an event.
      if (_mayBeRefused && !_disposed) throw const VideoPlayRefused();
      rethrow;
    } finally {
      _starting = false;
    }
    if (_mayBeRefused && !_disposed && _controller.value.hasError) {
      throw const VideoPlayRefused();
    }
  }

  @override
  Future<void> pause() => _controller.pause();

  @override
  Future<void> seek(Duration position) => _controller.seekTo(position);

  @override
  Future<void> setMuted(bool muted) => _controller.setVolume(muted ? 0 : 1);

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _controller.removeListener(_changed);
    await _end(_controller);
    _state.dispose();
  }
}
