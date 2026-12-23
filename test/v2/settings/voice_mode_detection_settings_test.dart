import 'package:codewalk/features/settings/voice_mode_settings_page.dart';
import 'package:codewalk/features/voice/read_aloud_controller.dart';
import 'package:codewalk/features/voice/voice_mode_controller.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/voice/driving_sensors.dart';
import 'package:codewalk/shared/voice/driving_watch.dart';
import 'package:codewalk/shared/voice/memory_speech_keys.dart';
import 'package:codewalk/shared/voice/read_aloud.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../voice/driving_fakes.dart';
import '../voice/read_aloud_controller_test.dart' show FakePlayer, FakeSynth;

// #667: how a phone notices a trip, and what it asks for.
void main() {
  late FakeSensors sensors;
  late VoiceModeController voice;

  Finder key(String name) => find.byKey(ValueKey(name));

  Future<void> open(
    WidgetTester tester, {
    DrivingAccess access = DrivingAccess.ask,
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = const Size(390, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    sensors = FakeSensors(access: access);
    final reader = ReadAloudController(
      metadata: null,
      keys: MemorySpeechKeys(),
      synthesizer: (provider) =>
          provider == SpeechProvider.edge ? FakeSynth() : null,
      locale: () => 'en',
      player: FakePlayer(),
    );
    voice = VoiceModeController(
      metadata: null,
      reader: reader,
      l10n: () => lookupV2Localizations(const Locale('en')),
      sensors: sensors,
    );
    addTearDown(reader.dispose);
    addTearDown(voice.dispose);
    addTearDown(() => tester.pumpWidget(const SizedBox()));
    await voice.load();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ReadAloudController?>.value(value: reader),
          ListenableProvider<VoiceModeController?>.value(value: voice),
          ListenableProvider<VoiceModeController>.value(value: voice),
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          builder: (context, page) => MediaQuery.withClampedTextScaling(
            minScaleFactor: textScale,
            maxScaleFactor: textScale,
            child: page!,
          ),
          home: const Scaffold(body: VoiceModeSettingsPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void phone(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(
        name,
        body,
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );

  phone('says why before it asks for physical activity', (tester) async {
    await open(tester);
    expect(find.textContaining('needs Android’s physical'), findsOneWidget);
    expect(sensors.asked, 0);
    sensors.answer = DrivingAccess.blocked;
    await tester.tap(key('voice-mode-detect-allow'));
    await tester.pumpAndSettle();
    expect(sensors.asked, 1);
    // Refused for good: only the system's settings can change it.
    expect(find.textContaining('no longer asks'), findsOneWidget);
    await tester.tap(key('voice-mode-detect-allow'));
    expect(sensors.opened, 1);
    expect(sensors.asked, 1);
  });

  phone('explains the location before GPS, and a refusal changes nothing', (
    tester,
  ) async {
    await open(tester, access: DrivingAccess.granted);
    expect(key('voice-mode-detect-allow'), findsNothing);
    await tester.tap(key('voice-mode-detect-gps'));
    await tester.pumpAndSettle();
    expect(find.textContaining('precise location while'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(sensors.asked, 0);
    sensors.location = DrivingAccess.blocked;
    for (final method in [DrivingMethod.activity, DrivingMethod.gps]) {
      await tester.tap(key('voice-mode-detect-gps'));
      await tester.pumpAndSettle();
      await tester.tap(key('voice-mode-gps-continue'));
      await tester.pumpAndSettle();
      expect(voice.settings.method, method);
      expect(
        find.textContaining('nothing changed'),
        method == DrivingMethod.activity ? findsOneWidget : findsNothing,
      );
      sensors.location = DrivingAccess.granted;
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    }
    await tester.tap(key('voice-mode-detect-activity'));
    await tester.pumpAndSettle();
    expect(voice.settings.method, DrivingMethod.activity);
  });

  phone('the car is one of the audio devices connected now', (tester) async {
    await open(tester);
    await tester.tap(key('voice-mode-my-car'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Connect the phone'), findsOneWidget);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    sensors.audio = ['Headphones', 'My Honda'];
    await tester.tap(key('voice-mode-my-car'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('My Honda'));
    await tester.pumpAndSettle();
    expect(voice.settings.car, 'My Honda');
    // It can be let go of while it is away.
    sensors.audio = [];
    await tester.tap(key('voice-mode-my-car'));
    await tester.pumpAndSettle();
    expect(find.text('My Honda'), findsOneWidget);
    await tester.tap(find.text('None').last);
    await tester.pumpAndSettle();
    expect(voice.settings.car, isNull);
  });

  phone('a button that always shows needs no detection', (tester) async {
    await open(tester, access: DrivingAccess.unavailable);
    SwitchListTile detect() =>
        tester.widget<SwitchListTile>(key('voice-mode-detect'));
    expect(voice.alwaysShown, isTrue);
    expect(detect().onChanged, isNull);
    expect(key('voice-mode-my-car'), findsNothing);
    await tester.tap(key('voice-mode-always-show'));
    await tester.pumpAndSettle();
    expect(detect().value, isTrue);
    expect(find.textContaining('Google Play services'), findsOneWidget);
    await tester.tap(key('voice-mode-detect'));
    await tester.pumpAndSettle();
    expect(voice.settings.detect, isFalse);
    expect(key('voice-mode-my-car'), findsNothing);
    await tester.pump(DrivingWatch.afterglow);
  });

  for (final locale in [const Locale('de'), const Locale('ur')]) {
    testWidgets('fits large text in $locale', (tester) async {
      await open(tester, locale: locale, textScale: 2);
      expect(key('voice-mode-my-car'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
}
