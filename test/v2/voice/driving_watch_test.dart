import 'package:codewalk/platform/voice/driving_sensors_io.dart';
import 'package:codewalk/shared/voice/driving_sensors.dart';
import 'package:codewalk/shared/voice/driving_watch.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

// #667: when the device's signs mean that its user is driving.
void main() {
  late int changes;
  late DateTime now;

  DrivingWatch open() {
    changes = 0;
    now = DateTime.utc(2026, 12, 23);
    final watch = DrivingWatch(() => changes++, now: () => now);
    addTearDown(watch.dispose);
    return watch;
  }

  ActivitySign ride(int confidence, {bool inVehicle = true}) =>
      ActivitySign(inVehicle: inVehicle, confidence: confidence);

  testWidgets('a car counts at once, and for a while after it', (tester) async {
    final watch = open()..add(const CarSign(false));
    expect(changes, 0);
    watch.add(const CarSign(true));
    expect(watch.driving, isTrue);
    await tester.pump(const Duration(hours: 1));
    expect(watch.driving, isTrue);
    watch.add(const CarSign(false));
    await tester.pump(const Duration(minutes: 4));
    expect(watch.driving, isTrue);
    expect(changes, 1);
    await tester.pump(const Duration(minutes: 1));
    expect(watch.driving, isFalse);
    expect(changes, 2);
  });

  testWidgets('an activity counts when it is sure twice in a row', (
    tester,
  ) async {
    final watch = open()
      ..add(ride(90))
      ..add(ride(74))
      ..add(ride(90))
      ..add(ride(90, inVehicle: false))
      ..add(ride(90));
    expect(watch.driving, isFalse);
    watch.add(ride(75));
    expect(watch.driving, isTrue);
    // A stop at a light ends nothing, and each sign renews the trip.
    await tester.pump(const Duration(minutes: 4));
    watch.add(ride(95, inVehicle: false));
    expect(watch.driving, isTrue);
    watch
      ..add(ride(90))
      ..add(ride(90));
    await tester.pump(const Duration(minutes: 4));
    expect(watch.driving, isTrue);
    await tester.pump(const Duration(minutes: 1));
    expect(watch.driving, isFalse);
  });

  testWidgets('a speed counts twice in a row, an odd one never', (
    tester,
  ) async {
    final watch = open()
      ..add(const SpeedSign(20))
      ..add(const SpeedSign(double.nan))
      ..add(const SpeedSign(20))
      ..add(const SpeedSign(-1))
      ..add(const SpeedSign(7));
    expect(watch.driving, isFalse);
    watch.add(const SpeedSign(7));
    expect(watch.driving, isTrue);
    await tester.pump(DrivingWatch.afterglow);
  });

  testWidgets('what the app slept through ends when it is back', (
    tester,
  ) async {
    final watch = open()
      ..add(const CarSign(true))
      ..pause();
    now = now.add(const Duration(minutes: 3));
    watch.resume();
    expect(watch.driving, isTrue);
    now = now.add(const Duration(minutes: 3));
    watch.resume();
    expect(watch.driving, isFalse);
  });

  group('the Android bridge', () {
    const channel = MethodChannel(kDrivingChannelName);
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<void> native(String method, Object? arguments) =>
        messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall(method, arguments)),
          (_) {},
        );

    test('asks, watches and tells what it noticed', () async {
      final calls = <(String, Object?)>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add((call.method, call.arguments));
        return switch (call.method) {
          'activityAccess' => 'ask',
          'requestActivity' => 'blocked',
          'carAudio' => ['My Car', 3],
          _ => null,
        };
      });
      final sensors = AndroidDrivingSensors();
      expect(await sensors.activityAccess(), DrivingAccess.ask);
      expect(await sensors.requestActivity(), DrivingAccess.blocked);
      expect(await sensors.carAudio(), ['My Car']);
      final signs = <DrivingSign>[];
      final listening = sensors.signs.listen(signs.add);
      addTearDown(listening.cancel);
      await sensors.watch(activity: true, speed: false, car: 'My Car');
      expect(calls.last.$1, 'watch');
      expect(calls.last.$2, {'activity': true, 'car': 'My Car'});
      await native('car', true);
      await native('activity', {'inVehicle': true, 'confidence': 80});
      await native('activity', {'inVehicle': 'odd'});
      await pumpEventQueue();
      expect(signs, hasLength(2));
      expect((signs.first as CarSign).connected, isTrue);
      expect((signs.last as ActivitySign).confidence, 80);
      await sensors.unwatch();
      expect(calls.last.$1, 'unwatch');
    });

    test('may be missing, as may the location', () async {
      final sensors = AndroidDrivingSensors();
      expect(await sensors.activityAccess(), DrivingAccess.unavailable);
      expect(await sensors.requestLocation(), DrivingAccess.unavailable);
      expect(await sensors.carAudio(), isEmpty);
      await sensors.watch(activity: true, speed: true, car: null);
      await sensors.unwatch();
    });
  });
}
