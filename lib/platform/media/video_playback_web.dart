import 'dart:js_interop';
import 'dart:typed_data';

import 'package:video_player/video_player.dart';
import 'package:web/web.dart' as web;

import '../../shared/media/video_file.dart';
import '../../shared/media/video_playback.dart';
import 'video_player_handle.dart';

VideoPlaybackPort? createVideoPlaybackPort() => const WebVideoPlayback();

/// Plays copies the browser keeps as blobs, with its own `<video>`. That
/// element is never given a web address: it would send the site its cookies
/// and follow any redirect.
final class WebVideoPlayback implements VideoPlaybackPort {
  const WebVideoPlayback();

  static const _joinBytes = 4 * 1024 * 1024;

  /// Which of them a browser plays is its own; a file it cannot play says so.
  @override
  Set<String> get extensions => videoFileExtensions;

  @override
  Future<StagedVideo> receive(
    Stream<List<int>> chunks, {
    required String extension,
    void Function(int total)? onReceived,
  }) async {
    // The browser keeps a blob outside the page's memory, so the pieces join
    // one every few megabytes and never pile up here.
    final blobs = <web.Blob>[];
    var parts = <JSUint8Array>[];
    var held = 0;
    void join() {
      if (parts.isNotEmpty) blobs.add(web.Blob(parts.toJS));
      parts = [];
      held = 0;
    }

    var total = 0;
    await for (final chunk in chunks) {
      parts.add((chunk is Uint8List ? chunk : Uint8List.fromList(chunk)).toJS);
      if ((held += chunk.length) >= _joinBytes) join();
      onReceived?.call(total += chunk.length);
    }
    join();
    final blob = web.Blob(
      blobs.toJS,
      // Browsers that play a QuickTime file know it by MPEG-4's name.
      web.BlobPropertyBag(
        type: extension == 'webm' ? 'video/webm' : 'video/mp4',
      ),
    );
    return _BlobVideo(web.URL.createObjectURL(blob));
  }

  @override
  Future<VideoPlayerHandle> open(StagedVideo video) => VideoPluginHandle.open(
    VideoPlayerController.networkUrl(Uri.parse((video as _BlobVideo).url)),
    playMayBeRefused: true,
  );

  /// An element that leaves the page pauses.
  @override
  bool get pausesWhenMoved => true;

  @override
  Future<void> sweep() async {}

  @override
  Future<void> dispose() async {}
}

final class _BlobVideo implements StagedVideo {
  _BlobVideo(this.url);
  final String url;

  @override
  Future<void> discard() async => web.URL.revokeObjectURL(url);
}
