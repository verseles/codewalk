import 'dart:async';

import 'package:codewalk/features/voice/read_aloud_controller.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/voice/speech_focus_io.dart';
import 'package:codewalk/shared/media/audio_playback.dart';
import 'package:codewalk/shared/voice/memory_speech_keys.dart';
import 'package:codewalk/shared/voice/read_aloud.dart';
import 'package:codewalk/shared/voice/speech_focus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';
import 'read_aloud_controller_test.dart' show FakePlayer, FakeSynth;

// #667: a pause before there is audio, and the device's sound while the car
// and voice mode is on.

final class FakeFocus implements SpeechFocus {
  bool grants = true;
  Future<bool>? nextTake;
  int taken = 0;
  int released = 0;
  final _changes = StreamController<SpeechFocusChange>.broadcast(sync: true);

  void tell(SpeechFocusChange change) => _changes.add(change);

  @override
  Stream<SpeechFocusChange> get changes => _changes.stream;

  @override
  Future<bool> take() {
    taken++;
    final pending = nextTake;
    nextTake = null;
    return pending ?? Future.value(grants);
  }

  @override
  Future<void> release() async => released++;
}

final class _Voice implements NativeSpeechEngine {
  final spoken = <(String, bool)>[];
  int stops = 0;
  Completer<void>? _speaking;

  @override
  bool get available => true;
  @override
  Future<List<SpeechVoice>> voices() async => const [];
  @override
  Future<bool> openSettings() async => false;

  @override
  Future<void> speak(
    String text, {
    String? voice,
    String? language,
    required double rate,
    required double pitch,
    bool resume = false,
  }) {
    spoken.add((text, resume));
    return (_speaking = Completer<void>()).future;
  }

  @override
  Future<void> stop() async {
    stops++;
    final speaking = _speaking;
    _speaking = null;
    speaking?.complete();
  }
}

const _attachment = AudioPlaybackState(
  activeId: 'attachment',
  status: AudioPlaybackStatus.playing,
);

void main() {
  late FakeSynth synth;
  late FakePlayer player;
  late FakeFocus focus;
  late _Voice voice;
  late ReadAloudController controller;
  var driving = false;

  setUp(() {
    synth = FakeSynth();
    player = FakePlayer();
    focus = FakeFocus();
    voice = _Voice();
    driving = false;
    controller = ReadAloudController(
      metadata: V2MetadataStore(backend: FakeMetadataBackend()),
      keys: MemorySpeechKeys(),
      synthesizer: (_) => synth,
      locale: () => 'en-US',
      native: voice,
      player: player,
      focus: () => driving ? focus : null,
    );
  });
  tearDown(() => controller.dispose());

  /// The audio moves on from its start.
  void advance() => player.emit(
    player.current.copyWith(position: const Duration(milliseconds: 200)),
  );

  group('a pause before there is audio', () {
    test('keeps the audio until Resume, for one request', () async {
      final gate = synth.gate = Completer<void>();
      final reading = controller.read('s|a', 'Hello');
      await pumpEventQueue();
      await controller.pause();
      expect(controller.phase, ReadAloudPhase.paused);
      gate.complete();
      await pumpEventQueue();
      expect(player.played, isEmpty);
      expect(controller.phase, ReadAloudPhase.paused);
      expect(await controller.resume(), isNull);
      expect(await reading, isNull);
      await pumpEventQueue();
      expect(controller.phase, ReadAloudPhase.playing);
      expect(synth.requests, hasLength(1));
      expect(player.played, hasLength(1));
    });

    test('resumed before the audio is ready, it just plays', () async {
      final gate = synth.gate = Completer<void>();
      final reading = controller.read('s|a', 'Hello');
      await pumpEventQueue();
      await controller.pause();
      await controller.resume();
      expect(controller.phase, ReadAloudPhase.preparing);
      gate.complete();
      await reading;
      expect(player.played, hasLength(1));
    });

    test('while the player starts, it pauses once started', () async {
      final starting = player.starting = Completer<void>();
      final reading = controller.read('s|a', 'Hello');
      await pumpEventQueue();
      expect(player.played, hasLength(1));
      await controller.pause();
      expect(controller.phase, ReadAloudPhase.paused);
      starting.complete();
      expect(await reading, isNull);
      await pumpEventQueue();
      expect(controller.phase, ReadAloudPhase.paused);
      expect(player.current.status, AudioPlaybackStatus.paused);
      expect(await controller.resume(), isNull);
      await pumpEventQueue();
      expect(controller.phase, ReadAloudPhase.playing);
      expect(player.current.status, AudioPlaybackStatus.playing);
      await controller.pause();
      await pumpEventQueue();
      expect(await controller.resume(), isNull);
      await pumpEventQueue();
      expect(controller.phase, ReadAloudPhase.playing);
    });

    test('Stop and another reading let go of it', () async {
      final reading = controller.read('s|a', 'Hello');
      await controller.pause();
      await pumpEventQueue();
      await controller.stop();
      expect(await reading, isNull);
      expect(controller.active, isNull);
      expect(player.played, isEmpty);

      final held = controller.read('s|b', 'Second');
      await controller.pause();
      await pumpEventQueue();
      await controller.read('s|c', 'Third');
      expect(await held, isNull);
      expect(controller.active, 's|c');
      expect(player.played, [startsWith('read-aloud:s|c#')]);
    });

    test('survives the updates of an audio that already played', () async {
      player.emit(_attachment);
      final reading = controller.read('s|a', 'Hello');
      await controller.pause();
      await pumpEventQueue();
      player.emit(_attachment.copyWith(position: const Duration(seconds: 1)));
      await pumpEventQueue();
      expect(controller.phase, ReadAloudPhase.paused);
      await controller.resume();
      expect(await reading, isNull);
      expect(player.played, hasLength(1));
    });

    test('holds back the device voice too', () async {
      await controller.update(
        controller.settings.copyWith(provider: SpeechProvider.system),
      );
      final reading = controller.read('s|a', 'Hello');
      await controller.pause();
      await pumpEventQueue();
      expect(voice.spoken, isEmpty);
      await controller.resume();
      await pumpEventQueue();
      expect(voice.spoken, [('Hello', false)]);
      await controller.stop();
      expect(await reading, isNull);
    });
  });

  test('without the mode, a reading asks for no sound', () async {
    await controller.read('s|a', 'Hello');
    await controller.stop();
    expect(focus.taken, 0);
    expect(player.focusHeld, [false]);
  });

  group('while the mode is on', () {
    setUp(() => driving = true);

    for (final provider in [SpeechProvider.edge, SpeechProvider.system]) {
      test('a refused sound reads nothing with ${provider.name}', () async {
        await controller.update(
          controller.settings.copyWith(provider: provider),
        );
        focus.grants = false;
        final phases = <ReadAloudPhase>[];
        controller.addListener(() => phases.add(controller.phase));
        expect(await controller.read('s|a', 'Hello'), SpeechFailure.busy);
        expect(controller.active, isNull);
        expect(phases, isEmpty);
        // Not even the text left for the service.
        expect(synth.requests, isEmpty);
        expect(player.played, isEmpty);
        expect(voice.spoken, isEmpty);
      });
    }

    test('the sound is held for the reading alone', () async {
      final reading = controller.read('s|a', 'Hello');
      await pumpEventQueue();
      expect(focus.taken, 1);
      expect(player.focusHeld, [true]);
      expect(focus.released, 0);
      advance();
      expect(await reading, isNull);
      player.emit(
        player.current.copyWith(
          status: AudioPlaybackStatus.paused,
          completed: true,
        ),
      );
      await pumpEventQueue();
      expect(controller.active, isNull);
      expect(focus.released, 1);
    });

    test('a stop while the device is asked reads nothing', () async {
      final reading = controller.read('s|a', 'Hello');
      await controller.stop();
      expect(await reading, isNull);
      await pumpEventQueue();
      expect(player.played, isEmpty);
      expect(controller.active, isNull);
      expect(focus.released, greaterThan(0));
    });

    test('another sound pauses it, and it goes on afterwards', () async {
      final reading = controller.read('s|a', 'Hello');
      await pumpEventQueue();
      advance();
      await reading;
      focus.tell(SpeechFocusChange.lost);
      await pumpEventQueue();
      expect(controller.phase, ReadAloudPhase.paused);
      focus.tell(SpeechFocusChange.regained);
      await pumpEventQueue();
      expect(controller.phase, ReadAloudPhase.playing);
      // The user's own pause stays one.
      await controller.pause();
      await pumpEventQueue();
      focus
        ..tell(SpeechFocusChange.lost)
        ..tell(SpeechFocusChange.regained);
      await pumpEventQueue();
      expect(controller.phase, ReadAloudPhase.paused);
    });

    test('permanent focus loss pauses without auto-resuming', () async {
      final reading = controller.read('s|a', 'Hello');
      await pumpEventQueue();
      advance();
      await reading;
      focus.tell(SpeechFocusChange.lostPermanent);
      await pumpEventQueue();
      expect(controller.phase, ReadAloudPhase.paused);
      focus.tell(SpeechFocusChange.regained);
      await pumpEventQueue();
      expect(controller.phase, ReadAloudPhase.paused);
    });

    test('device voice stops playing card audio before speaking', () async {
      await controller.update(
        controller.settings.copyWith(provider: SpeechProvider.system),
      );
      player.emit(
        const AudioPlaybackState(
          activeId: 'card-1',
          status: AudioPlaybackStatus.playing,
        ),
      );
      await pumpEventQueue();
      final stopsBefore = player.stops;
      unawaited(controller.read('s|a', 'Hello'));
      await pumpEventQueue();
      expect(player.stops, greaterThan(stopsBefore));
      expect(voice.spoken, [('Hello', false)]);
    });

    test('a pause of the user gives the sound back', () async {
      final reading = controller.read('s|a', 'Hello');
      await pumpEventQueue();
      advance();
      await reading;
      // One of another sound keeps it, to hear when that one ends.
      focus.tell(SpeechFocusChange.lost);
      await pumpEventQueue();
      expect(focus.released, 0);
      focus.tell(SpeechFocusChange.regained);
      await pumpEventQueue();
      final taken = focus.taken;
      await controller.pause();
      expect(focus.released, 1);
      expect(await controller.resume(), isNull);
      await pumpEventQueue();
      expect(focus.taken, taken + 1);
      expect(controller.phase, ReadAloudPhase.playing);
    });

    test('Resume over a call says so and stays paused', () async {
      final reading = controller.read('s|a', 'Hello');
      await pumpEventQueue();
      advance();
      await reading;
      focus.tell(SpeechFocusChange.lost);
      await pumpEventQueue();
      focus.grants = false;
      expect(await controller.resume(), SpeechFailure.busy);
      expect(controller.phase, ReadAloudPhase.paused);
      focus.grants = true;
      expect(await controller.resume(), isNull);
      await pumpEventQueue();
      expect(controller.phase, ReadAloudPhase.playing);
    });

    test('pause while resume awaits focus keeps reading paused', () async {
      final reading = controller.read('s|a', 'Hello');
      await pumpEventQueue();
      advance();
      await reading;
      await controller.pause();
      final reply = Completer<bool>();
      focus.nextTake = reply.future;
      final resuming = controller.resume();
      await pumpEventQueue();
      await controller.pause();
      reply.complete(true);
      expect(await resuming, isNull);
      await pumpEventQueue();
      expect(controller.phase, ReadAloudPhase.paused);
      // A second resume must actually resume the loaded player, not stall.
      expect(await controller.resume(), isNull);
      await pumpEventQueue();
      expect(controller.phase, ReadAloudPhase.playing);
    });

    test('the device voice yields and resumes too', () async {
      await controller.update(
        controller.settings.copyWith(provider: SpeechProvider.system),
      );
      unawaited(controller.read('s|a', 'Hello'));
      await pumpEventQueue();
      focus.tell(SpeechFocusChange.lost);
      await pumpEventQueue();
      expect(controller.phase, ReadAloudPhase.paused);
      focus.grants = false;
      expect(await controller.resume(), SpeechFailure.busy);
      expect(controller.phase, ReadAloudPhase.paused);
      focus.grants = true;
      unawaited(controller.resume());
      await pumpEventQueue();
      expect(voice.spoken, [('Hello', false), ('Hello', true)]);
      expect(controller.phase, ReadAloudPhase.playing);
    });

    testWidgets('an audio that never moves ends as a failure', (tester) async {
      SpeechFailure? failure;
      unawaited(controller.read('s|a', 'Hello').then((f) => failure = f));
      await tester.pump();
      await tester.pump(const Duration(seconds: 9));
      expect(controller.phase, ReadAloudPhase.playing);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(failure, SpeechFailure.unavailable);
      expect(controller.active, isNull);
      expect(focus.released, 1);
    });

    test('a long answer is cut to what the service reads', () async {
      await controller.update(
        controller.settings.copyWith(provider: SpeechProvider.nim),
      );
      final long = List.filled(300, 'A sentence here.').join(' ');
      unawaited(controller.read('s|a', long, tail: 'The rest is on screen.'));
      await pumpEventQueue();
      final text = synth.requests.single.text;
      expect(text.runes.length, lessThanOrEqualTo(1200));
      expect(text, endsWith('here.\nThe rest is on screen.'));
      await controller.stop();
      // Asked by hand, it is refused whole, as before.
      unawaited(controller.read('s|a', long));
      await pumpEventQueue();
      expect(synth.requests.last.text, long);
    });
  });

  test('the Android bridge answers, tells and may be missing', () async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel(kSpeechFocusChannelName);
    final messenger = binding.defaultBinaryMessenger;
    final calls = <String>[];
    var granted = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return call.method == 'take' ? granted : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final bridge = MethodChannelSpeechFocus();
    expect(await bridge.take(), isFalse);
    granted = true;
    expect(await bridge.take(), isTrue);
    await bridge.release();
    expect(calls, ['take', 'take', 'release']);
    final told = <SpeechFocusChange>[];
    bridge.changes.listen(told.add);
    for (final call in [
      const MethodCall('lost', {'transient': true}),
      const MethodCall('lost', {'transient': false}),
      const MethodCall('regained'),
    ]) {
      await messenger.handlePlatformMessage(
        kSpeechFocusChannelName,
        const StandardMethodCodec().encodeMethodCall(call),
        (_) {},
      );
    }
    await pumpEventQueue();
    expect(told, SpeechFocusChange.values);
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw MissingPluginException(),
    );
    expect(await bridge.take(), isTrue);
  });
}
