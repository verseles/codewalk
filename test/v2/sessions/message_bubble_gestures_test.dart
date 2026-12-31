import 'package:codewalk/features/sessions/message_action_bar.dart';
import 'package:codewalk/features/sessions/session_message_turn.dart';
import 'package:codewalk/features/sessions/session_quote.dart';
import 'package:codewalk/features/sessions/session_timeline_tile.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

// #539: a message's always selectable text and its action bar.

ItemMeta _meta(String id, {DateTime? writtenAt}) => ItemMeta(
  id: ItemId('test/$id'),
  generation: 'test',
  writtenAt: writtenAt,
  status: const OpenValue.known(ItemStatus.completed),
  source: SourceProvenance(
    harness: const HarnessRef(HostId('h'), HarnessInstanceId('test')),
    version: '2.0.22',
    nativeType: 'test',
  ),
);

UserInput _user(String text, {DateTime? at}) => UserInput(
  meta: _meta('u'),
  text: text,
  createdAt: at,
  delivery: const OpenValue.known(DeliveryState.delivered),
);

AssistantText _agent(String text) =>
    AssistantText(meta: _meta('a'), text: text, complete: true);

/// Pumps [tiles] and records what reaches the clipboard.
Future<List<String>> _pump(WidgetTester tester, List<Widget> tiles) async {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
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
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: V2Localizations.localizationsDelegates,
      supportedLocales: V2Localizations.supportedLocales,
      home: Scaffold(
        // The list fills the screen, as the timeline does.
        body: SingleChildScrollView(
          child: Column(children: [...tiles, const SizedBox(height: 600)]),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return copied;
}

Finder get _bar => find.byKey(const ValueKey('message-action-bar'));

/// The icon toolbar a selection opens (#621), and its buttons.
Finder get _selectionToolbar =>
    find.byKey(const ValueKey('timeline-selection-toolbar'));
Finder get _quote => find.byKey(const ValueKey('timeline-selection-quote'));
Finder get _quoteSpeaking =>
    find.byKey(const ValueKey('timeline-selection-quote-speaking'));

/// The list's bounds the bar is clipped to.
Rect _clip(WidgetTester tester) => tester.getRect(
  find.ancestor(of: _bar, matching: find.byType(ClipRect)).first,
);

Finder _action(MessageActionId id) =>
    find.byKey(ValueKey('message-action-${id.name}'));

MessageAction _undo(void Function() run) => MessageAction(
  id: MessageActionId.undo,
  label: 'Undo this turn',
  icon: Icons.undo,
  onSelected: (_) => run(),
);

BoxBorder? _messageOutline(WidgetTester tester) {
  final box = tester.widget<DecoratedBox>(
    find
        .descendant(
          of: find.byKey(const ValueKey('message-row-test/a')),
          matching: find.byType(DecoratedBox),
        )
        .first,
  );
  return box.decoration is BoxDecoration
      ? (box.decoration as BoxDecoration).border
      : null;
}

void main() {
  testWidgets('a tap on the text opens the bar, whose copy copies all', (
    tester,
  ) async {
    final copied = await _pump(tester, [
      SessionTimelineTile(item: _user('please **fix** it')),
      SessionTimelineTile(item: _agent('# Done\n\nAll **good**.')),
    ]);
    expect(_bar, findsNothing);
    await tester.tap(find.textContaining('All'));
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);
    await tester.pump(kDoubleTapTimeout);
    await tester.tap(_action(MessageActionId.copy));
    await tester.pumpAndSettle();
    expect(copied, ['# Done\n\nAll **good**.']);
    expect(find.text('Copied to clipboard'), findsOneWidget);
    expect(_bar, findsNothing);
  });

  testWidgets('a tap beside the bubble opens its bar; a tap outside closes', (
    tester,
  ) async {
    await _pump(tester, [
      SessionTimelineTile(item: _user('hi')),
      const SizedBox(height: 200),
    ]);
    final bubble = tester.getRect(find.textContaining('hi'));
    // Left of the user's bubble, in its row.
    await tester.tapAt(Offset(20, bubble.center.dy));
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);
    await tester.tapAt(const Offset(20, 400));
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);
  });

  testWidgets('the bar comes with the time of its message, which gives way to '
      'the name of a button', (tester) async {
    final time = find.byKey(const ValueKey('message-action-time'));
    final now = DateTime.now();
    await _pump(tester, [
      const SizedBox(height: 120),
      SessionTimelineTile(
        item: _user('today', at: DateTime(now.year, now.month, now.day, 9, 5)),
      ),
      const SizedBox(height: 120),
      SessionTimelineTile(item: _user('long ago', at: DateTime(2020, 3, 4, 9))),
      const SizedBox(height: 120),
      SessionTimelineTile(item: _agent('who knows')),
    ]);
    String shown() => tester
        .widget<Text>(find.descendant(of: time, matching: find.byType(Text)))
        .data!;
    expect(time, findsNothing);
    await tester.tap(find.text('today'));
    await tester.pumpAndSettle();
    expect(shown(), '9:05 AM');
    expect(tester.getRect(time).bottom, lessThan(tester.getRect(_bar).top));
    await tester.pump(kDoubleTapTimeout);
    await tester.longPress(_action(MessageActionId.copy));
    await tester.pump();
    expect(time, findsNothing);
    expect(find.byKey(const ValueKey('message-action-hint')), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(shown(), '9:05 AM');

    await tester.tap(find.text('long ago'));
    await tester.pumpAndSettle();
    expect(shown(), allOf(contains('2020'), endsWith('9:00 AM')));
    await tester.tap(find.text('who knows'));
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);
    expect(time, findsNothing);
  });

  testWidgets('an answer has its time wherever its harness tells it, also '
      'below another part of its message', (tester) async {
    final now = DateTime.now();
    DateTime today(int minute) =>
        DateTime(now.year, now.month, now.day, 9, minute);
    await _pump(tester, [
      const SizedBox(height: 120),
      SessionTimelineTile(
        item: AssistantText(
          meta: _meta('later').withMessage(
            MessageContext(message: MessageRef('m'), created: today(6)),
          ),
          text: 'after a tool',
          complete: true,
        ),
      ),
      const SizedBox(height: 120),
      SessionTimelineTile(
        item: AssistantText(
          meta: _meta('own', writtenAt: today(7)),
          text: 'on its own',
          complete: true,
        ),
      ),
      const SizedBox(height: 120),
      // Its message is the whole turn, which began earlier.
      SessionTimelineTile(
        item: AssistantText(
          meta: _meta('turn', writtenAt: today(8)).withMessage(
            MessageContext(message: MessageRef('t'), created: today(1)),
          ),
          text: 'at the end of a turn',
          complete: true,
        ),
      ),
    ]);
    for (final (text, time) in [
      ('after a tool', '9:06 AM'),
      ('on its own', '9:07 AM'),
      ('at the end of a turn', '9:08 AM'),
    ]) {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('message-action-time')),
          matching: find.text(time),
        ),
        findsOneWidget,
      );
      // Only on the bar: neither row opens a message.
      expect(find.text(time), findsOneWidget);
    }
  });

  testWidgets('one bar at a time', (tester) async {
    await _pump(tester, [
      SessionTimelineTile(item: _user('first one')),
      const SizedBox(height: 80),
      SessionTimelineTile(item: _agent('second one')),
    ]);
    await tester.tap(find.text('first one'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('second one'));
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);
  });

  testWidgets('a long press on words selects them, not the bar', (
    tester,
  ) async {
    await _pump(tester, [
      SessionTimelineTile(item: _agent('select these words please')),
    ]);
    expect(
      find.ancestor(
        of: find.text('select these words please'),
        matching: find.byType(SelectionArea),
      ),
      findsOneWidget,
    );
    await tester.longPress(find.text('select these words please'));
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);
    expect(_selectionToolbar, findsOneWidget);
  });

  testWidgets('a long press on a clean area opens the bar', (tester) async {
    await _pump(tester, [SessionTimelineTile(item: _user('my prompt'))]);
    final card = tester.getRect(find.byType(Card));
    // The bubble's padding, below the text.
    await tester.longPressAt(Offset(card.right - 6, card.bottom - 4));
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);
    expect(_selectionToolbar, findsNothing);
  });

  testWidgets('a double tap selects a word and copies nothing', (tester) async {
    final copied = await _pump(tester, [
      SessionTimelineTile(item: _agent('two words')),
    ]);
    await tester.tap(find.text('two words'));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.text('two words'));
    await tester.pumpAndSettle();
    expect(copied, isEmpty);
    expect(_bar, findsNothing);
  });

  testWidgets('a secondary click beside the message opens the bar', (
    tester,
  ) async {
    await _pump(tester, [SessionTimelineTile(item: _user('hi'))]);
    final bubble = tester.getRect(find.textContaining('hi'));
    await tester.tapAt(Offset(20, bubble.center.dy), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);
  });

  testWidgets('the Menu key opens the bar on its first button; Escape '
      'closes it', (tester) async {
    await _pump(tester, [SessionTimelineTile(item: _agent('the answer'))]);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);
    final copy = tester.widget<IconButton>(
      find.descendant(
        of: _action(MessageActionId.copy),
        matching: find.byType(IconButton),
      ),
    );
    expect(copy.focusNode?.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);
  });

  testWidgets(
    'pointer focus has no outline; keyboard focus and shortcuts stay',
    (tester) async {
      await _pump(tester, [SessionTimelineTile(item: _agent('the answer'))]);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(_messageOutline(tester), isNotNull);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      final at = tester.getCenter(find.text('the answer'));
      await mouse.addPointer(location: at);
      await tester.pump();
      await mouse.down(at);
      await tester.pump();
      await mouse.up();
      await tester.pumpAndSettle();
      expect(_messageOutline(tester), isNull);
      expect(_bar, findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_bar, findsNothing);
      expect(_messageOutline(tester), isNotNull);
    },
  );

  testWidgets('Quote uses the selected visible text', (tester) async {
    final quoted = <String>[];
    await _pump(tester, [
      SessionTimelineTile(item: _agent('answer'), onQuote: quoted.add),
    ]);
    await tester.longPress(find.text('answer'));
    await tester.pumpAndSettle();
    expect(_quote, findsOneWidget);
    await tester.tap(_quote);
    await tester.pumpAndSettle();
    expect(quoted, ['answer']);
    expect(_selectionToolbar, findsNothing);
  });

  testWidgets('the selection toolbar is icons: Copy, then the quotes (#621)', (
    tester,
  ) async {
    final quoted = <String>[];
    final spoken = <String>[];
    await _pump(tester, [
      QuoteSpeaking(
        onQuote: spoken.add,
        child: SessionTimelineTile(item: _agent('answer'), onQuote: quoted.add),
      ),
    ]);
    await tester.longPress(find.text('answer'));
    await tester.pumpAndSettle();
    expect(_selectionToolbar, findsOneWidget);
    expect(find.byKey(const ValueKey('timeline-selection-copy')), findsOne);
    expect(_quote, findsOneWidget);
    // No Select all: Copy all text already copies the whole message.
    expect(find.text('Select all'), findsNothing);
    expect(
      find.descendant(
        of: _selectionToolbar,
        matching: find.byType(VerticalDivider),
      ),
      findsOneWidget,
    );
    await tester.tap(_quoteSpeaking);
    await tester.pumpAndSettle();
    expect(spoken, ['answer']);
    expect(quoted, isEmpty);
    expect(_selectionToolbar, findsNothing);
  });

  testWidgets('without dictation or a composer the toolbar is smaller (#621)', (
    tester,
  ) async {
    await _pump(tester, [
      SessionTimelineTile(item: _agent('quote me'), onQuote: (_) {}),
      const SizedBox(height: 40),
      SessionTimelineTile(item: _agent('copy me')),
    ]);
    await tester.longPress(find.text('quote me'));
    await tester.pumpAndSettle();
    expect(_quote, findsOneWidget);
    expect(_quoteSpeaking, findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    await tester.longPress(find.text('copy me'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('timeline-selection-copy')), findsOne);
    expect(_quote, findsNothing);
    expect(
      find.descendant(
        of: _selectionToolbar,
        matching: find.byType(VerticalDivider),
      ),
      findsNothing,
    );
  });

  testWidgets('a mouse selection opens the toolbar by itself (#621)', (
    tester,
  ) async {
    final copied = await _pump(tester, [
      SessionTimelineTile(
        item: _agent('drag over these words'),
        onQuote: (_) {},
      ),
    ]);
    final words = find.text('drag over these words');
    final mouse = await tester.startGesture(
      tester.getTopLeft(words) + const Offset(2, 6),
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(mouse.removePointer);
    await tester.pump();
    await mouse.moveTo(tester.getTopRight(words) + const Offset(-2, 6));
    await tester.pump();
    expect(_selectionToolbar, findsNothing);
    await mouse.up();
    await tester.pumpAndSettle();
    expect(_selectionToolbar, findsOneWidget);
    expect(_quote, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('timeline-selection-copy')));
    await tester.pumpAndSettle();
    expect(copied.single, contains('these words'));
    expect(_selectionToolbar, findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    'a right click without a selection shows no toolbar to copy nothing',
    (tester) async {
      final copied = await _pump(tester, [
        SessionTimelineTile(item: _agent('no selection here'), onQuote: (_) {}),
      ]);
      final mouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      addTearDown(mouse.removePointer);
      await mouse.down(tester.getCenter(find.text('no selection here')));
      await tester.pump();
      await mouse.up();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('timeline-selection-copy')),
        findsNothing,
      );
      expect(copied, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'a mouse toolbar leaves when the keyboard changes the selection',
    (tester) async {
      await _pump(tester, [
        SessionTimelineTile(
          item: _agent('drag over these words'),
          onQuote: (_) {},
        ),
      ]);
      final words = find.text('drag over these words');
      final mouse = await tester.startGesture(
        tester.getTopLeft(words) + const Offset(2, 6),
        kind: PointerDeviceKind.mouse,
      );
      addTearDown(mouse.removePointer);
      await tester.pump();
      await mouse.moveTo(tester.getCenter(words));
      await tester.pump();
      await mouse.up();
      await tester.pumpAndSettle();
      expect(_selectionToolbar, findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      // It would offer the old text; the next mouse selection opens it again.
      expect(_selectionToolbar, findsNothing);
      // Escape takes a reopened one away.
      final again = await tester.startGesture(
        tester.getTopLeft(words) + const Offset(2, 6),
        kind: PointerDeviceKind.mouse,
      );
      addTearDown(again.removePointer);
      await tester.pump();
      await again.moveTo(tester.getCenter(words));
      await tester.pump();
      await again.up();
      await tester.pumpAndSettle();
      expect(_selectionToolbar, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_selectionToolbar, findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'tapping beside a bubble does not steal focus from another field',
    (tester) async {
      final composerFocus = FocusNode();
      addTearDown(composerFocus.dispose);
      await _pump(tester, [
        SessionTimelineTile(item: _user('hi')),
        Focus(
          focusNode: composerFocus,
          child: const SizedBox(width: 40, height: 20),
        ),
      ]);
      composerFocus.requestFocus();
      await tester.pump();
      expect(composerFocus.hasPrimaryFocus, isTrue);

      final bubble = tester.getRect(find.text('hi'));
      await tester.tapAt(Offset(20, bubble.center.dy));
      await tester.pump();
      expect(composerFocus.hasPrimaryFocus, isTrue);
    },
  );

  testWidgets('the mouse shows the bar on rest and hides it after leaving', (
    tester,
  ) async {
    await _pump(tester, [
      SessionTimelineTile(item: _agent('the answer')),
      const SizedBox(height: 300),
    ]);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(700, 500));
    await tester.pump();
    await mouse.moveTo(tester.getCenter(find.text('the answer')));
    await tester.pump(messageBarHoverDelay ~/ 2);
    expect(_bar, findsNothing);
    await tester.pump(messageBarHoverDelay);
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);
    // Crossing to the bar keeps it.
    await mouse.moveTo(tester.getCenter(_bar));
    await tester.pump(messageBarHideDelay * 2);
    expect(_bar, findsOneWidget);
    await mouse.moveTo(const Offset(700, 500));
    await tester.pump(messageBarHideDelay ~/ 2);
    expect(_bar, findsOneWidget);
    await tester.pump(messageBarHideDelay);
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);
  });

  testWidgets('the bar sits on the edge away from the finger, inside the '
      'list', (tester) async {
    await _pump(tester, [
      SessionTimelineTile(item: _agent('at the very top')),
      const SizedBox(height: 120),
      SessionTimelineTile(item: _user('lower down')),
    ]);
    final card = tester.getRect(find.byType(Card));
    // A tap low on the bubble puts the bar on its top edge, at its end.
    await tester.tapAt(Offset(card.right - 6, card.bottom - 3));
    await tester.pumpAndSettle();
    expect(tester.getCenter(_bar).dy, moreOrLessEquals(card.top, epsilon: 1));
    expect(tester.getRect(_bar).right, lessThanOrEqualTo(card.right));
    await tester.tapAt(const Offset(400, 500));
    await tester.pumpAndSettle();
    // A tap high on it puts the bar on its bottom edge.
    await tester.tapAt(Offset(card.right - 6, card.top + 3));
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(_bar).dy,
      moreOrLessEquals(card.bottom, epsilon: 1),
    );
    await tester.tapAt(const Offset(400, 500));
    await tester.pumpAndSettle();
    // At the top of the list, the top edge has no room.
    await tester.tap(find.text('at the very top'));
    await tester.pumpAndSettle();
    final top = tester.getRect(
      find.byKey(const ValueKey('message-bubble-test/a')),
    );
    expect(tester.getRect(_bar).top, greaterThanOrEqualTo(0));
    expect(tester.getCenter(_bar).dy, greaterThan(top.top));
  });

  testWidgets("a double tap's second tap on the bar runs nothing", (
    tester,
  ) async {
    final copied = await _pump(tester, [
      SessionTimelineTile(item: _user('hi')),
    ]);
    final card = tester.getRect(find.byType(Card));
    await tester.tapAt(Offset(card.right - 6, card.bottom - 3));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(_action(MessageActionId.copy), warnIfMissed: false);
    await tester.pump();
    expect(copied, isEmpty);
  });

  testWidgets('Escape on the message closes its bar; elsewhere it keeps '
      'its own use', (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    var elsewhere = 0;
    await _pump(tester, [
      SessionTimelineTile(item: _agent('the answer')),
      CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () => elsewhere++,
        },
        child: Focus(focusNode: focus, child: const SizedBox(height: 10)),
      ),
    ]);
    await tester.tap(find.text('the answer'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);
    await tester.tap(find.text('the answer'));
    await tester.pumpAndSettle();
    focus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(elsewhere, 1);
  });

  testWidgets('a fresh bar lets a double tap through, then takes presses', (
    tester,
  ) async {
    await _pump(tester, [
      SessionTimelineTile(item: _user('the question')),
      SessionTimelineTile(item: _agent('the answer')),
    ]);
    final answer = find.byKey(const ValueKey('message-row-test/a'));
    final question = find.byKey(const ValueKey('message-row-test/u'));
    bool reaches(Offset at, Finder target) {
      final hit = tester.renderObject(target);
      return tester.hitTestOnBinding(at).path.any((e) => e.target == hit);
    }

    // In the lower part of the answer, so the bar sits on its top edge.
    final rect = tester.getRect(answer);
    await tester.tapAt(Offset(rect.left + 40, rect.bottom - 4));
    await tester.pump();
    final bar = tester.getRect(_bar);
    expect(bar.center.dy, moreOrLessEquals(rect.top, epsilon: 1));
    // The half over the answer lets its second tap through to the words.
    final inner = Offset(bar.left + 20, bar.bottom - 6);
    expect(reaches(inner, answer), isTrue);
    expect(reaches(inner, _bar), isFalse);
    // The half past its edge takes the tap, which reaches no other message.
    final outer = Offset(bar.left + 20, bar.top + 6);
    expect(tester.getRect(question).contains(outer), isTrue);
    expect(reaches(outer, question), isFalse);
    await tester.pump(kDoubleTapTimeout);
    expect(reaches(inner, _bar), isTrue);
    expect(reaches(outer, _bar), isTrue);
  });

  testWidgets('the bar goes when the list moves its edge out of view', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            controller: controller,
            child: Column(
              children: [
                const SizedBox(height: 200),
                SessionTimelineTile(item: _agent('the answer')),
                const SizedBox(height: 1200),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('the answer'));
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);
    // As the list follows a growing answer: no scroll gesture.
    controller.jumpTo(150);
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);
    controller.jumpTo(400);
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);
  });

  testWidgets('a choice in the menu runs after the list let the message go', (
    tester,
  ) async {
    var forked = 0;
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          body: ListView.builder(
            controller: controller,
            itemCount: 40,
            itemBuilder: (context, index) => index == 0
                ? SessionTimelineTile(
                    item: _user('my prompt'),
                    actions: [
                      MessageAction(
                        id: MessageActionId.fork,
                        label: 'Fork from here',
                        icon: Icons.call_split,
                        overflow: true,
                        onSelected: (_) => forked++,
                      ),
                    ],
                  )
                : const SizedBox(height: 300),
          ),
        ),
      ),
    );
    await tester.tap(find.text('my prompt'));
    await tester.pumpAndSettle();
    await tester.pump(kDoubleTapTimeout);
    await tester.tap(find.byKey(const ValueKey('message-action-more')));
    await tester.pumpAndSettle();
    // As a growing answer carries the list far away: the bar goes, and the
    // list would drop the message.
    controller.jumpTo(5000);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('message-action-bar'), skipOffstage: false),
      findsNothing,
    );
    await tester.tap(find.text('Fork from here'));
    await tester.pumpAndSettle();
    expect(forked, 1);
    // Once the choice is made, the list lets the message go.
    expect(find.text('my prompt', skipOffstage: false), findsNothing);
  });

  testWidgets('a menu closed by a tap outside leaves the bar ready for the '
      'mouse', (tester) async {
    await _pump(tester, [
      SessionTimelineTile(
        item: _agent('the answer'),
        actions: [
          MessageAction(
            id: MessageActionId.fork,
            label: 'Fork from here',
            icon: Icons.call_split,
            overflow: true,
            onSelected: (_) {},
          ),
        ],
      ),
    ]);
    await tester.tap(find.text('the answer'));
    await tester.pumpAndSettle();
    await tester.pump(kDoubleTapTimeout);
    await tester.tap(find.byKey(const ValueKey('message-action-more')));
    await tester.pumpAndSettle();
    // A tap outside closes the menu, a second one the bar.
    await tester.tapAt(const Offset(700, 500));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(700, 500));
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(700, 500));
    await mouse.moveTo(tester.getCenter(find.text('the answer')));
    await tester.pump(messageBarHoverDelay * 2);
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);
  });

  testWidgets('a drag that comes back opens nothing', (tester) async {
    await _pump(tester, [SessionTimelineTile(item: _agent('the answer'))]);
    final start = tester.getCenter(find.text('the answer'));
    final gesture = await tester.startGesture(start);
    await gesture.moveBy(const Offset(0, 40));
    await gesture.moveTo(start + const Offset(1, 0));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);
  });

  testWidgets('the mouse beside the bubble shows nothing', (tester) async {
    await _pump(tester, [SessionTimelineTile(item: _user('hi'))]);
    final bubble = tester.getRect(find.textContaining('hi'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(700, 500));
    await mouse.moveTo(Offset(20, bubble.center.dy));
    await tester.pump(messageBarHoverDelay * 2);
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);
  });

  testWidgets('a dismissed menu lets a mouse bar hide again', (tester) async {
    await _pump(tester, [
      SessionTimelineTile(
        item: _agent('the answer'),
        actions: [
          MessageAction(
            id: MessageActionId.fork,
            label: 'Fork from here',
            icon: Icons.call_split,
            overflow: true,
            onSelected: (_) {},
          ),
        ],
      ),
    ]);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(700, 500));
    await mouse.moveTo(tester.getCenter(find.text('the answer')));
    await tester.pump(messageBarHoverDelay * 2);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('message-action-more')));
    await tester.pumpAndSettle();
    expect(find.text('Fork from here'), findsOneWidget);
    // Escape is the menu's first.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Fork from here'), findsNothing);
    expect(_bar, findsOneWidget);
    await mouse.moveTo(const Offset(700, 500));
    await tester.pump(messageBarHideDelay * 2);
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);
  });

  testWidgets('turn actions show where offered; overflow ones in the menu', (
    tester,
  ) async {
    var undone = 0;
    var forked = 0;
    await _pump(tester, [
      SessionTimelineTile(
        item: _user('my prompt'),
        actions: [
          _undo(() => undone++),
          MessageAction(
            id: MessageActionId.fork,
            label: 'Fork from here',
            icon: Icons.call_split,
            overflow: true,
            onSelected: (_) => forked++,
          ),
        ],
      ),
    ]);
    await tester.tap(find.text('my prompt'));
    await tester.pumpAndSettle();
    await tester.pump(kDoubleTapTimeout);
    final buttons = tester
        .widgetList(
          find.descendant(
            of: _bar,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget.key is ValueKey<String> &&
                  (widget.key! as ValueKey<String>).value.startsWith(
                    'message-action-',
                  ),
            ),
          ),
        )
        .map((button) => (button.key! as ValueKey<String>).value)
        .toList();
    // Copy first, then the turn, then the menu.
    expect(buttons, [
      'message-action-copy',
      'message-action-undo',
      'message-action-more',
    ]);
    await tester.tap(_action(MessageActionId.undo));
    await tester.pumpAndSettle();
    expect(undone, 1);
    expect(_bar, findsNothing);
    await tester.tap(find.text('my prompt'));
    await tester.pumpAndSettle();
    await tester.pump(kDoubleTapTimeout);
    await tester.tap(find.byKey(const ValueKey('message-action-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fork from here'));
    await tester.pumpAndSettle();
    expect(forked, 1);
  });

  testWidgets('a long press on a bar button shows what it does', (
    tester,
  ) async {
    await _pump(tester, [SessionTimelineTile(item: _agent('the answer'))]);
    await tester.tap(find.text('the answer'));
    await tester.pumpAndSettle();
    await tester.pump(kDoubleTapTimeout);
    await tester.longPress(_action(MessageActionId.copy));
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('message-action-hint')),
        matching: find.text('Copy all text'),
      ),
      findsOneWidget,
    );
    // It runs nothing, and the name goes away by itself.
    expect(_bar, findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.byKey(const ValueKey('message-action-hint')), findsNothing);
  });

  testWidgets('near the top of the list, a button is named below the bar', (
    tester,
  ) async {
    await _pump(tester, [
      const SizedBox(height: 30),
      SessionTimelineTile(item: _agent('first line\n\nlast line')),
    ]);
    // Below the middle of the message, so the bar takes its top edge.
    await tester.tap(find.textContaining('last line'));
    await tester.pumpAndSettle();
    await tester.pump(kDoubleTapTimeout);
    await tester.longPress(_action(MessageActionId.copy));
    await tester.pump();
    final hint = tester.getRect(
      find.byKey(const ValueKey('message-action-hint')),
    );
    final bar = tester.getRect(_bar);
    expect(bar.top, lessThan(40));
    expect(hint.top, greaterThan(bar.bottom));
    expect(_clip(tester).expandToInclude(hint), _clip(tester));
    await tester.pump(const Duration(seconds: 2));
  });

  for (final (scale, below) in [(1.0, false), (2.0, true)]) {
    testWidgets('at text size $scale, a button\'s name stays in the list', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  const SizedBox(height: 60),
                  SessionTimelineTile(item: _agent('first line\n\nlast line')),
                  const SizedBox(height: 1200),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('last line'));
      await tester.pumpAndSettle();
      await tester.pump(kDoubleTapTimeout);
      await tester.longPress(_action(MessageActionId.copy));
      await tester.pump();
      final hint = tester.getRect(
        find.byKey(const ValueKey('message-action-hint')),
      );
      final bar = tester.getRect(_bar);
      expect(bar.center.dy, lessThan(80));
      expect(hint.top > bar.bottom, below);
      expect(_clip(tester).expandToInclude(hint), _clip(tester));
      await tester.pump(const Duration(seconds: 2));
    });
  }

  testWidgets('a waiting prompt is selectable but has no bar (#502)', (
    tester,
  ) async {
    // Its fill breathes, so the frames are pumped by hand.
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          body: SessionTimelineTile(
            item: UserInput(
              meta: _meta('w'),
              text: 'on its way',
              delivery: const OpenValue.known(DeliveryState.queued),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('on its way'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(_bar, findsNothing);
    expect(
      find.ancestor(
        of: find.text('on its way'),
        matching: find.byType(SelectionArea),
      ),
      findsOneWidget,
    );
  });

  testWidgets('screen readers get the message actions', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, [
      SessionTimelineTile(item: _user('my prompt'), actions: [_undo(() {})]),
    ]);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('message-row-test/u'))),
      matchesSemantics(
        customActions: const [
          CustomSemanticsAction(label: 'Copy all text'),
          CustomSemanticsAction(label: 'Undo this turn'),
        ],
        isFocusable: true,
        hasFocusAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('a tap on inline code copies only that code', (tester) async {
    final copied = await _pump(tester, [
      SessionTimelineTile(item: _agent('Run `make check` now.')),
    ]);
    // The code flows in its paragraph, one run of text with the words.
    expect(
      find.text('Run make check now.', findRichText: true),
      findsOneWidget,
    );
    await tester.tapOnText(find.textRange.ofSubstring('make check'));
    await tester.pump();
    expect(copied, ['make check']);
    expect(find.text('Copied to clipboard'), findsOneWidget);
  });

  testWidgets('the same code in and out of a link: each keeps its tap', (
    tester,
  ) async {
    final opened = <String>[];
    final copied = await _pump(tester, [
      SessionTimelineTile(
        item: _agent('Run `pkg` or see [`pkg`](https://example.com/pkg).'),
        onTapLink: (text, href, title) => opened.add(href),
      ),
    ]);
    final first = find.textRange.ofSubstring('pkg').first;
    final second = find.textRange.ofSubstring('pkg').last;
    await tester.tapOnText(first);
    await tester.pump(const Duration(seconds: 1));
    expect(copied, ['pkg']);
    await tester.tapOnText(second);
    await tester.pump();
    expect(opened, ['https://example.com/pkg']);
    expect(copied, ['pkg']);
  });

  testWidgets('code in a link keeps opening it after a theme change', (
    tester,
  ) async {
    final opened = <String>[];
    Widget app(Brightness brightness) => MaterialApp(
      theme: ThemeData(brightness: brightness),
      localizationsDelegates: V2Localizations.localizationsDelegates,
      supportedLocales: V2Localizations.supportedLocales,
      home: Scaffold(
        body: SessionTimelineTile(
          item: _agent('See [`pkg`](https://example.com/pkg).'),
          onTapLink: (text, href, title) => opened.add(href),
        ),
      ),
    );
    await tester.pumpWidget(app(Brightness.light));
    await tester.pumpWidget(app(Brightness.dark));
    await tester.pumpAndSettle();
    await tester.tapOnText(find.textRange.ofSubstring('pkg'));
    await tester.pump();
    expect(opened, ['https://example.com/pkg']);
  });

  testWidgets('code in a reference link opens the link', (tester) async {
    final opened = <String>[];
    final copied = await _pump(tester, [
      SessionTimelineTile(
        item: _agent('See [`arr[0]`][doc].\n\n[doc]: https://example.com/a'),
        onTapLink: (text, href, title) => opened.add(href),
      ),
    ]);
    await tester.tapOnText(find.textRange.ofSubstring('arr[0]'));
    await tester.pump();
    expect(opened, ['https://example.com/a']);
    expect(copied, isEmpty);
  });

  testWidgets('inline code inside a link opens the link', (tester) async {
    final opened = <String>[];
    final copied = await _pump(tester, [
      SessionTimelineTile(
        item: _agent('See [`pkg`](https://example.com/pkg).'),
        onTapLink: (text, href, title) => opened.add(href),
      ),
    ]);
    await tester.tapOnText(find.textRange.ofSubstring('pkg'));
    await tester.pump();
    expect(opened, ['https://example.com/pkg']);
    expect(copied, isEmpty);
  });

  testWidgets('links keep opening at once', (tester) async {
    final opened = <String>[];
    await _pump(tester, [
      SessionTimelineTile(
        item: _agent('[docs](https://example.com)'),
        onTapLink: (text, href, title) => opened.add(href),
      ),
    ]);
    await tester.tapOnText(find.textRange.ofSubstring('docs'));
    await tester.pump();
    expect(opened, ['https://example.com']);
  });

  test('each message belongs to the confirmed turn before it', () {
    UserInput turn(
      String id, {
      bool confirmed = true,
      bool automatic = false,
    }) => UserInput(
      meta: _meta(id),
      text: id,
      delivery: const OpenValue.known(DeliveryState.delivered),
      confirmed: confirmed,
      automatic: automatic,
    );
    AssistantText answer(String id) =>
        AssistantText(meta: _meta(id), text: id, complete: true);
    final early = answer('early');
    final u1 = turn('u1');
    final a1 = answer('a1');
    final echo = turn('echo', confirmed: false);
    final u2 = turn('u2');
    final a2 = answer('a2');
    final goal = turn('goal', automatic: true);
    final turns = messageTurns([early, u1, a1, echo, u2, goal, a2]);
    expect(turns[early.id], isNull);
    expect(turns[a1.id]?.owner, u1);
    expect(turns[a1.id]?.latest, isFalse);
    expect(turns[a1.id]?.next, u2);
    // A prompt not confirmed yet starts no turn.
    expect(turns[echo.id]?.owner, u1);
    expect(turns[u2.id]?.owner, u2);
    // Nor does what the harness wrote by itself (#641).
    expect(turns[goal.id]?.owner, u2);
    expect(turns[a2.id]?.owner, u2);
    expect(turns[a2.id]?.latest, isTrue);
    expect(turns[a2.id]?.next, isNull);
  });

  testWidgets('highlighted code is selectable too', (tester) async {
    final copied = await _pump(tester, [
      SessionTimelineTile(
        item: _agent('Run this:\n\n```dart\nfinal answer = 42;\n```'),
      ),
    ]);
    await tester.longPressAt(
      tester.getTopLeft(find.textContaining('answer', findRichText: true)) +
          const Offset(10, 6),
    );
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);
    await tester.tap(find.byKey(const ValueKey('timeline-selection-copy')));
    await tester.pumpAndSettle();
    // The code's own word, not the paragraph's above it.
    expect(copied.single, contains('final'));
  });

  testWidgets('the bar never reaches past the list', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          body: Column(
            children: [
              const SizedBox(height: 100, child: Placeholder()),
              Expanded(
                child: SingleChildScrollView(
                  controller: controller,
                  child: Column(
                    children: [
                      const SizedBox(height: 40),
                      SessionTimelineTile(item: _agent('the answer')),
                      const SizedBox(height: 1200),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('the answer'));
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);
    // The list moves the message under the header, its anchor still in it.
    controller.jumpTo(30);
    await tester.pump();
    final clip = tester.getRect(
      find.ancestor(of: _bar, matching: find.byType(ClipRect)).first,
    );
    expect(clip.top, 100);
  });

  testWidgets('with compact density, a fresh bar takes taps past the edge', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        // As on desktop: compact, with no padded tap targets.
        theme: ThemeData(
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                const SizedBox(height: 100),
                SessionTimelineTile(item: _agent('first line\n\nlast line')),
                SessionTimelineTile(item: _user('the next one')),
                const SizedBox(height: 1200),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final next = find.byKey(const ValueKey('message-row-test/u'));
    // Above the middle of the answer, so the bar takes its bottom edge.
    await tester.tap(find.textContaining('first line'));
    await tester.pump();
    final bar = tester.getRect(_bar);
    expect(bar.height, lessThan(48));
    // Just past the answer's edge, in the next message's row.
    final outer = Offset(bar.left + 20, bar.center.dy + 2);
    expect(tester.getRect(next).contains(outer), isTrue);
    final hit = tester.renderObject(next);
    expect(
      tester.hitTestOnBinding(outer).path.any((e) => e.target == hit),
      isFalse,
    );
    await tester.pump(kDoubleTapTimeout);
  });

  testWidgets('the bar keeps to the list as a side panel opens', (
    tester,
  ) async {
    final panel = ValueNotifier<double>(0);
    addTearDown(panel.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          body: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      const SizedBox(height: 40),
                      SessionTimelineTile(item: _agent('the answer')),
                      const SizedBox(height: 1200),
                    ],
                  ),
                ),
              ),
              ValueListenableBuilder(
                valueListenable: panel,
                builder: (context, width, _) => SizedBox(width: width),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('the answer'));
    await tester.pumpAndSettle();
    expect(_clip(tester).right, 800);
    panel.value = 300;
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);
    expect(_clip(tester).right, 500);
  });

  testWidgets('the bar keeps to the list as the list changes size', (
    tester,
  ) async {
    final composer = ValueNotifier<double>(100);
    addTearDown(composer.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          body: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      const SizedBox(height: 40),
                      SessionTimelineTile(item: _agent('the answer')),
                      const SizedBox(height: 1200),
                    ],
                  ),
                ),
              ),
              ValueListenableBuilder(
                valueListenable: composer,
                builder: (context, height, _) => SizedBox(height: height),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('the answer'));
    await tester.pumpAndSettle();
    Rect clip() => tester.getRect(
      find.ancestor(of: _bar, matching: find.byType(ClipRect)).first,
    );
    expect(clip().bottom, 500);
    // The composer grows, as with a longer prompt.
    composer.value = 250;
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);
    expect(clip().bottom, 350);
  });
}
