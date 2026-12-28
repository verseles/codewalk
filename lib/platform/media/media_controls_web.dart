import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import '../../shared/media/media_controls.dart';

MediaControlsPort? createMediaControlsPort() =>
    (web.window.navigator as JSObject).has('mediaSession')
    ? WebMediaControls()
    : null;

/// The browser's Media Session.
final class WebMediaControls implements MediaControlsPort {
  static const _actions = {
    'play': MediaAction.play,
    'pause': MediaAction.pause,
    'stop': MediaAction.stop,
    'seekto': MediaAction.seek,
  };

  final _commands = StreamController<MediaCommand>.broadcast();
  final _session = web.window.navigator.mediaSession;
  int? _token;

  @override
  bool get controlsReadAloud => false;

  @override
  Stream<MediaServiceEvent> get serviceEvents => const Stream.empty();

  @override
  Stream<MediaCommand> get commands => _commands.stream;

  @override
  Future<int?> start() async => null;

  @override
  Future<void> show(NowPlaying now) async {
    if (_token != now.token) {
      _token = now.token;
      for (final MapEntry(key: name, value: action) in _actions.entries) {
        _handle(
          name,
          ((JSObject details) {
            final at = details.getProperty<JSAny?>('seekTime'.toJS);
            _commands.add(
              MediaCommand(
                now.token,
                action,
                position: at.isA<JSNumber>()
                    ? Duration(
                        milliseconds: ((at! as JSNumber).toDartDouble * 1000)
                            .round(),
                      )
                    : null,
              ),
            );
          }).toJS,
        );
      }
    }
    _try(
      () => _session.metadata = web.MediaMetadata(
        web.MediaMetadataInit(title: now.title, artist: 'CodeWalk'),
      ),
    );
    _try(() => _session.playbackState = now.playing ? 'playing' : 'paused');
    _try(() {
      if (!now.canSeek) return _session.setPositionState();
      final duration = now.duration.inMilliseconds / 1000;
      _session.setPositionState(
        web.MediaPositionState(
          duration: duration,
          playbackRate: 1,
          position: (now.position.inMilliseconds / 1000).clamp(0, duration),
        ),
      );
    });
  }

  @override
  Future<void> clear() async {
    _token = null;
    for (final name in _actions.keys) {
      _handle(name, null);
    }
    // An external member with optional parameters has no tear-off.
    // ignore: unnecessary_lambdas
    _try(() => _session.setPositionState());
    _try(() => _session.metadata = null);
    _try(() => _session.playbackState = 'none');
  }

  @override
  Future<void> dispose() async {
    await clear();
    await _commands.close();
  }

  void _handle(String action, JSFunction? handler) =>
      _try(() => _session.setActionHandler(action, handler));

  /// Browsers know different parts of it, and throw at the others.
  void _try(void Function() act) {
    try {
      act();
    } on Object {
      // That part stays without controls.
    }
  }
}
