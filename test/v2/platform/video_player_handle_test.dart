import 'package:codewalk/platform/media/video_player_handle.dart';
import 'package:codewalk/shared/media/video_playback.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';

class _Controller extends ValueNotifier<VideoPlayerValue>
    implements VideoPlayerController {
  _Controller()
    : super(
        const VideoPlayerValue(
          duration: Duration(seconds: 2),
          isInitialized: true,
        ),
      );
  @override
  Future<void> initialize() async {}
  @override
  Future<void> play() async => throw PlatformException(code: 'NotAllowedError');
  @override
  // Its notifier ends with the test.
  // ignore: must_call_super
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// #736
void main() {
  test('a Play that throws in a browser is a refusal', () async {
    final web = await VideoPluginHandle.open(
      _Controller(),
      playMayBeRefused: true,
    );
    await expectLater(web.play(), throwsA(isA<VideoPlayRefused>()));
    await web.dispose();
    // Elsewhere nothing needs a tap.
    final native = await VideoPluginHandle.open(_Controller());
    await expectLater(native.play(), throwsA(isA<PlatformException>()));
    await native.dispose();
  });
}
