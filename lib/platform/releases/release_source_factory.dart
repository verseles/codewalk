import '../../shared/releases/play_build.dart';
import '../../shared/releases/release_source.dart';
import '../../shared/releases/update_selector.dart';
import 'release_source_stub.dart'
    if (dart.library.io) 'release_source_io.dart'
    as platform;
import 'release_source_stub.dart' as unsupported;

ReleaseSource createReleaseSource() => platform.createReleaseSource();

ReleaseSource createUpdateSource() => kPlayBuild
    ? unsupported.createUpdateSource()
    : platform.createUpdateSource();

/// Null also in the Google Play build, whose updates come from Play.
UpdateTarget? currentUpdateTarget() =>
    kPlayBuild ? null : platform.currentUpdateTarget();
