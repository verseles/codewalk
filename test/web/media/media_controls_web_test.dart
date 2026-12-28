@TestOn('browser')
library;

import 'package:codewalk/platform/media/media_controls_factory.dart';
import 'package:codewalk/shared/media/media_controls.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

void main() {
  test('the browser shows what plays, and nothing after (#750)', () async {
    final port = createMediaControlsPort()!;
    final session = web.window.navigator.mediaSession;
    for (final duration in [Duration.zero, const Duration(minutes: 1)]) {
      await port.show(
        NowPlaying(
          token: 1,
          title: 'Clip',
          stopLabel: 'Stop',
          video: true,
          playing: true,
          canPlay: true,
          // Past its end, as a last tick may be.
          position: const Duration(seconds: 61),
          duration: duration,
        ),
      );
      expect(session.metadata?.title, 'Clip');
      expect(session.playbackState, 'playing');
    }
    await port.clear();
    expect(session.metadata, isNull);
    expect(session.playbackState, 'none');
    await port.dispose();
  });
}
