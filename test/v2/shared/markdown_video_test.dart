import 'dart:async';
import 'dart:convert';

import 'package:codewalk/features/files/project_file_export.dart';
import 'package:codewalk/features/files/project_file_markdown.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
import 'package:codewalk/shared/media/audio_playback.dart';
import 'package:codewalk/shared/media/cue_sound.dart';
import 'package:codewalk/shared/media/file_export.dart';
import 'package:codewalk/shared/media/last_video.dart';
import 'package:codewalk/shared/media/video_file.dart';
import 'package:codewalk/shared/media/video_playback.dart';
import 'package:codewalk/shared/rendering/canonical_message_body.dart';
import 'package:codewalk/shared/rendering/file_path_markdown.dart';
import 'package:codewalk/shared/rendering/markdown_image_loader.dart';
import 'package:codewalk/shared/rendering/markdown_image_scope.dart';
import 'package:codewalk/shared/rendering/markdown_media_player.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk/shared/widgets/media_scrubber.dart';
import 'package:codewalk/shared/widgets/video_player_card.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../files/files_fakes.dart';
import 'video_fakes.dart';

// #736: a link to a video plays in the conversation.

final _l = V2LocalizationsEn();
final _player = find.byType(MarkdownMediaPlayer);
final _card = find.byType(VideoPlayerCard);
final _picture = find.byKey(const ValueKey('fake-picture'));
final _retry = find.byKey(const ValueKey('markdown-video-retry'));
final _browser = find.byKey(const ValueKey('markdown-video-open-external'));
const _url = 'https://example.test/a.mp4';

/// What a project without its own exporter is asked for at most.
const _whole = 32 * 1024 * 1024;

Finder _play(String src) => find.byKey(ValueKey('video-play-$src'));
Finder _button(String name, [String src = 'out/a.mp4']) =>
    find.byKey(ValueKey('video-$name-$src'));

class _Mobile implements FileExportPort {
  @override
  Future<bool> onMobileNetwork() async => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Bundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData(8);
}

class _OpensMp4 implements FileExportPort {
  @override
  Set<FileExportAction> actionsFor(String name) => {
    if (name.endsWith('.mp4')) FileExportAction.open,
  };
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Rig {
  final videos = FakeVideos();
  final sound = FakeSound();
  final web = FakeWeb();
  late ProjectFake files = ProjectFake({
    'out/a.mp4': mp4,
    'b.mov': mp4,
    'song.mp3': [0x49, 0x44, 0x33, ...List.filled(40, 0)],
    'fake.mp4': utf8.encode('version https://git-lfs'),
  });
  final cache = MarkdownImageCache();
  final opened = <Uri>[];
  final links = <String>[];
  final paths = <String>[];
  final menus = <String>[];
  final handed = <String>[];
  bool handsOver = true;
  FileExportPort? export;

  LastVideo get last => LastVideo.of(videos, sound);

  Widget app(Widget child, {bool hasFiles = true}) => MultiProvider(
    providers: [
      Provider<AudioPlaybackPort?>.value(value: sound),
      Provider<VideoPlaybackPort?>.value(value: videos),
      Provider<FileExportPort?>.value(value: export),
    ],
    child: MaterialApp(
      localizationsDelegates: V2Localizations.localizationsDelegates,
      supportedLocales: V2Localizations.supportedLocales,
      home: Scaffold(
        body: FileLinkScope(
          root: hasFiles ? files.root : null,
          onMenu: (_, path, _) => menus.add(path),
          onPlay: (_, path) => handed.add(path),
          handsOver: handsOver && hasFiles ? videoFileExtensions : const {},
          child: MarkdownImageScope(
            cache: cache,
            projectFiles: hasFiles ? files : null,
            externalFetcher: web,
            onOpenExternal: (uri) async => opened.add(uri),
            child: child,
          ),
        ),
      ),
    ),
  );

  Widget body(String source, {bool complete = true, String part = 'p'}) =>
      CanonicalMessageBody(
        key: ValueKey(part),
        source: source,
        complete: complete,
        onTapLink: (_, href, _) => links.add(href),
        onTapFilePath: (path, _, _) => paths.add(path),
      );

  Future<void> show(
    WidgetTester tester,
    String source, {
    bool complete = true,
    bool hasFiles = true,
  }) async {
    await tester.pumpWidget(
      app(
        SingleChildScrollView(child: body(source, complete: complete)),
        hasFiles: hasFiles,
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// Shows and plays the project's video.
  Future<FakeVideo> playing(WidgetTester tester, [String more = '']) async {
    await show(tester, 'out/a.mp4$more');
    await tester.tap(_play('out/a.mp4'));
    await tester.pumpAndSettle();
    expect(videos.last.state.value.playing, isTrue);
    return videos.last;
  }
}

void main() {
  late _Rig rig;
  setUp(() => rig = _Rig());

  group('alone on its line', () {
    for (final (source, src, name) in [
      ('![Demo](out/a.mp4)', 'out/a.mp4', 'Demo'),
      ('[Demo](out/a.mp4)', 'out/a.mp4', 'Demo'),
      ('[Demo](/app/out/a.mp4)', 'out/a.mp4', 'Demo'),
      ('out/a.mp4', 'out/a.mp4', 'a.mp4'),
      ('`out/a.m4v`', 'out/a.m4v', 'a.m4v'),
      ('![Demo]($_url)', _url, 'Demo'),
      ('$_url?token=1#t', '$_url?token=1#t', 'a.mp4'),
      (
        '- [Demo](https://example.test/a.WEBM)', //
        'https://example.test/a.WEBM', 'Demo',
      ),
      ('> [Demo](b.mov)', 'b.mov', 'Demo'),
    ]) {
      testWidgets('$source is a player that reads nothing', (tester) async {
        await rig.show(tester, source);
        expect(tester.takeException(), isNull);
        expect(_card, findsOneWidget);
        expect(_play(src), findsOneWidget);
        expect(find.text(name), findsOneWidget);
        expect(rig.files.reads, isEmpty);
        expect(rig.web.asked, isEmpty);
        expect(rig.videos.opened, isEmpty);
      });
    }

    testWidgets('pages of videos and other files stay links', (tester) async {
      await rig.show(
        tester,
        [
          '[x](https://www.youtube.com/watch?v=a.mp4)',
          '[x](https://youtu.be/dQw4w9WgXcQ)',
          '[x](https://example.test/a.mkv)',
          '[x](ftp://example.test/a.mp4)',
          '[x](https://me:secret@example.test/a.mp4)',
          '[x](../a.mp4)',
          'out/a.mp4:12',
        ].join('\n\n'),
      );
      expect(_player, findsNothing);
    });
  });

  group('playing', () {
    testWidgets('a project file is copied on Play, within the limit', (
      tester,
    ) async {
      final video = await rig.playing(tester);
      expect(rig.files.reads, [('out/a.mp4', _whole)]);
      expect(video.copy.bytes, mp4);
      expect(video.copy.extension, 'mp4');
      expect(_picture, findsOneWidget);
      // Pausing and resuming read nothing more.
      await tester.tap(_button('toggle'));
      await tester.pump();
      expect(video.state.value.playing, isFalse);
      await tester.tap(_button('toggle'));
      await tester.pumpAndSettle();
      expect(video.state.value.playing, isTrue);
      expect(rig.files.reads, hasLength(1));
      expect(rig.videos.opened, hasLength(1));
    });

    testWidgets('a web address is asked on Play, its fragment kept back', (
      tester,
    ) async {
      await rig.show(tester, '$_url?token=1#t');
      await tester.tap(_play('$_url?token=1#t'));
      await tester.pump();
      expect(rig.web.asked, [('$_url?token=1', maxVideoFileBytes)]);
      rig.web.reads.single.give(mp4);
      await tester.pumpAndSettle();
      expect(rig.videos.opened, hasLength(1));
    });

    testWidgets('it has a clock, a scrubber and mute', (tester) async {
      final video = await rig.playing(tester);
      video.at(const Duration(seconds: 15));
      await tester.pump();
      expect(find.text('0:15 / 1:00'), findsOneWidget);
      await tester.tap(_button('slider'));
      await tester.pump();
      expect(video.sought.single.inSeconds, closeTo(30, 2));
      await tester.tap(find.byTooltip(_l.markdownVideoMute));
      await tester.pump();
      expect(video.muted, isTrue);
      await tester.tap(find.byTooltip(_l.markdownVideoUnmute));
      await tester.pump();
      expect(video.muted, isFalse);
    });

    testWidgets('its height never changes', (tester) async {
      await rig.show(tester, 'out/a.mp4\n\n[Bad](fake.mp4)\n\n$_url');
      final heights = {
        for (final card in tester.renderObjectList<RenderBox>(_card))
          card.size.height,
      };
      expect(heights, hasLength(1));
      void same() => expect({
        for (final card in tester.renderObjectList<RenderBox>(_card))
          card.size.height,
      }, heights);
      await tester.tap(_play('out/a.mp4'));
      await tester.pumpAndSettle();
      same();
      await tester.ensureVisible(_play('fake.mp4'));
      await tester.tap(_play('fake.mp4'));
      await tester.pumpAndSettle();
      same();
      await tester.ensureVisible(_play(_url));
      await tester.tap(_play(_url));
      await tester.pump();
      same();
    });

    testWidgets('bytes that are no video never open', (tester) async {
      await rig.show(tester, '[Demo](fake.mp4)');
      await tester.tap(_play('fake.mp4'));
      await tester.pumpAndSettle();
      expect(rig.videos.copies, isEmpty);
      expect(rig.videos.opened, isEmpty);
      expect(find.text(_l.markdownVideoInvalid), findsOneWidget);
    });

    testWidgets('a failed address offers Retry, which plays, and the browser', (
      tester,
    ) async {
      await rig.show(tester, _url);
      await tester.tap(_play(_url));
      await tester.pump();
      rig.web.reads.single.answer.completeError(
        const MarkdownImageException(MarkdownImageFailure.network),
      );
      await tester.pumpAndSettle();
      expect(find.text(_l.markdownVideoLoadFailed), findsOneWidget);
      await tester.tap(_browser);
      expect(rig.opened, [Uri.parse(_url)]);
      await tester.tap(_retry);
      await tester.pump();
      await tester.pump();
      rig.web.reads.last.give(mp4);
      await tester.pumpAndSettle();
      expect(rig.web.reads, hasLength(2));
      expect(rig.videos.last.state.value.playing, isTrue);
      expect(_retry, findsNothing);
    });

    testWidgets('one too large says so, without Retry', (tester) async {
      rig.files.failures['out/a.mp4'] = ProjectFileFailure.tooLarge;
      await rig.show(tester, 'out/a.mp4');
      await tester.tap(_play('out/a.mp4'));
      await tester.pumpAndSettle();
      expect(find.text(_l.markdownVideoTooLarge(32)), findsOneWidget);
      expect(_retry, findsNothing);
    });

    testWidgets('a server that tells no sizes gives what it gives a picture', (
      tester,
    ) async {
      rig.files.unsized['out/a.mp4'] = 8 * 1024 * 1024;
      await rig.playing(tester);
      expect(
        [for (final (_, most) in rig.files.reads) most],
        [_whole, 8 * 1024 * 1024],
      );
    });

    testWidgets('one the device cannot decode says so, and Retry reuses it', (
      tester,
    ) async {
      rig.videos.broken = true;
      await rig.show(tester, 'out/a.mp4');
      await tester.tap(_play('out/a.mp4'));
      await tester.pumpAndSettle();
      expect(find.text(_l.markdownVideoUnplayable), findsOneWidget);
      rig.videos.broken = false;
      await tester.tap(_retry);
      await tester.pumpAndSettle();
      expect(rig.videos.last.state.value.playing, isTrue);
      expect(rig.files.reads, hasLength(1));
      // One that breaks as it plays says so too.
      rig.videos.last.fail();
      await tester.pumpAndSettle();
      expect(find.text(_l.markdownVideoUnplayable), findsOneWidget);
      expect(rig.videos.last.disposed, isTrue);
      await tester.tap(_retry);
      await tester.pumpAndSettle();
      expect(rig.videos.last.state.value.playing, isTrue);
      expect(rig.files.reads, hasLength(1));
    });

    testWidgets('a large one on a mobile network asks first', (tester) async {
      rig.export = _Mobile();
      await rig.show(tester, _url);
      await tester.tap(_play(_url));
      await tester.pump();
      expect(rig.web.asked, [(_url, mobileExportBytes)]);
      rig.web.reads.single.answer.completeError(
        const MarkdownImageException(MarkdownImageFailure.tooLarge),
      );
      await tester.pumpAndSettle();
      expect(find.text(_l.filesMobileData('> 10.0 MB')), findsOneWidget);
      await tester.tap(find.text(_l.filesExportContinue));
      await tester.pump();
      await tester.pump();
      expect(rig.web.asked.last, (_url, maxVideoFileBytes));
    });
  });

  group('the limit of where it comes from', () {
    Future<void> refused(WidgetTester tester, int limit) async {
      await tester.pumpAndSettle();
      expect(find.text(_l.markdownVideoTooLarge(limit)), findsOneWidget);
      expect(_retry, findsNothing);
    }

    testWidgets('is asked for and told', (tester) async {
      final small = FakeExports({'out/a.mp4': mp4}, maxExportBytes: 32 << 20)
        ..size = 40 << 20;
      rig.files = small;
      await rig.show(tester, 'out/a.mp4');
      await tester.tap(_play('out/a.mp4'));
      await refused(tester, 32);
      expect(small.downloads, [('out/a.mp4', 32 << 20)]);
      await tester.pumpWidget(const SizedBox());
      final whole = FakeExports({'out/a.mp4': mp4});
      rig.files = whole;
      await rig.playing(tester);
      expect(whole.downloads, [('out/a.mp4', maxVideoFileBytes)]);
    });

    testWidgets('of the web is told too', (tester) async {
      await rig.show(tester, _url);
      await tester.tap(_play(_url));
      await tester.pump();
      rig.web.reads.single.answer.completeError(
        const MarkdownImageException(MarkdownImageFailure.tooLarge),
      );
      await refused(tester, 100);
    });

    testWidgets('is no question of a mobile network', (tester) async {
      rig.export = _Mobile();
      rig.files = FakeExports({'out/a.mp4': mp4}, maxExportBytes: 32 << 20)
        ..size = 40 << 20;
      await rig.show(tester, 'out/a.mp4');
      await tester.tap(_play('out/a.mp4'));
      await refused(tester, 32);
      await tester.pumpWidget(const SizedBox());
      rig.files = FakeExports({'out/a.mp4': mp4}, maxExportBytes: 32 << 20)
        ..size = 20 << 20;
      await rig.show(tester, 'out/a.mp4');
      await tester.tap(_play('out/a.mp4'));
      await tester.pumpAndSettle();
      expect(find.text(_l.filesMobileData('20.0 MB')), findsOneWidget);
    });

    testWidgets('is known at the first answer that tells the size', (
      tester,
    ) async {
      rig.export = _Mobile();
      Future<void> answers(int size) async {
        await rig.show(tester, _url);
        await tester.tap(_play(_url));
        await tester.pump();
        rig.web.reads.last.answer.completeError(
          MarkdownImageException(MarkdownImageFailure.tooLarge, size: size),
        );
      }

      await answers(120 << 20);
      await refused(tester, 100);
      expect(rig.web.reads, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      await answers(20 << 20);
      await tester.pumpAndSettle();
      expect(find.text(_l.filesMobileData('20.0 MB')), findsOneWidget);
    });

    testWidgets('keeps the reason of a server that tells no sizes', (
      tester,
    ) async {
      rig.files
        ..put('out/a.mp4', [...mp4, ...Uint8List(9 << 20)])
        ..unsized['out/a.mp4'] = 8 << 20;
      await rig.show(tester, 'out/a.mp4');
      await tester.tap(_play('out/a.mp4'));
      await tester.pumpAndSettle();
      expect(
        find.text('${_l.filesIncompatible} ${_l.markdownVideoTooLarge(8)}'),
        findsOneWidget,
      );
      expect(_retry, findsNothing);
    });
  });

  group('one read, one copy, one player', () {
    testWidgets('another Play while it is read asks for nothing', (
      tester,
    ) async {
      await rig.show(tester, _url);
      final card = tester.widget<VideoPlayerCard>(_card);
      await tester.tap(_play(_url));
      await tester.pump();
      unawaited(rig.last.toggle(card.playerId, card.load));
      await tester.pump();
      await tester.pump();
      expect(rig.web.reads, hasLength(1));
      rig.web.reads.single.give(mp4);
      await tester.pumpAndSettle();
      expect(rig.videos.last.state.value.playing, isTrue);
      expect(rig.videos.opened, hasLength(1));
    });

    testWidgets('a second load cancels the first and its copy', (tester) async {
      await rig.show(tester, _url);
      final card = tester.widget<VideoPlayerCard>(_card);
      final first = card.load();
      await tester.pump();
      final second = card.load();
      await tester.pump();
      expect(rig.web.reads.first.cancelled, isTrue);
      expect(rig.web.reads.last.cancelled, isFalse);
      rig.web.reads.first.give(mp4);
      rig.web.reads.last.give(mp4);
      await tester.pumpAndSettle();
      expect(await first, isNull);
      expect(
        rig.videos.copies.where((copy) => !copy.discarded),
        hasLength(await second == null ? 0 : 1),
      );
    });

    testWidgets('what the player cannot do is an error of its card', (
      tester,
    ) async {
      for (final (fault, control) in [
        ('pause', _button('toggle')),
        ('mute', _button('mute')),
        ('seek', _button('slider')),
      ]) {
        final video = await rig.playing(tester);
        video.faults.add(fault);
        await tester.tap(control);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: fault);
        expect(
          find.text(_l.markdownVideoUnplayable),
          findsOneWidget,
          reason: fault,
        );
        expect(video.disposed, isTrue);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
      final video = await rig.playing(tester);
      video.faults.add('pause');
      rig.sound.emit(
        const AudioPlaybackState(
          activeId: 'read-aloud:1',
          status: AudioPlaybackStatus.playing,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(video.disposed, isTrue);
    });

    testWidgets('one refused for want of a tap waits, ready, for the next', (
      tester,
    ) async {
      rig.videos.refusals = 1;
      await rig.show(tester, 'out/a.mp4');
      await tester.tap(_play('out/a.mp4'));
      await tester.pumpAndSettle();
      expect(find.text(_l.markdownVideoUnplayable), findsNothing);
      expect(rig.videos.opened.first.disposed, isTrue);
      expect(rig.videos.opened, hasLength(2));
      expect(_picture, findsOneWidget);
      await tester.tap(_play('out/a.mp4'));
      await tester.pumpAndSettle();
      expect(rig.videos.opened, hasLength(2));
      expect(rig.videos.last.state.value.playing, isTrue);
      expect(rig.files.reads, hasLength(1));
    });

    testWidgets('one refused to a tap that found it ready is an error', (
      tester,
    ) async {
      rig.videos.refusals = 2;
      await rig.show(tester, 'out/a.mp4');
      await tester.tap(_play('out/a.mp4'));
      await tester.pumpAndSettle();
      await tester.tap(_play('out/a.mp4'));
      await tester.pumpAndSettle();
      expect(find.text(_l.markdownVideoUnplayable), findsOneWidget);
    });
  });

  group('one thing at a time', () {
    testWidgets('a copy goes only after its player is closed', (tester) async {
      final video = await rig.playing(tester);
      final closing = video.held['dispose'] = Completer<void>();
      rig.last.release(tester.widget<VideoPlayerCard>(_card).playerId);
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(video.copy.discarded, isFalse);
      closing.complete();
      await tester.pumpAndSettle();
      expect(video.disposed, isTrue);
      expect(video.copy.discarded, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('another opens after the one before is closed', (tester) async {
      final first = await rig.playing(tester, '\n\n[B](b.mov)');
      final closing = first.held['dispose'] = Completer<void>();
      await tester.ensureVisible(_play('b.mov'));
      await tester.tap(_play('b.mov'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(rig.videos.opened, hasLength(1));
      // Its card waits for it, and never goes back to Play.
      expect(_play('b.mov'), findsNothing);
      closing.complete();
      await tester.pumpAndSettle();
      expect(rig.videos.opened, hasLength(2));
      expect(rig.videos.last.state.value.playing, isTrue);
      expect(find.text(_l.markdownVideoUnplayable), findsNothing);
    });

    testWidgets('one opened too late closes, and the newer one plays', (
      tester,
    ) async {
      await rig.show(tester, 'out/a.mp4\n\n[B](b.mov)');
      final opening = rig.videos.opening = Completer<void>();
      await tester.tap(_play('out/a.mp4'));
      await tester.pump();
      await tester.pump();
      rig.last.release(tester.widget<VideoPlayerCard>(_card.first).playerId);
      await tester.pump();
      await tester.ensureVisible(_play('b.mov'));
      await tester.tap(_play('b.mov'));
      await tester.pump();
      rig.videos.opening = null;
      opening.complete();
      await tester.pumpAndSettle();
      expect(rig.videos.opened, hasLength(2));
      expect(rig.videos.opened.first.disposed, isTrue);
      expect(rig.videos.opened.first.copy.discarded, isTrue);
      expect(rig.videos.last.copy.extension, 'mov');
      expect(rig.videos.last.state.value.playing, isTrue);
      expect(rig.last.playing, isTrue);
    });

    testWidgets('released as it opens again, it keeps its place', (
      tester,
    ) async {
      final first = await rig.playing(tester);
      first.at(const Duration(seconds: 20));
      final id = tester.widget<VideoPlayerCard>(_card).playerId;
      rig.last.release(id);
      await tester.pumpAndSettle();
      final opening = rig.videos.opening = Completer<void>();
      await tester.tap(_play('out/a.mp4'));
      await tester.pump();
      rig.last.release(id);
      opening.complete();
      await tester.pumpAndSettle();
      expect(rig.videos.last.disposed, isTrue);
      await tester.tap(_play('out/a.mp4'));
      await tester.pumpAndSettle();
      expect(rig.videos.last.state.value.position.inSeconds, 20);
      expect(rig.videos.last.state.value.playing, isTrue);
    });

    testWidgets('Play takes back a read nobody saw, and the sound', (
      tester,
    ) async {
      await rig.show(tester, _url);
      final card = tester.widget<VideoPlayerCard>(_card);
      await tester.tap(_play(_url));
      await tester.pump();
      rig.last.release(card.playerId);
      rig.sound.emit(
        const AudioPlaybackState(
          activeId: 'cue:sent#1',
          status: AudioPlaybackStatus.playing,
        ),
      );
      await tester.pump();
      unawaited(rig.last.toggle(card.playerId, card.load));
      await tester.pump();
      expect(rig.sound.current.activeId, isNull);
      rig.web.reads.single.give(mp4);
      await tester.pumpAndSettle();
      expect(rig.videos.last.state.value.playing, isTrue);
    });

    testWidgets('Play takes back one released as it opens', (tester) async {
      await rig.show(tester, 'out/a.mp4');
      final card = tester.widget<VideoPlayerCard>(_card);
      final opening = rig.videos.opening = Completer<void>();
      await tester.tap(_play('out/a.mp4'));
      await tester.pump();
      await tester.pump();
      rig.last.release(card.playerId);
      unawaited(rig.last.toggle(card.playerId, card.load));
      opening.complete();
      await tester.pumpAndSettle();
      expect(rig.videos.opened, hasLength(1));
      expect(rig.videos.last.state.value.playing, isTrue);
      expect(rig.files.reads, hasLength(1));
    });

    testWidgets('a tap before it is ready again may be refused too', (
      tester,
    ) async {
      rig.videos.refusals = 2;
      await rig.show(tester, 'out/a.mp4');
      final card = tester.widget<VideoPlayerCard>(_card);
      final first = rig.videos.opening = Completer<void>();
      await tester.tap(_play('out/a.mp4'));
      await tester.pump();
      await tester.pump();
      final second = rig.videos.opening = Completer<void>();
      first.complete();
      await tester.pump();
      await tester.pump();
      expect(rig.videos.opened.single.disposed, isTrue);
      unawaited(rig.last.toggle(card.playerId, card.load));
      rig.videos.opening = null;
      second.complete();
      await tester.pumpAndSettle();
      expect(find.text(_l.markdownVideoUnplayable), findsNothing);
      await tester.tap(_play('out/a.mp4'));
      await tester.pumpAndSettle();
      expect(rig.videos.last.state.value.playing, isTrue);
    });

    testWidgets('a refusal is forgotten with the player it was of', (
      tester,
    ) async {
      rig.videos.refusals = 2;
      await rig.show(tester, 'out/a.mp4');
      await tester.tap(_play('out/a.mp4'));
      await tester.pumpAndSettle();
      rig.last.release(tester.widget<VideoPlayerCard>(_card).playerId);
      await tester.pumpAndSettle();
      rig.videos.refusals = 1;
      await tester.tap(_play('out/a.mp4'));
      await tester.pumpAndSettle();
      expect(find.text(_l.markdownVideoUnplayable), findsNothing);
      await tester.tap(_play('out/a.mp4'));
      await tester.pumpAndSettle();
      expect(rig.videos.last.state.value.playing, isTrue);
    });
  });

  group('one sound at a time', () {
    testWidgets('each starts only once the other is quiet', (tester) async {
      await rig.show(tester, 'out/a.mp4\n\n[Song](song.mp3)');
      final song = find.byKey(const ValueKey('attachment-audio-play-song.mp3'));
      await tester.ensureVisible(song);
      await tester.tap(song);
      await tester.pumpAndSettle();
      final stopping = rig.sound.stopping = Completer<void>();
      var spoken = true;
      final speaking = Completer<void>();
      rig.last.onPlay = () async {
        await speaking.future;
        spoken = false;
      };
      await tester.ensureVisible(_play('out/a.mp4'));
      await tester.tap(_play('out/a.mp4'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(rig.videos.opened, isEmpty);
      speaking.complete();
      await tester.pump(const Duration(milliseconds: 100));
      expect(spoken, isFalse);
      expect(rig.videos.opened, isEmpty);
      // It still tells that it plays.
      rig.sound.emit(rig.sound.current);
      await tester.pump();
      rig.sound.stopping = null;
      stopping.complete();
      await tester.pumpAndSettle();
      final video = rig.videos.last;
      expect(video.state.value.playing, isTrue);
      final pausing = video.held['pause'] = Completer<void>();
      final played = rig.sound.played.length;
      await tester.ensureVisible(song);
      await tester.tap(song);
      await tester.pump(const Duration(milliseconds: 100));
      expect(rig.sound.played, hasLength(played));
      pausing.complete();
      await tester.pumpAndSettle();
      expect(video.state.value.playing, isFalse);
      expect(rig.sound.played, hasLength(played + 1));
    });

    testWidgets('an audio asked for while a reading ends wins', (tester) async {
      await rig.show(tester, 'out/a.mp4\n\n[Song](song.mp3)');
      final speaking = Completer<void>();
      rig.last.onPlay = () => speaking.future;
      await tester.tap(_play('out/a.mp4'));
      await tester.pump(const Duration(milliseconds: 100));
      final song = find.byKey(const ValueKey('attachment-audio-play-song.mp3'));
      final reading = rig.files.held['song.mp3'] = Completer<void>();
      await tester.ensureVisible(song);
      await tester.tap(song);
      await tester.pump(const Duration(milliseconds: 100));
      speaking.complete();
      await tester.pump(const Duration(milliseconds: 100));
      reading.complete();
      await tester.pumpAndSettle();
      expect(rig.sound.current.status, AudioPlaybackStatus.playing);
      expect(
        rig.videos.opened.where((video) => video.state.value.playing),
        isEmpty,
      );
    });

    testWidgets('a replay left as it rewinds never plays', (tester) async {
      final video = await rig.playing(tester, '\n\n[B](b.mov)');
      video.complete();
      await tester.pumpAndSettle();
      final rewinding = video.held['seek'] = Completer<void>();
      await tester.tap(_play('out/a.mp4'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.ensureVisible(_play('b.mov'));
      await tester.tap(_play('b.mov'));
      await tester.pump(const Duration(milliseconds: 100));
      var played = false;
      video.state.addListener(() => played |= video.state.value.playing);
      rewinding.complete();
      await tester.pumpAndSettle();
      expect(played, isFalse);
      expect(video.disposed, isTrue);
      expect(rig.videos.last.copy.extension, 'mov');
      expect(rig.videos.last.state.value.playing, isTrue);
    });

    testWidgets('a cue waits until a video that sounds is closed', (
      tester,
    ) async {
      final cues = CuePlayer(
        rig.sound,
        reading: () => rig.last.holdsSound,
        bundle: _Bundle(),
      );
      final video = await rig.playing(tester);
      final closing = video.held['dispose'] = Completer<void>();
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await cues.play(CueSound.sent);
      expect(rig.sound.played, isEmpty);
      closing.complete();
      await tester.pumpAndSettle();
      await cues.play(CueSound.sent);
      expect(rig.sound.played, hasLength(1));
    });

    testWidgets('a cue finds the sound taken from Play on', (tester) async {
      final cues = CuePlayer(
        rig.sound,
        reading: () => rig.last.holdsSound,
        bundle: _Bundle(),
      );
      Future<void> silent(String when) async {
        await cues.play(CueSound.sent);
        expect(rig.sound.played, isEmpty, reason: when);
      }

      await rig.show(tester, _url);
      await tester.tap(_play(_url));
      await tester.pump();
      await silent('while it is read');
      final opening = rig.videos.opening = Completer<void>();
      rig.web.reads.single.give(mp4);
      await tester.pump();
      await tester.pump();
      await silent('while it opens');
      // One that was starting when Play was asked is heard only now.
      rig.sound.emit(
        const AudioPlaybackState(
          activeId: 'cue:sent#1',
          status: AudioPlaybackStatus.playing,
        ),
      );
      opening.complete();
      await tester.pumpAndSettle();
      expect(rig.sound.current.activeId, isNull);
      await silent('while it plays');
      await tester.tap(_button('toggle', _url));
      await tester.pumpAndSettle();
      await cues.play(CueSound.sent);
      expect(rig.sound.played, hasLength(1));
    });

    testWidgets('a video stops an audio, and an audio pauses a video', (
      tester,
    ) async {
      await rig.show(tester, 'out/a.mp4\n\n[Song](song.mp3)');
      final song = find.byKey(const ValueKey('attachment-audio-play-song.mp3'));
      await tester.ensureVisible(song);
      await tester.tap(song);
      await tester.pumpAndSettle();
      expect(rig.sound.current.status, AudioPlaybackStatus.playing);
      await tester.ensureVisible(_play('out/a.mp4'));
      await tester.tap(_play('out/a.mp4'));
      await tester.pumpAndSettle();
      expect(rig.sound.current.activeId, isNull);
      expect(rig.videos.last.state.value.playing, isTrue);
      await tester.ensureVisible(song);
      await tester.tap(song);
      await tester.pumpAndSettle();
      expect(rig.sound.current.status, AudioPlaybackStatus.playing);
      expect(rig.videos.last.state.value.playing, isFalse);
      expect(rig.videos.last.disposed, isFalse);
    });

    testWidgets('a reading aloud pauses it, a cue does not', (tester) async {
      final video = await rig.playing(tester);
      void sounds(String id) => rig.sound.emit(
        AudioPlaybackState(activeId: id, status: AudioPlaybackStatus.playing),
      );
      sounds('cue:sent#1');
      await tester.pumpAndSettle();
      expect(video.state.value.playing, isTrue);
      sounds('read-aloud:1');
      await tester.pumpAndSettle();
      expect(video.state.value.playing, isFalse);
    });

    testWidgets('another video takes its place, and its copy goes', (
      tester,
    ) async {
      final first = await rig.playing(tester, '\n\n[B](b.mov)');
      await tester.ensureVisible(_play('b.mov'));
      await tester.tap(_play('b.mov'));
      await tester.pumpAndSettle();
      expect(first.disposed, isTrue);
      expect(first.copy.discarded, isTrue);
      expect(rig.videos.last.state.value.playing, isTrue);
    });

    testWidgets('an audio asked for drops a video being read', (tester) async {
      await rig.show(tester, '$_url\n\n[Song](song.mp3)');
      await tester.tap(_play(_url));
      await tester.pump();
      final song = find.byKey(const ValueKey('attachment-audio-play-song.mp3'));
      await tester.ensureVisible(song);
      await tester.tap(song);
      await tester.pump();
      await tester.pump();
      expect(rig.web.reads.single.cancelled, isTrue);
      rig.web.reads.single.give(mp4);
      await tester.pumpAndSettle();
      expect(rig.videos.opened, isEmpty);
      expect(rig.videos.copies.where((copy) => !copy.discarded), isEmpty);
      expect(rig.sound.current.status, AudioPlaybackStatus.playing);
      expect(_play(_url), findsOneWidget);
    });
  });

  group('its player goes', () {
    testWidgets('scrolled far away', (tester) async {
      await tester.pumpWidget(
        rig.app(
          ListView(
            children: [rig.body('out/a.mp4'), const SizedBox(height: 5000)],
          ),
        ),
      );
      await tester.tap(_play('out/a.mp4'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -4000));
      await tester.pumpAndSettle();
      expect(rig.videos.last.disposed, isTrue);
      expect(rig.videos.last.copy.discarded, isTrue);
    });

    testWidgets('out of view in a message that still shows', (tester) async {
      final paragraphs = List.filled(80, 'A long reply.').join('\n\n');
      final video = await rig.playing(tester, '\n\n$paragraphs');
      video.at(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(video.disposed, isFalse);
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -900),
      );
      await tester.pumpAndSettle();
      expect(video.disposed, isTrue);
      expect(video.copy.discarded, isFalse);
    });

    testWidgets('out of view when it does not play either', (tester) async {
      final paragraphs = List.filled(80, 'A long reply.').join('\n\n');
      final list = find.byType(SingleChildScrollView);
      for (final rest in ['paused', 'ended']) {
        final video = await rig.playing(tester, '\n\n$paragraphs');
        rest == 'ended' ? video.complete() : await video.pause();
        await tester.pumpAndSettle();
        await tester.drag(list, const Offset(0, -100));
        await tester.pumpAndSettle();
        expect(video.disposed, isFalse, reason: rest);
        await tester.drag(list, const Offset(0, -900));
        await tester.pumpAndSettle();
        expect(video.disposed, isTrue, reason: rest);
        expect(video.copy.discarded, isFalse, reason: rest);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
    });

    testWidgets('under another page, keeping its copy and place', (
      tester,
    ) async {
      final first = await rig.playing(tester);
      first.at(const Duration(seconds: 20));
      final navigator = Navigator.of(tester.element(_card));
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(builder: (_) => const Scaffold()),
        ),
      );
      await tester.pumpAndSettle();
      expect(first.disposed, isTrue);
      expect(first.copy.discarded, isFalse);
      navigator.pop();
      await tester.pumpAndSettle();
      await tester.tap(_play('out/a.mp4'));
      await tester.pumpAndSettle();
      expect(rig.files.reads, hasLength(1));
      expect(rig.videos.opened, hasLength(2));
      expect(rig.videos.last.sought, [const Duration(seconds: 20)]);
      expect(rig.videos.last.state.value.playing, isTrue);
    });

    testWidgets('with the app out of sight', (tester) async {
      final first = await rig.playing(tester);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(first.disposed, isTrue);
      expect(rig.videos.opened, hasLength(1));
      expect(_play('out/a.mp4'), findsOneWidget);
    });

    testWidgets('leaving, with its copy or a read under way', (tester) async {
      final video = await rig.playing(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(video.disposed, isTrue);
      expect(video.copy.discarded, isTrue);
      await rig.show(tester, _url);
      await tester.tap(_play(_url));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      expect(rig.web.reads.single.cancelled, isTrue);
      rig.web.reads.single.give(mp4);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(rig.videos.opened, hasLength(1));
      expect(rig.videos.copies.where((copy) => !copy.discarded), isEmpty);
    });
  });

  group('full screen', () {
    testWidgets('shows the same player and gives it back', (tester) async {
      final video = await rig.playing(tester);
      await tester.tap(_button('full'));
      await tester.pumpAndSettle();
      final full = find.byKey(const ValueKey('video-full'));
      expect(full, findsOneWidget);
      expect(find.descendant(of: full, matching: _picture), findsOneWidget);
      expect(video.disposed, isFalse);
      expect(video.state.value.playing, isTrue);
      // Its controls leave while it plays.
      final exit = find.byKey(const ValueKey('video-full-exit'));
      expect(exit, findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      expect(exit, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(full, findsNothing);
      expect(_picture, findsOneWidget);
      expect(video.disposed, isFalse);
      expect(rig.videos.opened, hasLength(1));
    });

    testWidgets('one place at a time has its picture', (tester) async {
      await rig.playing(tester);
      await tester.tap(_button('full'));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        expect(_picture.evaluate().length, lessThan(2), reason: 'in $i');
      }
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        expect(_picture.evaluate().length, lessThan(2), reason: 'out $i');
      }
      await tester.pumpAndSettle();
      expect(_picture, findsOneWidget);
    });

    testWidgets('leaves when it fails, for the card to tell', (tester) async {
      final video = await rig.playing(tester);
      await tester.tap(_button('full'));
      await tester.pumpAndSettle();
      video.fail();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('video-full')), findsNothing);
      expect(find.text(_l.markdownVideoUnplayable), findsOneWidget);
      expect(_retry, findsOneWidget);
    });

    testWidgets('its controls leave after a resume, not under a finger', (
      tester,
    ) async {
      await rig.playing(tester);
      await tester.tap(_button('full'));
      await tester.pumpAndSettle();
      final exit = find.byKey(const ValueKey('video-full-exit'));
      // They leave the picture free, for a tap to reach it.
      expect(tester.getSize(_button('slider', 'full')).height, lessThan(80));
      await tester.tap(_button('toggle', 'full'));
      await tester.pump(const Duration(seconds: 4));
      expect(exit, findsOneWidget);
      await tester.tap(_play('full'));
      await tester.pump();
      expect(exit, findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      expect(exit, findsNothing);
      await tester.tapAt(const Offset(400, 300));
      await tester.pump();
      final finger = await tester.startGesture(
        tester.getCenter(_button('slider', 'full')),
      );
      await tester.pump(const Duration(seconds: 2));
      await finger.moveBy(const Offset(30, 0));
      await tester.pump(const Duration(seconds: 4));
      expect(exit, findsOneWidget);
      await finger.up();
      await tester.pump(const Duration(seconds: 4));
      expect(exit, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    });

    group('where moving a picture pauses it', () {
      const settled = Duration(milliseconds: 500);
      Future<FakeVideo> moved(WidgetTester tester) async {
        rig.videos.pausesWhenMoved = true;
        final video = await rig.playing(tester);
        await tester.tap(_button('full'));
        await tester.pump(const Duration(milliseconds: 100));
        return video;
      }

      testWidgets('it plays on', (tester) async {
        final video = await moved(tester);
        await video.pause();
        await tester.pump(settled);
        expect(video.state.value.playing, isTrue);
      });

      testWidgets('but not over a pause', (tester) async {
        final video = await moved(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump(settled);
        expect(video.state.value.playing, isFalse);
      });

      testWidgets('nor over another sound', (tester) async {
        final video = await moved(tester);
        await video.pause();
        rig.sound.emit(
          const AudioPlaybackState(
            activeId: 'read-aloud:1',
            status: AudioPlaybackStatus.playing,
          ),
        );
        await tester.pump(settled);
        expect(video.state.value.playing, isFalse);
      });

      testWidgets('nor after its end, or once it is gone', (tester) async {
        final video = await moved(tester);
        video.complete();
        await tester.pump(settled);
        expect(video.state.value.playing, isFalse);
        await tester.pumpWidget(const SizedBox());
        final again = await moved(tester);
        await tester.pumpWidget(const SizedBox());
        // A timer left behind fails the test.
        await tester.pump();
        expect(again.disposed, isTrue);
      });
    });

    testWidgets('closes when its message is gone', (tester) async {
      final video = await rig.playing(tester);
      await tester.tap(_button('full'));
      await tester.pumpAndSettle();
      await rig.last.stop();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('video-full')), findsNothing);
      expect(video.disposed, isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  group('inside a sentence', () {
    testWidgets('it stays in the text and a tap opens the player', (
      tester,
    ) async {
      await rig.show(tester, 'See [this](out/a.mp4) now');
      expect(_player, findsNothing);
      await tester.tapOnText(find.textRange.ofSubstring('this'));
      await tester.pumpAndSettle();
      expect(rig.files.reads, isEmpty);
      await tester.tap(_play('out/a.mp4'));
      await tester.pumpAndSettle();
      expect(rig.videos.last.state.value.playing, isTrue);
      Navigator.of(tester.element(_player)).pop();
      await tester.pumpAndSettle();
      expect(rig.videos.last.disposed, isTrue);
      expect(rig.links, isEmpty);
    });
  });

  group('while the text arrives', () {
    testWidgets('only an ended line is a player', (tester) async {
      await rig.show(tester, 'Hi\n\n$_url', complete: false);
      expect(_player, findsNothing);
      await rig.show(tester, 'Hi\n\n$_url\nand', complete: false);
      expect(_player, findsOneWidget);
    });

    testWidgets('completing neither stops nor reads it again', (tester) async {
      await rig.show(tester, 'out/a.mp4\n\nand', complete: false);
      await tester.tap(_play('out/a.mp4'));
      await tester.pumpAndSettle();
      await rig.show(tester, 'out/a.mp4\n\nand more');
      await tester.pumpAndSettle();
      expect(rig.videos.last.state.value.playing, isTrue);
      expect(rig.videos.last.disposed, isFalse);
      expect(rig.files.reads, hasLength(1));
    });
  });

  group('without a player', () {
    testWidgets('a video alone on its line is handed to the device', (
      tester,
    ) async {
      rig.videos.extensions = const {};
      await rig.show(tester, '[Demo](out/a.mp4)\n\n$_url');
      expect(_card, findsNothing);
      final buttons = find.byKey(const ValueKey('video-hand-over'));
      expect(buttons, findsNWidgets(2));
      await tester.tap(buttons.first);
      await tester.tap(buttons.last);
      expect(rig.handed, ['out/a.mp4']);
      expect(rig.opened, [Uri.parse(_url)]);
      expect(rig.files.reads, isEmpty);
      // Inside a sentence the link opens the project's file (#747).
      await rig.show(tester, 'See [this](out/a.mp4) now');
      await tester.tapOnText(find.textRange.ofSubstring('this'));
      await tester.pumpAndSettle();
      expect(rig.paths, ['out/a.mp4']);
      expect(rig.links, isEmpty);
      expect(_player, findsNothing);
    });

    testWidgets('a format it lacks is handed over, the others play', (
      tester,
    ) async {
      rig.videos.extensions = const {'mp4'};
      await rig.show(tester, 'out/a.mp4\n\n[B](b.mov)');
      expect(_card, findsOneWidget);
      expect(find.byType(VideoHandOverCard), findsOneWidget);
    });

    testWidgets('nor a device one, links stay links', (tester) async {
      rig
        ..videos.extensions = const {}
        ..handsOver = false;
      await rig.show(tester, '![Demo](out/a.mp4)');
      expect(_player, findsNothing);
      expect(rig.files.reads, isEmpty);
    });
  });

  testWidgets('the device is asked about the format itself', (tester) async {
    rig.videos.extensions = const {};
    rig.export = _OpensMp4();
    final files = FakeExports({'out/a.mp4': mp4});
    await tester.pumpWidget(
      rig.app(
        ProjectFileLinkScope(
          files: files,
          child: MarkdownImageScope(
            cache: rig.cache,
            projectFiles: files,
            child: rig.body('out/a.mp4\n\nout/a.webm'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(VideoHandOverCard), findsOneWidget);
    expect(find.text('a.mp4'), findsOneWidget);
    await tester.tapOnText(find.textRange.ofSubstring('out/a.webm'));
    expect(rig.paths, ['out/a.webm']);
  });

  testWidgets('a harness that reads no files leaves a local link alone', (
    tester,
  ) async {
    await rig.show(tester, '[Demo](out/a.mp4)', hasFiles: false);
    expect(_player, findsNothing);
    await rig.show(tester, '[Demo]($_url)', hasFiles: false);
    expect(_card, findsOneWidget);
  });

  testWidgets('a formatted file plays its project, a web video is a link', (
    tester,
  ) async {
    await tester.pumpWidget(
      rig.app(
        ProjectFileMarkdownView(
          files: rig.files,
          path: 'out/readme.md',
          source: '![Demo](./a.mp4)\n\n![Web]($_url)',
          images: rig.cache,
          onOpenFile: (path, _, _) {},
          onOpenFolder: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_card, findsOneWidget);
    expect(find.text('Web', findRichText: true), findsOneWidget);
    expect(rig.web.asked, isEmpty);
  });

  testWidgets('it has names, large targets and what the link offered', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await rig.show(tester, '[Demo](out/a.mp4)\n\n$_url');
    expect(find.bySemanticsLabel(RegExp('Video: Demo')), findsOneWidget);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await tester.tap(find.byKey(const ValueKey('markdown-video-menu')));
    expect(rig.menus, ['out/a.mp4']);
    await tester.ensureVisible(
      find.byKey(const ValueKey('markdown-video-browser')),
    );
    await tester.tap(find.byKey(const ValueKey('markdown-video-browser')));
    expect(rig.opened, [Uri.parse(_url)]);
    semantics.dispose();
  });

  testWidgets('it fits a narrow screen with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await rig.playing(tester);
    expect(tester.takeException(), isNull);
    rig.videos.last.fail();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test('a read cancelled as its download starts copies nothing', () async {
    final videos = FakeVideos();
    final download = FakeDownload();
    final read = VideoRead(videos, (
      limit: maxVideoFileBytes,
      download: (_) => download,
    ), extension: 'mp4');
    final ended = expectLater(
      read.result,
      throwsA(isA<ProjectFileException>()),
    );
    await Future<void>.delayed(Duration.zero);
    download.give(mp4);
    // After its answer, before the read goes on.
    read.cancel();
    await ended;
    expect(videos.received, 0);
  });

  test('a clock reads hours', () {
    expect(formatMediaClock(const Duration(seconds: 65)), '1:05');
    expect(formatMediaClock(const Duration(seconds: 3723)), '1:02:03');
  });

  test('a video is what its bytes say, not its name', () {
    bool video(List<int> head) => isVideoHead(Uint8List.fromList(head));
    expect(video(mp4), isTrue);
    expect(video([0, 0, 0, 8, ...'moov'.codeUnits]), isTrue);
    const ebml = [0x1A, 0x45, 0xDF, 0xA3, 0x9F, 0x42, 0x82, 0x84];
    expect(video([...ebml, ...'webm'.codeUnits]), isTrue);
    expect(video([...ebml, ...'matroska'.codeUnits]), isFalse);
    expect(video(pngBytes), isFalse);
    // A playlist sends a player to other addresses.
    expect(video(utf8.encode('#EXTM3U\nhttps://example.test/a.ts')), isFalse);
    expect(video(const []), isFalse);
  });
}
