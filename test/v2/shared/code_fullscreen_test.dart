import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/rendering/canonical_message_body.dart';
import 'package:codewalk/shared/rendering/render_code_block.dart';
import 'package:codewalk/shared/theme/chat_appearance.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Code and text blocks over the whole app (#749).
void main() {
  final open = find.byKey(const ValueKey('code-fullscreen-open'));
  final page = find.byKey(const ValueKey('code-fullscreen'));
  final wide = 'final value = ${List.filled(60, 'abcdefgh').join(' + ')};';
  final tall = [for (var i = 0; i < 200; i++) 'line $i'].join('\n');

  Future<List<bool>> show(
    WidgetTester tester,
    String source, {
    bool wrap = false,
    Locale locale = const Locale('en'),
  }) async {
    final wraps = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        builder: (_, child) => ChatAppearance(
          mathRendering: true,
          conversationTextScale: 1,
          wrapCode: wrap,
          onWrapCode: wraps.add,
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: CanonicalMessageBody(source: source, complete: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return wraps;
  }

  ScrollPosition position(WidgetTester tester, Axis axis) => tester
      .stateList<ScrollableState>(
        find.descendant(of: page, matching: find.byType(Scrollable)),
      )
      .map((state) => state.position)
      .firstWhere((position) => position.axis == axis);

  testWidgets('every block offers it left of its other buttons', (
    tester,
  ) async {
    await show(tester, '```dart\n$wide\n```\n\n```\nshort\n```');
    expect(open, findsNWidgets(2));
    final buttons = find.descendant(
      of: find.byType(RenderScrollableCodeBlock).first,
      matching: find.byType(IconButton),
    );
    expect(buttons, findsNWidgets(3));
    final left = tester.getCenter(open.first).dx;
    expect(left, lessThan(tester.getCenter(buttons.at(1)).dx));
    expect(left, lessThan(tester.getCenter(buttons.at(2)).dx));
    expect(tester.takeException(), isNull);
  });

  testWidgets('it scrolls both ways, wraps only here and closes', (
    tester,
  ) async {
    final wraps = await show(tester, '```dart\n$wide\n$tall\n```');
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(page, findsOneWidget);
    expect(find.descendant(of: page, matching: find.text('dart')), findsOne);
    expect(position(tester, Axis.vertical).maxScrollExtent, greaterThan(0));
    expect(position(tester, Axis.horizontal).maxScrollExtent, greaterThan(0));
    await tester.drag(page, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(position(tester, Axis.vertical).pixels, greaterThan(0));
    await tester.drag(page, const Offset(-200, 0));
    await tester.pumpAndSettle();
    expect(position(tester, Axis.horizontal).pixels, greaterThan(0));
    await tester.tap(find.byKey(const ValueKey('code-fullscreen-wrap')));
    await tester.pumpAndSettle();
    expect(position(tester, Axis.horizontal).maxScrollExtent, 0);
    expect(wraps, isEmpty);
    await tester.tap(find.byKey(const ValueKey('code-fullscreen-exit')));
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('it starts wrapped where the blocks are, Esc closes it', (
    tester,
  ) async {
    await show(tester, '```\n$wide\n```', wrap: true);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(position(tester, Axis.horizontal).maxScrollExtent, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(page, findsNothing);
  });

  testWidgets('the arrow keys scroll it', (tester) async {
    await show(tester, '```\n$wide\n$tall\n```');
    await tester.tap(open);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final line = position(tester, Axis.vertical).pixels;
    expect(line, greaterThan(0));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(position(tester, Axis.horizontal).pixels, greaterThan(0));
    expect(position(tester, Axis.vertical).pixels, greaterThan(line));
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('copy gives the exact text, also after the block is gone', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await show(tester, '```dart\nfinal x = 1;\n```');
    await tester.tap(open);
    await tester.pumpAndSettle();
    await show(tester, 'No code any more');
    expect(page, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('code-fullscreen-copy')));
    await tester.pumpAndSettle();
    expect(copied, 'final x = 1;\n');
    expect(tester.takeException(), isNull);
  });

  testWidgets('it reads left to right on a small Arabic phone', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await show(tester, '```\n$wide\n```', locale: const Locale('ar'));
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(
      position(tester, Axis.horizontal).axisDirection,
      AxisDirection.right,
    );
    expect(tester.takeException(), isNull);
  });
}
