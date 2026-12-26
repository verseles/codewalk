import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import '../rendering/markdown_image_loader.dart';
import '../rendering/markdown_image_source.dart';
import '../sessions/session_project_files.dart';
import 'audio_file.dart' show fileExtension;
import 'file_export.dart' show mobileExportBytes;
import 'video_playback.dart';

/// The most bytes of a video copied here to play it (#736): several minutes
/// of a screen recording, and what a phone's cache can spare. It goes to a
/// file in pieces, never whole in memory where the harness sends pieces.
const maxVideoFileBytes = 100 * 1024 * 1024;

/// The videos the app shows a player for, by extension. Each platform says
/// which of them it plays itself ([VideoPlaybackPort.extensions]).
const videoFileExtensions = {'mp4', 'm4v', 'webm', 'mov'};

/// Whether [name] says it is a video; its bytes confirm it later.
bool isVideoFileName(String name) =>
    name.contains('.') && videoFileExtensions.contains(fileExtension(name));

/// Bytes that are no video, whatever the name says.
class NotVideo implements Exception {
  const NotVideo();
}

/// A video over the [limit] of where it comes from.
class VideoTooLarge implements Exception {
  const VideoTooLarge(this.limit, {this.sizeless = false});
  final int limit;

  /// The limit is this low because the server tells no file sizes.
  final bool sizeless;
}

/// A video over [mobileExportBytes] on a mobile network, which is asked
/// about first; [size] is null when unknown.
class MobileVideo implements Exception {
  const MobileVideo(this.size);
  final int? size;
}

const _headBytes = 64;

/// Whether [head], the first bytes of a file, are those of an MPEG-4 or
/// QuickTime movie, or of a WebM.
bool isVideoHead(Uint8List head) {
  if (head.length < 8) return false;
  if (head[0] == 0x1A &&
      head[1] == 0x45 &&
      head[2] == 0xDF &&
      head[3] == 0xA3) {
    // A Matroska file starts the same, under another name.
    return String.fromCharCodes(head.take(_headBytes)).contains('webm');
  }
  return const {
    'ftyp', // Before it, QuickTime files began with any of the others.
    'moov',
    'mdat',
    'wide',
    'free',
    'skip',
  }.contains(String.fromCharCodes(head, 4, 8));
}

Stream<List<int>> _checked(Stream<List<int>> chunks) async* {
  final head = BytesBuilder(copy: false);
  var passed = false;
  Uint8List check() {
    final bytes = head.takeBytes();
    if (!isVideoHead(bytes)) throw const NotVideo();
    passed = true;
    return bytes;
  }

  await for (final chunk in chunks) {
    if (passed) {
      yield chunk;
      continue;
    }
    head.add(chunk);
    if (head.length >= _headBytes) yield check();
  }
  if (!passed) yield check();
}

/// Fetches the video of an `http`/`https` link (#736) in pieces, under the
/// rules of linked audio. Players get the copy, never the address: they
/// follow redirects by themselves, to any address.
abstract interface class ExternalVideoFetcher {
  /// Fails, in its result or its bytes, with a `MarkdownImageException`.
  ProjectFileRead<ProjectFileDownload> fetchVideo(
    Uri uri, {
    required int maxBytes,
  });
}

/// Whether [error] refused a file for its size.
bool isTooLarge(Object error) => switch (error) {
  ProjectFileException(:final failure) =>
    failure == ProjectFileFailure.tooLarge,
  MarkdownImageException(:final failure) =>
    failure == MarkdownImageFailure.tooLarge,
  _ => false,
};

/// Where one video comes from, and the most bytes it gives of one.
typedef VideoSource = ({
  int limit,
  ProjectFileRead<ProjectFileDownload> Function(int maxBytes) download,
});

/// The file of [files] at [path]; what copies it may take less than
/// [maxVideoFileBytes].
VideoSource projectVideo(ProjectFiles files, String path) {
  final exporter = files is ProjectFileExporter
      ? files as ProjectFileExporter
      : projectFileExporterOf(null, files)!;
  return (
    limit: math.min(
      maxVideoFileBytes,
      exporter.maxExportBytes ?? maxVideoFileBytes,
    ),
    download: (maxBytes) => exporter.download(path, maxBytes: maxBytes),
  );
}

/// The web address [uri].
VideoSource webVideo(ExternalVideoFetcher fetcher, Uri uri) => (
  limit: maxVideoFileBytes,
  download: (maxBytes) => fetcher.fetchVideo(uri, maxBytes: maxBytes),
);

/// Copies one video here, to be played. Its [result] fails with what the
/// download failed with, [NotVideo], [VideoTooLarge] or [MobileVideo]. The
/// copy is its own, and [cancel] removes it, until whoever asked takes it.
final class VideoRead {
  VideoRead(
    this._port,
    this._source, {
    required this.extension,
    this.onMobileNetwork,
    this.onProgress,
  });

  final VideoPlaybackPort _port;
  final VideoSource _source;
  final String extension;

  /// Asked before a video that may be large; null once the person agreed.
  final Future<bool> Function()? onMobileNetwork;

  /// How much is here, from 0 to 1; null when the size is unknown.
  final void Function(double? part)? onProgress;

  ProjectFileRead<ProjectFileDownload>? _read;
  StagedVideo? _copy;
  bool _cancelled = false;

  late final Future<StagedVideo> result = _run();

  void cancel() {
    _cancelled = true;
    _read?.cancel();
    unawaited(_copy?.discard());
  }

  void _alive() {
    if (_cancelled) {
      throw const ProjectFileException(ProjectFileFailure.cancelled);
    }
  }

  Future<StagedVideo> _copyOf(int maxBytes) async {
    _alive();
    final file = await (_read = _source.download(maxBytes)).result;
    // Its bytes ended with the read.
    _alive();
    final size = file.size;
    final StagedVideo copy;
    try {
      copy = _copy = await _port.receive(
        _checked(file.chunks),
        extension: extension,
        onReceived: (total) {
          if (!_cancelled) {
            onProgress?.call(
              size == null || size <= 0 ? null : (total / size).clamp(0, 1),
            );
          }
        },
      );
    } on Object {
      _read?.cancel();
      rethrow;
    }
    if (_cancelled) await copy.discard();
    _alive();
    return copy;
  }

  Future<StagedVideo> _run() async {
    final limit = _source.limit;
    final asks =
        limit > mobileExportBytes && (await onMobileNetwork?.call() ?? false);
    try {
      return await _copyOf(asks ? mobileExportBytes : limit);
    } on Object catch (error) {
      if (isTooLarge(error)) {
        final size = switch (error) {
          ProjectFileException(:final size) ||
          MarkdownImageException(:final size) => size,
          _ => null,
        };
        throw asks && (size == null || size <= limit)
            ? MobileVideo(size)
            : VideoTooLarge(limit);
      }
      if (error is! ProjectFileException ||
          error.failure != ProjectFileFailure.unknownSize) {
        rethrow;
      }
      // A server that tells no file sizes gives a video what it gives a
      // picture.
      try {
        return await _copyOf(maxMarkdownImageBytes);
      } on Object catch (again) {
        throw isTooLarge(again)
            ? const VideoTooLarge(maxMarkdownImageBytes, sizeless: true)
            : again;
      }
    }
  }
}
