import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk/features/files/project_file_markdown.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
import 'package:codewalk/shared/media/audio_file.dart';
import 'package:codewalk/shared/media/audio_playback.dart';
import 'package:codewalk/shared/rendering/canonical_message_body.dart';
import 'package:codewalk/shared/rendering/file_path_markdown.dart';
import 'package:codewalk/shared/rendering/markdown_image_loader.dart';
import 'package:codewalk/shared/rendering/markdown_image_scope.dart';
import 'package:codewalk/shared/rendering/markdown_media_player.dart';
import 'package:codewalk/shared/rendering/markdown_media_source.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk/shared/widgets/audio_player_card.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../files/files_fakes.dart';

// #732: a link to an audio plays in the conversation.

final _l = V2LocalizationsEn();
final _mp3 = Uint8List.fromList([0x49, 0x44, 0x33, ...List.filled(40, 0)]);
final _player = find.byType(MarkdownMediaPlayer);
final _retry = find.byKey(const ValueKey('markdown-audio-retry'));
final _browser = find.byKey(const ValueKey('markdown-audio-open-external'));
const _url = 'https://example.test/a.mp3';

Finder _play(String src) => find.byKey(ValueKey('attachment-audio-play-$src'));

class _Playback implements AudioPlaybackPort {
  @override
  bool supported = true;
  @override
  bool get tracksHidden => false;
  final _updates = StreamController<AudioPlaybackState>.broadcast();
  final played = <(String, String)>[];

  /// Holds the next starts until it completes.
  Completer<void>? starting;
  int _starts = 0;
  @override
  AudioPlaybackState current = const AudioPlaybackState();
  @override
  Stream<AudioPlaybackState> get updates => _updates.stream;

  void emit(AudioPlaybackState state) => _updates.add(current = state);

  @override
  Future<void> togglePlay({
    required String id,
    required Uint8List bytes,
    required String mimeType,
    bool focusHeld = false,
  }) async {
    if (current.isActive(id) && current.status == AudioPlaybackStatus.paused) {
      return emit(current.copyWith(status: AudioPlaybackStatus.playing));
    }
    if (current.isActive(id) && current.status == AudioPlaybackStatus.playing) {
      return emit(current.copyWith(status: AudioPlaybackStatus.paused));
    }
    // As the native player: the one before stops under its own name first.
    if (current.activeId != null) {
      emit(current.copyWith(status: AudioPlaybackStatus.idle));
    }
    final start = ++_starts;
    await starting?.future;
    if (start != _starts) return;
    expect(bytes, isNotEmpty);
    played.add((id, mimeType));
    emit(AudioPlaybackState(activeId: id, status: AudioPlaybackStatus.playing));
  }

  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> stop({String? id}) async {
    if (id == null || current.isActive(id)) emit(const AudioPlaybackState());
  }

  @override
  Future<void> dispose() async {}
}

class _Read implements MarkdownImageRead<Uint8List> {
  final answer = Completer<Uint8List>();
  bool cancelled = false;
  @override
  Future<Uint8List> get result => answer.future;
  @override
  void cancel() => cancelled = true;
}

class _Fetcher implements ExternalImageFetcher, ExternalAudioFetcher {
  final asked = <(String, int)>[];
  final reads = <_Read>[];
  @override
  MarkdownImageRead<Uint8List> fetch(Uri uri, {required int maxBytes}) =>
      throw StateError('An audio fetched as a picture: $uri');
  @override
  MarkdownImageRead<Uint8List> fetchAudio(Uri uri, {required int maxBytes}) {
    asked.add(('$uri', maxBytes));
    reads.add(_Read());
    return reads.last;
  }
}

class _Rig {
  final playback = _Playback();
  final fetcher = _Fetcher();
  final files = ProjectFake({
    'out/a.mp3': _mp3,
    'out/my song.mp3': _mp3,
    'b.wav': [...utf8.encode('RIFF....WAVE'), 0],
    'fake.mp3': utf8.encode('version https://git-lfs'),
  });
  final cache = MarkdownImageCache();
  final opened = <Uri>[];
  final links = <String>[];
  final paths = <String>[];
  final menus = <String>[];

  Widget app(
    Widget child, {
    bool hasFiles = true,
    TextDirection direction = TextDirection.ltr,
  }) => Provider<AudioPlaybackPort?>.value(
    value: playback,
    child: MaterialApp(
      localizationsDelegates: V2Localizations.localizationsDelegates,
      supportedLocales: V2Localizations.supportedLocales,
      home: Directionality(
        textDirection: direction,
        child: Scaffold(
          body: FileLinkScope(
            root: hasFiles ? files.root : null,
            onMenu: (_, path, _) => menus.add(path),
            child: MarkdownImageScope(
              cache: cache,
              projectFiles: hasFiles ? files : null,
              externalFetcher: fetcher,
              onOpenExternal: (uri) async => opened.add(uri),
              child: child,
            ),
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
    TextDirection direction = TextDirection.ltr,
  }) async {
    await tester.pumpWidget(
      app(
        SingleChildScrollView(child: body(source, complete: complete)),
        hasFiles: hasFiles,
        direction: direction,
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  late _Rig rig;
  setUp(() => rig = _Rig());

  group('alone on its line', () {
    for (final (source, src, name) in [
      ('![Song](out/a.mp3)', 'out/a.mp3', 'Song'),
      ('[Song](out/a.mp3)', 'out/a.mp3', 'Song'),
      ('**[Song](./out/a.mp3)**', 'out/a.mp3', 'Song'),
      ('[Song](/app/out/a.mp3)', 'out/a.mp3', 'Song'),
      ('[Song](out/my%20song.mp3)', 'out/my song.mp3', 'Song'),
      ('![](out/a.mp3)', 'out/a.mp3', 'a.mp3'),
      ('out/a.mp3', 'out/a.mp3', 'a.mp3'),
      ('`out/a.mp3`', 'out/a.mp3', 'a.mp3'),
      ('![Song]($_url)', _url, 'Song'),
      ('[Song]($_url?token=1#t)', '$_url?token=1#t', 'Song'),
      (_url, _url, 'a.mp3'),
      ('<$_url>', _url, 'a.mp3'),
      (
        'https://example.test/my%20song.OPUS',
        'https://example.test/my%20song.OPUS',
        'my song.OPUS',
      ),
      ('Here:\n[Song](out/a.mp3)\nand more', 'out/a.mp3', 'Song'),
      ('- one\n- [Song](out/a.mp3)', 'out/a.mp3', 'Song'),
      ('> [Song](out/a.mp3)', 'out/a.mp3', 'Song'),
    ]) {
      testWidgets('$source is a player that reads nothing', (tester) async {
        await rig.show(tester, source);
        expect(tester.takeException(), isNull);
        expect(_player, findsOneWidget);
        expect(_play(src), findsOneWidget);
        expect(find.text(name), findsOneWidget);
        expect(rig.files.reads, isEmpty);
        expect(rig.fetcher.asked, isEmpty);
        expect(rig.playback.played, isEmpty);
      });
    }

    testWidgets('every format counts and nothing else does', (tester) async {
      await rig.show(
        tester,
        [
          for (final e in ['mp3', 'm4a', 'wav', 'ogg', 'opus', 'flac', 'aac'])
            '[x](https://example.test/a.$e)',
        ].join('\n'),
      );
      expect(_player, findsNWidgets(7));
      await rig.show(
        tester,
        [
          '[x](https://example.test/a.mp4)',
          '[x](https://example.test/page?file=a.mp3)',
          '[x](ftp://example.test/a.mp3)',
          '[x](https://me:secret@example.test/a.mp3)',
          '[x](../a.mp3)',
          '[x](/elsewhere/a.mp3)',
          'out/a.mp3:12',
          '```\nout/a.mp3\n```',
        ].join('\n\n'),
      );
      expect(_player, findsNothing);
    });

    testWidgets('two audio images are two players, never a gallery', (
      tester,
    ) async {
      await rig.show(tester, '![a](out/a.mp3)\n![b](b.wav)');
      expect(_player, findsNWidgets(2));
      expect(
        find.byKey(const ValueKey('markdown-image-gallery')),
        findsNothing,
      );
    });
  });

  group('playing', () {
    testWidgets('a project file is read on Play, within the limit', (
      tester,
    ) async {
      await rig.show(tester, '[Song](out/a.mp3)\n\n[B](b.wav)');
      await tester.tap(_play('out/a.mp3'));
      await tester.pumpAndSettle();
      expect(rig.files.reads, [('out/a.mp3', maxAudioFileBytes)]);
      expect(rig.playback.played.single.$2, 'audio/mpeg');
      expect(find.byTooltip(_l.attachmentPauseAudio), findsOneWidget);
      // Another one takes its place.
      await tester.tap(_play('b.wav'));
      await tester.pumpAndSettle();
      expect(rig.playback.played.last.$2, 'audio/wav');
      expect(find.byTooltip(_l.attachmentPauseAudio), findsOneWidget);
      expect(rig.fetcher.asked, isEmpty);
    });

    testWidgets('a web address is asked on Play, its fragment kept back', (
      tester,
    ) async {
      await rig.show(tester, '[Song]($_url?token=1#t)');
      await tester.tap(_play('$_url?token=1#t'));
      await tester.pump();
      expect(rig.fetcher.asked, [('$_url?token=1', maxAudioFileBytes)]);
      rig.fetcher.reads.single.answer.complete(_mp3);
      await tester.pumpAndSettle();
      expect(rig.playback.played, hasLength(1));
      expect(rig.files.reads, isEmpty);
    });

    testWidgets('bytes that are no audio never play', (tester) async {
      await rig.show(tester, '[Song](fake.mp3)');
      await tester.tap(_play('fake.mp3'));
      await tester.pumpAndSettle();
      expect(rig.playback.played, isEmpty);
      expect(find.text(_l.markdownAudioInvalid), findsOneWidget);
      expect(_browser, findsNothing);
    });

    testWidgets('a failed address offers Retry, which plays, and the browser', (
      tester,
    ) async {
      await rig.show(tester, _url);
      await tester.tap(_play(_url));
      await tester.pump();
      rig.fetcher.reads.single.answer.completeError(
        const MarkdownImageException(MarkdownImageFailure.network),
      );
      await tester.pumpAndSettle();
      expect(find.text(_l.markdownAudioLoadFailed), findsOneWidget);
      await tester.tap(_browser);
      expect(rig.opened, [Uri.parse(_url)]);
      await tester.tap(_retry);
      await tester.pump();
      await tester.pump();
      expect(rig.fetcher.reads, hasLength(2));
      rig.fetcher.reads.last.answer.complete(_mp3);
      await tester.pumpAndSettle();
      expect(rig.playback.played, hasLength(1));
      expect(_retry, findsNothing);
    });

    testWidgets('one too large says so, without Retry', (tester) async {
      rig.files.failures['out/a.mp3'] = ProjectFileFailure.tooLarge;
      await rig.show(tester, 'out/a.mp3\n\n$_url');
      await tester.tap(_play('out/a.mp3'));
      await tester.tap(_play(_url));
      await tester.pump();
      rig.fetcher.reads.single.answer.completeError(
        const MarkdownImageException(MarkdownImageFailure.tooLarge),
      );
      await tester.pumpAndSettle();
      expect(find.text(_l.filesAudioTooLarge), findsNWidgets(2));
      expect(_retry, findsNothing);
      expect(_browser, findsOneWidget);
    });

    testWidgets('one the device cannot play still opens in the browser', (
      tester,
    ) async {
      await rig.show(tester, _url);
      await tester.tap(_play(_url));
      await tester.pump();
      rig.fetcher.reads.single.answer.complete(_mp3);
      await tester.pumpAndSettle();
      rig.playback.emit(
        rig.playback.current.copyWith(status: AudioPlaybackStatus.error),
      );
      await tester.pumpAndSettle();
      expect(find.text(_l.attachmentAudioUnavailable), findsOneWidget);
      expect(_browser, findsOneWidget);
    });
  });

  group('inside a sentence', () {
    testWidgets('it stays in the text and a tap opens the player', (
      tester,
    ) async {
      for (final (source, src) in [
        ('Hear [this](out/a.mp3) now', 'out/a.mp3'),
        ('Hear ![this]($_url) now', _url),
      ]) {
        await rig.show(tester, source);
        expect(_player, findsNothing);
        // One line of text, with no picture in it.
        expect(find.text('Hear this now', findRichText: true), findsOneWidget);
        await tester.tapOnText(find.textRange.ofSubstring('this'));
        await tester.pumpAndSettle();
        expect(_play(src), findsOneWidget);
        expect(rig.links, isEmpty);
        expect(rig.playback.played, isEmpty);
        Navigator.of(tester.element(_player)).pop();
        await tester.pumpAndSettle();
      }
      expect(rig.files.reads, isEmpty);
      expect(rig.fetcher.asked, isEmpty);
    });

    testWidgets('a path does too, and closing the player stops it', (
      tester,
    ) async {
      await rig.show(tester, 'I saved out/a.mp3 for you');
      await tester.tapOnText(find.textRange.ofSubstring('out/a.mp3'));
      await tester.pumpAndSettle();
      expect(rig.paths, isEmpty);
      await tester.tap(_play('out/a.mp3'));
      await tester.pumpAndSettle();
      expect(rig.playback.current.status, AudioPlaybackStatus.playing);
      Navigator.of(tester.element(_player)).pop();
      await tester.pumpAndSettle();
      expect(rig.playback.current.activeId, isNull);
    });
  });

  testWidgets('while the text arrives only an ended line is a player', (
    tester,
  ) async {
    await rig.show(tester, 'Hi\n\n$_url', complete: false);
    expect(_player, findsNothing);
    await rig.show(tester, 'Hi\n\n$_url\nand', complete: false);
    expect(_player, findsOneWidget);
    await rig.show(tester, 'Hi\n\n$_url', complete: false);
    await rig.show(tester, 'Hi\n\n$_url');
    expect(_player, findsOneWidget);
  });

  testWidgets('an answer that completes neither stops nor reads it again', (
    tester,
  ) async {
    await rig.show(tester, 'out/a.mp3\n\nand', complete: false);
    await tester.tap(_play('out/a.mp3'));
    await tester.pumpAndSettle();
    await rig.show(tester, 'out/a.mp3\n\nand more');
    expect(rig.playback.current.status, AudioPlaybackStatus.playing);
    await tester.tap(_play('out/a.mp3'));
    await tester.pumpAndSettle();
    expect(rig.playback.current.status, AudioPlaybackStatus.paused);
    expect(rig.files.reads, hasLength(1));
  });

  testWidgets('one still being read when the answer completes plays', (
    tester,
  ) async {
    await rig.show(tester, '$_url\n\nand', complete: false);
    await tester.tap(_play(_url));
    await tester.pump();
    await rig.show(tester, '$_url\n\nand more');
    expect(rig.fetcher.reads.single.cancelled, isFalse);
    rig.fetcher.reads.single.answer.complete(_mp3);
    await tester.pumpAndSettle();
    expect(rig.playback.played, hasLength(1));
    expect(rig.fetcher.asked, hasLength(1));
  });

  testWidgets('it plays on scrolled away, and leaving stops all of it', (
    tester,
  ) async {
    await tester.pumpWidget(
      rig.app(
        ListView(
          children: [
            rig.body('out/a.mp3'),
            rig.body(_url, part: 'q'),
            const SizedBox(height: 5000),
          ],
        ),
      ),
    );
    await tester.tap(_play('out/a.mp3'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -4000));
    await tester.pumpAndSettle();
    expect(rig.playback.current.status, AudioPlaybackStatus.playing);
    // Only the one that plays is kept.
    expect(
      find.byType(MarkdownMediaPlayer, skipOffstage: false),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(rig.playback.current.activeId, isNull);
  });

  testWidgets('leaving drops a read under way', (tester) async {
    await rig.show(tester, _url);
    await tester.tap(_play(_url));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    expect(rig.fetcher.reads.single.cancelled, isTrue);
    rig.fetcher.reads.single.answer.complete(_mp3);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(rig.playback.played, isEmpty);
  });

  testWidgets('a harness that reads no files leaves a local link alone', (
    tester,
  ) async {
    await rig.show(tester, '[Song](out/a.mp3)', hasFiles: false);
    expect(_player, findsNothing);
    await tester.tapOnText(find.textRange.ofSubstring('Song'));
    await tester.pumpAndSettle();
    expect(rig.links, ['out/a.mp3']);
    expect(_player, findsNothing);
    // A web address needs no harness.
    await rig.show(tester, '[Song]($_url)', hasFiles: false);
    expect(_player, findsOneWidget);
  });

  testWidgets('a platform that plays nothing keeps links', (tester) async {
    rig.playback.supported = false;
    await rig.show(tester, '![Song]($_url)\n\n[Other](out/a.mp3)');
    expect(_player, findsNothing);
    await tester.tapOnText(find.textRange.ofSubstring('Song'));
    await tester.pumpAndSettle();
    expect(rig.links, [_url]);
    // Nor do several make a gallery of pictures.
    await rig.show(tester, '![a]($_url)\n![b]($_url)');
    expect(find.byKey(const ValueKey('markdown-image-gallery')), findsNothing);
    expect(find.text('a b', findRichText: true), findsOneWidget);
  });

  testWidgets('the player keeps what the link offered', (tester) async {
    await rig.show(tester, 'out/a.mp3\n\n$_url');
    await tester.tap(find.byKey(const ValueKey('markdown-audio-menu')));
    expect(rig.menus, ['out/a.mp3']);
    await tester.tap(find.byKey(const ValueKey('markdown-audio-browser')));
    expect(rig.opened, [Uri.parse(_url)]);
  });

  testWidgets('it has names, large targets and mirrors', (tester) async {
    final semantics = tester.ensureSemantics();
    rig.files.failures['out/a.mp3'] = ProjectFileFailure.unavailable;
    await rig.show(
      tester,
      '[Song](out/a.mp3)\n\n[Web]($_url)',
      direction: TextDirection.rtl,
    );
    await tester.tap(_play('out/a.mp3'));
    await tester.pumpAndSettle();
    expect(_retry, findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(': Song')), findsOneWidget);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    final player = tester.getRect(_player.last);
    expect(
      tester.getCenter(_play(_url)).dx,
      greaterThan(
        tester
            .getCenter(find.byKey(const ValueKey('markdown-audio-browser')))
            .dx,
      ),
    );
    expect(tester.getTopRight(_play(_url)).dx, closeTo(player.right, 16));
    semantics.dispose();
  });

  testWidgets('a formatted file plays its project, a web audio is a link', (
    tester,
  ) async {
    final opened = <String>[];
    rig.files.put('docs/c.mp3', _mp3);
    await tester.pumpWidget(
      rig.app(
        ProjectFileMarkdownView(
          files: rig.files,
          path: 'docs/readme.md',
          source: '![C](./c.mp3)\n\n![Web]($_url)\n\nand [in](c.mp3) text',
          images: rig.cache,
          onOpenFile: (path, _, _) => opened.add(path),
          onOpenFolder: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_player, findsOneWidget);
    expect(find.text('Web', findRichText: true), findsOneWidget);
    await tester.tap(_play('docs/c.mp3'));
    await tester.pumpAndSettle();
    expect(rig.files.reads, [('docs/c.mp3', maxAudioFileBytes)]);
    expect(rig.playback.played, hasLength(1));
    expect(rig.fetcher.asked, isEmpty);
    await tester.tapOnText(find.textRange.ofSubstring('in').first);
    expect(opened, ['docs/c.mp3']);
  });

  const other = 'https://example.test/b.mp3';

  testWidgets('the sheet of a project audio has its actions', (tester) async {
    await rig.show(tester, 'Hear [this](out/a.mp3) now');
    await tester.tapOnText(find.textRange.ofSubstring('this'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('markdown-audio-menu')));
    expect(rig.menus, ['out/a.mp3']);
  });

  testWidgets('bodies without a key never share a player', (tester) async {
    Widget body() =>
        const CanonicalMessageBody(source: 'out/a.mp3', complete: true);
    await tester.pumpWidget(rig.app(Column(children: [body(), body()])));
    await tester.tap(_play('out/a.mp3').first);
    await tester.pumpAndSettle();
    expect(find.byTooltip(_l.attachmentPauseAudio), findsOneWidget);
    // Leaving the one that plays stops it, the other still there.
    await tester.pumpWidget(
      rig.app(Column(children: [const SizedBox(), body()])),
    );
    await tester.pumpAndSettle();
    expect(rig.playback.current.activeId, isNull);
  });

  testWidgets('a body without a key keeps its player as it completes', (
    tester,
  ) async {
    Widget body({required bool complete}) => rig.app(
      CanonicalMessageBody(source: 'out/a.mp3\n\nand', complete: complete),
    );
    await tester.pumpWidget(body(complete: false));
    await tester.tap(_play('out/a.mp3'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(body(complete: true));
    await tester.pumpAndSettle();
    expect(rig.playback.current.status, AudioPlaybackStatus.playing);
  });

  testWidgets('the same path in another project is another audio', (
    tester,
  ) async {
    await rig.show(tester, 'out/a.mp3');
    await tester.tap(_play('out/a.mp3'));
    await tester.pumpAndSettle();
    final elsewhere = ProjectFake({'out/a.mp3': _mp3});
    await tester.pumpWidget(
      rig.app(
        MarkdownImageScope(
          cache: rig.cache,
          projectFiles: elsewhere,
          child: SingleChildScrollView(child: rig.body('out/a.mp3')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(rig.playback.current.activeId, isNull);
    await tester.tap(_play('out/a.mp3'));
    await tester.pumpAndSettle();
    expect(elsewhere.reads, hasLength(1));
    expect(rig.files.reads, hasLength(1));
  });

  testWidgets('another player appearing before it stops nothing', (
    tester,
  ) async {
    await rig.show(tester, '- see\n\nout/a.mp3\n\nand', complete: false);
    await tester.tap(_play('out/a.mp3'));
    await tester.pumpAndSettle();
    await rig.show(tester, '- [B](b.wav)\n\nout/a.mp3\n\nand');
    expect(_player, findsNWidgets(2));
    expect(rig.playback.current.status, AudioPlaybackStatus.playing);
    expect(find.byTooltip(_l.attachmentPauseAudio), findsOneWidget);
  });

  group('while the text arrives, an ended line is a player', () {
    for (final (source, players) in [
      ('$_url\n', 1),
      ('- [A]($_url)\n', 1),
      ('- [A]($_url)\n- [B]($other)', 1),
      ('- [A]($_url)\n- see', 1),
      ('> [A]($_url)\n\nand', 1),
      ('- [A]($_url)', 0),
      ('1. > [A]($_url)', 0),
      ('$_url\n\n$_url', 1),
    ]) {
      testWidgets(jsonEncode(source), (tester) async {
        await rig.show(tester, source, complete: false);
        expect(_player, findsNWidgets(players));
      });
    }
  });

  testWidgets('an audio image is never read as a picture', (tester) async {
    for (final supported in [true, false]) {
      rig.playback.supported = supported;
      for (final src in [
        'out/a.mp3',
        'out/a%2Emp3',
        'out/a&#46;mp3',
        'out/a.mp3?v=2',
        '../a%2Emp3',
        'https://example.test/a%2Emp3',
      ]) {
        await rig.show(tester, '![Song]($src)');
        await rig.show(tester, 'text ![Song]($src)');
        expect(rig.files.reads, isEmpty, reason: src);
        expect(rig.fetcher.asked, isEmpty, reason: src);
      }
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('an escaped extension is a player too', (tester) async {
    await rig.show(tester, '![Song](out/a%2Emp3)');
    expect(_play('out/a.mp3'), findsOneWidget);
  });

  testWidgets('an audio image with a query is a link in a formatted file', (
    tester,
  ) async {
    await tester.pumpWidget(
      rig.app(
        ProjectFileMarkdownView(
          files: rig.files,
          path: 'readme.md',
          source: 'hear ![Song](b.wav?v=2) now',
          images: rig.cache,
          onOpenFile: (path, _, _) => rig.paths.add(path),
          onOpenFolder: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tapOnText(find.textRange.ofSubstring('Song'));
    expect(rig.paths, ['b.wav']);
    expect(rig.files.reads, isEmpty);
  });

  testWidgets('of two reads only the last asked for plays', (tester) async {
    await rig.show(tester, '$_url\n\n$other');
    await tester.tap(_play(_url));
    await tester.pump();
    await tester.tap(_play(other));
    await tester.pump();
    // The first is dropped and may be asked for again.
    expect(rig.fetcher.reads.first.cancelled, isTrue);
    rig.fetcher.reads.last.answer.complete(_mp3);
    await tester.pumpAndSettle();
    rig.fetcher.reads.first.answer.complete(_mp3);
    await tester.pumpAndSettle();
    expect(rig.playback.played, hasLength(1));
    expect(find.byTooltip(_l.attachmentPauseAudio), findsOneWidget);
    expect(_retry, findsNothing);
    expect(tester.widget<IconButton>(_play(_url)).onPressed, isNotNull);
  });

  testWidgets('a slow read never overtakes any other card or sound', (
    tester,
  ) async {
    final slow = Completer<AudioPlayerMedia?>();
    AudioPlayerCard card(
      String id,
      Future<AudioPlayerMedia?> Function() load,
    ) => AudioPlayerCard(playerId: id, keyId: id, load: load);
    await tester.pumpWidget(
      rig.app(
        Column(
          children: [
            card('slow', () => slow.future),
            card('fast', () async => (bytes: _mp3, mimeType: 'audio/mpeg')),
          ],
        ),
      ),
    );
    await tester.tap(_play('slow'));
    await tester.pump();
    await tester.tap(_play('fast'));
    await tester.pump();
    await tester.pump();
    slow.complete((bytes: _mp3, mimeType: 'audio/mpeg'));
    await tester.pumpAndSettle();
    expect([for (final (id, _) in rig.playback.played) id], ['fast']);
  });

  testWidgets('a reading that starts meanwhile is not cut off', (tester) async {
    await rig.show(tester, _url);
    await tester.tap(_play(_url));
    await tester.pump();
    rig.playback.emit(
      const AudioPlaybackState(
        activeId: 'reading',
        status: AudioPlaybackStatus.playing,
      ),
    );
    rig.fetcher.reads.single.answer.complete(_mp3);
    await tester.pumpAndSettle();
    expect(rig.playback.played, isEmpty);
    expect(_retry, findsNothing);
  });

  testWidgets('a failed read stays failed as the answer completes', (
    tester,
  ) async {
    await rig.show(tester, '$_url\n\nand', complete: false);
    await tester.tap(_play(_url));
    await tester.pump();
    rig.fetcher.reads.single.answer.completeError(
      const MarkdownImageException(MarkdownImageFailure.network),
    );
    await rig.show(tester, '$_url\n\nand more');
    await tester.pumpAndSettle();
    expect(_retry, findsOneWidget);
    expect(rig.fetcher.asked, hasLength(1));
  });

  testWidgets('a player built anew while playing is kept scrolled away', (
    tester,
  ) async {
    Future<void> show({required bool complete}) => tester.pumpWidget(
      rig.app(
        ListView(
          children: [
            rig.body('out/a.mp3\n\nand', complete: complete),
            const SizedBox(height: 5000),
          ],
        ),
      ),
    );
    await show(complete: false);
    await tester.tap(_play('out/a.mp3'));
    await tester.pumpAndSettle();
    await show(complete: true);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -4000));
    await tester.pumpAndSettle();
    expect(rig.playback.current.status, AudioPlaybackStatus.playing);
  });

  testWidgets('an audio underlined as a heading stays a heading', (
    tester,
  ) async {
    for (final line in ['===', '---']) {
      await rig.show(tester, '[Song](out/a.mp3)\n$line');
      expect(_player, findsNothing);
      await tester.tapOnText(find.textRange.ofSubstring('Song'));
      await tester.pumpAndSettle();
      expect(_player, findsOneWidget);
      Navigator.of(tester.element(_player)).pop();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('only the audio last played keeps its bytes', (tester) async {
    await rig.show(tester, 'out/a.mp3\n\nb.wav\n\n[B](b.wav)');
    Future<void> play(Finder card) async {
      await tester.tap(card);
      await tester.pumpAndSettle();
    }

    await play(_play('out/a.mp3'));
    await play(_play('out/a.mp3'));
    await play(_play('out/a.mp3'));
    expect(rig.files.reads, hasLength(1));
    await play(_play('b.wav'));
    await play(_play('out/a.mp3'));
    expect(rig.files.reads, hasLength(3));
  });

  testWidgets('why an audio fails is read whole', (tester) async {
    rig.files.failures['out/a.mp3'] = ProjectFileFailure.unknownSize;
    await rig.show(tester, 'out/a.mp3');
    await tester.tap(_play('out/a.mp3'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.text(_l.filesIncompatible)).maxLines,
      greaterThan(1),
    );
  });

  testWidgets('a later Play survives the late start of an earlier one', (
    tester,
  ) async {
    await rig.show(tester, 'out/a.mp3\n\n$other');
    final late = rig.playback.starting = Completer<void>();
    await tester.tap(_play('out/a.mp3'));
    await tester.pumpAndSettle();
    await tester.tap(_play(other));
    await tester.pump();
    // The first starts only while the second is read.
    late.complete();
    await tester.pump();
    expect(rig.playback.played, hasLength(1));
    final first = rig.playback.current.activeId;
    rig.fetcher.reads.single.answer.complete(_mp3);
    await tester.pumpAndSettle();
    expect(rig.playback.played, hasLength(2));
    expect(rig.playback.current.activeId, isNot(first));
  });

  testWidgets('pausing and resuming after a switch read nothing', (
    tester,
  ) async {
    await rig.show(tester, 'out/a.mp3\n\n[B](b.wav)\n\n$_url');
    await tester.tap(_play('out/a.mp3'));
    await tester.pumpAndSettle();
    await tester.tap(_play('b.wav'));
    await tester.pumpAndSettle();
    expect(rig.files.reads, hasLength(2));
    rig.files.failures['b.wav'] = ProjectFileFailure.notFound;
    for (final status in [
      AudioPlaybackStatus.paused,
      AudioPlaybackStatus.playing,
    ]) {
      await tester.tap(_play('b.wav'));
      await tester.pumpAndSettle();
      expect(rig.playback.current.status, status);
    }
    // Nor does pausing it while another is read, which still plays.
    await tester.tap(_play(_url));
    await tester.pump();
    await tester.tap(_play('b.wav'));
    await tester.pump();
    expect(rig.playback.current.status, AudioPlaybackStatus.paused);
    expect(rig.files.reads, hasLength(2));
    rig.fetcher.reads.single.answer.complete(_mp3);
    await tester.pumpAndSettle();
    expect(rig.playback.played, hasLength(3));
  });

  testWidgets('a sound that began as the answer completed is not toggled', (
    tester,
  ) async {
    await rig.show(tester, '$_url\n\nand', complete: false);
    await tester.tap(_play(_url));
    await tester.pump();
    await rig.show(tester, '$_url\n\nand');
    rig.playback.emit(
      AudioPlaybackState(
        activeId: tester
            .widget<AudioPlayerCard>(find.byType(AudioPlayerCard))
            .playerId,
        status: AudioPlaybackStatus.playing,
      ),
    );
    rig.fetcher.reads.single.answer.complete(_mp3);
    await tester.pumpAndSettle();
    expect(rig.playback.played, isEmpty);
    expect(rig.playback.current.status, AudioPlaybackStatus.playing);
  });

  testWidgets('a cue meanwhile never cancels a Play', (tester) async {
    await rig.show(tester, _url);
    await tester.tap(_play(_url));
    await tester.pump();
    rig.playback.emit(
      const AudioPlaybackState(
        activeId: 'cue:sent#1',
        status: AudioPlaybackStatus.paused,
        completed: true,
      ),
    );
    rig.fetcher.reads.single.answer.complete(_mp3);
    await tester.pumpAndSettle();
    expect(rig.playback.played, hasLength(1));
  });

  testWidgets('no beginning of an answer breaks it', (tester) async {
    for (final source in [
      '', '\n', '-', '=', '\n-', '\n=', '\n---', '\n> -', '\n\n-', //
      'a\n-', '\na\n-', 'a.mp3', '\na.mp3', '\n$_url', '\n\n$_url', _url,
      '$_url\n-', '\n$_url\n-', '\r\n-', '\r\n$_url',
    ]) {
      await rig.show(tester, source, complete: false);
      expect(tester.takeException(), isNull, reason: jsonEncode(source));
      final ended = source.contains('$_url\n');
      expect(
        _player,
        ended ? findsOneWidget : findsNothing,
        reason: jsonEncode(source),
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  test('only an underline under an audio waits for its end', () {
    expect(withoutOpenUnderline('$_url\n-'), '$_url\n');
    expect(withoutOpenUnderline('a\n[x](a%2Emp3)\n=='), 'a\n[x](a%2Emp3)\n');
    for (final source in ['\n-', 'a\n-', '100%20a\n---', '$_url\n\n-']) {
      expect(withoutOpenUnderline(source), source);
    }
  });

  testWidgets('an ended player stays whatever the next line begins with', (
    tester,
  ) async {
    for (final (ended, next) in [
      ('- out/a.mp3\n\n```\n', 'out/a.mp3'),
      ('> out/a.mp3\n\n```\n', 'out/a.mp3'),
      ('out/a.mp3\n', '-'),
      ('out/a.mp3\n', '- '),
      ('out/a.mp3\n', '=='),
      ('> out/a.mp3\n', '> -'),
    ]) {
      await rig.show(tester, ended, complete: false);
      expect(_player, findsOneWidget, reason: ended);
      await rig.show(tester, '$ended$next', complete: false);
      expect(_player, findsOneWidget, reason: '$ended$next');
    }
    // An underline that ended is one.
    await rig.show(tester, 'out/a.mp3\n---\n', complete: false);
    expect(_player, findsNothing);
  });

  testWidgets('an audio as a row of a table stays in it', (tester) async {
    await rig.show(tester, 'a | b\n--- | ---\nout/a.mp3\nx | y\n\nout/a.mp3');
    expect(_player, findsOneWidget);
    expect(find.byType(Table), findsOneWidget);
    expect(
      find.descendant(of: find.byType(Table), matching: _player),
      findsNothing,
    );
    expect(tester.widget<Table>(find.byType(Table)).children, hasLength(3));
  });

  testWidgets('a path with a query plays the file it names', (tester) async {
    await rig.show(tester, '![Song](out/a.mp3?v=2)');
    await tester.tap(_play('out/a.mp3'));
    await tester.pumpAndSettle();
    expect(rig.files.reads.single.$1, 'out/a.mp3');
    expect(rig.playback.played, hasLength(1));
  });
}
