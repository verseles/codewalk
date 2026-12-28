import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart';

import '../../shared/media/media_controls.dart';
import 'media_controls_mpris.dart';

MediaControlsPort? createMediaControlsPort() => switch (defaultTargetPlatform) {
  TargetPlatform.android ||
  TargetPlatform.macOS ||
  TargetPlatform.windows => ChannelMediaControls(),
  TargetPlatform.linux => MprisMediaControls(),
  _ => null,
};

/// The runners' bridges: `MediaControlsBridge.kt`, `MediaControls` in
/// `MainFlutterWindow.swift` and `windows/runner/media_controls`.
///
/// They answer `start`, `show` and `clear`, and tell `command`.
final class ChannelMediaControls implements MediaControlsPort {
  static const channel = MethodChannel(
    'com.verseles.codewalk/v2-media-controls',
  );

  final _commands = StreamController<MediaCommand>.broadcast();

  @override
  Stream<MediaCommand> get commands => _commands.stream;

  @override
  Future<int?> start() {
    channel.setMethodCallHandler(_told);
    return _ask<int>('start');
  }

  Future<void> _told(MethodCall call) async {
    if (call.method != 'command' || _commands.isClosed) return;
    if (call.arguments case {
      'token': final int token,
      'action': final String name,
    }) {
      final action = MediaAction.values.asNameMap()[name];
      if (action == null) return;
      final at = (call.arguments as Map)['positionMs'];
      _commands.add(
        MediaCommand(
          token,
          action,
          position: at is int ? Duration(milliseconds: at) : null,
        ),
      );
    }
  }

  @override
  Future<void> show(NowPlaying now) => _ask<void>('show', {
    'token': now.token,
    'title': now.title,
    'stopLabel': now.stopLabel,
    'video': now.video,
    'playing': now.playing,
    'canPlay': now.canPlay,
    'positionMs': now.position.inMilliseconds,
    'durationMs': now.duration.inMilliseconds,
  });

  @override
  Future<void> clear() => _ask<void>('clear');

  @override
  Future<void> dispose() async {
    channel.setMethodCallHandler(null);
    await clear();
    await _commands.close();
  }

  Future<T?> _ask<T>(String method, [Object? arguments]) async {
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
