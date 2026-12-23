import 'dart:convert';

import 'package:codewalk/features/voice/read_aloud_controller.dart';
import 'package:codewalk/features/voice/voice_mode_controller.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/voice/voice_mode_device_io.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/media/audio_playback.dart';
import 'package:codewalk/shared/media/cue_sound.dart';
import 'package:codewalk/shared/sessions/voice_instruction.dart';
import 'package:codewalk/shared/voice/memory_speech_keys.dart';
import 'package:codewalk/shared/voice/read_aloud.dart';
import 'package:codewalk/shared/voice/voice_mode_device.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';
import 'read_aloud_controller_test.dart' show FakePlayer, FakeSynth;

final class _Device implements VoiceModeDevice {
  final awake = <bool>[];
  @override
  Future<void> keepAwake(bool on) async => awake.add(on);
}

SessionRef _session(String id) =>
    SessionRef(const HostId('h'), const HarnessInstanceId('h'), id);

// #667: the mode's choices, and which conversations know about it.
void main() {
  late FakeMetadataBackend backend;
  late FakePlayer player;
  late _Device device;
  late ReadAloudController reader;

  ReadAloudController newReader({bool voices = true}) {
    final reader = ReadAloudController(
      metadata: null,
      keys: MemorySpeechKeys(),
      synthesizer: (provider) =>
          voices && provider == SpeechProvider.edge ? FakeSynth() : null,
      locale: () => 'en',
      player: player,
    );
    addTearDown(reader.dispose);
    return reader;
  }

  VoiceModeController open({ReadAloudController? using}) {
    final controller = VoiceModeController(
      metadata: V2MetadataStore(backend: backend),
      reader: using ?? reader,
      l10n: () => lookupV2Localizations(const Locale('en')),
      device: device,
      cues: CuePlayer(player, reading: () => reader.active != null),
    );
    addTearDown(controller.dispose);
    return controller;
  }

  setUp(() {
    backend = FakeMetadataBackend();
    player = FakePlayer();
    device = _Device();
    reader = newReader();
  });

  test('starts off, with the choices the issue asks for', () async {
    final voice = open();
    await voice.load();
    expect(voice.active, isFalse);
    expect(voice.scale, 1);
    expect(voice.settings, const VoiceModeSettings());
    expect(voice.settings.textScale, 1.3);
    expect(voice.pendingFor(_session('a')), isNull);
  });

  test('stays on across restarts, and so do its choices', () async {
    final first = open();
    await first.load();
    first
      ..update(first.settings.copyWith(textScale: 1.5, sounds: false))
      ..setActive(true)
      ..note(_session('a'), VoiceInstruction.on, delivered: true);
    await pumpEventQueue();
    expect(device.awake.last, isTrue);
    final second = open();
    await second.load();
    expect(second.active, isTrue);
    expect(second.scale, 1.5);
    expect(second.settings.sounds, isFalse);
    expect(second.pendingFor(_session('a')), isNull);
    expect(second.pendingFor(_session('b')), VoiceInstruction.on);
  });

  test('reads broken and odd values as their defaults', () async {
    for (final raw in [
      '{',
      '[]',
      jsonEncode({'enabled': 'no', 'textScale': 'big', 'told': 3, 'on': 1}),
    ]) {
      backend.values[VoiceModeController.key] = raw;
      final voice = open();
      await voice.load();
      expect(voice.settings, const VoiceModeSettings());
      expect(voice.active, isFalse);
    }
    backend.values[VoiceModeController.key] = jsonEncode({'textScale': 9});
    final voice = open();
    await voice.load();
    expect(voice.settings.textScale, VoiceModeSettings.textScaleMax);
  });

  test('each conversation is told once per change', () {
    final voice = open();
    final a = _session('a');
    voice.setActive(true);
    expect(voice.pendingFor(a), VoiceInstruction.on);
    voice.note(a, VoiceInstruction.on, delivered: true);
    expect(voice.pendingFor(a), isNull);
    voice.setActive(false);
    expect(voice.pendingFor(a), VoiceInstruction.off);
    // Off is only for those told on.
    expect(voice.pendingFor(_session('b')), isNull);
    // Back on before it was told: nothing changed for it.
    voice.setActive(true);
    expect(voice.pendingFor(a), isNull);
    // One that never arrived is owed again.
    voice.note(a, VoiceInstruction.on, delivered: false);
    expect(voice.pendingFor(a), VoiceInstruction.on);
    voice
      ..note(a, VoiceInstruction.on, delivered: true)
      ..setActive(false)
      ..note(a, VoiceInstruction.off, delivered: true);
    expect(voice.pendingFor(a), isNull);
    voice.note(a, VoiceInstruction.off, delivered: false);
    expect(voice.pendingFor(a), VoiceInstruction.off);
  });

  test('keeps the newest conversations told', () {
    final voice = open()..setActive(true);
    for (var i = 0; i <= VoiceModeController.maxTold; i++) {
      voice.note(_session('s$i'), VoiceInstruction.on, delivered: true);
    }
    expect(voice.pendingFor(_session('s0')), VoiceInstruction.on);
    expect(voice.pendingFor(_session('s1')), isNull);
  });

  test('disabled, it ends and shows nothing', () {
    final voice = open()..setActive(true);
    voice.update(voice.settings.copyWith(enabled: false));
    expect(voice.active, isFalse);
    expect(voice.shown, isFalse);
    expect(device.awake.last, isFalse);
    voice.setActive(true);
    expect(voice.active, isFalse);
  });

  test('without a voice that reads, there is no mode', () {
    final voice = open(using: newReader(voices: false))..setActive(true);
    expect(voice.available, isFalse);
    expect(voice.active, isFalse);
    expect(voice.shown, isFalse);
  });

  test('a phone shows the button, a computer once asked', () {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final voice = open();
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(VoiceModeController.inCar, isFalse);
    expect(voice.shown, isFalse);
    voice.setActive(true);
    expect(voice.shown, isTrue);
    voice
      ..setActive(false)
      ..update(voice.settings.copyWith(alwaysShow: true));
    expect(voice.shown, isTrue);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(VoiceModeController.inCar, isTrue);
    voice.update(voice.settings.copyWith(alwaysShow: false));
    expect(voice.shown, isFalse);
  });

  test('the send-word hint comes once', () {
    final voice = open()..setActive(true, wordless: true);
    expect(voice.notice, VoiceModeNotice.sendWords);
    voice.dismissNotice();
    expect(voice.notice, isNull);
    voice
      ..setActive(false)
      ..setActive(true, wordless: true);
    expect(voice.notice, isNull);
  });

  test('a silent mode says so until it can read', () async {
    await reader.update(reader.settings.copyWith(enabled: false));
    final voice = open()..setActive(true, wordless: true);
    expect(voice.notice, VoiceModeNotice.silent);
    await reader.update(reader.settings.copyWith(enabled: true));
    expect(voice.notice, isNull);
    // One that is not meant to read says nothing.
    await reader.update(reader.settings.copyWith(enabled: false));
    voice
      ..setActive(false)
      ..update(voice.settings.copyWith(readAnswers: false))
      ..setActive(true);
    expect(voice.notice, isNull);
  });

  group('sounds', () {
    setUp(TestWidgetsFlutterBinding.ensureInitialized);

    test('play from the app, only while the mode is on', () async {
      final voice = open()..cue(CueSound.sent);
      await pumpEventQueue();
      expect(player.played, isEmpty);
      voice
        ..setActive(true)
        ..cue(CueSound.sent);
      await pumpEventQueue();
      expect(player.played, ['cue:sent#1']);
      expect(player.focusHeld, [true]);
      voice
        ..update(voice.settings.copyWith(sounds: false))
        ..cue(CueSound.failed);
      await pumpEventQueue();
      expect(player.played, hasLength(1));
    });

    test('never interrupt another audio or a paused one', () async {
      final cues = CuePlayer(player, reading: () => false);
      for (final status in [
        AudioPlaybackStatus.playing,
        AudioPlaybackStatus.loading,
        AudioPlaybackStatus.paused,
      ]) {
        player.emit(AudioPlaybackState(activeId: 'attachment', status: status));
        await cues.play(CueSound.sent);
      }
      expect(player.played, isEmpty);
      player.emit(
        const AudioPlaybackState(
          activeId: 'attachment',
          status: AudioPlaybackStatus.paused,
          completed: true,
        ),
      );
      await cues.play(CueSound.sent);
      expect(player.played, hasLength(1));
      await CuePlayer(player, reading: () => true).play(CueSound.sent);
      expect(player.played, hasLength(1));
    });

    test('a missing file is silent', () async {
      await CuePlayer(
        player,
        reading: () => false,
        bundle: _NoAssets(),
      ).play(CueSound.failed);
      expect(player.played, isEmpty);
    });
  });

  test('the Android bridge is asked, and may be missing', () async {
    const channel = MethodChannel(kVoiceModeChannelName);
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    await const MethodChannelVoiceMode().keepAwake(true);
    expect(calls.single.arguments, isTrue);
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw MissingPluginException(),
    );
    await const MethodChannelVoiceMode().keepAwake(false);
  });
}

final class _NoAssets extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) => throw FlutterError('missing');
}
