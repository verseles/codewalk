import 'dart:async';

import 'package:codewalk/shared/media/audio_file.dart';
import 'package:codewalk/shared/media/video_file.dart';
import 'package:codewalk/shared/media/video_playback.dart';
import 'package:codewalk/shared/rendering/markdown_image_loader.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../files/files_fakes.dart';

export 'fake_sound.dart';

/// The first bytes of an MPEG-4 movie, and some more.
final mp4 = Uint8List.fromList([
  ...[0, 0, 0, 24],
  ...'ftypisom'.codeUnits,
  ...List.filled(80, 0),
]);

class FakeCopy implements StagedVideo {
  FakeCopy(this.bytes, this.extension);
  final List<int> bytes;
  final String extension;
  bool discarded = false;
  @override
  Future<void> discard() async => discarded = true;
}

class FakeVideo implements VideoPlayerHandle {
  FakeVideo(this.copy);
  final FakeCopy copy;
  @override
  final ValueNotifier<VideoState> state = ValueNotifier(
    const VideoState(duration: Duration(seconds: 60), aspectRatio: 9 / 16),
  );
  bool muted = false;

  /// What it cannot do, by name.
  final faults = <String>{};

  /// How many more Plays need a tap of their own.
  int refusals = 0;

  /// What waits for its completer first, by name.
  final held = <String, Completer<void>>{};

  Future<void> _do(String what, void Function() change) async {
    await held[what]?.future;
    if (faults.contains(what)) throw StateError(what);
    change();
  }

  bool disposed = false;
  final sought = <Duration>[];

  void _set({bool? playing, Duration? position, bool failed = false}) {
    final now = state.value;
    state.value = VideoState(
      playing: playing ?? now.playing,
      position: position ?? now.position,
      duration: now.duration,
      aspectRatio: now.aspectRatio,
      failed: failed,
    );
  }

  void complete() => state.value = VideoState(
    position: state.value.duration,
    duration: state.value.duration,
    completed: true,
  );

  void at(Duration position) => _set(position: position);
  void fail() => _set(playing: false, failed: true);

  @override
  Widget view() => const SizedBox.expand(key: ValueKey('fake-picture'));
  @override
  Future<void> play() async {
    if (refusals > 0) throw const VideoPlayRefused();
    if (disposed) throw StateError('Played while disposed');
    await _do('play', () => _set(playing: true));
  }

  @override
  Future<void> pause() => _do('pause', () => _set(playing: false));
  @override
  Future<void> seek(Duration position) => _do('seek', () {
    sought.add(position);
    _set(position: position);
  });

  @override
  Future<void> setMuted(bool muted) => _do('mute', () => this.muted = muted);
  @override
  Future<void> dispose() async {
    await held['dispose']?.future;
    // The copy outlives its player, as an open file must.
    if (copy.discarded) throw StateError('Discarded while open');
    disposed = true;
  }
}

class FakeVideos implements VideoPlaybackPort {
  @override
  Set<String> extensions = videoFileExtensions;
  final copies = <FakeCopy>[];
  int received = 0;
  final opened = <FakeVideo>[];
  bool broken = false;

  /// The next open waits for it.
  Completer<void>? opening;
  int refusals = 0;
  @override
  bool pausesWhenMoved = false;

  FakeVideo get last => opened.last;

  @override
  Future<StagedVideo> receive(
    Stream<List<int>> chunks, {
    required String extension,
    void Function(int total)? onReceived,
  }) async {
    received++;
    final bytes = <int>[];
    await for (final chunk in chunks) {
      bytes.addAll(chunk);
      onReceived?.call(bytes.length);
    }
    copies.add(FakeCopy(bytes, extension));
    return copies.last;
  }

  @override
  Future<VideoPlayerHandle> open(StagedVideo video) async {
    if (broken) throw StateError('No decoder');
    // One decoder at a time.
    if (opened.any((video) => !video.disposed)) throw StateError('Two open');
    await opening?.future;
    opened.add(FakeVideo(video as FakeCopy)..refusals = refusals);
    if (refusals > 0) refusals--;
    return opened.last;
  }

  @override
  Future<void> sweep() async {}
  @override
  Future<void> dispose() async {}
}

/// A project whose files are copied out in pieces, up to [maxExportBytes].
class FakeExports extends ProjectFake implements ProjectFileExporter {
  FakeExports(super.files, {this.maxExportBytes});
  @override
  final int? maxExportBytes;

  /// The size told for every file; its own when null.
  int? size;
  final downloads = <(String, int)>[];

  @override
  ProjectFileRead<ProjectFileDownload> download(
    String path, {
    required int maxBytes,
  }) {
    downloads.add((path, maxBytes));
    final bytes = contents[path]!;
    final size = this.size ?? bytes.length;
    return FakeRead(
      Future.sync(() {
        if (size > maxBytes) {
          throw ProjectFileException(ProjectFileFailure.tooLarge, size: size);
        }
        return ProjectFileDownload(chunks: Stream.value(bytes), size: size);
      }),
    );
  }
}

/// A download whose test decides what arrives.
class FakeDownload implements ProjectFileRead<ProjectFileDownload> {
  final answer = Completer<ProjectFileDownload>();
  bool cancelled = false;

  void give(List<int> bytes) => answer.complete(
    ProjectFileDownload(chunks: Stream.value(bytes), size: bytes.length),
  );

  @override
  Future<ProjectFileDownload> get result => answer.future;
  @override
  void cancel() => cancelled = true;
}

class FakeWeb
    implements
        ExternalImageFetcher,
        ExternalAudioFetcher,
        ExternalVideoFetcher {
  final asked = <(String, int)>[];
  final reads = <FakeDownload>[];

  @override
  MarkdownImageRead<Uint8List> fetch(Uri uri, {required int maxBytes}) =>
      throw StateError('A video fetched as a picture: $uri');
  @override
  MarkdownImageRead<Uint8List> fetchAudio(Uri uri, {required int maxBytes}) =>
      throw StateError('A video fetched as an audio: $uri');
  @override
  ProjectFileRead<ProjectFileDownload> fetchVideo(
    Uri uri, {
    required int maxBytes,
  }) {
    asked.add(('$uri', maxBytes));
    reads.add(FakeDownload());
    return reads.last;
  }
}
