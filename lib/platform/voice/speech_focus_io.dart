import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../../shared/voice/speech_focus.dart';

const String kSpeechFocusChannelName = 'com.verseles.codewalk/v2-speech-focus';
const String kPlaybackFocusChannelName =
    'com.verseles.codewalk/v2-playback-focus';

SpeechFocus? createSpeechFocus() =>
    Platform.isAndroid ? MethodChannelSpeechFocus() : null;

SpeechFocus? createPlaybackFocus() => Platform.isAndroid
    ? MethodChannelSpeechFocus(
        channel: const MethodChannel(kPlaybackFocusChannelName),
      )
    : null;

/// Android's audio focus over [kSpeechFocusChannelName] or
/// [kPlaybackFocusChannelName].
final class MethodChannelSpeechFocus implements SpeechFocus {
  MethodChannelSpeechFocus({
    MethodChannel channel = const MethodChannel(kSpeechFocusChannelName),
  }) : _channel = channel {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'lost':
          final args = call.arguments;
          final transient = args is Map ? args['transient'] != false : true;
          _changes.add(
            transient
                ? SpeechFocusChange.lost
                : SpeechFocusChange.lostPermanent,
          );
        case 'regained':
          _changes.add(SpeechFocusChange.regained);
      }
    });
  }

  final MethodChannel _channel;
  final _changes = StreamController<SpeechFocusChange>.broadcast();

  @override
  Stream<SpeechFocusChange> get changes => _changes.stream;

  @override
  Future<bool> take() async {
    try {
      return await _channel.invokeMethod<bool>('take') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      // Nothing to hold here: the reading goes on as without the mode.
      return true;
    }
  }

  @override
  Future<void> release() async {
    try {
      await _channel.invokeMethod<void>('release');
    } on PlatformException {
      // Nothing was held.
    } on MissingPluginException {
      // No bridge.
    }
  }
}
