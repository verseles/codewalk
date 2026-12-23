import '../../shared/voice/voice_mode_device.dart';
import 'voice_mode_device_stub.dart'
    if (dart.library.io) 'voice_mode_device_io.dart'
    as impl;

/// The device behind the car and voice mode, or null where the app has no
/// bridge to it.
VoiceModeDevice? createVoiceModeDevice() => impl.createVoiceModeDevice();
