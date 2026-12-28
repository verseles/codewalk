import '../../shared/media/media_controls.dart';
import 'media_controls_stub.dart'
    if (dart.library.io) 'media_controls_io.dart'
    if (dart.library.js_interop) 'media_controls_web.dart'
    as impl;

/// Null where the system has no media controls.
MediaControlsPort? createMediaControlsPort() => impl.createMediaControlsPort();
