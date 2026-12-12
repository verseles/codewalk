import 'package:codewalk/features/sessions/session_composer.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  KeyEvent escape(Duration at) => KeyDownEvent(
    physicalKey: PhysicalKeyboardKey.escape,
    logicalKey: LogicalKeyboardKey.escape,
    timeStamp: at,
  );

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('Android key times arrive in milliseconds read as microseconds', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    // 600 ms apart on Android reaches dart:ui as 600 µs.
    final first = composerKeyTime(escape(const Duration(microseconds: 1000)));
    final second = composerKeyTime(escape(const Duration(microseconds: 1600)));
    expect(second - first, const Duration(milliseconds: 600));
  });

  test('other platforms keep the timestamp as sent', () {
    for (final platform in [
      TargetPlatform.linux,
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.iOS,
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(
        composerKeyTime(escape(const Duration(milliseconds: 600))),
        const Duration(milliseconds: 600),
        reason: platform.name,
      );
    }
  });
}
