import 'dart:io';

import 'package:video_player/video_player.dart';

import '../../shared/media/video_file.dart';
import '../../shared/media/video_playback.dart';
import 'private_media_folder.dart';
import 'video_player_handle.dart';

VideoPlaybackPort? createVideoPlaybackPort() => NativeVideoPlayback();

/// Plays copies in a private temporary folder with the system's own decoders:
/// ExoPlayer on Android, AVFoundation on macOS and Media Foundation on
/// Windows. Linux has no player here: GStreamer's H.264 decoder is a package
/// people install themselves.
final class NativeVideoPlayback implements VideoPlaybackPort {
  NativeVideoPlayback({String? platform, Future<Directory> Function()? base})
    : _platform = platform ?? Platform.operatingSystem,
      _folder = PrivateMediaFolder(
        'codewalk_video_',
        // Android runs the app once, so what is there is a leftover; a
        // desktop may have another window playing.
        keep: (platform ?? Platform.operatingSystem) == 'android'
            ? Duration.zero
            : const Duration(days: 1),
        base: base,
      );

  final String _platform;
  final PrivateMediaFolder _folder;
  int _copies = 0;

  @override
  Set<String> get extensions => switch (_platform) {
    'android' || 'windows' => videoFileExtensions,
    // AVFoundation opens no WebM.
    'macos' => const {'mp4', 'm4v', 'mov'},
    _ => const {},
  };

  @override
  Future<StagedVideo> receive(
    Stream<List<int>> chunks, {
    required String extension,
    void Function(int total)? onReceived,
  }) async {
    _VideoFile? copy;
    // Its file may fail to open before anything listens.
    var taken = false;
    var total = 0;
    Stream<List<int>> pieces() async* {
      taken = true;
      await for (final chunk in chunks) {
        onReceived?.call(total += chunk.length);
        yield chunk;
      }
    }

    try {
      final folder = await _folder.open();
      final file = File(
        '${folder.path}${Platform.pathSeparator}play-${_copies++}.$extension',
      );
      copy = _VideoFile(file);
      final sink = file.openWrite();
      try {
        await sink.addStream(pieces());
      } on Object {
        try {
          await sink.close();
        } on Object {
          // Closed by the failure itself, which is the one to tell.
        }
        rethrow;
      }
      await sink.close();
      return copy;
    } on Object {
      // The bytes have one listener: a copy that never started ends them.
      if (!taken) {
        chunks.listen(null, onError: (Object _) {}).cancel().ignore();
      }
      await copy?.discard();
      rethrow;
    }
  }

  @override
  Future<VideoPlayerHandle> open(StagedVideo video) => VideoPluginHandle.open(
    VideoPlayerController.file((video as _VideoFile).file),
  );

  @override
  bool get pausesWhenMoved => false;

  @override
  Future<void> sweep() => _folder.sweep();

  @override
  Future<void> dispose() => _folder.remove();
}

final class _VideoFile implements StagedVideo {
  _VideoFile(this.file);
  final File file;

  @override
  Future<void> discard() async {
    try {
      await file.delete();
    } on FileSystemException {
      // Gone already, or swept with its folder.
    }
  }
}
