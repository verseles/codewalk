import 'package:codewalk/shared/voice/driving_sensors.dart';
import 'package:codewalk/shared/voice/driving_watch.dart';
import 'package:codewalk/shared/voice/speech_dictation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../voice/driving_fakes.dart';
import 'voice_mode_support.dart';

// #667: the balloon that offers the detection, and the button a trip brings.
void main() {
  final balloon = find.byKey(const ValueKey('voice-mode-balloon'));
  final button = find.byKey(const ValueKey('voice-mode-button'));
  final field = find.byKey(const ValueKey('live-composer-input'));
  final send = find.byKey(const ValueKey('live-composer-send'));

  for (final accept in [true, false]) {
    testWidgets('the first dictated message brings the balloon, $accept', (
      tester,
    ) async {
      final sensors = FakeSensors();
      final rig = await VoiceModeRig.mount(tester, sensors: sensors);
      expect(button, findsNothing);
      await tester.enterText(field, 'typed');
      await rig.pass(tester);
      await tester.tap(send);
      await rig.pass(tester);
      expect(rig.sent, ['typed']);
      expect(balloon, findsNothing);
      await tester.tap(find.byKey(const ValueKey('composer-voice-button')));
      await rig.pass(tester);
      rig.dictation.words!('spoken', true);
      rig.dictation.end!(SpeechDictationEnd.finished);
      await rig.pass(tester);
      await tester.tap(send);
      await rig.pass(tester);
      expect(rig.sent, ['typed', '🎙️ spoken']);
      expect(balloon, findsOneWidget);
      expect(find.textContaining('no location'), findsOneWidget);
      expect(sensors.asked, 0);
      await tester.tap(
        find.byKey(
          ValueKey('voice-mode-balloon-${accept ? 'action' : 'dismiss'}'),
        ),
      );
      await rig.pass(tester);
      expect(balloon, findsNothing);
      expect(sensors.asked, accept ? 1 : 0);
      sensors.ride();
      await rig.pass(tester);
      expect(button, findsOneWidget);
      expect(rig.voice.active, isFalse);
      expect(rig.sent, hasLength(2));
      await tester.pump(DrivingWatch.afterglow);
      expect(button, findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  testWidgets('it stays reachable on a small phone with large text', (
    tester,
  ) async {
    final rig = await VoiceModeRig.mount(
      tester,
      sensors: FakeSensors(),
      size: const Size(360, 640),
      textScale: 2,
      locale: const Locale('ar'),
    );
    rig.voice.dictationSent();
    await rig.pass(tester);
    expect(balloon, findsOneWidget);
    final action = find.byKey(const ValueKey('voice-mode-balloon-action'));
    await tester.ensureVisible(action);
    await rig.pass(tester);
    await tester.tap(action);
    await rig.pass(tester);
    expect(balloon, findsNothing);
    expect(rig.voice.activityAccess, DrivingAccess.granted);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
