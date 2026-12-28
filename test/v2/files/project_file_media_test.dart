import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk/features/files/project_file_media.dart';
import 'package:codewalk/features/files/project_file_text.dart';
import 'package:codewalk/features/files/project_files_page.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
import 'package:codewalk/shared/media/audio_file.dart';
import 'package:codewalk/shared/media/audio_playback.dart';
import 'package:codewalk/shared/media/file_export.dart';
import 'package:codewalk/shared/media/video_playback.dart';
import 'package:codewalk/shared/rendering/markdown_image_source.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk/shared/widgets/image_bytes_lightbox.dart';
import 'package:codewalk/shared/widgets/video_player_card.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../shared/video_fakes.dart';
import 'files_fakes.dart';

final _l = V2LocalizationsEn();
final _picture = find.byType(ImageBytesZoomView);
final _play = find.byKey(const ValueKey('attachment-audio-play-file'));
final _retry = find.byKey(const ValueKey('files-retry-file'));

/// A PNG header that claims [width] by [height] pixels.
Uint8List _pngHeader(int width, int height) => Uint8List.fromList([
  ...[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
  ...[0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52],
  ...(ByteData(8)
        ..setUint32(0, width)
        ..setUint32(4, height))
      .buffer
      .asUint8List(),
  ...[8, 2, 0, 0, 0],
]);

final _mp3 = [0x49, 0x44, 0x33, ...List.filled(40, 0)];

class _Player implements AudioPlaybackPort {
  _Player({this.supported = true});
  @override
  final bool supported;
  @override
  bool get tracksHidden => false;
  final _updates = StreamController<AudioPlaybackState>.broadcast();
  final played = <(String, String)>[];
  final stopped = <String?>[];
  @override
  AudioPlaybackState current = const AudioPlaybackState();
  @override
  Stream<AudioPlaybackState> get updates => _updates.stream;
  @override
  Future<void> togglePlay({
    required String id,
    required Uint8List bytes,
    required String mimeType,
    bool focusHeld = false,
  }) async {
    played.add((id, mimeType));
    _updates.add(
      current = AudioPlaybackState(
        activeId: id,
        status: AudioPlaybackStatus.playing,
      ),
    );
  }

  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> stop({String? id}) async => stopped.add(id);
  @override
  Future<void> dispose() async {}
}

class _Opens implements FileExportPort {
  @override
  Set<FileExportAction> actionsFor(String name) => {FileExportAction.open};
  @override
  int maxBytesFor(FileExportAction action) => 1 << 30;
  @override
  Future<bool> onMobileNetwork() async => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  test('a name tells a picture or an audio, a player or none', () {
    ProjectFileMediaKind? kind(
      String name, {
      bool audio = true,
      Set<String> videos = const {},
    }) => projectFileMediaKind(name, audio: audio, videos: videos);
    expect(kind('a.PNG'), ProjectFileMediaKind.image);
    expect(kind('a.b.webp'), ProjectFileMediaKind.image);
    expect(kind('a.opus'), ProjectFileMediaKind.audio);
    expect(kind('a.opus', audio: false), isNull);
    expect(kind('a.mp4', videos: {'mp4'}), ProjectFileMediaKind.video);
    expect(kind('a.webm', videos: {'mp4'}), isNull);
    for (final name in ['a.svg', 'a.pdf', 'a.mp4', 'a.txt', 'a', '']) {
      expect(kind(name), isNull, reason: name);
    }
  });

  test('audio is what its bytes say, not its name', () {
    String? mime(String name, List<int> bytes) =>
        audioFileMime(name, Uint8List.fromList(bytes));
    expect(mime('a.mp3', _mp3), 'audio/mpeg');
    expect(mime('a.mp3', [0xFF, 0xFB, 0x90, 0]), 'audio/mpeg');
    expect(mime('a.aac', [0xFF, 0xF1, 0x50, 0]), 'audio/aac');
    expect(mime('a.flac', utf8.encode('fLaC....')), 'audio/flac');
    expect(mime('a.opus', utf8.encode('OggS....')), 'audio/ogg');
    expect(
      mime('a.m4a', [0, 0, 0, 24, ...utf8.encode('ftypM4A ')]),
      'audio/mp4',
    );
    // UTF-16 text, a Git LFS pointer, a picture, a program and nothing.
    expect(mime('a.mp3', [0xFF, 0xFE, 0x61, 0]), isNull);
    expect(mime('a.mp3', utf8.encode('version https://git-lfs')), isNull);
    expect(mime('a.mp3', pngBytes), isNull);
    expect(mime('a.mp3', [0x4D, 0x5A, 0x90, 0]), isNull);
    expect(mime('a.mp3', const []), isNull);
  });

  group('pictures', () {
    testWidgets('one shows, and only while its tab is the active one', (
      tester,
    ) async {
      useWindow(tester);
      final files = ProjectFake({'a.png': pngBytes, 'b.txt': 'text'});
      await openFrom(
        tester,
        (context) => showProjectFiles(context, files, file: 'a.png'),
      );
      expect(_picture, findsOneWidget);
      expect(files.reads, [('a.png', maxMarkdownImageBytes)]);
      await tester.tap(find.byKey(const ValueKey('files-entry-b.txt')));
      await tester.pumpAndSettle();
      expect(_picture, findsNothing);
      // Back on it, the picture is read again.
      await tester.tap(find.byKey(const ValueKey('files-tab-a.png')));
      await tester.pumpAndSettle();
      expect(_picture, findsOneWidget);
      expect(files.reads.where((read) => read.$1 == 'a.png'), hasLength(2));
    });

    testWidgets('a broken, too large or too big one says so', (tester) async {
      useWindow(tester);
      final files = ProjectFake({
        'heavy.png': Uint8List(maxMarkdownImageBytes + 1),
        'huge.png': _pngHeader(6000, 5000),
        'broken.png': _pngHeader(0, 0),
        'large-not.png': List.filled(ProjectFileText.maxBytes + 1, 0x61),
        'lfs.png': 'version https://git-lfs.github.com/spec/v1',
      });
      await openFrom(tester, (context) => showProjectFiles(context, files));
      for (final (name, text) in [
        ('heavy.png', _l.markdownImageTooLarge),
        ('huge.png', _l.attachmentPreviewUnavailable),
        ('broken.png', _l.markdownImageUnavailable),
        ('large-not.png', _l.filesTooLarge),
      ]) {
        await tester.tap(find.byKey(ValueKey('files-entry-$name')));
        await tester.pumpAndSettle();
        expect(find.text(text), findsOneWidget, reason: name);
        expect(_picture, findsNothing, reason: name);
        expect(_retry, findsNothing, reason: name);
      }
      // A text under a picture's name reads as the text it is.
      await tester.tap(find.byKey(const ValueKey('files-entry-lfs.png')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('git-lfs', findRichText: true),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('one whose read failed offers Retry', (tester) async {
      useWindow(tester);
      // As a proxy's own status between the app and the server does.
      final files = ProjectFake({'a.png': pngBytes})
        ..failures['a.png'] = ProjectFileFailure.incompatible;
      await openFrom(
        tester,
        (context) => showProjectFiles(context, files, file: 'a.png'),
      );
      expect(find.text(_l.filesReadFailed), findsOneWidget);
      files.failures.clear();
      await tester.tap(_retry);
      await tester.pumpAndSettle();
      expect(_picture, findsOneWidget);
    });
  });

  group('video', () {
    final play = find.byKey(const ValueKey('video-play-a.mp4'));

    Future<FakeVideos> open(
      WidgetTester tester,
      ProjectFake files, {
      Set<String>? plays,
      FileExportPort? export,
    }) async {
      useWindow(tester);
      final videos = FakeVideos();
      if (plays != null) videos.extensions = plays;
      await openFrom(
        tester,
        (context) => showProjectFiles(context, files, file: 'a.mp4'),
        providers: [
          Provider<VideoPlaybackPort?>.value(value: videos),
          Provider<FileExportPort?>.value(value: export),
        ],
      );
      return videos;
    }

    testWidgets('is read on Play and ends when it is left', (tester) async {
      final files = ProjectFake({'a.mp4': mp4, 'b.txt': 'text'});
      final videos = await open(tester, files);
      expect(files.reads, isEmpty);
      await tester.tap(play);
      await tester.pumpAndSettle();
      expect(files.reads.single.$1, 'a.mp4');
      expect(videos.last.state.value.playing, isTrue);
      await tester.tap(find.byKey(const ValueKey('files-entry-b.txt')));
      await tester.pumpAndSettle();
      expect(videos.last.disposed, isTrue);
      expect(videos.last.copy.discarded, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('one that failed says so, with Retry', (tester) async {
      final files = ProjectFake({'a.mp4': mp4})
        ..failures['a.mp4'] = ProjectFileFailure.unavailable;
      final videos = await open(tester, files);
      await tester.tap(play);
      await tester.pumpAndSettle();
      expect(find.text(_l.markdownVideoLoadFailed), findsOneWidget);
      files.failures.clear();
      await tester.tap(find.byKey(const ValueKey('markdown-video-retry')));
      await tester.pumpAndSettle();
      expect(videos.last.state.value.playing, isTrue);
    });

    testWidgets('a format the app does not play goes to the device on Play', (
      tester,
    ) async {
      final files = FakeExports({'a.mp4': mp4});
      await open(tester, files, plays: const {'mov'}, export: _Opens());
      expect(play, findsNothing);
      expect(find.byType(VideoHandOverCard), findsOneWidget);
      expect(files.reads, isEmpty);
      expect(files.downloads, isEmpty);
      await tester.tap(find.byKey(const ValueKey('video-hand-over')));
      await tester.pumpAndSettle();
      expect(files.downloads.single.$1, 'a.mp4');
      expect(files.reads, isEmpty);
    });

    testWidgets('without a player it stays a binary file', (tester) async {
      final files = ProjectFake({
        'a.mp4': [...mp4, 0xFF, 0xFE],
      });
      await open(tester, files, plays: const {});
      expect(play, findsNothing);
      expect(find.text(_l.filesBinary), findsOneWidget);
    });
  });

  group('audio', () {
    Future<_Player> open(
      WidgetTester tester,
      ProjectFake files,
      String file, {
      bool supported = true,
    }) async {
      useWindow(tester);
      final player = _Player(supported: supported);
      await openFrom(
        tester,
        (context) => showProjectFiles(context, files, file: file),
        providers: [Provider<AudioPlaybackPort?>.value(value: player)],
      );
      return player;
    }

    testWidgets('is read on Play and stops when it is left', (tester) async {
      final files = ProjectFake({'a.mp3': _mp3, 'b.txt': 'text'});
      final player = await open(tester, files, 'a.mp3');
      expect(files.reads, isEmpty);
      await tester.tap(_play);
      await tester.pump();
      await tester.pump();
      expect(files.reads, [('a.mp3', maxAudioFileBytes)]);
      expect(player.played.single.$2, 'audio/mpeg');
      await tester.tap(find.byKey(const ValueKey('files-entry-b.txt')));
      await tester.pumpAndSettle();
      expect(player.stopped, [player.played.single.$1]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('left while it is read, it never plays', (tester) async {
      final files = ProjectFake({'a.mp3': _mp3});
      final gate = files.held['a.mp3'] = Completer<void>();
      final player = await open(tester, files, 'a.mp3');
      await tester.tap(_play);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('files-close')));
      await tester.pumpAndSettle();
      expect(files.cancelled, ['a.mp3']);
      gate.complete();
      await tester.pumpAndSettle();
      expect(player.played, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('not audio, too large and failed ones say so', (tester) async {
      final files = ProjectFake({
        'fake.mp3': 'version https://git-lfs.github.com/spec/v1',
        'heavy.mp3': Uint8List(maxAudioFileBytes + 1),
        'offline.mp3': _mp3,
      })..failures['offline.mp3'] = ProjectFileFailure.unavailable;
      final player = await open(tester, files, 'fake.mp3');
      await tester.tap(_play);
      await tester.pumpAndSettle();
      expect(find.text(_l.attachmentAudioUnavailable), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('files-entry-heavy.mp3')));
      await tester.pumpAndSettle();
      await tester.tap(_play);
      await tester.pumpAndSettle();
      expect(find.text(_l.filesAudioTooLarge), findsOneWidget);
      expect(_retry, findsNothing);

      await tester.tap(find.byKey(const ValueKey('files-entry-offline.mp3')));
      await tester.pumpAndSettle();
      await tester.tap(_play);
      await tester.pumpAndSettle();
      expect(find.text(_l.filesReadFailed), findsOneWidget);
      files.failures.clear();
      await tester.tap(_retry);
      await tester.pumpAndSettle();
      expect(player.played, isEmpty);
      await tester.tap(_play);
      await tester.pump();
      await tester.pump();
      expect(player.played, hasLength(1));
    });

    testWidgets('a server that tells no sizes still plays a small one', (
      tester,
    ) async {
      final files =
          ProjectFake({
              'a.mp3': _mp3,
              'heavy.mp3': Uint8List(maxMarkdownImageBytes + 1),
            })
            ..unsized['a.mp3'] = maxMarkdownImageBytes
            ..unsized['heavy.mp3'] = maxMarkdownImageBytes;
      final player = await open(tester, files, 'a.mp3');
      await tester.tap(_play);
      await tester.pumpAndSettle();
      expect(files.reads, [
        ('a.mp3', maxAudioFileBytes),
        ('a.mp3', maxMarkdownImageBytes),
      ]);
      expect(player.played, hasLength(1));
      await tester.tap(find.byKey(const ValueKey('files-entry-heavy.mp3')));
      await tester.pumpAndSettle();
      await tester.tap(_play);
      await tester.pumpAndSettle();
      expect(find.text(_l.filesIncompatible), findsOneWidget);
      expect(_retry, findsNothing);
    });

    testWidgets('without a player it stays a binary file', (tester) async {
      final files = ProjectFake({'a.mp3': _mp3});
      await open(tester, files, 'a.mp3', supported: false);
      expect(_play, findsNothing);
      expect(find.text(_l.filesBinary), findsOneWidget);
    });
  });
}
