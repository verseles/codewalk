import 'dart:typed_data';

import 'package:codewalk/features/sessions/session_live_scroll.dart';
import 'package:codewalk/features/sessions/session_live_timeline.dart';
import 'package:codewalk/features/sessions/session_pinned_media.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/media/audio_playback.dart';
import 'package:codewalk/shared/media/last_video.dart';
import 'package:codewalk/shared/media/pinned_media.dart';
import 'package:codewalk/shared/media/video_playback.dart';
import 'package:codewalk/shared/rendering/markdown_image_loader.dart';
import 'package:codewalk/shared/rendering/markdown_image_scope.dart';
import 'package:codewalk/shared/widgets/audio_player_card.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../files/files_fakes.dart';
import '../shared/video_fakes.dart';
import 'live_fakes.dart';

final _mp3 = Uint8List.fromList([0x49, 0x44, 0x33, ...List.filled(64, 0)]);

final class _ToggleableSound extends FakeSound {
  @override
  Future<void> togglePlay({
    required String id,
    required Uint8List bytes,
    required String mimeType,
    bool focusHeld = false,
  }) async {
    played.add(id);
    // A device answers some frames later.
    await Future<void>.delayed(const Duration(milliseconds: 80));
    if (current.isActive(id) && current.status == AudioPlaybackStatus.playing) {
      emit(
        AudioPlaybackState(activeId: id, status: AudioPlaybackStatus.paused),
      );
      return;
    }
    emit(AudioPlaybackState(activeId: id, status: AudioPlaybackStatus.playing));
  }
}

void main() {
  const ref = SessionRef(HostId('h'), HarnessInstanceId('i'), 's1');

  UserInput promptItem(int i) => UserInput(
    meta: liveMeta(
      ref,
      'u$i',
      anchor: MessageAnchor(
        message: MessageRef('m${i * 2}'),
        orderKey: '${i * 2}'.padLeft(6, '0'),
      ),
    ),
    text: 'User prompt $i',
    delivery: const OpenValue.known(DeliveryState.delivered),
    confirmed: true,
    createdAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: i * 2)),
  );

  AssistantText textItem(int i, String text) => AssistantText(
    meta: liveMeta(
      ref,
      'a$i',
      anchor: MessageAnchor(
        message: MessageRef('m${i * 2 + 1}'),
        orderKey: '${i * 2 + 1}'.padLeft(6, '0'),
      ),
    ),
    text: text,
    complete: true,
  );

  Future<(SessionLiveScroll, _ToggleableSound, FakeVideos)> mountTimeline(
    WidgetTester tester, {
    required List<TimelineItem> items,
    UserInput? pinnedPrompt,
  }) async {
    final sound = _ToggleableSound();
    final videos = FakeVideos();
    final files = ProjectFake({'clips/song.mp3': _mp3, 'clips/demo.mp4': mp4});
    final cache = MarkdownImageCache();
    final scroll = SessionLiveScroll();
    addTearDown(scroll.dispose);
    tester.view.physicalSize = const Size(390, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AudioPlaybackPort?>.value(value: sound),
          Provider<VideoPlaybackPort?>.value(value: videos),
        ],
        child: MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: MarkdownImageScope(
              cache: cache,
              projectFiles: files,
              externalFetcher: FakeWeb(),
              child: SessionLiveTimeline(
                items: items,
                headerBuilder: (_) => const SizedBox.shrink(),
                scroll: scroll,
                settled: true,
                prompt: pinnedPrompt,
                onShowPrompt: pinnedPrompt == null ? null : (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (scroll, sound, videos);
  }

  List<TimelineItem> filler(int start, int count) => [
    for (var i = start; i < start + count; i++)
      textItem(i, 'Filler paragraph $i\n\n${'line ' * 30}'),
  ];

  testWidgets(
    'audio pins on scroll away, pauses/resumes, jumps back and closes (#750)',
    (tester) async {
      final prompt = promptItem(0);
      final (scroll, sound, _) = await mountTimeline(
        tester,
        items: [
          prompt,
          textItem(0, '[Song](clips/song.mp3)'),
          ...filler(1, 20),
        ],
        pinnedPrompt: prompt,
      );

      final controller = scroll.controller;
      controller.jumpTo(controller.position.minScrollExtent);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();

      final play = find.byKey(
        const ValueKey('attachment-audio-play-clips/song.mp3'),
      );
      expect(play, findsOneWidget);
      await tester.tap(play);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(sound.current.status, AudioPlaybackStatus.playing);
      expect(find.byKey(const ValueKey('pinned-media')), findsNothing);

      // Scroll far down so both the prompt and audio card leave the viewport.
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();

      final bar = find.byKey(const ValueKey('pinned-media'));
      expect(bar, findsOneWidget);
      expect(tester.getSize(bar).height, SessionPinnedMedia.height);
      // Stacked directly below SessionPinnedPrompt when both are visible.
      final promptRect = tester.getRect(
        find.byKey(const ValueKey('pinned-prompt')),
      );
      final barRect = tester.getRect(bar);
      expect(barRect.top, closeTo(promptRect.bottom, 0.5));
      expect(
        find.descendant(of: bar, matching: find.text('Song')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: bar, matching: find.byIcon(Symbols.music_note)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: bar, matching: find.byIcon(Symbols.pause)),
        findsOneWidget,
      );
      expect(sound.current.status, AudioPlaybackStatus.playing);

      // Pause from bar keeps the bar visible and swaps to Play icon.
      await tester.tap(find.byKey(const ValueKey('pinned-media-toggle')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(sound.current.status, AudioPlaybackStatus.paused);
      expect(bar, findsOneWidget);
      expect(
        find.descendant(of: bar, matching: find.byIcon(Symbols.play_arrow)),
        findsOneWidget,
      );

      // Resume from bar.
      await tester.tap(find.byKey(const ValueKey('pinned-media-toggle')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(sound.current.status, AudioPlaybackStatus.playing);
      expect(
        find.descendant(of: bar, matching: find.byIcon(Symbols.pause)),
        findsOneWidget,
      );

      // Tapping the bar jumps back to the card and hides the bar.
      await tester.tap(find.byKey(const ValueKey('pinned-media-jump')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(bar, findsNothing);
      expect(sound.current.status, AudioPlaybackStatus.playing);

      // Scroll away again, then close from bar to stop playback.
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(bar, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('pinned-media-close')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(bar, findsNothing);
      expect(sound.current.status, AudioPlaybackStatus.idle);
    },
  );

  testWidgets(
    'playing video stays alive and pins; paused video releases on scroll away (#750)',
    (tester) async {
      final (scroll, _, videos) = await mountTimeline(
        tester,
        items: [textItem(0, '[Demo](clips/demo.mp4)'), ...filler(1, 20)],
      );

      final controller = scroll.controller;
      controller.jumpTo(controller.position.minScrollExtent);
      await tester.pumpAndSettle();

      final play = find.byKey(const ValueKey('video-play-clips/demo.mp4'));
      expect(play, findsOneWidget);
      await tester.tap(play);
      await tester.pumpAndSettle();
      expect(videos.opened, hasLength(1));
      final video = videos.last;
      expect(video.state.value.playing, isTrue);
      expect(video.disposed, isFalse);
      expect(find.byKey(const ValueKey('fake-picture')), findsOneWidget);

      // Scrolling a playing video offscreen keeps its decoder alive and shows bar.
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final bar = find.byKey(const ValueKey('pinned-media'));
      expect(bar, findsOneWidget);
      expect(
        find.descendant(of: bar, matching: find.byIcon(Symbols.videocam)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: bar, matching: find.text('Demo')),
        findsOneWidget,
      );
      expect(video.disposed, isFalse);
      expect(video.state.value.playing, isTrue);

      // Pause from the bar holds decoder and bar until closed or scrolled back.
      await tester.tap(find.byKey(const ValueKey('pinned-media-toggle')));
      await tester.pumpAndSettle();
      expect(video.state.value.playing, isFalse);
      expect(video.disposed, isFalse);
      expect(bar, findsOneWidget);

      // Jumping back clears the bar and releases held-paused state so scrolling
      // away again while paused disposes the decoder (#736 invariant).
      await tester.tap(find.byKey(const ValueKey('pinned-media-jump')));
      await tester.pumpAndSettle();
      expect(bar, findsNothing);

      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(bar, findsNothing);
      expect(video.disposed, isTrue);
    },
  );

  testWidgets('a video paused from the bar leaves for another sound (#750)', (
    tester,
  ) async {
    final (scroll, sound, videos) = await mountTimeline(
      tester,
      items: [textItem(0, '[Demo](clips/demo.mp4)'), ...filler(1, 20)],
    );
    final controller = scroll.controller;
    controller.jumpTo(controller.position.minScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('video-play-clips/demo.mp4')));
    await tester.pumpAndSettle();
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pinned-media-toggle')));
    await tester.pumpAndSettle();
    final bar = find.byKey(const ValueKey('pinned-media'));
    expect(bar, findsOneWidget);
    LastVideo.of(videos, sound).yieldSound();
    await tester.pumpAndSettle();
    expect(bar, findsNothing);
    expect(videos.last.disposed, isTrue);
  });

  testWidgets('a slow player keeps the bar while it obeys (#750)', (
    tester,
  ) async {
    final (scroll, sound, _) = await mountTimeline(
      tester,
      items: [textItem(0, '[Song](clips/song.mp3)'), ...filler(1, 20)],
    );
    final list = scroll.controller;
    list.jumpTo(list.position.minScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('attachment-audio-play-clips/song.mp3')),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 20));
    list.jumpTo(list.position.maxScrollExtent);
    await tester.pumpAndSettle();
    final bar = find.byKey(const ValueKey('pinned-media'));
    for (final status in [
      AudioPlaybackStatus.paused,
      AudioPlaybackStatus.playing,
      AudioPlaybackStatus.paused,
    ]) {
      await tester.tap(find.byKey(const ValueKey('pinned-media-toggle')));
      for (var frame = 0; frame < 10; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        // The list moves meanwhile, as when an answer streams.
        list.jumpTo(list.offset - 1);
        expect(bar, findsOneWidget, reason: '$status, frame $frame');
      }
      expect(sound.current.status, status);
    }
  });

  testWidgets('a jump finds a card far above, laid out again (#750)', (
    tester,
  ) async {
    final (scroll, _, _) = await mountTimeline(
      tester,
      items: [
        ...filler(0, 5),
        textItem(5, '${'word ' * 900}\n\n[Song](clips/song.mp3)'),
        ...filler(6, 20),
      ],
    );
    final list = scroll.controller;
    final play = find.byKey(
      const ValueKey('attachment-audio-play-clips/song.mp3'),
    );
    list.jumpTo(list.position.minScrollExtent);
    await tester.pumpAndSettle();
    for (var i = 0; i < 40 && play.hitTestable().evaluate().isEmpty; i++) {
      list.jumpTo(list.offset + 200);
      await tester.pumpAndSettle();
    }
    await tester.tap(play);
    await tester.pumpAndSettle(const Duration(milliseconds: 20));
    list.jumpTo(list.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(play.hitTestable(), findsNothing);
    expect(scroll.pinnedMediaTop, SessionPinnedMedia.height);
    await tester.tap(find.byKey(const ValueKey('pinned-media-jump')));
    await tester.pumpAndSettle();
    expect(play.hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey('pinned-media')), findsNothing);
    expect(scroll.pinnedMediaTop, 0);
  });

  testWidgets('a jump down to the top of a long last message (#750)', (
    tester,
  ) async {
    final (scroll, _, _) = await mountTimeline(
      tester,
      items: [
        ...filler(0, 20),
        textItem(20, '[Song](clips/song.mp3)\n\n${'word ' * 900}'),
      ],
    );
    final list = scroll.controller;
    final play = find.byKey(
      const ValueKey('attachment-audio-play-clips/song.mp3'),
    );
    list.jumpTo(list.position.maxScrollExtent);
    await tester.pumpAndSettle();
    for (var i = 0; i < 40 && play.hitTestable().evaluate().isEmpty; i++) {
      scroll.markUserIntent();
      list.jumpTo(list.offset - 200);
      await tester.pumpAndSettle();
    }
    await tester.tap(play);
    await tester.pumpAndSettle(const Duration(milliseconds: 20));
    list.jumpTo(list.position.minScrollExtent);
    await tester.pumpAndSettle();
    expect(play.hitTestable(), findsNothing);
    await tester.tap(find.byKey(const ValueKey('pinned-media-jump')));
    await tester.pumpAndSettle();
    expect(play.hitTestable(), findsOneWidget);
    expect(scroll.following, isFalse);
  });

  testWidgets('any audio card in a list stays while it plays (#750)', (
    tester,
  ) async {
    final sound = _ToggleableSound();
    final pinned = PinnedMediaController();
    addTearDown(pinned.dispose);
    final list = ScrollController();
    addTearDown(list.dispose);
    await tester.pumpWidget(
      Provider<AudioPlaybackPort?>.value(
        value: sound,
        child: MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: PinnedMediaScope(
              controller: pinned,
              child: ListView.builder(
                controller: list,
                itemCount: 60,
                itemBuilder: (_, index) => index > 0
                    ? const SizedBox(height: 200)
                    : AudioPlayerCard(
                        playerId: 'attached',
                        keyId: 'attached',
                        name: 'note.mp3',
                        load: () async => (bytes: _mp3, mimeType: 'audio/mpeg'),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
    final card = find.byType(AudioPlayerCard, skipOffstage: false);
    await tester.tap(
      find.byKey(const ValueKey('attachment-audio-play-attached')),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    list.jumpTo(5000);
    await tester.pumpAndSettle();
    expect(pinned.shown?.name, 'note.mp3');
    expect(card, findsOneWidget);
    // Another card with nothing to show leaves it alone.
    pinned.clear(list, 'attached');
    expect(pinned.shown, isNotNull);
    pinned.stopFromBar();
    await tester.pumpAndSettle();
    expect(pinned.shown, isNull);
    list.jumpTo(5100);
    await tester.pumpAndSettle();
    expect(card, findsNothing);
  });

  test(
    'PinnedMediaController clears held paused item on stop or replacement',
    () {
      final controller = PinnedMediaController();
      var stopped = 0;
      controller.report(
        PinnedMediaItem(
          reporter: controller,
          id: 'a',
          name: 'A',
          isVideo: false,
          playing: true,
          away: true,
          onToggle: () {},
          onStop: () => stopped++,
          card: () => null,
        ),
      );
      expect(controller.shown?.id, 'a');
      controller.toggleFromBar();
      expect(controller.holds('a'), isTrue);
      controller.report(
        PinnedMediaItem(
          reporter: controller,
          id: 'b',
          name: 'B',
          isVideo: true,
          playing: true,
          away: true,
          onToggle: () {},
          onStop: () {},
          card: () => null,
        ),
      );
      expect(controller.holds('a'), isFalse);
      expect(controller.shown?.id, 'b');
      controller.stopFromBar();
      expect(controller.shown, isNull);
      expect(stopped, 0);
      controller.dispose();
    },
  );
}
