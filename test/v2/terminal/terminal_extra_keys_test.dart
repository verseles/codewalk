import 'dart:async';

import 'package:codewalk/features/terminal/terminal_controller.dart';
import 'package:codewalk/features/terminal/terminal_extra_keys.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_terminal.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final class _MockSession implements SessionTerminalSession {
  final sent = <String>[];
  final _out = StreamController<SessionTerminalOutput>.broadcast();
  final _phases = StreamController<SessionTerminalPhase>.broadcast();

  @override
  String get id => 'pty-keys';
  @override
  int get cursor => 0;
  @override
  SessionTerminalPhase get phase => SessionTerminalPhase.live;
  @override
  int? get exitCode => null;
  @override
  Stream<SessionTerminalOutput> get output => _out.stream;
  @override
  Stream<SessionTerminalPhase> get phases => _phases.stream;

  @override
  Future<void> sendText(String text) async => sent.add(text);
  @override
  Future<void> sendBytes(List<int> bytes) async {}
  @override
  Future<void> resize({required int cols, required int rows}) async {}
  @override
  Future<void> reconnect() async {}
  @override
  Future<void> detach() async {}

  Future<void> dispose() async {
    await _out.close();
    await _phases.close();
  }
}

final class _MockPort implements SessionTerminalPort {
  _MockPort(this.session);
  final _MockSession session;

  @override
  bool get canOpen => true;
  @override
  bool get persistent => true;
  @override
  String? get directory => '/app';
  @override
  SessionTerminalSession? get current => session;

  @override
  Future<SessionTerminalSession> open({int cols = 80, int rows = 24}) async =>
      session;

  @override
  Future<void> closeTerminal() async {}
}

Widget _wrap(Widget child, {double width = 360}) => MaterialApp(
  localizationsDelegates: V2Localizations.localizationsDelegates,
  supportedLocales: V2Localizations.supportedLocales,
  locale: const Locale('en'),
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: width,
        child: Align(alignment: Alignment.bottomCenter, child: child),
      ),
    ),
  ),
);

// Some Flutter bindings check foundation globals before addTearDown runs.
WidgetTesterCallback _restorePlatform(WidgetTesterCallback body) {
  return (tester) async {
    final previous = debugDefaultTargetPlatformOverride;
    try {
      await body(tester);
    } finally {
      debugDefaultTargetPlatformOverride = previous;
    }
  };
}

void main() {
  testWidgets(
    'hidden on desktop and hidden on Android when keyboard inset is zero',
    _restorePlatform((tester) async {
      final session = _MockSession();
      addTearDown(session.dispose);
      final controller = SessionTerminalController(
        portProvider: () => _MockPort(session),
      );
      addTearDown(controller.dispose);
      addTearDown(tester.view.reset);

      // Desktop (linux) even with inset > 0: hidden.
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pumpWidget(_wrap(TerminalExtraKeys(controller: controller)));
      expect(find.byKey(const ValueKey('terminal-extra-keys')), findsNothing);

      // Android with inset == 0: hidden.
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpWidget(_wrap(TerminalExtraKeys(controller: controller)));
      expect(find.byKey(const ValueKey('terminal-extra-keys')), findsNothing);
    }),
  );

  testWidgets(
    'Android with keyboard inset shows bar, one-shot Ctrl/Alt, arrow hold-repeat (400ms -> 50ms), and wraps cleanly at 24dp floor',
    _restorePlatform((tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(tester.view.reset);

      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);

      final session = _MockSession();
      addTearDown(session.dispose);
      final controller = SessionTerminalController(
        portProvider: () => _MockPort(session),
      );
      addTearDown(controller.dispose);
      await controller.open();

      await tester.pumpWidget(
        _wrap(TerminalExtraKeys(controller: controller), width: 360),
      );
      expect(find.byKey(const ValueKey('terminal-extra-keys')), findsOneWidget);

      // Esc and Tab.
      await tester.tap(find.byKey(const ValueKey('terminal-key-esc')));
      await tester.tap(find.byKey(const ValueKey('terminal-key-tab')));
      await tester.pump();
      expect(session.sent, ['\x1b', '\t']);

      // One-shot Ctrl + soft-keyboard 'c' -> '\x03', then disarms.
      await tester.tap(find.byKey(const ValueKey('terminal-key-ctrl')));
      await tester.pump();
      expect(controller.ctrlArmed, isTrue);
      expect(controller.handleRawTextInput('c'), isTrue);
      expect(controller.ctrlArmed, isFalse);
      expect(session.sent.last, '\x03');
      expect(controller.handleRawTextInput('d'), isFalse);

      // One-shot Alt + soft-keyboard 'x' -> '\x1bx', then disarms.
      await tester.tap(find.byKey(const ValueKey('terminal-key-alt')));
      await tester.pump();
      expect(controller.altArmed, isTrue);
      expect(controller.handleRawTextInput('word'), isFalse);
      expect(controller.handleRawTextInput('x'), isTrue);
      expect(controller.altArmed, isFalse);
      expect(session.sent.last, '\x1bx');

      // Ctrl + Up arrow -> CSI 1;5A.
      await tester.tap(find.byKey(const ValueKey('terminal-key-ctrl')));
      await tester.tap(find.byKey(const ValueKey('terminal-key-up')));
      await tester.pump();
      expect(session.sent.last, '\x1b[1;5A');

      // Held, Ctrl stays on until it is tapped (#773).
      final ctrl = find.byKey(const ValueKey('terminal-key-ctrl'));
      final hold = await tester.startGesture(tester.getCenter(ctrl));
      await tester.pump(const Duration(milliseconds: 450));
      await hold.up();
      await tester.pump();
      expect(controller.ctrlLocked, isTrue);
      expect(controller.handleRawTextInput('a'), isTrue);
      expect(controller.handleRawTextInput('b'), isTrue);
      expect(session.sent.skip(session.sent.length - 2), ['\x01', '\x02']);
      await tester.tap(ctrl);
      await tester.pump();
      expect(controller.ctrlArmed, isFalse);
      await tester.tap(find.byKey(const ValueKey('terminal-key-pgup')));
      await tester.tap(find.byKey(const ValueKey('terminal-key-pipe')));
      expect(session.sent.skip(session.sent.length - 2), ['\x1b[5~', '|']);

      // Hold Right arrow: 1 on down + 1 at 400ms + >=3 repeats over +160ms.
      session.sent.clear();
      final center = tester.getCenter(
        find.byKey(const ValueKey('terminal-key-right')),
      );
      final gesture = await tester.startGesture(center);
      await tester.pump();
      expect(session.sent.length, 1);
      await tester.pump(const Duration(milliseconds: 410));
      expect(session.sent.length, 2);
      await tester.pump(const Duration(milliseconds: 160));
      expect(session.sent.length, greaterThanOrEqualTo(5));
      await gesture.up();
      await tester.pump();
      final countAfterRelease = session.sent.length;
      await tester.pump(const Duration(milliseconds: 200));
      expect(session.sent.length, countAfterRelease);

      // Slide finger off the Right arrow button and release outside: repeat MUST stop (F5).
      session.sent.clear();
      final slideGesture = await tester.startGesture(center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 460));
      expect(session.sent.length, greaterThanOrEqualTo(3));
      await slideGesture.moveTo(const Offset(5, 5));
      await tester.pump();
      await slideGesture.up();
      await tester.pump();
      final countAfterSlideUp = session.sent.length;
      await tester.pump(const Duration(milliseconds: 200));
      expect(session.sent.length, countAfterSlideUp);

      // Very narrow width (< 8 * 24 + gaps): wraps without overflow (#183).
      await tester.pumpWidget(
        _wrap(TerminalExtraKeys(controller: controller), width: 160),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(Wrap), findsOneWidget);
    }),
  );
}
