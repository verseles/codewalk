import 'dart:convert';

import 'package:codewalk/features/voice/read_aloud_controller.dart';
import 'package:codewalk/features/voice/voice_mode_controller.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/voice/driving_sensors.dart';
import 'package:codewalk/shared/voice/driving_watch.dart';
import 'package:codewalk/shared/voice/memory_speech_keys.dart';
import 'package:codewalk/shared/voice/read_aloud.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';
import 'driving_fakes.dart';
import 'read_aloud_controller_test.dart' show FakePlayer, FakeSynth;

// #667: the button a phone shows by itself while its user drives.
void main() {
  late FakeMetadataBackend backend;
  late FakeSensors sensors;

  setUp(() => backend = FakeMetadataBackend());

  Future<VoiceModeController> open(
    WidgetTester tester, [
    DrivingAccess access = DrivingAccess.granted,
  ]) async {
    sensors = FakeSensors(access: access);
    final reader = ReadAloudController(
      metadata: null,
      keys: MemorySpeechKeys(),
      synthesizer: (provider) =>
          provider == SpeechProvider.edge ? FakeSynth() : null,
      locale: () => 'en',
      player: FakePlayer(),
    );
    final voice = VoiceModeController(
      metadata: V2MetadataStore(backend: backend),
      reader: reader,
      l10n: () => lookupV2Localizations(const Locale('en')),
      sensors: sensors,
    );
    addTearDown(reader.dispose);
    addTearDown(voice.dispose);
    await voice.load();
    await tester.pump();
    return voice;
  }

  void phone(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(
        name,
        body,
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );

  phone('a trip shows the button and never turns the mode on', (tester) async {
    final voice = await open(tester);
    expect(voice.alwaysShown, isFalse);
    expect(voice.shown, isFalse);
    expect(sensors.watches, ['false false null', 'true false null']);
    var told = 0;
    voice.addListener(() => told++);
    sensors.ride();
    expect(voice.shown, isTrue);
    expect(voice.active, isFalse);
    expect(told, 1);
    await tester.pump(DrivingWatch.afterglow);
    expect(voice.shown, isFalse);
  });

  phone('watches only while it could bring the button', (tester) async {
    final voice = await open(tester);
    void change(VoiceModeSettings next) => voice.update(next);
    voice.setActive(true);
    expect(sensors.watches.last, '-');
    voice.setActive(false);
    expect(sensors.watches.last, 'true false null');
    // A slip that turned the mode off can be undone where it was made.
    expect(voice.shown, isTrue);
    for (final off in [
      voice.settings.copyWith(enabled: false),
      voice.settings.copyWith(alwaysShow: true),
      voice.settings.copyWith(detect: false),
    ]) {
      change(off);
      expect(sensors.watches.last, '-');
      if (off.alwaysShow == null) expect(voice.shown, isFalse);
      change(const VoiceModeSettings());
      expect(sensors.watches.last, 'true false null');
    }
    change(voice.settings.copyWith(car: () => 'My Car'));
    expect(sensors.watches.last, 'true false My Car');
    expect(await voice.chooseGps(), isTrue);
    expect(sensors.watches.last, 'false true My Car');
    await tester.pump(DrivingWatch.afterglow);
  });

  phone('watches only while the app shows', (tester) async {
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    final voice = await open(tester, DrivingAccess.ask);
    expect(sensors.watches, ['false false null']);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    expect(sensors.watches.last, '-');
    // Allowed meanwhile, in the system's settings.
    sensors.access = DrivingAccess.granted;
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(voice.activityAccess, DrivingAccess.granted);
    expect(sensors.watches.last, 'true false null');
    expect(sensors.asked, 0);
  });

  phone('without Play services the button stays, unless turned off', (
    tester,
  ) async {
    final voice = await open(tester, DrivingAccess.unavailable);
    expect(voice.shown, isTrue);
    expect(sensors.watches.last, '-');
    voice.update(voice.settings.copyWith(alwaysShow: false));
    expect(voice.shown, isFalse);
    // The car's own signals need none.
    sensors.tell(const CarSign(true));
    expect(voice.shown, isTrue);
  });

  phone('is offered once, after a dictation, and asks only then', (
    tester,
  ) async {
    var voice = await open(tester, DrivingAccess.ask);
    expect(voice.notice, isNull);
    voice.dictationSent();
    expect(voice.notice, VoiceModeNotice.detection);
    expect(sensors.asked, 0);
    // With the mode on it would only be in the way.
    voice.setActive(true);
    expect(voice.notice, isNull);
    voice.setActive(false);
    expect(voice.notice, VoiceModeNotice.detection);
    voice
      ..dismissNotice()
      ..dictationSent();
    expect(voice.notice, isNull);
    await tester.pump();
    await tester.pump(DrivingWatch.afterglow);
    voice = await open(tester, DrivingAccess.ask);
    voice.dictationSent();
    expect(voice.notice, isNull);
  });

  phone('is not offered where it changes nothing', (tester) async {
    for (final access in [DrivingAccess.granted, DrivingAccess.unavailable]) {
      final voice = await open(tester, access);
      voice.dictationSent();
      expect(voice.notice, isNull);
    }
    final voice = await open(tester, DrivingAccess.ask);
    voice
      ..update(voice.settings.copyWith(detect: false))
      ..dictationSent();
    expect(voice.notice, isNull);
  });

  phone('a refusal keeps the rest, also when it is final', (tester) async {
    final voice = await open(tester, DrivingAccess.ask);
    sensors.answer = DrivingAccess.blocked;
    await voice.allowActivity();
    expect(voice.activityAccess, DrivingAccess.blocked);
    expect(voice.alwaysShown, isFalse);
    sensors.location = DrivingAccess.ask;
    expect(await voice.chooseGps(), isFalse);
    expect(voice.settings.method, DrivingMethod.activity);
    sensors.tell(const CarSign(true));
    expect(voice.shown, isTrue);
  });

  phone('its choices are kept, and odd ones ignored', (tester) async {
    final first = await open(tester);
    first.update(
      first.settings.copyWith(
        detect: false,
        method: DrivingMethod.gps,
        car: () => 'My Car',
      ),
    );
    await tester.pump();
    final second = await open(tester);
    expect(second.settings, first.settings);
    second.update(second.settings.copyWith(car: () => null));
    expect(second.settings.car, isNull);
    await tester.pump();
    backend.values[VoiceModeController.key] = jsonEncode({
      'detect': 1,
      'method': 'towers',
      'car': '',
    });
    final third = await open(tester);
    expect(third.settings, const VoiceModeSettings());
  });
}
