@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:codewalk/platform/media/external_image_fetcher.dart';
import 'package:codewalk/platform/media/external_image_fetcher_web.dart'
    show WebExternalImageFetcher;
import 'package:codewalk/platform/media/video_playback_factory.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/media/audio_playback.dart';
import 'package:codewalk/shared/media/last_video.dart';
import 'package:codewalk/shared/media/video_file.dart';
import 'package:codewalk/shared/media/video_playback.dart';
import 'package:codewalk/shared/rendering/markdown_image_loader.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk/shared/widgets/video_player_card.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// The app's own build registers it; tests have no registrant.
// ignore: depend_on_referenced_packages
import 'package:flutter_web_plugins/flutter_web_plugins.dart';
import 'package:provider/provider.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_web/video_player_web.dart';

import '../../v2/shared/fake_sound.dart';

/// Two seconds of a 32 by 18 WebM (VP8) test pattern.
final _webm = base64Decode(
  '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'
  '8YIBo/CBAw==',
);

// #736: the browser's own player, given only copies.
void main() {
  // The live binding, whose clock and plugins are the browser's.
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => VideoPlayerPlugin.registerWith(webPluginRegistrar));

  test('a copy opens, plays and is let go', () async {
    final port = createVideoPlaybackPort()!;
    final copy = await port.receive(
      Stream.fromIterable([_webm.sublist(0, 1000), _webm.sublist(1000)]),
      extension: 'webm',
    );
    final player = await port.open(copy);
    expect(player.state.value.duration.inSeconds, 2);
    expect(player.state.value.aspectRatio, closeTo(16 / 9, 0.01));
    await player.setMuted(true);
    final moved = Completer<void>();
    player.state.addListener(() {
      final state = player.state.value;
      if (state.playing &&
          state.position > Duration.zero &&
          !moved.isCompleted) {
        moved.complete();
      }
    });
    await player.play();
    await moved.future.timeout(const Duration(seconds: 10));
    await player.dispose();
    await copy.discard();
    await expectLater(port.open(copy), throwsA(anything));
  });

  test('what is no video fails to open', () async {
    final port = createVideoPlaybackPort()!;
    final copy = await port.receive(
      Stream.value(utf8.encode('no video at all')),
      extension: 'mp4',
    );
    await expectLater(port.open(copy), throwsA(anything));
    await copy.discard();
  });

  group('a web video', () {
    final fetcher = createExternalImageFetcher() as ExternalVideoFetcher;
    MarkdownImageFailure failure(Object? error) =>
        (error! as MarkdownImageException).failure;

    test('with credentials in its address is refused', () async {
      await expectLater(
        fetcher
            .fetchVideo(
              Uri.parse('https://user:pass@example.test/a.mp4'),
              maxBytes: maxVideoFileBytes,
            )
            .result,
        throwsA(isA<MarkdownImageException>()),
      );
    });

    /// Answers every fetch with a body whose `pull` runs [script], where `n`
    /// counts the pieces asked for.
    void answer(String script) {
      final real = globalContext['fetch'];
      addTearDown(() => globalContext['fetch'] = real);
      globalContext.callMethod(
        'eval'.toJS,
        '''
        window.pulls = 0;
        window.fetch = () => Promise.resolve(new Response(new ReadableStream({
          pull(c) { const n = ++window.pulls; $script }
        }, { highWaterMark: 0 }), { headers: { 'content-length': '4000000' } }));
        '''
            .toJS,
      );
    }

    int pulls() => globalContext.getProperty<JSNumber>('pulls'.toJS).toDartInt;
    final uri = Uri.parse('https://example.test/a.mp4');

    test('arrives in pieces, as the copy asks for them', () async {
      answer('n > 4 ? c.close() : c.enqueue(new Uint8Array(1000000).fill(n));');
      final file = await fetcher.fetchVideo(uri, maxBytes: 1 << 30).result;
      expect(file.size, 4000000);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(pulls(), 0);
      expect(
        [await for (final chunk in file.chunks) chunk.first],
        [1, 2, 3, 4],
      );
    });

    test('that is none is refused by its first piece', () async {
      answer('c.enqueue(new Uint8Array(1000));');
      final progress = <double?>[];
      final read = VideoRead(
        createVideoPlaybackPort()!,
        webVideo(fetcher, uri),
        extension: 'mp4',
        onProgress: progress.add,
      );
      await expectLater(read.result, throwsA(isA<NotVideo>()));
      expect(pulls(), lessThan(3));
    });

    test('tells how much is here', () async {
      answer(
        'const b = new Uint8Array(1000000); b.set([0,0,0,24,102,116,121,112]);'
        'n > 4 ? c.close() : c.enqueue(b);',
      );
      final progress = <double?>[];
      final read = VideoRead(
        createVideoPlaybackPort()!,
        webVideo(fetcher, uri),
        extension: 'mp4',
        onProgress: progress.add,
      );
      await (await read.result).discard();
      expect(progress, [0.25, 0.5, 0.75, 1]);
    });

    test('over the limit, silent or cancelled ends with why', () async {
      Future<Object?> ends(
        ProjectFileRead<ProjectFileDownload> read, {
        bool cancel = false,
      }) async {
        final chunks = (await read.result).chunks;
        if (cancel) Timer(const Duration(milliseconds: 100), read.cancel);
        try {
          await chunks.drain<void>();
          return null;
        } on Object catch (error) {
          return error;
        }
      }

      const quick = WebExternalImageFetcher(
        deadline: Duration(milliseconds: 200),
      );
      answer('c.enqueue(new Uint8Array(3000000));');
      expect(
        failure(await ends(quick.fetchVideo(uri, maxBytes: 5000000))),
        MarkdownImageFailure.tooLarge,
      );
      const once =
          'if (n == 1) c.enqueue(new Uint8Array(10));'
          'else return new Promise(() => {});';
      answer(once);
      expect(
        failure(await ends(quick.fetchVideo(uri, maxBytes: 5000000))),
        MarkdownImageFailure.timeout,
      );
      answer(once);
      expect(
        failure(
          await ends(fetcher.fetchVideo(uri, maxBytes: 5000000), cancel: true),
        ),
        MarkdownImageFailure.cancelled,
      );
    });
  });

  testWidgets('the card plays, fills the screen and gives the sound up', (
    tester,
  ) async {
    final port = createVideoPlaybackPort()!;
    final sound = FakeSound();
    final last = LastVideo.of(port, sound);
    Future<void> until(String what, bool Function() met) async {
      for (var i = 0; i < 100 && !met(); i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(met(), isTrue, reason: '$what: ${last.current.status}');
    }

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AudioPlaybackPort?>.value(value: sound),
          Provider<VideoPlaybackPort?>.value(value: port),
          Provider<VideoPlaybackPort>.value(value: port),
        ],
        child: MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: VideoPlayerCard(
              playerId: 'v',
              keyId: 'v',
              name: 'Pattern',
              load: () => port.receive(Stream.value(_webm), extension: 'webm'),
            ),
          ),
        ),
      ),
    );
    Finder button(String name, [String id = 'v']) =>
        find.byKey(ValueKey('video-$name-$id'));
    bool paused() => last.current.status == AudioPlaybackStatus.paused;

    await tester.tap(button('play'));
    // No person tapped, and Chrome refuses: the card waits, ready.
    await until('opens', () => last.playerOf('v') != null && !_waits(last));
    expect(paused(), isTrue);
    await tester.tap(button('mute'));
    await tester.pump();
    await tester.tap(button('play'));
    await until('plays', () => last.playing);
    await until('moves', () => last.current.position > Duration.zero);

    await tester.tap(button('toggle'));
    await until('pauses', paused);
    await tester.pump(const Duration(milliseconds: 600));
    expect(paused(), isTrue);
    await last.seek(Duration.zero);
    await tester.tap(button('toggle'));
    await until('resumes', () => last.playing);

    await tester.tap(button('full'));
    await tester.pump(const Duration(milliseconds: 900));
    await until('plays full', () => last.playing);
    expect(find.byKey(const ValueKey('video-full')), findsOneWidget);
    await last.seek(Duration.zero);
    await tester.tap(find.byKey(const ValueKey('video-full-exit')));
    await tester.pump(const Duration(milliseconds: 1100));
    expect(find.byKey(const ValueKey('video-full')), findsNothing);
    await until('plays back in its card', () => last.playing);

    sound.emit(
      const AudioPlaybackState(
        activeId: 'read-aloud:1',
        status: AudioPlaybackStatus.playing,
      ),
    );
    await until('gives the sound up', paused);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 200));
    expect(last.current.activeId, isNull);
  });
}

bool _waits(LastVideo last) =>
    last.isReading('v') ||
    last.current.status == AudioPlaybackStatus.loading ||
    last.current.status == AudioPlaybackStatus.idle;
