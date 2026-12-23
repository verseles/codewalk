import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../../shared/voice/driving_sensors.dart';

const String kDrivingChannelName = 'com.verseles.codewalk/v2-driving';

DrivingSensors? createDrivingSensors() =>
    Platform.isAndroid ? AndroidDrivingSensors() : null;

/// Android's activity recognition and car signals over [kDrivingChannelName],
/// and its speed over the location plugin.
final class AndroidDrivingSensors implements DrivingSensors {
  AndroidDrivingSensors({
    MethodChannel channel = const MethodChannel(kDrivingChannelName),
  }) : _channel = channel {
    _channel.setMethodCallHandler((call) async {
      switch ((call.method, call.arguments)) {
        case ('car', final bool connected):
          _signs.add(CarSign(connected));
        case (
          'activity',
          {'inVehicle': final bool inVehicle, 'confidence': final int sure},
        ):
          _signs.add(ActivitySign(inVehicle: inVehicle, confidence: sure));
      }
    });
  }

  /// Often enough to notice a trip in under a minute, and no more.
  static const interval = Duration(seconds: 20);

  final MethodChannel _channel;
  final _signs = StreamController<DrivingSign>.broadcast();
  StreamSubscription<Position>? _positions;
  int _watch = 0;

  @override
  Stream<DrivingSign> get signs => _signs.stream;

  Future<T?> _ask<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  static DrivingAccess _access(String? name) =>
      DrivingAccess.values.asNameMap()[name] ?? DrivingAccess.unavailable;

  @override
  Future<DrivingAccess> activityAccess() async =>
      _access(await _ask<String>('activityAccess'));

  @override
  Future<DrivingAccess> requestActivity() async =>
      _access(await _ask<String>('requestActivity'));

  @override
  Future<DrivingAccess> requestLocation() async {
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.deniedForever) {
        return DrivingAccess.blocked;
      }
      return await _precise(permission)
          ? DrivingAccess.granted
          : DrivingAccess.ask;
    } on Object {
      return DrivingAccess.unavailable;
    }
  }

  /// Android gives no speed with an approximate location.
  static Future<bool> _precise(LocationPermission permission) async =>
      (permission == LocationPermission.whileInUse ||
          permission == LocationPermission.always) &&
      await Geolocator.getLocationAccuracy() == LocationAccuracyStatus.precise;

  @override
  Future<void> openSettings() async {
    try {
      await Geolocator.openAppSettings();
    } on Object {
      // The user finds them on their own.
    }
  }

  @override
  Future<List<String>> carAudio() async =>
      (await _ask<List<Object?>>('carAudio') ?? const [])
          .whereType<String>()
          .toList();

  @override
  Future<void> watch({
    required bool activity,
    required bool speed,
    required String? car,
  }) async {
    final watch = ++_watch;
    unawaited(_positions?.cancel());
    _positions = null;
    await _ask<void>('watch', {'activity': activity, 'car': car});
    if (!speed) return;
    try {
      // The plugin would ask the user to turn the location on.
      if (!await Geolocator.isLocationServiceEnabled() ||
          !await _precise(await Geolocator.checkPermission()) ||
          watch != _watch) {
        return;
      }
      _positions =
          Geolocator.getPositionStream(
            locationSettings: AndroidSettings(
              accuracy: LocationAccuracy.high,
              intervalDuration: interval,
            ),
          ).listen(
            (position) => _signs.add(SpeedSign(position.speed)),
            // Turned off meanwhile: no speed until the next watch.
            onError: (Object _) {},
            cancelOnError: true,
          );
    } on Object {
      // No speed; the car's own signals remain.
    }
  }

  @override
  Future<void> unwatch() async {
    _watch++;
    unawaited(_positions?.cancel());
    _positions = null;
    await _ask<void>('unwatch');
  }
}
