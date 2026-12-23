import 'dart:io';

import 'package:flutter/services.dart';

import '../../shared/voice/voice_mode_device.dart';

const String kVoiceModeChannelName = 'com.verseles.codewalk/v2-voice-mode';

VoiceModeDevice? createVoiceModeDevice() =>
    Platform.isAndroid ? const MethodChannelVoiceMode() : null;

/// Android's side of the mode over [kVoiceModeChannelName].
final class MethodChannelVoiceMode implements VoiceModeDevice {
  const MethodChannelVoiceMode({
    MethodChannel channel = const MethodChannel(kVoiceModeChannelName),
  }) : _channel = channel;

  final MethodChannel _channel;

  @override
  Future<void> keepAwake(bool on) async {
    try {
      await _channel.invokeMethod<void>('keepAwake', on);
    } on PlatformException {
      // The screen sleeps as usual.
    } on MissingPluginException {
      // No bridge.
    }
  }
}
