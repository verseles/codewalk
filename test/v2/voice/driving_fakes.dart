import 'dart:async';

import 'package:codewalk/shared/voice/driving_sensors.dart';

/// A phone whose user is, or is not, in a car (#667).
class FakeSensors implements DrivingSensors {
  FakeSensors({this.access = DrivingAccess.ask});

  DrivingAccess access;

  /// What the user answers when asked.
  DrivingAccess answer = DrivingAccess.granted;
  DrivingAccess location = DrivingAccess.granted;
  List<String> audio = const [];
  int asked = 0;
  int opened = 0;

  /// Each watch as `activity speed car`, and `-` for its end.
  final watches = <String>[];
  final _signs = StreamController<DrivingSign>.broadcast(sync: true);

  void tell(DrivingSign sign) => _signs.add(sign);

  void ride([int times = 2]) {
    for (var i = 0; i < times; i++) {
      tell(const ActivitySign(inVehicle: true, confidence: 90));
    }
  }

  @override
  Stream<DrivingSign> get signs => _signs.stream;

  @override
  Future<DrivingAccess> activityAccess() async => access;

  @override
  Future<DrivingAccess> requestActivity() async {
    asked++;
    // Android itself never says that it no longer asks.
    access = answer == DrivingAccess.blocked ? DrivingAccess.ask : answer;
    return answer;
  }

  @override
  Future<DrivingAccess> requestLocation() async {
    asked++;
    return location;
  }

  @override
  Future<void> openSettings() async => opened++;

  @override
  Future<List<String>> carAudio() async => audio;

  @override
  Future<void> watch({
    required bool activity,
    required bool speed,
    required String? car,
  }) async => watches.add('$activity $speed $car');

  @override
  Future<void> unwatch() async => watches.add('-');
}
