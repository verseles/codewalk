import 'package:codewalk/features/sessions/session_attachment_strip.dart';
import 'package:codewalk/features/sessions/session_live_scroll.dart';
import 'package:codewalk/features/sessions/session_live_timeline.dart';
import 'package:codewalk/features/sessions/session_timeline_tile.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

// #674: a long prompt folds.

ItemMeta _meta(String id) => ItemMeta(
  id: ItemId(id),
  generation: 'g',
  status: const OpenValue.known(ItemStatus.completed),
  source: SourceProvenance(
    harness: const HarnessRef(HostId('h'), HarnessInstanceId('fake')),
    version: '1',
    nativeType: 'fake',
  ),
);

UserInput _prompt(
  String text, {
  String id = 'u',
  bool confirmed = true,
  List<AttachmentRef> attachments = const [],
}) => UserInput(
  meta: _meta(id),
  text: text,
  delivery: OpenValue.known(
    confirmed ? DeliveryState.delivered : DeliveryState.queued,
  ),
  confirmed: confirmed,
  attachments: attachments,
);

AssistantText _answer(int i, {bool done = true, int words = 1}) =>
    AssistantText(
      meta: _meta('a$i'),
      text: 'answer $i${' word' * words}',
      complete: done,
    );

/// [count] drawn lines, in one code-free paragraph with hard breaks.
String _lines(int count) =>
    [for (var i = 1; i <= count; i++) 'line $i'].join('  \n');

final _button = find.byKey(const ValueKey('prompt-fold'));
Finder _bubble([String id = 'u']) => find.byKey(ValueKey('message-bubble-$id'));

const _line = 24.0;

Future<void> _show(
  WidgetTester tester,
  UserInput item, {
  Size size = const Size(390, 844),
  double textScale = 1,
  Locale locale = const Locale('en'),
  bool highlighted = false,
  void Function(String, String, String?)? onTapLink,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: V2Localizations.localizationsDelegates,
      supportedLocales: V2Localizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: Column(
            children: [
              const SizedBox(height: 80),
              SessionTimelineTile(
                item: item,
                highlighted: highlighted,
                onTapLink: onTapLink,
              ),
              const SizedBox(height: 900),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// What the app copies from now on.
List<String> _copies(WidgetTester tester) {
  final copied = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      copied.add((call.arguments as Map)['text'] as String);
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return copied;
}

void main() {
  testWidgets('more than 12 drawn lines show 8 and a button', (tester) async {
    await _show(tester, _prompt(_lines(12)));
    expect(_button, findsNothing);
    final twelve = tester.getSize(_bubble()).height;
    await _show(tester, _prompt(_lines(13), id: 'long'));
    expect(find.text('Show more'), findsOneWidget);
    final folded = tester.getSize(_bubble('long')).height;
    expect(folded, moreOrLessEquals(twelve - 4 * _line + 48, epsilon: 1));
    final at = tester.getTopLeft(find.textContaining('line 1')).dy;
    await tester.tap(_button);
    await tester.pumpAndSettle();
    expect(find.text('Show less'), findsOneWidget);
    expect(
      tester.getSize(_bubble('long')).height,
      moreOrLessEquals(twelve + _line + 48, epsilon: 1),
    );
    expect(tester.getTopLeft(find.textContaining('line 1')).dy, at);
    await tester.tap(_button);
    await tester.pumpAndSettle();
    expect(tester.getSize(_bubble('long')).height, folded);
  });

  testWidgets('lines count as drawn, not as written', (tester) async {
    // One written line that wraps far past 12.
    await _show(tester, _prompt('word ' * 300));
    expect(_button, findsOneWidget);
    // Forty written lines the Markdown joins into a few.
    await _show(tester, _prompt(List.filled(40, 'a').join('\n'), id: 'joined'));
    expect(_button, findsNothing);
  });

  testWidgets('attachments stay whole above the text', (tester) async {
    await _show(
      tester,
      _prompt(
        _lines(30),
        attachments: [
          AttachmentRef(
            id: 'f',
            mimeType: 'text/plain',
            name: 'a.txt',
            kind: const OpenValue.known(AttachmentKind.file),
            content: OutputRef(
              id: 'inline:f',
              mimeType: 'text/plain',
              sizeBytes: 3,
            ),
          ),
        ],
      ),
    );
    final strip = tester.getRect(find.byType(SessionAttachmentStrip));
    expect(strip.height, greaterThan(0));
    expect(
      tester.getTopLeft(find.textContaining('line 1')).dy,
      greaterThanOrEqualTo(strip.bottom),
    );
  });

  testWidgets('the words open the bar, the button does not', (tester) async {
    await _show(tester, _prompt(_lines(30)));
    final copy = find.byKey(const ValueKey('message-action-copy'));
    await tester.tap(_button);
    await tester.pumpAndSettle();
    expect(copy, findsNothing);
    await tester.tapAt(
      tester.getTopLeft(find.textContaining('line 1')) + const Offset(10, 10),
    );
    await tester.pumpAndSettle();
    expect(copy, findsOneWidget);
    await tester.pump(kDoubleTapTimeout);
    // Copies the whole text, folded again or not.
    final copied = _copies(tester);
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(copied, [_lines(30)]);
  });

  testWidgets('what is folded takes no tap and no Tab stop', (tester) async {
    final opened = <String>[];
    await _show(
      tester,
      _prompt('${_lines(12)}\n\n[hidden](https://example.com)\n\n${_lines(9)}'),
      onTapLink: (_, href, _) => opened.add(href),
    );
    final link = find.textContaining('hidden');
    expect(
      tester.getTopLeft(link).dy,
      greaterThan(tester.getBottomLeft(_bubble()).dy),
    );
    expect(link.hitTestable(), findsNothing);
    await tester.tapAt(tester.getCenter(link));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    await tester.tap(_button);
    await tester.pumpAndSettle();
    await tester.tapOnText(find.textRange.ofSubstring('hidden'));
    await tester.pumpAndSettle();
    expect(opened, ['https://example.com']);
  });

  testWidgets('the button works by keyboard and says its state', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _show(tester, _prompt(_lines(30)));
    expect(
      tester.getSemantics(_button),
      isSemantics(
        label: 'Show more',
        isButton: true,
        hasExpandedState: true,
        isExpanded: false,
        hasTapAction: true,
      ),
    );
    final node = Focus.of(tester.element(find.text('Show more')));
    for (var i = 0; i < 10 && !node.hasPrimaryFocus; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(node.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(node.hasPrimaryFocus, isTrue);
    expect(
      tester.getSemantics(_button),
      isSemantics(label: 'Show less', hasExpandedState: true, isExpanded: true),
    );
    semantics.dispose();
  });

  testWidgets('selecting everything takes the whole text, not the label', (
    tester,
  ) async {
    final copied = _copies(tester);
    await _show(tester, _prompt(_lines(30)));
    tester
        .state<SelectableRegionState>(find.byType(SelectableRegion))
        .selectAll(SelectionChangedCause.keyboard);
    await tester.pumpAndSettle();
    Actions.invoke(
      tester.element(find.textContaining('line 1')),
      CopySelectionTextIntent.copy,
    );
    await tester.pumpAndSettle();
    expect(copied.single, contains('line 30'));
    expect(copied.single, isNot(contains('Show more')));
  });

  testWidgets('outside the live timeline it folds in place too', (
    tester,
  ) async {
    await _show(tester, _prompt(_lines(80)));
    final first = find.textContaining('line 1');
    final at = tester.getTopLeft(first).dy;
    await tester.tap(_button);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(first).dy, at);
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -1800),
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(first).dy, lessThan(0));
    final button = tester.getCenter(_button).dy;
    await tester.tap(_button);
    await tester.pump();
    expect(tester.getCenter(_button).dy, moreOrLessEquals(button));
    await tester.pumpAndSettle();
    expect(find.text('Show more'), findsOneWidget);
    expect(tester.getCenter(_button).dy, moreOrLessEquals(button));
  });

  testWidgets('a text over 64,000 characters opens to its first lines', (
    tester,
  ) async {
    await _show(tester, _prompt('word ' * 13000));
    expect(_button, findsOneWidget);
    await tester.tap(_button);
    await tester.pumpAndSettle();
    expect(tester.getSize(_bubble()).height, lessThan(800));
    expect(find.textContaining('truncated'), findsWidgets);
  });

  testWidgets('fits narrow, right-to-left and doubled text', (tester) async {
    for (final (locale, scale) in [
      (const Locale('en'), 1.0),
      (const Locale('ar'), 1.0),
      (const Locale('de'), 2.0),
    ]) {
      await _show(
        tester,
        _prompt(List.filled(13, 'a').join('  \n')),
        size: const Size(360, 700),
        locale: locale,
        textScale: scale,
      );
      expect(tester.takeException(), isNull);
      final button = tester.getRect(_button);
      final bubble = tester.getRect(_bubble());
      expect(bubble.contains(button.center), isTrue, reason: '$locale');
      expect(button.width, greaterThan(80), reason: '$locale');
      // On the side the text starts.
      final text = tester.getRect(find.textContaining('a').first);
      if (locale.languageCode == 'ar') {
        expect(bubble.right - text.right, lessThan(40));
        expect(bubble.right - button.right, lessThan(40));
      } else {
        expect(text.left - bubble.left, lessThan(40));
      }
    }
  });

  group('in the live timeline', () {
    late SessionLiveScroll scroll;
    final items = ValueNotifier<List<TimelineItem>>(const []);
    var waiting = const <UserInput>[];

    Future<void> show(
      WidgetTester tester,
      List<TimelineItem> next, {
      bool settled = false,
    }) async {
      items.value = next;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: items,
              builder: (context, items, _) => SessionLiveTimeline(
                items: items,
                waiting: waiting,
                headerBuilder: (_) => const SizedBox(height: 8),
                scroll: scroll,
                settled: settled,
              ),
            ),
          ),
        ),
      );
    }

    setUp(() {
      scroll = SessionLiveScroll();
      waiting = const [];
    });

    Future<void> leave(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      scroll.dispose();
    }

    final list = find.byType(CustomScrollView);

    /// Drags until [target] shows, at least [margin] from the list's edges.
    Future<void> reach(
      WidgetTester tester,
      Finder target,
      double by, {
      double margin = 60,
    }) async {
      for (var i = 0; i < 60; i++) {
        if (target.evaluate().isNotEmpty) {
          final y = tester.getCenter(target).dy;
          if (y > margin && y < 844 - margin) return;
        }
        await tester.drag(list, Offset(0, by));
        await tester.pumpAndSettle();
      }
      fail('not reached');
    }

    /// Taps the button and checks, frame by frame, that [held] stays.
    Future<void> toggle(WidgetTester tester, double Function() held) async {
      final at = held();
      await tester.tap(_button);
      for (var frame = 0; frame < 6; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(held(), moreOrLessEquals(at, epsilon: 0.01), reason: '$frame');
      }
      await tester.pumpAndSettle();
      expect(held(), moreOrLessEquals(at, epsilon: 0.01));
    }

    // The long prompt, first in the rows the timeline opened with, or in
    // the older ones read above them.
    for (final older in [false, true]) {
      testWidgets('opens and folds in place, older rows: $older', (
        tester,
      ) async {
        final long = _prompt(_lines(120));
        final after = [for (var i = 0; i < 18; i++) _answer(i, words: 60)];
        if (older) {
          await show(tester, after);
          await tester.pumpAndSettle();
        }
        await show(tester, [
          for (var i = 100; i < 110; i++) _answer(i, words: 60),
          long,
          ...after,
        ]);
        await tester.pumpAndSettle();
        await tester.drag(list, const Offset(0, 300));
        await tester.pumpAndSettle();
        await reach(tester, _button, 150, margin: 250);
        double first() => tester.getTopLeft(find.textContaining('line 1')).dy;
        double button() => tester.getCenter(_button).dy;
        await toggle(tester, first);
        // Open, several screens tall: its end is far below.
        await reach(tester, _button, -400, margin: 250);
        expect(first(), lessThan(0));
        // Kept open while it scrolls out of the rows and back.
        await tester.drag(list, const Offset(0, -2500));
        await tester.pumpAndSettle();
        await reach(tester, _button, 300, margin: 250);
        expect(find.text('Show less'), findsOneWidget);
        await toggle(tester, button);
        expect(find.text('Show more'), findsOneWidget);
        await leave(tester);
      });

      testWidgets('folds in place with its first line in view, older rows: '
          '$older', (tester) async {
        final after = [for (var i = 0; i < 18; i++) _answer(i, words: 60)];
        if (older) {
          await show(tester, after);
          await tester.pumpAndSettle();
        }
        await show(tester, [
          _answer(100, words: 60),
          _prompt(_lines(16)),
          ...after,
        ]);
        await tester.pumpAndSettle();
        await tester.drag(list, const Offset(0, 300));
        await tester.pumpAndSettle();
        await reach(tester, _button, 150, margin: 350);
        double first() => tester.getTopLeft(find.textContaining('line 1')).dy;
        for (var i = 0; i < 4; i++) {
          expect(first(), greaterThan(0));
          await toggle(tester, first);
        }
        await leave(tester);
      });
    }

    testWidgets('opened at the end stops the follow, folded never resumes it', (
      tester,
    ) async {
      final before = [for (var i = 0; i < 12; i++) _answer(i, words: 60)];
      final prompt = _prompt(_lines(60));
      await show(tester, [...before, prompt, _answer(50, done: false)]);
      await tester.pumpAndSettle();
      expect(scroll.following, isTrue);
      double first() => tester.getTopLeft(find.textContaining('line 1')).dy;
      await toggle(tester, first);
      expect(scroll.following, isFalse);
      final at = first();
      // A delta neither moves the reader nor goes unmarked.
      items.value = [...before, prompt, _answer(50, done: false, words: 40)];
      await tester.pumpAndSettle();
      expect(first(), moreOrLessEquals(at, epsilon: 0.01));
      expect(scroll.unreadBelow, isTrue);
      await reach(tester, _button, -200, margin: 150);
      await tester.tap(_button);
      await tester.pumpAndSettle();
      expect(scroll.following, isFalse);
      expect(find.byKey(const ValueKey('live-jump-latest')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('live-jump-latest')));
      await tester.pumpAndSettle();
      expect(scroll.following, isTrue);
      await leave(tester);
    });

    testWidgets('opened with the end still in view keeps the follow', (
      tester,
    ) async {
      await show(tester, [_prompt(_lines(14)), _answer(1)]);
      await tester.pumpAndSettle();
      await tester.tap(_button);
      await tester.pumpAndSettle();
      expect(scroll.following, isTrue);
      await leave(tester);
    });

    testWidgets('a prompt that waits for delivery folds', (tester) async {
      waiting = [_prompt(_lines(30), confirmed: false)];
      await show(tester, [_answer(1)]);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Show more'), findsOneWidget);
      await leave(tester);
    });
  });
}
