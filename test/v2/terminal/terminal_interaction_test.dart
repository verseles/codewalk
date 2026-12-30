import 'dart:async';

import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/features/terminal/terminal_interaction.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:xterm/xterm.dart';

/// Copy, paste, links and the size of the letters (#773).
void main() {
  late Terminal terminal;
  late TerminalController selection;
  late AppPreferencesController preferences;
  late List<String> sent, opened;
  String? clipboard;
  var blocked = false;
  Object? shell = 1;
  Completer<void>? reading;

  Future<void> show(WidgetTester tester, {bool typing = false}) async {
    sent = [];
    opened = [];
    clipboard = null;
    blocked = false;
    shell = 1;
    reading = null;
    terminal = Terminal(onOutput: sent.add);
    selection = TerminalController();
    preferences = AppPreferencesController();
    final focus = FocusNode();
    addTearDown(preferences.dispose);
    addTearDown(focus.dispose);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        switch (call.method) {
          case 'Clipboard.setData':
            clipboard = (call.arguments as Map)['text'] as String;
          case 'Clipboard.getData':
            await reading?.future;
            if (blocked) throw PlatformException(code: 'denied');
            return clipboard == null ? null : {'text': clipboard};
        }
        return null;
      },
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<AppPreferencesController?>.value(
        value: preferences,
        child: MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: TerminalInteraction(
              terminal: terminal,
              selection: selection,
              focusNode: focus,
              shell: () => shell,
              openLink: (_, url) async => opened.add(url),
              build: (_, hooks) => TerminalView(
                terminal,
                key: hooks.key,
                controller: selection,
                scrollController: hooks.scroll,
                focusNode: focus,
                autofocus: true,
                hardwareKeyboardOnly: !typing,
                shortcuts: hooks.shortcuts,
                onTapUp: hooks.onTapUp,
                onSecondaryTapUp: hooks.onSecondaryTapUp,
                onLongPressEnd: hooks.onLongPressEnd,
                textStyle: TerminalStyle(fontSize: hooks.fontSize),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Offset at(WidgetTester tester, int x, int y) {
    final render = tester
        .state<TerminalViewState>(find.byType(TerminalView))
        .renderTerminal;
    return render.localToGlobal(
      render.getOffset(CellOffset(x, y)) + render.cellSize.center(Offset.zero),
    );
  }

  Future<void> rightClick(WidgetTester tester, Offset where) async {
    await tester.tapAt(
      where,
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
  }

  final android = TargetPlatformVariant.only(TargetPlatform.android);
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);

  testWidgets('holding selects a word, a handle extends it, the menu copies', (
    tester,
  ) async {
    await show(tester);
    terminal.write('one two three four');
    await tester.pump();
    await tester.longPressAt(at(tester, 5, 0));
    await tester.pumpAndSettle();
    expect(terminal.buffer.getText(selection.selection), 'two');

    final end = find.byKey(const ValueKey('terminal-select-end'));
    final gesture = await tester.startGesture(
      tester.getTopLeft(end) + const Offset(10, 10),
    );
    final line = at(tester, 0, 1).dy - at(tester, 0, 0).dy;
    await gesture.moveTo(at(tester, 13, 0) + Offset(0, line));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(clipboard, 'two three');
    expect(selection.selection, isNull);
    expect(end, findsNothing);
  }, variant: android);

  testWidgets('holding an empty place still offers Paste', (tester) async {
    await show(tester);
    clipboard = 'ls\n';
    await tester.longPressAt(at(tester, 5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsNothing);
    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();
    expect(sent, ['ls\r']);
  }, variant: android);

  testWidgets('a right click opens the menu, or goes to the program', (
    tester,
  ) async {
    await show(tester);
    await rightClick(tester, at(tester, 3, 3));
    expect(find.text('Select all'), findsOneWidget);
    await tester.tapAt(at(tester, 40, 20));
    await tester.pumpAndSettle();
    expect(find.text('Select all'), findsNothing);

    terminal.write('\x1b[?1000h\x1b[?1006h');
    sent.clear();
    await rightClick(tester, at(tester, 3, 3));
    expect(find.text('Select all'), findsNothing);
    expect(sent, ['\x1b[<2;4;4M', '\x1b[<2;4;4m']);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await rightClick(tester, at(tester, 3, 3));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(find.text('Select all'), findsOneWidget);
    expect(sent, hasLength(2));
  }, variant: linux);

  testWidgets('a clipboard that cannot be read is asked for', (tester) async {
    await show(tester);
    blocked = true;
    await rightClick(tester, at(tester, 3, 3));
    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('terminal-paste-field')),
      'typed',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Paste'));
    await tester.pumpAndSettle();
    expect(sent, ['typed']);
  }, variant: linux);

  testWidgets('a tap opens a link, a click only with Ctrl', (tester) async {
    await show(tester);
    terminal.write('go http://a.dev/x now');
    await tester.pump();
    final link = at(tester, 6, 0);
    await tester.tapAt(link, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(seconds: 1));
    expect(opened, isEmpty);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tapAt(link, kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(seconds: 1));
    expect(opened, ['http://a.dev/x']);
    await tester.tapAt(link);
    await tester.pump(const Duration(seconds: 1));
    expect(opened, hasLength(2));
  }, variant: linux);

  testWidgets('two fingers and the keys change the size, which is kept', (
    tester,
  ) async {
    await show(tester);
    final one = await tester.startGesture(const Offset(300, 300));
    final two = await tester.startGesture(const Offset(400, 300), pointer: 9);
    await two.moveTo(const Offset(500, 300));
    await tester.pump();
    expect(preferences.terminalFontSize, 13);
    await one.up();
    await two.up();
    await tester.pumpAndSettle();
    expect(preferences.terminalFontSize, 26);

    Future<void> ctrl(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    await ctrl(LogicalKeyboardKey.minus);
    expect(preferences.terminalFontSize, 25);
    await ctrl(LogicalKeyboardKey.digit0);
    expect(preferences.terminalFontSize, 13);
    await ctrl(LogicalKeyboardKey.equal);
    expect(preferences.terminalFontSize, 14);
    expect(sent, isEmpty);
    // The timer of a second tap.
    await tester.pump(const Duration(seconds: 1));
  }, variant: linux);

  testWidgets('a held handle scrolls past the edge and stops when let go', (
    tester,
  ) async {
    await show(tester);
    terminal.write([for (var i = 0; i < 100; i++) 'line $i'].join('\r\n'));
    await tester.pumpAndSettle();
    final top = terminal.buffer.height - terminal.viewHeight;
    await tester.longPressAt(at(tester, 1, top + 2));
    await tester.pumpAndSettle();
    final start = find.byKey(const ValueKey('terminal-select-start'));
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    final bottom = position.pixels;
    final gesture = await tester.startGesture(tester.getCenter(start));
    await gesture.moveTo(const Offset(20, 0));
    // A second finger on the other handle changes nothing.
    final other = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('terminal-select-end'))),
      pointer: 9,
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await other.up();
    expect(position.pixels, lessThan(bottom - 100));
    expect(start, findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
    final stopped = position.pixels;
    await tester.pump(const Duration(seconds: 1));
    expect(position.pixels, stopped);
    expect(find.text('Copy'), findsOneWidget);
    expect(
      terminal.buffer.getText(selection.selection).split('\n').length,
      greaterThan(5),
    );
  }, variant: android);

  testWidgets('a handle reaches the last column, also on the last row', (
    tester,
  ) async {
    await show(tester);
    final width = terminal.viewWidth, last = terminal.viewHeight - 1;
    terminal.write('\x1b[${last + 1};1H${'x' * width}');
    terminal.write('\x1b[${last + 1};5H ');
    await tester.pumpAndSettle();
    await tester.longPressAt(at(tester, 1, last));
    await tester.pumpAndSettle();
    final end = find.byKey(const ValueKey('terminal-select-end'));
    final box = tester.getRect(end);
    expect(box.bottom, lessThanOrEqualTo(600));
    final gesture = await tester.startGesture(box.center);
    await gesture.moveBy(const Offset(400, 0));
    await gesture.moveBy(const Offset(600, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(
      terminal.buffer.getText(selection.selection),
      'xxxx ${'x' * (width - 5)}',
    );
  }, variant: android);

  testWidgets('a program gets the release of every press it got', (
    tester,
  ) async {
    await show(tester);
    terminal.write('\x1b[?1000h\x1b[?1006h');
    final spot = at(tester, 3, 3);
    final right = await tester.startGesture(
      spot,
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await right.up();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(sent, ['\x1b[<2;4;4M', '\x1b[<2;4;4m']);
    expect(find.text('Select all'), findsNothing);

    sent.clear();
    await tester.tapAt(spot, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(spot, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(seconds: 1));
    expect(sent.where((s) => s.endsWith('M')), hasLength(2));
    expect(sent.where((s) => s.endsWith('m')), hasLength(2));

    // One that only wants presses still owns the click.
    terminal.write('\x1b[?1000l\x1b[?9h');
    await rightClick(tester, spot);
    expect(find.text('Select all'), findsNothing);
    terminal.write('\x1b[?9l');
    await tester.tapAt(
      spot,
      buttons: kMiddleMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(find.text('Select all'), findsNothing);
  }, variant: linux);

  testWidgets('a paste is only for the shell that was there', (tester) async {
    await show(tester);
    clipboard = 'rm x';
    reading = Completer();
    await rightClick(tester, at(tester, 3, 3));
    await tester.tap(find.text('Paste'));
    await tester.pump();
    shell = 2;
    reading!.complete();
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
  }, variant: linux);

  testWidgets("a keyboard's own paste is one too", (tester) async {
    await show(tester, typing: true);
    await tester.pump();
    terminal.write('\x1b[?2004h');
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'a\nb\x1b[201~',
        selection: TextSelection.collapsed(offset: 9),
      ),
    );
    await tester.pump();
    expect(sent, ['\x1b[200~a\rb[201~\x1b[201~']);
  }, variant: android);

  testWidgets('two fingers do not scroll', (tester) async {
    await show(tester);
    terminal.write([for (var i = 0; i < 100; i++) 'line $i'].join('\r\n'));
    await tester.pumpAndSettle();
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    final one = await tester.startGesture(const Offset(300, 200));
    final two = await tester.startGesture(const Offset(300, 300), pointer: 9);
    await tester.pump();
    final before = position.maxScrollExtent - position.pixels;
    for (var i = 0; i < 5; i++) {
      await two.moveBy(const Offset(0, 1));
      await one.moveBy(const Offset(0, 25));
      await tester.pump();
    }
    expect(selection.selection, isNull);
    await one.up();
    await two.up();
    await tester.pumpAndSettle();
    expect(before, 0);
    final now = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    expect(now.maxScrollExtent - now.pixels, lessThan(1));
    // One finger still does.
    await tester.drag(find.byType(TerminalView), const Offset(0, 200));
    await tester.pumpAndSettle();
    expect(now.maxScrollExtent - now.pixels, greaterThan(50));
  }, variant: android);

  testWidgets('a drag ends when its text is gone, and the next one works', (
    tester,
  ) async {
    await show(tester);
    terminal.write('one two three');
    await tester.pumpAndSettle();
    await tester.longPressAt(at(tester, 5, 0));
    await tester.pumpAndSettle();
    final end = find.byKey(const ValueKey('terminal-select-end'));
    final gesture = await tester.startGesture(tester.getCenter(end));
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    terminal.write('\x1b[?1049h\x1b[Hfour five six');
    expect(selection.selection, isNull);
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    expect(end, findsNothing);
    await gesture.up();
    await tester.pumpAndSettle();
    await tester.longPressAt(at(tester, 6, 0));
    await tester.pumpAndSettle();
    expect(terminal.buffer.getText(selection.selection), 'five');
    final next = await tester.startGesture(tester.getCenter(end));
    await next.moveBy(const Offset(400, 0));
    await tester.pump();
    await next.up();
    await tester.pumpAndSettle();
    expect(terminal.buffer.getText(selection.selection).trim(), 'five six');
  }, variant: android);

  testWidgets('two fingers held still neither click nor select', (
    tester,
  ) async {
    await show(tester);
    terminal.write('word\x1b[?1000h\x1b[?1006h');
    await tester.pumpAndSettle();
    final spot = at(tester, 1, 0);
    final one = await tester.startGesture(spot);
    final two = await tester.startGesture(
      spot + const Offset(200, 200),
      pointer: 9,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(selection.selection, isNull);
    await one.up();
    await two.up();
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    expect(find.text('Select all'), findsNothing);
  }, variant: android);
}
