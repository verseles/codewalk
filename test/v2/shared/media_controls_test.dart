import 'dart:async';
import 'dart:typed_data';

import 'package:codewalk/shared/media/audio_playback.dart';
import 'package:codewalk/shared/media/last_sound.dart';
import 'package:codewalk/shared/media/last_video.dart';
import 'package:codewalk/shared/media/media_controls.dart';
import 'package:codewalk/shared/media/media_controls_coordinator.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'video_fakes.dart';

/// Plays, pauses, resumes and seeks as a device does.
final class _Sound extends FakeSound {
  final sought = <Duration>[];

  @override
  Future<void> togglePlay({
    required String id,
    required Uint8List bytes,
    required String mimeType,
    bool focusHeld = false,
  }) async {
    played.add(id);
    final now = current;
    final same = now.isActive(id);
    emit(
      AudioPlaybackState(
        activeId: id,
        status: same && now.status == AudioPlaybackStatus.playing
            ? AudioPlaybackStatus.paused
            : AudioPlaybackStatus.playing,
        position: same ? now.position : Duration.zero,
        duration: const Duration(minutes: 1),
      ),
    );
  }

  @override
  Future<void> seek(Duration position) async => sought.add(position);
}

final class _Port implements MediaControlsPort {
  _Port([this.sdk, this.controlsReadAloud = false]);
  final int? sdk;
  @override
  final bool controlsReadAloud;
  final told = <NowPlaying?>[];
  final presses = StreamController<MediaCommand>.broadcast(sync: true);
  final events = StreamController<MediaServiceEvent>.broadcast(sync: true);
  Completer<void>? showing;

  NowPlaying? get now => told.lastOrNull;
  void press(MediaAction action, {int? token, Duration? at}) =>
      presses.add(MediaCommand(token ?? now?.token ?? 0, action, position: at));
  void emitService(MediaServiceEvent event) => events.add(event);

  @override
  Future<int?> start() async => sdk;
  @override
  Stream<MediaCommand> get commands => presses.stream;
  @override
  Stream<MediaServiceEvent> get serviceEvents => events.stream;
  @override
  Future<void> show(NowPlaying now) async {
    await showing?.future;
    told.add(now);
  }

  @override
  Future<void> clear() async => told.add(null);
  @override
  Future<void> dispose() async => told.add(null);
}

final class _Reader extends ChangeNotifier implements ReadingControls {
  @override
  String? active;
  @override
  ReadingPhase phase = ReadingPhase.idle;
  @override
  bool yielded = false;
  int pauses = 0;
  int resumes = 0;
  int stops = 0;

  void setState(String? id, ReadingPhase next, {bool yielded = false}) {
    active = id;
    phase = next;
    this.yielded = yielded;
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    pauses++;
    phase = ReadingPhase.paused;
    notifyListeners();
  }

  @override
  Future<void> resume() async {
    resumes++;
    phase = ReadingPhase.playing;
    notifyListeners();
  }

  @override
  Future<void> stop() async {
    stops++;
    active = null;
    phase = ReadingPhase.idle;
    notifyListeners();
  }
}

void main() {
  final mp3 = (bytes: Uint8List(8), mimeType: 'audio/mpeg');
  late _Sound player;
  late LastSound sound;
  late LastVideo video;
  late FakeVideos videos;
  late _Port port;
  late DateTime now;
  var hide = false;
  var reading = false;
  late _Reader reader;
  late StreamController<void> permanentLoss;
  var backgroundFailedCalls = 0;
  final settings = ChangeNotifier();

  MediaControlsCoordinator make({int? sdk, bool android = false}) {
    player = _Sound();
    sound = LastSound.of(player);
    videos = FakeVideos();
    video = LastVideo.of(videos, player);
    port = _Port(sdk, android);
    reader = _Reader();
    permanentLoss = StreamController<void>.broadcast(sync: true);
    backgroundFailedCalls = 0;
    now = DateTime(2026);
    hide = reading = false;
    final made = MediaControlsCoordinator(
      port,
      sound: sound,
      video: video,
      fallbackTitle: (video) => video ? 'Video' : 'Audio',
      stopLabel: () => 'Stop',
      hideTitles: () => hide,
      reader: android ? reader : null,
      readingTitle: (preparing) =>
          preparing ? 'Preparing audio…' : 'Read aloud',
      readingStopLabel: () => 'Stop reading',
      reading: () => reading,
      focusLostPermanent: permanentLoss.stream,
      onBackgroundFailed: () => backgroundFailedCalls++,
      alsoFollow: settings,
      clock: () => now,
    );
    addTearDown(() async {
      made.dispose();
      await permanentLoss.close();
    });
    return made;
  }

  Future<void> settle() => pumpEventQueue();
  Future<void> play(String id, {String? title}) async {
    sound.enter(id, title: title);
    unawaited(sound.toggle(id, () async => mp3));
    await settle();
  }

  Future<FakeVideo> playVideo(String id, {String title = 'Clip'}) async {
    video.enter(id, title: title);
    unawaited(video.toggle(id, () async => FakeCopy(mp4, 'mp4')));
    await settle();
    return videos.last;
  }

  test(
    'they appear with what plays, stay paused, and go when it stops',
    () async {
      make();
      final read = Completer<AudioPlayerMedia?>();
      sound.enter('a', title: 'Song');
      unawaited(sound.toggle('a', () => read.future));
      await settle();
      expect(port.told, isEmpty, reason: 'a read is not a play');
      read.complete(mp3);
      await settle();
      expect(port.now!.title, 'Song');
      expect(port.now!.playing, isTrue);
      expect(port.now!.video, isFalse);
      expect(port.now!.duration, const Duration(minutes: 1));
      port.press(MediaAction.pause);
      await settle();
      expect(player.current.status, AudioPlaybackStatus.paused);
      expect(sound.pausedOutside, 'a');
      expect(port.now!.playing, isFalse);
      port.press(MediaAction.pause);
      await settle();
      expect(player.current.status, AudioPlaybackStatus.paused);
      port.press(MediaAction.toggle);
      await settle();
      expect(player.current.status, AudioPlaybackStatus.playing);
      expect(sound.pausedOutside, isNull);
      port.press(MediaAction.stop);
      await settle();
      expect(port.now, isNull);
      expect(player.current.activeId, isNull);
    },
  );

  test('what ended or failed has none, and no press brings it back', () async {
    make();
    await play('a');
    expect(port.now!.title, 'Audio');
    final token = port.now!.token;
    for (final end in [
      const AudioPlaybackState(
        activeId: 'a',
        status: AudioPlaybackStatus.paused,
        completed: true,
      ),
      const AudioPlaybackState(
        activeId: 'a',
        status: AudioPlaybackStatus.error,
      ),
    ]) {
      player.emit(end);
      await settle();
      expect(port.now, isNull);
      final played = player.played.length;
      port
        ..press(MediaAction.play, token: token)
        ..press(MediaAction.toggle, token: token);
      await settle();
      expect(player.played, hasLength(played));
    }
  });

  test('a press for the one before does not reach the next', () async {
    make();
    await play('a', title: 'One');
    final before = port.now!.token;
    await play('b', title: 'Two');
    expect(port.now!.title, 'Two');
    expect(port.now!.token, isNot(before));
    port.press(MediaAction.stop, token: before);
    await settle();
    expect(player.current.activeId, 'b');
  });

  test('a cue and a reading aloud never have them', () async {
    make();
    for (final id in ['cue:start#1', 'read-aloud:x#1']) {
      player.emit(
        AudioPlaybackState(activeId: id, status: AudioPlaybackStatus.playing),
      );
      await settle();
    }
    expect(port.told, isEmpty);
    await play('a');
    expect(port.now, isNotNull);
    // The device's own voice speaks outside the player.
    reading = true;
    settings.notifyListeners();
    await settle();
    expect(port.now, isNull);
  });

  test('what is paused has them back after a reading', () async {
    make();
    await play('a', title: 'Song');
    port.press(MediaAction.pause);
    await settle();
    final token = port.now!.token;
    reading = true;
    settings.notifyListeners();
    await settle();
    expect(port.now, isNull);
    port.press(MediaAction.play, token: token);
    await settle();
    expect(player.current.status, AudioPlaybackStatus.paused);
    reading = false;
    settings.notifyListeners();
    await settle();
    expect(port.now!.title, 'Song');
    expect(port.now!.playing, isFalse);
  });

  test('a seek stays inside what plays, and needs its length', () async {
    make();
    await play('a');
    port
      ..press(MediaAction.seek, at: const Duration(seconds: 20))
      ..press(MediaAction.seek, at: const Duration(hours: 1))
      ..press(MediaAction.seek, at: const Duration(seconds: -4))
      ..press(MediaAction.seek);
    await settle();
    expect(player.sought, const [
      Duration(seconds: 20),
      Duration(minutes: 1),
      Duration.zero,
    ]);
    player.emit(
      const AudioPlaybackState(
        activeId: 'a',
        status: AudioPlaybackStatus.playing,
      ),
    );
    port.press(MediaAction.seek, at: const Duration(seconds: 1));
    await settle();
    expect(player.sought, hasLength(3));
  });

  test('a position that goes on as expected is told now and then', () async {
    make();
    await play('a');
    final told = port.told.length;
    void at(int ms) {
      now = DateTime(2026).add(Duration(milliseconds: ms));
      player.emit(
        player.current.copyWith(position: Duration(milliseconds: ms)),
      );
    }

    for (var ms = 200; ms < 5000; ms += 200) {
      at(ms);
    }
    await settle();
    expect(port.told, hasLength(told));
    at(5000);
    await settle();
    expect(port.told, hasLength(told + 1));
    player.emit(player.current.copyWith(position: const Duration(seconds: 40)));
    await settle();
    expect(port.now!.position, const Duration(seconds: 40));
  });

  test('a late showing never brings back what is gone', () async {
    make();
    port.showing = Completer();
    await play('a');
    await sound.stop(id: 'a');
    await settle();
    port.showing!.complete();
    await settle();
    expect(port.now, isNull);
  });

  test('a video has them while its player is open, and only then', () async {
    make();
    final shown = await playVideo('v');
    expect(port.now!.video, isTrue);
    expect(port.now!.title, 'Clip');
    port.press(MediaAction.pause);
    await settle();
    expect(shown.state.value.playing, isFalse);
    expect(video.pausedOutside, 'v');
    port.press(MediaAction.play);
    await settle();
    expect(shown.state.value.playing, isTrue);
    port.press(MediaAction.seek, at: const Duration(seconds: 9));
    await settle();
    expect(shown.sought.last, const Duration(seconds: 9));
    final token = port.now!.token;
    video.release('v');
    await settle();
    expect(port.now, isNull);
    port.press(MediaAction.play, token: token);
    video.resume('v');
    await settle();
    expect(videos.opened, hasLength(1), reason: 'nothing opens again');
  });

  test('another audio takes the place of a video', () async {
    make();
    await playVideo('v');
    await play('a', title: 'Song');
    expect(port.now!.title, 'Song');
    expect(port.now!.video, isFalse);
  });

  test('a video that made way for a sound being read has none', () async {
    make();
    await playVideo('v');
    final read = Completer<AudioPlayerMedia?>();
    sound.enter('a', title: 'Song');
    unawaited(sound.toggle('a', () => read.future));
    await settle();
    expect(port.now, isNull);
    read.complete();
    await settle();
    expect(port.now, isNull);
  });

  test('a paused video has them back after a reading', () async {
    make();
    await playVideo('v');
    port.press(MediaAction.pause);
    await settle();
    reading = true;
    video.yieldSound();
    settings.notifyListeners();
    await settle();
    expect(port.now, isNull);
    reading = false;
    settings.notifyListeners();
    await settle();
    expect(port.now!.video, isTrue);
    expect(port.now!.playing, isFalse);
  });

  test('a browser that refuses the system Play opens nothing again', () async {
    make();
    final shown = await playVideo('v');
    port.press(MediaAction.pause);
    await settle();
    shown.refusals = 1;
    port.press(MediaAction.play);
    await settle();
    expect(shown.disposed, isTrue);
    expect(port.now, isNull);
    expect(videos.opened, hasLength(1));
    // A tap in the app opens another, where the first one stopped.
    unawaited(video.toggle('v', () async => null));
    await settle();
    expect(videos.opened, hasLength(2));
    expect(videos.last.state.value.playing, isTrue);
    expect(port.now!.playing, isTrue);
  });

  test('a short seek while paused is told', () async {
    make();
    await play('a');
    port.press(MediaAction.pause);
    await settle();
    player.emit(
      player.current.copyWith(position: const Duration(milliseconds: 300)),
    );
    await settle();
    expect(port.now!.position, const Duration(milliseconds: 300));
  });

  testWidgets('what is paused is told again before Android drops it', (
    tester,
  ) async {
    final controls = make();
    sound.enter('a');
    unawaited(sound.toggle('a', () async => mp3));
    await tester.pump();
    port.press(MediaAction.pause);
    await tester.pump();
    final told = port.told.length;
    await tester.pump(const Duration(minutes: 5));
    expect(port.told, hasLength(told + 1));
    controls.dispose();
    await tester.pump(const Duration(minutes: 5));
    expect(port.told, hasLength(told + 2), reason: 'only the end');
  });

  test('names stay hidden with the notifications that hide theirs', () async {
    make();
    await play('a', title: 'Secret plan.mp3');
    hide = true;
    settings.notifyListeners();
    await settle();
    expect(port.now!.title, 'Audio');
  });

  test('an audio keeps its name when its card goes', () async {
    make();
    await play('a', title: 'Song');
    sound.leave('a');
    port.press(MediaAction.pause);
    await settle();
    expect(port.now!.title, 'Song');
  });

  test('Android keeps card audio and read aloud alive out of sight', () async {
    final controls = make(sdk: 37, android: true);
    final read = Completer<AudioPlayerMedia?>();
    sound.enter('a', title: 'Song');
    unawaited(sound.toggle('a', () => read.future));
    await settle();
    expect(port.now!.preparing, isTrue, reason: 'reserve FGS before bytes');
    expect(port.now!.holdForeground, isTrue);
    expect(controls.holding, isTrue);
    read.complete(mp3);
    await settle();
    port.emitService(
      MediaServiceEvent(port.now!.token, MediaServiceState.foreground),
    );
    await settle();
    controls.lifecycle(AppLifecycleState.paused);
    await settle();
    expect(player.current.status, AudioPlaybackStatus.playing);
    expect(port.now!.canPlay, isTrue);

    // Pause holds FGS until permanent focus loss arrives; latch survives updates.
    port.press(MediaAction.pause);
    await settle();
    expect(port.now!.holdForeground, isTrue);
    permanentLoss.add(null);
    await settle();
    expect(port.now!.holdForeground, isFalse);

    // Expiry / dismissal stops hold even across subsequent paused updates.
    port.press(MediaAction.play);
    await settle();
    port.press(MediaAction.pause);
    await settle();
    expect(port.now!.holdForeground, isTrue);
    port.emitService(
      MediaServiceEvent(
        port.now!.token,
        MediaServiceState.stopped,
        reason: 'expired',
      ),
    );
    await settle();
    expect(port.now!.holdForeground, isFalse);
    expect(controls.holding, isFalse);
    player.emit(
      const AudioPlaybackState(
        activeId: 'a',
        status: AudioPlaybackStatus.paused,
        position: Duration(seconds: 12),
        duration: Duration(minutes: 1),
      ),
    );
    await settle();
    expect(port.now!.holdForeground, isFalse);

    // Permanent loss while still playing latches until the paused state arrives.
    port.press(MediaAction.play);
    await settle();
    permanentLoss.add(null);
    await settle();
    player.emit(
      const AudioPlaybackState(
        activeId: 'a',
        status: AudioPlaybackStatus.paused,
        position: Duration(seconds: 15),
        duration: Duration(minutes: 1),
      ),
    );
    await settle();
    expect(port.now!.holdForeground, isFalse);

    // Resume clears permanent loss and re-requests foreground.
    port.press(MediaAction.play);
    await settle();
    expect(port.now!.holdForeground, isTrue);
    expect(port.now!.playing, isTrue);

    // Refusal while hidden pauses playback and disables remote Play.
    final refusedToken = port.now!.token;
    port.emitService(
      MediaServiceEvent(
        refusedToken,
        MediaServiceState.failed,
        reason: 'notAllowed',
      ),
    );
    await settle();
    expect(player.current.status, AudioPlaybackStatus.paused);
    expect(port.now!.canPlay, isFalse);
    controls.lifecycle(AppLifecycleState.resumed);
    await settle();
    expect(port.now!.canPlay, isTrue);

    // Leaving a pending card read notifies and clears controls.
    sound.enter('b', title: 'Pending');
    final pending = Completer<AudioPlayerMedia?>();
    unawaited(sound.toggle('b', () => pending.future));
    await settle();
    expect(port.now!.preparing, isTrue);
    sound.leave('b');
    await settle();
    pending.complete(mp3);
    await settle();
    expect(port.now, isNull);
  });

  test('in-app resume clears pause latch and stop cancels handing', () async {
    make(sdk: 37, android: true);
    await play('a', title: 'Song');
    port.press(MediaAction.pause);
    await settle();
    port.emitService(
      MediaServiceEvent(
        port.now!.token,
        MediaServiceState.stopped,
        reason: 'expired',
      ),
    );
    await settle();
    expect(port.now!.holdForeground, isFalse);

    // Resume directly through the in-app card toggle, then pause again.
    unawaited(sound.toggle('a', () async => mp3));
    await settle();
    expect(port.now!.playing, isTrue);
    unawaited(sound.toggle('a', () async => mp3));
    await settle();
    expect(port.now!.holdForeground, isTrue);

    // Stop during post-load quieten() cancels the handoff before togglePlay.
    final quiet = Completer<void>();
    sound.quieten = () => quiet.future;
    final playedBefore = player.played.length;
    sound.enter('c', title: 'Queued');
    unawaited(sound.toggle('c', () async => mp3));
    await settle();
    expect(sound.loadingId, 'c');
    await sound.stop(id: 'c');
    quiet.complete();
    await settle();
    expect(player.played, hasLength(playedBefore));
    expect(sound.loadingId, isNull);
  });

  test('Android read aloud uses generic titles and ignores seek', () async {
    final controls = make(sdk: 37, android: true);
    hide = true;
    reader.setState('msg-1', ReadingPhase.preparing);
    await settle();
    expect(port.now!.title, 'Preparing audio…');
    expect(port.now!.stopLabel, 'Stop reading');
    expect(port.now!.preparing, isTrue);
    expect(port.now!.holdForeground, isTrue);
    expect(port.now!.canSeek, isFalse);

    reader.setState('msg-1', ReadingPhase.playing);
    await settle();
    expect(port.now!.title, 'Read aloud');
    expect(port.now!.playing, isTrue);
    port.press(MediaAction.seek, at: const Duration(seconds: 10));
    port.press(MediaAction.pause);
    await settle();
    expect(reader.pauses, 1);
    expect(port.now!.holdForeground, isTrue);

    // Permanent loss releases hold immediately.
    permanentLoss.add(null);
    await settle();
    expect(port.now!.holdForeground, isFalse);

    // Switching straight from card audio to read aloud emits no clear().
    final before = port.told.length;
    reader.setState(null, ReadingPhase.idle);
    await settle();
    await play('a', title: 'Track');
    final clearsBefore = port.told.where((e) => e == null).length;
    reader.setState('msg-2', ReadingPhase.preparing);
    await settle();
    expect(port.told.where((e) => e == null).length, clearsBefore);
    expect(port.told.length, greaterThan(before));

    // Refusal while hidden notifies read aloud fast-fail.
    controls.lifecycle(AppLifecycleState.paused);
    await settle();
    port.emitService(
      MediaServiceEvent(
        port.now!.token,
        MediaServiceState.failed,
        reason: 'security',
      ),
    );
    await settle();
    expect(backgroundFailedCalls, 1);
    port.press(MediaAction.stop);
    await settle();
    expect(reader.stops, 1);
  });

  test('video never requests the Android foreground service', () async {
    make(sdk: 37, android: true);
    await playVideo('v1');
    expect(port.now!.video, isTrue);
    expect(port.now!.holdForeground, isFalse);
  });

  test('titles are fit for a lock screen', () {
    expect(mediaControlsTitle(null), isNull);
    expect(mediaControlsTitle(' \n '), isNull);
    expect(mediaControlsTitle('A\u202e song\nlive'), 'A song live');
    expect(mediaControlsTitle('AC/DC live'), 'AC/DC live');
    expect(mediaControlsTitle('home/me/clips/a.mp3'), 'a.mp3');
    expect(
      mediaControlsTitle('https://u:p@example.com/x/a.mp3?token=1#t'),
      'a.mp3',
    );
    for (final path in [
      '/home/ana/My Videos/a.mp3',
      r'C:\Users\Ana Lima\a.mp3',
      '~/My Videos/a.mp3',
      'My Videos/a.mp3',
      'file:///home/ana/a.mp3',
      'Private Notes/a.mp3?download=1',
      '/My Notes/a.mp3#t=3',
    ]) {
      expect(mediaControlsTitle(path), 'a.mp3', reason: path);
    }
    for (final address in [
      'https://private.example/',
      '//private.example',
      '//private.example/?next=https://other.example/Plans/',
    ]) {
      expect(mediaControlsTitle(address), isNull, reason: address);
    }
    expect(
      mediaControlsTitle('https://a.example/go?to=https://b.example/Plans/'),
      'go',
    );
    expect(mediaControlsTitle('x' * 300)!.length, 120);
    expect(
      mediaControlsTitle('${'x' * 100} token=abc123456789012345'),
      isNot(contains('abc1')),
    );
  });
}
