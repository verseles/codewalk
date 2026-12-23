import 'dart:async';

import 'package:codewalk/features/sessions/message_action_bar.dart';
import 'package:codewalk/features/sessions/session_live_scroll.dart';
import 'package:codewalk/features/sessions/session_live_timeline.dart';
import 'package:codewalk/features/sessions/session_timeline_tile.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/theme/chat_appearance.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';

// Only the widget's public interface is used here, so the measurements also
// run on a tree without the unload.

ItemMeta _meta(String id, {bool done = true, MessageContext? message}) =>
    ItemMeta(
      id: ItemId(id),
      generation: 'g',
      status: OpenValue.known(
        done ? ItemStatus.completed : ItemStatus.streaming,
      ),
      source: SourceProvenance(
        harness: const HarnessRef(HostId('h'), HarnessInstanceId('fake')),
        version: '1',
        nativeType: 'fake',
      ),
      message: message,
    );

UserInput _prompt(int i) => UserInput(
  meta: _meta('u$i'),
  text: 'prompt $i',
  delivery: const OpenValue.known(DeliveryState.delivered),
  confirmed: true,
);

ToolCall _tool(String id, {bool done = true}) => ToolCall(
  meta: _meta(id, done: done),
  kind: const OpenValue.known(ToolKind.read),
  rawName: 'read',
  input: CanonicalValue({'path': 'lib/$id.dart'}),
);

/// An answer whose height differs from its neighbors', like a real one, so a
/// place cannot hold by luck.
AssistantText _answer(
  int i, {
  String? text,
  bool done = true,
  MessageContext? message,
}) => AssistantText(
  meta: _meta('a$i', done: done, message: message),
  text: text ?? 'answer $i${' word' * (i % 5 * 9)}',
  complete: done,
);

List<TimelineItem> _answers(int count, {int from = 0}) => [
  for (var i = from; i < from + count; i++) _answer(i),
];

/// [turns] turns of five items: a prompt, reasoning, two calls, an answer.
List<TimelineItem> _turns(int turns) => [
  for (var i = 0; i < turns; i++) ...[
    _prompt(i),
    Reasoning(meta: _meta('r$i'), text: 'thinking $i', complete: true),
    _tool('t$i-0'),
    _tool('t$i-1'),
    _answer(i),
  ],
];

final class _Timeline {
  _Timeline(this.tester);

  final WidgetTester tester;
  final scroll = SessionLiveScroll();
  final _items = ValueNotifier<List<TimelineItem>>(const []);
  List<TimelineItem> get items => _items.value;
  bool settled = false;
  Size size = const Size(390, 844);
  ScrollPhysics physics = const ClampingScrollPhysics();
  bool expandedTools = true;
  bool showTools = true;
  ChatRenderMode mode = ChatRenderMode.live;
  Future<void> Function()? onLoadOlder;
  ItemId? highlight;
  int reveals = 0;
  bool shown = true;
  bool speeds = false;

  /// A focus inside the row of an item, as a text selection holds it.
  (String, FocusNode)? focus;
  final wrapped = <String>{};
  final turns = <String, String?>{};

  /// Rebuilds the timeline for one frame.
  Future<void> show([List<TimelineItem>? next]) async {
    _items.value = next ?? items;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          body: ChatAppearance(
            mathRendering: true,
            conversationTextScale: 1,
            renderMode: mode,
            showReasoning: true,
            showToolCalls: showTools,
            showTokensPerSecond: speeds,
            expandedTools: expandedTools,
            child: ScrollConfiguration(
              behavior: const ScrollBehavior().copyWith(physics: physics),
              child: !shown
                  ? const SizedBox.shrink()
                  : ValueListenableBuilder(
                      valueListenable: _items,
                      builder: (context, items, _) => SessionLiveTimeline(
                        items: items,
                        headerBuilder: (_) =>
                            const SizedBox(key: ValueKey('header'), height: 8),
                        scroll: scroll,
                        settled: settled,
                        onLoadOlder: onLoadOlder,
                        highlight: highlight,
                        reveals: reveals,
                        messageActions: (item, turn) {
                          turns[item.id.value] = turn.owner?.id.value;
                          return [
                            MessageAction(
                              id: MessageActionId.rewind,
                              icon: Icons.undo,
                              label: 'Rewind this',
                              overflow: true,
                              onSelected: (_) {},
                            ),
                          ];
                        },
                        wrapMessage: (item, tile) {
                          wrapped.add(item.id.value);
                          return switch (focus) {
                            (final id, final node) when id == item.id.value =>
                              Focus(focusNode: node, child: tile),
                            _ => tile,
                          };
                        },
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  /// Hands the timeline [next] alone, as a delta does, for one frame.
  Future<void> push(List<TimelineItem> next) async {
    _items.value = next;
    await tester.pump(const Duration(milliseconds: 16));
  }

  Future<void> settle([List<TimelineItem>? next]) async {
    await show(next);
    await tester.pumpAndSettle();
  }

  Finder get list => find.byType(CustomScrollView);

  ScrollPosition get position => scroll.controller.position;

  bool get atEnd => (position.pixels - position.maxScrollExtent).abs() < 0.01;

  /// The rows the two lists of the timeline hold, built or not, with the
  /// leading blocks of the center.
  int get loaded => tester
      .widgetList<SliverList>(
        // The list above the center paints nothing while the end shows.
        find.descendant(
          of: list,
          matching: find.byType(SliverList, skipOffstage: false),
          skipOffstage: false,
        ),
      )
      .fold(0, (sum, list) => sum + list.delegate.estimatedChildCount!);

  /// The rows above the center.
  int get older => tester
      .widgetList<SliverList>(
        find.descendant(
          of: list,
          matching: find.byType(SliverList, skipOffstage: false),
          skipOffstage: false,
        ),
      )
      .first
      .delegate
      .estimatedChildCount!;

  /// Whether the last item's row ends where the list does, with no blank
  /// space under it.
  bool get endsFull {
    final last = visible[items.last.id.value];
    if (last == null) return false;
    final bottom = last.$1 + (last.$2.renderObject! as RenderBox).size.height;
    return (tester.getRect(list).bottom - bottom).abs() < 60;
  }

  /// Where the rows on the screen are, and their elements.
  Map<String, (double, Element)> get visible {
    final view = tester.getRect(list);
    return {
      for (final element in find.byType(SessionTimelineTile).evaluate())
        if (element.renderObject case final RenderBox box
            when box.attached &&
                box.localToGlobal(Offset(0, box.size.height)).dy > view.top &&
                box.localToGlobal(Offset.zero).dy < view.bottom)
          (element.widget as SessionTimelineTile).item.id.value: (
            box.localToGlobal(Offset.zero).dy,
            element,
          ),
    };
  }

  /// Pumps frames until the follow shows the last item, and no further.
  Future<void> landed() async {
    bool shown() {
      for (final tile in find.byType(SessionTimelineTile).evaluate()) {
        if ((tile.widget as SessionTimelineTile).item.id != items.last.id) {
          continue;
        }
        final box = tile.renderObject! as RenderBox;
        return box.localToGlobal(Offset(0, box.size.height)).dy <
            tester.getRect(list).bottom;
      }
      return false;
    }

    for (var frame = 0; frame < 20 && !shown(); frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(shown(), isTrue);
  }

  /// Pumps frames until nothing is left to do, and checks that none of them
  /// moves a row that was on the screen or builds it again.
  Future<void> still({bool elements = true}) async {
    final before = visible;
    expect(before, isNotEmpty);
    var frames = 0;
    do {
      await tester.pump(const Duration(milliseconds: 16));
      final now = visible;
      for (final MapEntry(:key, :value) in before.entries) {
        expect(now, contains(key), reason: 'frame $frames');
        expect(
          now[key]!.$1,
          moreOrLessEquals(value.$1, epsilon: 0.01),
          reason: '$key, frame $frames',
        );
        if (elements) {
          expect(now[key]!.$2, same(value.$2), reason: '$key, frame $frames');
        }
      }
    } while (tester.binding.hasScheduledFrame && ++frames < 60);
  }

  /// Drags the list by [dy] and leaves it still.
  Future<void> drag(double dy) async {
    await tester.drag(list, Offset(0, dy));
    await tester.pumpAndSettle();
  }

  /// The ids the reader sees while scrolling up to the first row.
  Future<Set<String>> scrollToFirst({int most = 400}) async {
    final seen = <String>{...visible.keys};
    for (var i = 0; i < most; i++) {
      final before = position.pixels - position.minScrollExtent;
      await drag(300);
      seen.addAll(visible.keys);
      if (before < 0.5 && position.pixels - position.minScrollExtent < 0.5) {
        break;
      }
    }
    return seen;
  }
}

_Timeline _timeline(WidgetTester tester) {
  final timeline = _Timeline(tester);
  addTearDown(tester.view.reset);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    timeline.scroll.dispose();
  });
  return timeline;
}

void main() {
  group('the work of a long conversation', () {
    testWidgets('does not grow with it', (tester) async {
      for (final turns in [12, 96]) {
        final t = _timeline(tester);
        final items = _turns(turns);
        await t.settle([...items, _prompt(1000), _answer(1000, done: false)]);
        expect(t.loaded, lessThan(80), reason: '${items.length} items');
        await t.settle([
          ...items,
          _prompt(1000),
          _answer(1000, text: 'a longer answer', done: false),
        ]);
        expect(t.loaded, lessThan(80), reason: '${items.length} items');
        expect(t.atEnd, isTrue);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('mounts, comes back and returns to the end with a few rows', (
      tester,
    ) async {
      final t = _timeline(tester);
      await t.settle(_turns(96));
      expect(t.wrapped.length, lessThan(80));
      // Hidden and shown again, as a tab is.
      t
        ..shown = false
        ..wrapped.clear();
      await t.settle();
      t.shown = true;
      await t.settle();
      expect(t.wrapped.length, lessThan(80));
      expect(t.atEnd, isTrue);
      // The way to the first message and back.
      await t.drag(600);
      t.wrapped.clear();
      await tester.tap(find.byKey(const ValueKey('live-jump-first')));
      await tester.pumpAndSettle();
      expect(find.text('prompt 0'), findsOneWidget);
      expect(t.position.pixels, t.position.minScrollExtent);
      expect(t.wrapped.length, lessThan(80));
      t.wrapped.clear();
      await tester.tap(find.byKey(const ValueKey('live-jump-latest')));
      // The very next frame shows the newest content.
      await tester.pump();
      expect(t.atEnd, isTrue);
      expect(t.visible, contains('a95'));
      await tester.pumpAndSettle();
      expect(t.atEnd, isTrue);
      expect(t.wrapped.length, lessThan(80));
    });

    testWidgets('time of fifty deltas and of coming back, printed only', (
      tester,
    ) async {
      // Each size in turn, so the code is as warm for one as for the other.
      for (final turns in [12, 96, 12, 96, 12, 96]) {
        final t = _timeline(tester);
        final items = _turns(turns);
        List<TimelineItem> at(int i) => [
          ...items,
          _prompt(1000),
          _answer(1000, text: 'delta $i', done: false),
        ];
        await t.settle(at(0));
        final times = <int>[];
        for (var i = 1; i <= 50; i++) {
          final next = at(i);
          final watch = Stopwatch()..start();
          await t.push(next);
          times.add(watch.elapsedMicroseconds);
          await tester.pump(const Duration(milliseconds: 16));
        }
        times.sort();
        t.shown = false;
        await t.settle();
        t.shown = true;
        final back = Stopwatch()..start();
        await t.show();
        back.stop();
        debugPrint(
          '#658 timeline, ${items.length} items: ${times[25]} us per delta '
          '(median), ${times.first} us at best, '
          '${back.elapsedMicroseconds} us to come back',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('stays bounded message after message', (tester) async {
      final t = _timeline(tester);
      await t.settle(_answers(1));
      for (var i = 2; i <= 300; i++) {
        await t.show(_answers(i));
        for (var frame = 0; frame < 6; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        // The rows on the screen and the cached ones above it never go, so
        // short ones may add a few.
        expect(t.loaded, lessThan(60), reason: '$i messages');
        expect(t.atEnd, isTrue, reason: '$i messages');
      }
    });
  });

  group('an unload', () {
    for (final (size, physics) in [
      for (final size in const [Size(390, 844), Size(1280, 2000)])
        for (final physics in const <ScrollPhysics>[
          ClampingScrollPhysics(),
          BouncingScrollPhysics(),
        ])
          (size, physics),
    ]) {
      testWidgets('moves and rebuilds no row on the screen: $size $physics', (
        tester,
      ) async {
        final t = _timeline(tester)
          ..size = size
          ..physics = physics;
        // Tall enough for the big screen to leave most of them out.
        List<TimelineItem> items(int count) => [
          for (var i = 0; i < count; i++)
            _answer(i, text: 'answer $i${'\n\nline' * (i % 5 + 2)}'),
        ];
        await t.settle(items(40));
        final full = t.loaded;
        await t.show(items(41));
        // The follow takes the new row in; from then on nothing moves.
        await t.landed();
        final end = tester.getBottomLeft(find.textContaining('answer 40')).dy;
        await t.still();
        expect(t.loaded, lessThan(full));
        expect(t.atEnd, isTrue);
        expect(
          tester.getBottomLeft(find.textContaining('answer 40')).dy,
          moreOrLessEquals(end, epsilon: 0.01),
        );
        expect(t.scroll.following, isTrue);
        // What left the rows is not content that arrived.
        expect(t.scroll.unreadBelow, isFalse);
        expect(find.byKey(const ValueKey('live-jump-latest')), findsNothing);
      });
    }

    testWidgets('waits for more than forty messages', (tester) async {
      final t = _timeline(tester);
      await t.settle(_answers(40));
      expect(t.loaded, 41);
      await t.drag(400);
      await t.drag(-600);
      expect(t.atEnd, isTrue);
      expect(t.loaded, 41);
    });

    testWidgets('waits for a reader who is elsewhere', (tester) async {
      final t = _timeline(tester);
      await t.settle(_answers(40));
      await t.drag(400);
      expect(t.scroll.following, isFalse);
      await t.show(_answers(60));
      await t.still();
      expect(t.loaded, 61);
      // Back at the newest content by hand, the oldest go.
      for (var i = 0; i < 20 && !t.atEnd; i++) {
        await t.drag(-600);
      }
      expect(t.scroll.following, isTrue);
      expect(t.loaded, lessThan(45));
      expect(t.atEnd, isTrue);
    });

    testWidgets('waits for a search, which reaches unloaded rows', (
      tester,
    ) async {
      final t = _timeline(tester);
      await t.settle(_answers(100));
      expect(t.loaded, lessThan(45));
      t
        ..highlight = const ItemId('a3')
        ..reveals = 1;
      await t.settle();
      expect(t.visible, contains('a3'));
      expect(t.scroll.following, isFalse);
      final loaded = t.loaded;
      await t.settle(_answers(110));
      expect(t.loaded, loaded + 10);
      expect(t.visible, contains('a3'));
    });

    testWidgets('waits longer for a row that holds the focus', (tester) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      final t = _timeline(tester)..focus = ('a44', node);
      await t.settle(_answers(40));
      await t.show(_answers(45));
      node.requestFocus();
      await tester.pumpAndSettle();
      expect(node.hasPrimaryFocus, isTrue);
      expect(t.loaded, 46);
      await t.settle(_answers(46));
      expect(t.loaded, 47);
      expect(node.hasPrimaryFocus, isTrue);
      node.unfocus();
      await t.settle(_answers(47));
      expect(t.loaded, lessThan(40));
      expect(t.atEnd, isTrue);
    });

    testWidgets('keeps a message whose menu is open', (tester) async {
      final t = _timeline(tester);
      await t.settle(_answers(40));
      await tester.tap(find.textContaining('answer 39'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byKey(const ValueKey('message-action-more')));
      await tester.pumpAndSettle();
      final open = find.text('Rewind this');
      expect(open, findsOneWidget);
      final element = t.visible['a39']!.$2;
      for (var i = 41; i < 48; i++) {
        await t.show(_answers(i));
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(open, findsOneWidget);
      expect(element.mounted, isTrue);
    });
  });

  group('the reader scrolling up', () {
    testWidgets('gets every message back, with no page to read', (
      tester,
    ) async {
      final t = _timeline(tester);
      final items = _turns(60);
      await t.settle(items);
      final seen = await t.scrollToFirst();
      expect(
        seen,
        containsAll([
          for (var i = 0; i < 60; i++) ...['u$i', 'a$i'],
        ]),
      );
      expect(t.loaded, 180);
    });

    testWidgets('moves by the drag alone while rows load above', (
      tester,
    ) async {
      final t = _timeline(tester);
      await t.settle(_answers(200));
      final gesture = await tester.startGesture(const Offset(195, 200));
      await gesture.moveBy(const Offset(0, 40));
      await tester.pump();
      var loads = 0;
      for (var i = 0; i < 260; i++) {
        final before = t.visible;
        final loaded = t.loaded;
        await gesture.moveBy(const Offset(0, 30));
        await tester.pump(const Duration(milliseconds: 16));
        if (t.loaded > loaded) loads++;
        final now = t.visible;
        for (final id in before.keys.where(now.containsKey)) {
          expect(
            now[id]!.$1 - before[id]!.$1,
            moreOrLessEquals(30, epsilon: 0.01),
            reason: '$id, step $i',
          );
          expect(now[id]!.$2, same(before[id]!.$2));
        }
      }
      expect(loads, greaterThan(2));
      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('a fling is not stopped where the loaded rows end', (
      tester,
    ) async {
      final t = _timeline(tester);
      await t.settle(_answers(200));
      final start = t.position.pixels;
      await tester.fling(t.list, const Offset(0, 300), 6000);
      await tester.pumpAndSettle();
      final moved = start - t.position.pixels;
      expect(moved, greaterThan(1500));
      expect(
        t.position.pixels - t.position.minScrollExtent,
        greaterThan(t.position.viewportDimension),
      );
    });

    testWidgets('reads a harness page only after the last resident row', (
      tester,
    ) async {
      final t = _timeline(tester);
      var pages = 0;
      t.onLoadOlder = () async => pages++;
      await t.settle(_answers(120));
      var early = false;
      for (var i = 0; i < 300 && pages == 0; i++) {
        await t.drag(200);
        if (pages > 0 && t.loaded < 120) early = true;
      }
      expect(early, isFalse);
      expect(pages, 1);
      expect(t.loaded, 120);
    });
  });

  group('one long turn', () {
    MessageContext step(int i) => MessageContext(
      message: MessageRef('m$i'),
      created: DateTime.utc(2026).add(Duration(seconds: 3 * i)),
      streamed: DateTime.utc(2026).add(Duration(seconds: 3 * i + 2)),
      completed: DateTime.utc(2026).add(Duration(seconds: 3 * i + 2)),
      tokens: TokenBreakdown(input: 1, output: 40),
    );

    testWidgets('keeps its owner and its speed when its start is unloaded', (
      tester,
    ) async {
      final t = _timeline(tester)..speeds = true;
      await t.settle([
        _prompt(0),
        for (var i = 0; i < 60; i++) _answer(i, message: step(i)),
      ]);
      t.settled = true;
      await t.settle();
      expect(t.loaded, lessThan(45));
      expect(t.turns['a59'], 'u0');
      final last = tester
          .widgetList<SessionTimelineTile>(find.byType(SessionTimelineTile))
          .firstWhere((tile) => tile.item.id.value == 'a59');
      expect(last.turnTokensPerSecond, moreOrLessEquals(20));
    });

    testWidgets('of calls alone unloads in the middle and comes back whole', (
      tester,
    ) async {
      final t = _timeline(tester);
      List<TimelineItem> calls(int n) => [
        _prompt(0),
        for (var i = 0; i < n; i++) _tool('t$i', done: i < n - 1),
      ];
      await t.settle(calls(200));
      expect(t.loaded, 202);
      for (var n = 201; n <= 260; n++) {
        await t.show(calls(n));
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
      expect(t.loaded, lessThan(150));
      expect(t.atEnd, isTrue);
      final seen = await t.scrollToFirst();
      expect(seen, containsAll(['u0', for (var i = 0; i < 260; i++) 't$i']));
    });

    testWidgets('of 300 calls and few answers unloads by its items', (
      tester,
    ) async {
      for (final expanded in [true, false]) {
        final t = _timeline(tester)..expandedTools = expanded;
        final items = [
          for (var i = 0; i < 6; i++) ...[
            _prompt(i),
            for (var j = 0; j < 50; j++) _tool('t$i-$j'),
            _answer(i, text: 'answer $i${'\n\nline' * 12}'),
          ],
        ];
        await t.settle(items.sublist(0, 200));
        await t.settle(items);
        // Three of the six turns, whose calls are one row each.
        expect(t.loaded, lessThanOrEqualTo(11));
        expect(t.atEnd, isTrue);
        expect(await t.scrollToFirst(), containsAll(['u0', 'a0', 'u5', 'a5']));
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets(
      'whose work collapses after the center moved fills the screen',
      (tester) async {
        final t = _timeline(tester);
        List<TimelineItem> work({required bool done}) => [
          ..._answers(40),
          _prompt(500),
          for (var i = 0; i < 40; i++) _tool('w$i', done: done),
          if (done) _answer(500, text: 'done'),
        ];
        await t.settle(_answers(40));
        await t.settle(work(done: false));
        // The unload left the center among the calls.
        expect(t.loaded, lessThan(70));
        expect(t.older, greaterThan(20));
        await t.settle(work(done: true));
        expect(t.atEnd, isTrue);
        expect(t.endsFull, isTrue);
        expect(t.visible.length, greaterThan(4));
      },
    );
  });

  group('a group the reader opens', () {
    // Tall answers around one finished run of [work] calls.
    List<TimelineItem> items(int tail, {int work = 60}) => [
      ..._answers(20),
      _prompt(100),
      for (var i = 0; i < work; i++) _tool('w$i'),
      _answer(100, text: 'after the work'),
      for (var i = 0; i < tail; i++) _answer(200 + i),
    ];
    final header = find.byKey(const ValueKey('work-w0'));

    testWidgets('neither unloads rows nor jumps to the end', (tester) async {
      final t = _timeline(tester);
      await t.settle(items(1));
      expect(t.scroll.following, isTrue);
      final loaded = t.loaded;
      final at = tester.getTopLeft(header).dy;
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(t.scroll.following, isTrue);
      expect(tester.getTopLeft(header).dy, moreOrLessEquals(at, epsilon: 0.01));
      expect(t.loaded, loaded + 60);
    });

    testWidgets('and leaves at the top of the built rows stays still', (
      tester,
    ) async {
      final t = _timeline(tester);
      await t.settle(items(1));
      await tester.tap(header);
      await tester.pumpAndSettle();
      // The end of the opened group is on the screen and its header is not.
      for (var tail = 2; tail < 40; tail++) {
        await t.show(items(tail));
        await t.landed();
        await t.still();
        expect(t.atEnd, isTrue);
      }
      expect(t.loaded, lessThan(100));
      final seen = await t.scrollToFirst();
      expect(seen, containsAll(['w0', 'w59', 'a0']));
      expect(t.scroll.following, isFalse);
    });
  });

  group('away from the newest content', () {
    // Forty answers, then more: the unload leaves the center near the end.
    Future<_Timeline> away(
      WidgetTester tester,
      List<TimelineItem> items,
    ) async {
      final t = _timeline(tester);
      await t.settle(_answers(40));
      await t.settle(items);
      expect(t.older, greaterThan(0));
      return t;
    }

    testWidgets('a group above the center opens and closes in place', (
      tester,
    ) async {
      final header = find.byKey(const ValueKey('work-w0'));
      final t = await away(tester, [
        ..._answers(40),
        _prompt(100),
        for (var i = 0; i < 60; i++) _tool('w$i'),
        _answer(100, text: 'after the work'),
        ..._answers(18, from: 200),
      ]);
      while (header.hitTestable().evaluate().isEmpty) {
        await t.drag(200);
      }
      await t.drag(100);
      final at = tester.getTopLeft(header).dy;
      for (final rows in [60, -60]) {
        final loaded = t.loaded;
        await tester.tap(header);
        // No frame shows it elsewhere.
        for (var frame = 0; frame < 6; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(
            tester.getTopLeft(header).dy,
            moreOrLessEquals(at, epsilon: 0.01),
            reason: '$rows, frame $frame',
          );
        }
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(header).dy,
          moreOrLessEquals(at, epsilon: 0.01),
        );
        expect(t.loaded, loaded + rows);
      }
    });

    testWidgets('a report above the center opens and closes in place', (
      tester,
    ) async {
      final t = await away(tester, [
        ..._answers(40),
        Notice(
          meta: _meta('n0'),
          kind: const OpenValue.known(NoticeKind.system),
          text: 'reported${'\n\nline' * 60}',
          report: const SubagentReport(
            agent: 'scout',
            outcome: OutcomeKind.succeeded,
          ),
        ),
        ..._answers(18, from: 200),
      ]);
      final summary = find.textContaining('scout');
      while (summary.hitTestable().evaluate().isEmpty) {
        await t.drag(200);
      }
      await t.drag(100);
      final at = tester.getTopLeft(summary).dy;
      for (final open in [true, false]) {
        await tester.tap(summary);
        for (var frame = 0; frame < 6; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(
            tester.getTopLeft(summary).dy,
            moreOrLessEquals(at, epsilon: 0.01),
            reason: '$open, frame $frame',
          );
        }
        await tester.pumpAndSettle();
        expect(
          find.textContaining('reported'),
          open ? findsOneWidget : findsNothing,
        );
      }
    });

    testWidgets('a note above the center opens and closes in place', (
      tester,
    ) async {
      final t = await away(tester, [
        ..._answers(40),
        Notice(
          meta: _meta('n0'),
          kind: const OpenValue.known(NoticeKind.system),
          text: 'reminded${'\n\nline' * 60}',
        ),
        ..._answers(18, from: 200),
      ]);
      final note = find.byType(SessionLightNote);
      while (note.hitTestable().evaluate().isEmpty) {
        await t.drag(200);
      }
      await t.drag(100);
      final at = tester.getTopLeft(note).dy;
      final closed = tester.getSize(note).height;
      for (final open in [true, false]) {
        await tester.tap(
          find.descendant(of: note, matching: find.byIcon(Symbols.info)),
        );
        for (var frame = 0; frame < 6; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(
            tester.getTopLeft(note).dy,
            moreOrLessEquals(at, epsilon: 0.01),
            reason: '$open, frame $frame',
          );
        }
        await tester.pumpAndSettle();
        expect(
          tester.getSize(note).height,
          open ? greaterThan(closed + 500) : closed,
        );
      }
    });

    testWidgets('an undo below the screen moves no row', (tester) async {
      final t = await away(tester, _answers(60));
      int last() => t.visible.keys
          .map((id) => int.parse(id.substring(1)))
          .reduce((a, b) => a > b ? a : b);
      while (last() > 30) {
        await t.drag(200);
      }
      final before = t.visible;
      // The center goes with it, and the rows next to the screen stay.
      await t.show(_answers(last() + 3));
      await t.still();
      for (final MapEntry(:key, :value) in before.entries) {
        expect(
          t.visible[key]?.$1,
          moreOrLessEquals(value.$1, epsilon: 0.01),
          reason: key,
        );
      }
      expect(t.scroll.following, isFalse);
      expect(t.scroll.unreadBelow, isFalse);
    });

    testWidgets('an undo of the center and the rest lands on the new end', (
      tester,
    ) async {
      // With the first loaded message left, and with it gone too.
      for (final left in [44, 20]) {
        final t = await away(tester, _answers(60));
        await t.drag(300);
        expect(t.scroll.following, isFalse);
        await t.show(_answers(left));
        await tester.pump();
        expect(t.endsFull, isTrue, reason: '$left');
        await tester.pumpAndSettle();
        expect(t.endsFull, isTrue, reason: '$left');
        expect(t.scroll.unreadBelow, isFalse, reason: '$left');
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('a removal around the center moves no row left on the screen', (
      tester,
    ) async {
      final t = await away(tester, _answers(60));
      await t.drag(150);
      final before = t.visible;
      final first = int.parse(before.keys.first.substring(1));
      await t.show([
        for (final (i, item) in _answers(60).indexed)
          if (i < first - 8 || i >= first) item,
      ]);
      await tester.pumpAndSettle();
      for (final id in before.keys) {
        expect(
          t.visible[id]?.$1,
          moreOrLessEquals(before[id]!.$1, epsilon: 0.01),
          reason: id,
        );
        expect(t.visible[id]!.$2, same(before[id]!.$2));
      }
      expect(t.scroll.unreadBelow, isFalse);
    });

    testWidgets('a run that becomes a group takes its place', (tester) async {
      List<TimelineItem> work({required bool done}) => [
        ..._answers(40),
        _prompt(500),
        for (var i = 0; i < 60; i++) _tool('w$i', done: done),
        if (done) _answer(500, text: 'done${'\n\nline' * 80}'),
      ];
      final t = await away(tester, work(done: false));
      await t.drag(150);
      final (id, at) = (t.visible.keys.first, t.visible.values.first.$1);
      expect(id, startsWith('w'));
      await t.show(work(done: true));
      await tester.pumpAndSettle();
      final header = find.byKey(const ValueKey('work-w0'));
      expect(tester.getTopLeft(header).dy, moreOrLessEquals(at, epsilon: 0.01));
      expect(t.scroll.following, isFalse);
      expect(t.scroll.unreadBelow, isTrue);
    });

    testWidgets('a run that becomes a group with little after it fills the '
        'screen at once', (tester) async {
      List<TimelineItem> work({required bool done}) => [
        ..._answers(40),
        _prompt(500),
        for (var i = 0; i < 60; i++) _tool('w$i', done: done),
        if (done) _answer(500, text: 'done'),
      ];
      final t = await away(tester, work(done: false));
      await t.drag(150);
      expect(t.visible.keys.first, startsWith('w'));
      await t.show(work(done: true));
      for (var frame = 0; frame < 6; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(t.endsFull, isTrue, reason: 'frame $frame');
        expect(t.visible.length, greaterThan(4), reason: 'frame $frame');
      }
    });

    testWidgets('a run that becomes a group takes its place before the '
        'answer that was there', (tester) async {
      List<TimelineItem> work(String answer) => [
        ..._answers(40),
        _prompt(500),
        for (var i = 0; i < 60; i++) _tool('w$i'),
        _answer(500, text: answer, done: false),
      ];
      final t = await away(tester, work(''));
      await t.drag(150);
      final (id, at) = (t.visible.keys.first, t.visible.values.first.$1);
      expect(id, startsWith('w'));
      await t.show(work('first${'\n\nline' * 80}'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('work-w0'))).dy,
        moreOrLessEquals(at, epsilon: 0.01),
      );
    });
  });

  group('the header', () {
    final header = find.byKey(const ValueKey('header'));

    testWidgets('goes above a page that comes under a reader', (tester) async {
      final t = _timeline(tester);
      await t.settle(_answers(30, from: 30));
      for (var i = 0; i < 20 && t.scroll.distanceToTop > 0; i++) {
        await t.drag(400);
      }
      expect(header.evaluate(), isNotEmpty);
      expect(t.scroll.following, isFalse);
      await t.show(_answers(60));
      await t.still();
      expect(t.older, greaterThanOrEqualTo(30));
      t.position.jumpTo(t.position.minScrollExtent);
      await tester.pumpAndSettle();
      expect(header, findsOneWidget);
      expect(
        tester.getBottomLeft(header).dy,
        lessThan(tester.getTopLeft(find.textContaining('answer 0')).dy),
      );
    });

    testWidgets('goes above a page that comes under the newest content', (
      tester,
    ) async {
      final t = _timeline(tester);
      await t.settle(_answers(20, from: 10));
      expect(t.atEnd, isTrue);
      await t.show(_answers(30));
      await t.still();
      expect(t.atEnd, isTrue);
      expect(t.scroll.following, isTrue);
      t.position.jumpTo(t.position.minScrollExtent);
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(header).dy,
        lessThan(tester.getTopLeft(find.textContaining('answer 0')).dy),
      );
    });
  });

  group('a jump', () {
    testWidgets('to the newest content ends a fling', (tester) async {
      final t = _timeline(tester);
      await t.settle(_answers(200));
      while (t.loaded <= 41) {
        await t.drag(400);
      }
      await tester.fling(t.list, const Offset(0, 200), 6000);
      await tester.pump(const Duration(milliseconds: 16));
      expect(t.position.isScrollingNotifier.value, isTrue);
      await tester.tap(find.byKey(const ValueKey('live-jump-latest')));
      for (var frame = 0; frame < 30; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(t.endsFull, isTrue, reason: 'frame $frame');
      }
      expect(t.scroll.following, isTrue);
    });

    testWidgets('to the first message never passes the newest', (tester) async {
      final t = _timeline(tester);
      await t.settle(_answers(40));
      await t.settle(_answers(60));
      await t.drag(700);
      // The rows from the center on now fit the screen, so its offset is the
      // end of the list.
      t.size = const Size(390, 1300);
      await t.settle();
      expect(t.position.maxScrollExtent, 0);
      expect(t.scroll.following, isFalse);
      await tester.tap(find.byKey(const ValueKey('live-jump-first')));
      await tester.pump();
      expect(t.visible, contains('a0'));
      await tester.pumpAndSettle();
      expect(t.visible, contains('a0'));
      expect(t.loaded, 61);
      expect(t.scroll.following, isFalse);
    });

    testWidgets('to a first message taller than the rest shows its start', (
      tester,
    ) async {
      final t = _timeline(tester);
      await t.settle([
        _answer(0, text: 'the start${'\n\nline' * 60}'),
        for (var i = 1; i < 100; i++) _answer(i, text: 'answer $i'),
      ]);
      await t.drag(500);
      await tester.tap(find.byKey(const ValueKey('live-jump-first')));
      for (var frame = 0; frame < 6; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          tester.getTopLeft(find.textContaining('the start')).dy,
          inInclusiveRange(0, 60),
          reason: 'frame $frame',
        );
      }
      await tester.pumpAndSettle();
      expect(t.position.pixels, t.position.minScrollExtent);
    });

    testWidgets('leaves the next single step to the reader', (tester) async {
      final t = _timeline(tester);
      await t.settle(_answers(200));
      await t.drag(600);
      while (t.loaded <= 41) {
        await t.drag(400);
      }
      await tester.tap(find.byKey(const ValueKey('live-jump-latest')));
      await tester.pumpAndSettle();
      expect(t.scroll.following, isTrue);
      // As a screen reader shows a row above: one step, with no direction.
      t.position.jumpTo(t.position.pixels - 200);
      final place = t.position.pixels;
      await t.settle(_answers(201));
      expect(t.scroll.following, isFalse);
      expect(t.position.pixels, moreOrLessEquals(place, epsilon: 0.01));
      expect(t.scroll.unreadBelow, isTrue);
    });
  });

  testWidgets('a reader who stops at the top gets the page of the harness', (
    tester,
  ) async {
    final t = _timeline(tester);
    var pages = 0;
    t.onLoadOlder = () async => pages++;
    // The last resident message is one short row, and the others are alike, so
    // each step lands on the top at once.
    await t.settle([
      _answer(0, text: 'first'),
      for (var i = 1; i < 41; i++) _answer(i, text: 'answer $i\n\nline'),
    ]);
    for (var i = 0; i < 2; i++) {
      expect(t.loaded, lessThan(41));
      expect(pages, 0);
      t.position.jumpTo(t.position.minScrollExtent);
      await tester.pumpAndSettle();
    }
    expect(t.loaded, 41);
    expect(pages, 1);
  });

  group('the screen stays full', () {
    testWidgets('when it grows with a page above the center', (tester) async {
      final t = _timeline(tester)..size = const Size(390, 420);
      await t.settle(_answers(8, from: 100));
      await t.settle(_answers(38, from: 70));
      expect(t.older, greaterThanOrEqualTo(30));
      t.size = const Size(390, 1600);
      await t.settle();
      expect(t.atEnd, isTrue);
      expect(t.endsFull, isTrue);
    });

    testWidgets('of work that collapsed, with no unload to undo it', (
      tester,
    ) async {
      final t = _timeline(tester)..expandedTools = false;
      // Every turn is three short rows for a hundred items.
      List<TimelineItem> items(int turns) => [
        for (var i = 0; i < turns; i++) ...[
          _prompt(i),
          for (var j = 0; j < 98; j++) _tool('t$i-$j'),
          _answer(i, text: 'answer $i'),
        ],
      ];
      t.size = const Size(1280, 2000);
      // The follow ends: a loop of loads and unloads would never settle.
      await t.settle(items(20).sublist(0, 1500));
      expect(t.visible.keys, containsAll(['u13', 'a14', 'u2']));
      final loaded = t.loaded;
      await t.settle(items(20).sublist(0, 1505));
      expect(t.loaded, greaterThanOrEqualTo(loaded));
      expect(t.atEnd, isTrue);
    });

    testWidgets('when the keyboard closes', (tester) async {
      final t = _timeline(tester)..size = const Size(390, 420);
      await t.settle(_answers(30));
      await t.settle(_answers(60));
      expect(t.loaded, lessThan(45));
      for (final height in [500.0, 640.0, 844.0, 1600.0, 3000.0]) {
        t.size = Size(390, height);
        await t.settle();
        expect(t.atEnd, isTrue, reason: '$height');
        // No blank space: rows reach the top.
        final first = t.visible.values
            .map((row) => row.$1)
            .reduce((a, b) => a < b ? a : b);
        expect(first, lessThan(80), reason: '$height');
      }
    });

    testWidgets('after an undo that leaves few messages', (tester) async {
      final t = _timeline(tester);
      await t.settle(_answers(40));
      await t.settle(_answers(60));
      final all = _answers(60);
      // The first loaded message stays, then it leaves with the rest.
      for (final left in [45, 42, 10, 2]) {
        await t.settle(all.sublist(0, left));
        expect(t.atEnd, isTrue, reason: '$left');
        expect(t.visible, contains('a${left - 1}'));
        if (left > 10) {
          expect(
            t.position.maxScrollExtent - t.position.minScrollExtent,
            greaterThan(220),
          );
        }
      }
      expect(t.visible.keys, ['a0', 'a1']);
    });
  });

  group('a tab shown again', () {
    Future<void> away(_Timeline t, {List<TimelineItem>? grown}) async {
      t.shown = false;
      await t.settle();
      t.shown = true;
      await t.show(grown);
    }

    testWidgets('keeps the place in older rows', (tester) async {
      final t = _timeline(tester);
      await t.settle(_answers(120));
      for (var i = 0; i < 12; i++) {
        await t.drag(300);
      }
      final before = t.visible.map((id, row) => MapEntry(id, row.$1));
      await away(t, grown: _answers(130));
      expect(t.visible.map((id, row) => MapEntry(id, row.$1)), before);
      await t.still();
      expect(t.scroll.unreadBelow, isTrue);
    });

    testWidgets('keeps the place under a group that closed meanwhile', (
      tester,
    ) async {
      final t = _timeline(tester);
      await t.settle([
        ..._answers(8),
        _prompt(100),
        for (var i = 0; i < 60; i++) _tool('w$i'),
        _answer(100, text: 'after the work'),
        ..._answers(20, from: 200),
      ]);
      final header = find.byKey(const ValueKey('work-w0'));
      while (header.hitTestable().evaluate().isEmpty) {
        await t.drag(200);
      }
      await tester.tap(header);
      await tester.pumpAndSettle();
      // The opened group is now above the reader, and the end is further on.
      while (t.visible.keys.any((id) => id.startsWith('w'))) {
        await t.drag(-300);
      }
      expect(t.scroll.following, isFalse);
      final before = t.visible.map((id, row) => MapEntry(id, row.$1));
      await away(t);
      expect(t.visible.map((id, row) => MapEntry(id, row.$1)), before);
      await t.still();
      expect(t.scroll.following, isFalse);
    });

    testWidgets('that followed keeps its offset and reveals nothing', (
      tester,
    ) async {
      final t = _timeline(tester)..settled = true;
      List<TimelineItem> items(int n) => [
        ..._answers(n),
        _answer(900, text: 'the last${'\n\nline' * 60}'),
      ];
      await t.settle(items(38));
      // The tall answer was revealed; the reader goes on to its end.
      while (!t.atEnd) {
        await t.drag(-400);
      }
      expect(t.scroll.following, isTrue);
      await away(t);
      expect(t.atEnd, isTrue);
      await t.still();
      expect(t.atEnd, isTrue);
      expect(t.scroll.revealed, isFalse);
    });

    testWidgets('that outgrew its rows opens at the end in one frame', (
      tester,
    ) async {
      final t = _timeline(tester);
      await t.settle(_answers(38));
      t.wrapped.clear();
      await away(t, grown: _answers(300));
      expect(t.atEnd, isTrue);
      expect(t.visible, contains('a299'));
      await t.still();
      expect(t.loaded, lessThan(45));
      expect(t.wrapped.length, lessThan(60));
    });
  });

  testWidgets('hiding the tools keeps a reader near a hidden center', (
    tester,
  ) async {
    final t = _timeline(tester);
    List<TimelineItem> items(int calls) => [
      ..._answers(60),
      _prompt(100),
      for (var i = 0; i < calls; i++) _tool('w$i', done: false),
    ];
    // The unload leaves the center on a call.
    await t.settle(_answers(30));
    for (var calls = 0; calls < 60; calls += 6) {
      await t.settle(items(calls));
    }
    await t.drag(200);
    expect(t.scroll.following, isFalse);
    t.showTools = false;
    await t.settle();
    // Not at the first loaded row, far above: next to the work it hid.
    expect(t.visible, contains('u100'));
  });

  testWidgets('a running turn in Block mode unloads and comes back', (
    tester,
  ) async {
    final t = _timeline(tester)..mode = ChatRenderMode.block;
    final held = [
      _prompt(700),
      _tool('running', done: false),
      for (var i = 0; i < 25; i++) _answer(700 + i),
    ];
    await t.show([..._answers(60), ...held]);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    // The placeholder and the prompt show; what is held does not.
    expect(t.visible, contains('u700'));
    expect(t.visible, isNot(contains('a724')));
    expect(t.atEnd, isTrue);
    t.settled = true;
    await t.settle([
      ..._answers(60),
      _prompt(700),
      _tool('running'),
      ...held.skip(2),
    ]);
    expect(t.visible, contains('a724'));
    expect(await t.scrollToFirst(), containsAll(['a0', 'u700', 'a59']));
  });

  group('a race', () {
    testWidgets('of an unload and a page above loses no row', (tester) async {
      final t = _timeline(tester);
      await t.settle(_answers(40, from: 100));
      await t.show(_answers(41, from: 100));
      for (var i = 0; i < 8; i++) {
        await t.show(_answers(61 + i, from: 80));
      }
      await tester.pumpAndSettle();
      expect(t.atEnd, isTrue);
      expect(t.loaded, lessThan(45));
      expect(
        await t.scrollToFirst(),
        containsAll([for (var i = 80; i < 148; i++) 'a$i']),
      );
    });

    testWidgets('of a conversation read anew shows its newest messages', (
      tester,
    ) async {
      final t = _timeline(tester);
      await t.settle(_answers(100));
      await t.show(_answers(60, from: 500));
      await tester.pumpAndSettle();
      expect(t.atEnd, isTrue);
      expect(t.visible, contains('a559'));
      expect(t.loaded, lessThan(45));
    });

    testWidgets('of the resident limit drops rows a reader is far from', (
      tester,
    ) async {
      final t = _timeline(tester);
      await t.settle(_answers(40));
      await t.settle(_answers(60));
      final rows = t.loaded;
      await t.drag(300);
      expect(t.loaded, rows);
      // The first loaded row leaves the conversation; the center does not.
      final before = t.visible;
      await t.show(_answers(62, from: 60 - rows + 2));
      await tester.pumpAndSettle();
      final id = before.keys.firstWhere(t.visible.containsKey);
      expect(
        t.visible[id]!.$1,
        moreOrLessEquals(before[id]!.$1, epsilon: 0.01),
      );
      expect(t.scroll.unreadBelow, isTrue);
    });

    testWidgets('of a press on the first message drops the unload', (
      tester,
    ) async {
      final t = _timeline(tester);
      final page = Completer<void>();
      await t.settle(_answers(100));
      t.onLoadOlder = () => page.future;
      await t.settle();
      await t.drag(600);
      await tester.tap(find.byKey(const ValueKey('live-jump-first')));
      await tester.pump();
      await tester.pump();
      expect(t.visible, contains('a0'));
      expect(t.loaded, 101);
      page.complete();
      await tester.pumpAndSettle();
      expect(t.visible, contains('a0'));
      expect(t.scroll.following, isFalse);
    });
  });
}
