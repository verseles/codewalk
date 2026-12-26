import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// What an open video shows now.
@immutable
final class VideoState {
  const VideoState({
    this.playing = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.aspectRatio = 16 / 9,
    this.completed = false,
    this.failed = false,
  });

  final bool playing;
  final Duration position;
  final Duration duration;
  final double aspectRatio;

  /// It played to its end, and rests there.
  final bool completed;
  final bool failed;

  @override
  bool operator ==(Object other) =>
      other is VideoState &&
      other.playing == playing &&
      other.position == position &&
      other.duration == duration &&
      other.aspectRatio == aspectRatio &&
      other.completed == completed &&
      other.failed == failed;

  @override
  int get hashCode =>
      Object.hash(playing, position, duration, aspectRatio, completed, failed);
}

/// A browser starts no sound on its own: Safari lets only the tap itself do
/// it, and by the time a video is copied that tap is past.
class VideoPlayRefused implements Exception {
  const VideoPlayRefused();
}

/// One open video, which holds a decoder until it is disposed.
abstract interface class VideoPlayerHandle {
  ValueListenable<VideoState> get state;

  /// Its picture, which one place shows at a time.
  Widget view();

  /// Fails with [VideoPlayRefused] when it needs a tap of its own.
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> setMuted(bool muted);
  Future<void> dispose();
}

/// A video copied here to be played.
abstract interface class StagedVideo {
  /// Removes the copy; safe to call again.
  Future<void> discard();
}

/// The platform's video player (#736). It only ever plays copies made here.
abstract interface class VideoPlaybackPort {
  /// The extensions it plays; empty where the app has no player and the
  /// device's own one is used.
  Set<String> get extensions;

  /// Keeps [chunks] as a private copy; when they fail nothing is left behind
  /// and the error goes on.
  Future<StagedVideo> receive(
    Stream<List<int>> chunks, {
    required String extension,
    void Function(int total)? onReceived,
  });

  /// Opens [video], paused at its start; fails when it cannot be played.
  Future<VideoPlayerHandle> open(StagedVideo video);

  /// Whether a video stops by itself when its picture changes place.
  bool get pausesWhenMoved;

  /// Removes the copies earlier runs left.
  Future<void> sweep();
  Future<void> dispose();
}
