import '../../shared/voice/driving_sensors.dart';
import 'driving_sensors_stub.dart'
    if (dart.library.io) 'driving_sensors_io.dart'
    as impl;

/// The device's ways of noticing a car, or null where the app has none.
DrivingSensors? createDrivingSensors() => impl.createDrivingSensors();
