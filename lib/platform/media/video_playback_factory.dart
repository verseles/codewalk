import '../../shared/media/video_playback.dart';
import 'video_playback_stub.dart'
    if (dart.library.io) 'video_playback_io.dart'
    if (dart.library.js_interop) 'video_playback_web.dart'
    as impl;

/// The platform's video player (#736); null where videos stay links.
VideoPlaybackPort? createVideoPlaybackPort() => impl.createVideoPlaybackPort();
