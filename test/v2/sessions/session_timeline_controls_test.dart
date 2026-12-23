import 'package:codewalk/features/sessions/session_timeline_controls.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// #667: the end corner of the timeline, with the voice mode's button.
void main() {
  const action = ValueKey('action');
  const overlay = ValueKey('overlay');

  Future<List<Rect>> lay(
    WidgetTester tester,
    double height, {
    bool withAction = true,
    bool withOverlay = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Align(
          alignment: Alignment.bottomRight,
          child: SizedBox(
            height: height,
            child: SessionTimelineControls(
              overlay: withOverlay
                  ? const SizedBox.square(key: overlay, dimension: 48)
                  : const SizedBox.shrink(),
              overlayShown: withOverlay,
              action: withAction
                  ? const SizedBox.square(key: action, dimension: 48)
                  : null,
              unread: false,
              onJumpToFirst: () {},
              onJumpToLatest: () {},
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    return [
      tester.getRect(find.byType(SessionJumpToFirst)),
      tester.getRect(find.byType(SessionJumpToLatest)),
      if (withAction) tester.getRect(find.byKey(action)),
      if (withOverlay) tester.getRect(find.byKey(overlay)),
    ];
  }

  testWidgets('stacks jumps, action and robot, in this order', (tester) async {
    final rects = await lay(tester, 260);
    for (var i = 1; i < rects.length; i++) {
      expect(rects[i].top, greaterThanOrEqualTo(rects[i - 1].bottom));
    }
    expect(sessionControlsRoom(260, controls: 2), 112);
    expect(sessionControlsRoom(260, controls: 1), 56);
    expect(sessionControlsRoom(260, controls: 0), 0);
  });

  testWidgets('sits side by side where a short timeline cannot stack', (
    tester,
  ) async {
    for (final (height, both) in [(200.0, true), (150.0, false)]) {
      final rects = await lay(tester, height, withOverlay: both);
      for (var i = 1; i < rects.length; i++) {
        expect(rects[i].left, greaterThanOrEqualTo(rects[i - 1].right));
      }
      expect(sessionControlsRoom(height, controls: both ? 2 : 1), 56);
    }
  });
}
