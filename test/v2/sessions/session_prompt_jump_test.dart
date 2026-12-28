import 'dart:async';

import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/sessions/message_action_bar.dart';
import 'package:codewalk/features/sessions/session_live_timeline.dart';
import 'package:codewalk/features/sessions/session_past_timeline.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_prompt_index.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../hosts/fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';
import 'workspace_support.dart';

/// A conversation of [turns] prompts and answers, of which the live window
/// holds the newest [resident] items.
final class _Session implements SessionPromptIndexPort {
  _Session(this.ref, {required this.turns, required this.resident});

  final SessionRef ref;
  int turns;
  final int resident;
  late int first = turns * 2 - resident;
  bool running = false;
  RevertState? revert;

  final reads = <String>[];
  Completer<void>? gate;
  Completer<void>? listGate;

  /// Words of the newest answer, beyond the usual ones.
  int longest = 0;
  bool failing = false;
  final gone = <int>{};

  TimelineItem item(int i) => i.isEven
      ? UserInput(
          meta: liveMeta(ref, 'u${i ~/ 2}', anchor: _anchor(i)),
          text: 'prompt ${i ~/ 2}',
          delivery: const OpenValue.known(DeliveryState.delivered),
          confirmed: true,
          createdAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: i)),
        )
      : AssistantText(
          meta: liveMeta(ref, 'a${i ~/ 2}', anchor: _anchor(i)),
          text:
              'answer ${i ~/ 2}'
              '${' word' * (i == turns * 2 - 1 && longest > 0 ? longest : i % 5 * 9)}',
          complete: true,
        );

  static MessageAnchor _anchor(int i) =>
      MessageAnchor(message: MessageRef('m$i'), orderKey: '$i'.padLeft(6, '0'));

  List<TimelineItem> items(int from, int to) => [
    for (var i = from; i < to; i++) item(i),
  ];

  SessionLiveView view() => SessionLiveView(
    session: ref,
    phase: SessionLivePhase.live,
    state: liveState(
      ref,
      items: items(first, turns * 2),
      execution: ExecutionState(
        kind: OpenValue.known(
          running ? ExecutionKind.running : ExecutionKind.idle,
        ),
      ),
      cursor: first > 0 ? '$first' : null,
      revert: revert,
    ),
  );

  Future<void> _answer(String read) async {
    reads.add(read);
    await (read == 'prompts' ? listGate : gate)?.future;
    if (failing) {
      throw const SessionLiveException(SessionLiveFailure.connection);
    }
  }

  @override
  Future<SessionPromptPage> prompts({Object? from}) async {
    await _answer('prompts');
    final last = from as int? ?? turns - 1;
    final end = last - 50;
    return (
      prompts: [
        for (var i = last; i > end && i >= 0; i--)
          (prompt: item(i * 2) as UserInput, at: i),
      ],
      next: end < 0 ? null : end,
    );
  }

  @override
  Future<List<SessionStretch>> around(SessionListedPrompt prompt) async {
    final turn = prompt.at as int;
    await _answer('around $turn');
    if (gone.contains(turn)) return const [];
    final at = turn * 2;
    return [
      if (at > 0) _stretch((at - 20).clamp(0, at), at),
      _stretch(at, (at + 50).clamp(0, turns * 2)),
    ];
  }

  SessionStretch _stretch(int from, int to) => (
    items: items(from, to),
    older: from > 0 ? (from, true) : null,
    newer: (to, false),
  );

  @override
  Future<SessionStretch> more(Object from, {required bool older}) async {
    final (at, _) = from as (int, bool);
    await _answer(older ? 'older $at' : 'newer $at');
    return older
        ? _stretch((at - 20).clamp(0, at), at)
        : _stretch(at, (at + 50).clamp(at, turns * 2));
  }
}

Future<({LiveHandle handle, _Session session})> _open(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  int turns = 400,
  int resident = 40,
  bool indexed = true,
  Completer<void>? listGate,
  int longest = 0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final rig = CatalogRig();
  await rig.save('a');
  final directory = LiveDirectory();
  final dependencies = createAppDependencies(
    initialLink: Uri(path: '/sessions'),
    profileRepository: rig.repository,
    endpointProber: FakeProber(),
    sessionCatalogFactory: rig.create,
    sessionLiveDirectory: () => directory,
  );
  await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
  await showSessionList(tester);
  final read = dependencies.sessions!.selectProfile('profile_a');
  final catalog = rig.sources.single;
  final row = catalog.row('one', title: 'One');
  catalog.respond([row]);
  await read;
  await tester.pumpAndSettle();
  final button = find.byKey(ValueKey('live-open-${row.info.ref.storageKey}'));
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pump();
  await tester.pump();
  final handle = directory.grant(row.info.ref);
  final session = _Session(row.info.ref, turns: turns, resident: resident)
    ..listGate = listGate
    ..longest = longest;
  if (indexed) handle.promptIndex = session;
  await tester.pump();
  handle.emit(session.view());
  await tester.pumpAndSettle();
  return (handle: handle, session: session);
}

Future<void> _list(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('workspace-actions')));
  await tester.pumpAndSettle();
  final entry = find.byKey(const ValueKey('workspace-my-messages'));
  await tester.ensureVisible(entry);
  await tester.pumpAndSettle();
  await tester.tap(entry);
  // The end of the list may still be reading.
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

/// Filters the list to one prompt and chooses it.
Future<void> _choose(WidgetTester tester, int turn) async {
  await tester.enterText(
    find.byKey(const ValueKey('my-messages-filter')),
    'prompt $turn',
  );
  final row = find.descendant(
    of: find.byKey(const ValueKey('my-messages')),
    matching: find.widgetWithText(ListTile, 'prompt $turn'),
  );
  for (var i = 0; i < 20 && row.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.tap(row.first);
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

final _list$ = find.byKey(const ValueKey('my-messages'));
final _newest = find.byKey(const ValueKey('live-jump-latest'));

ScrollPosition _position(WidgetTester tester) => tester
    .widget<CustomScrollView>(find.byType(CustomScrollView))
    .controller!
    .position;

double _top(WidgetTester tester, String text) =>
    tester.getTopLeft(find.text(text)).dy -
    tester.getTopLeft(find.byType(SessionLiveTimeline)).dy;

void main() {
  testWidgets('lists every prompt, newest first, reading on while the end '
      'shows', (tester) async {
    final (handle: _, :session) = await _open(tester, turns: 120);
    await _list(tester);
    expect(_list$, findsOneWidget);
    // The loaded ones need no read; the first page came with the end of them.
    Finder row(int turn) => find.descendant(
      of: _list$,
      matching: find.widgetWithText(ListTile, 'prompt $turn'),
    );
    expect(row(119), findsOneWidget);
    expect(
      tester.getTopLeft(row(119)).dy,
      lessThan(tester.getTopLeft(row(118)).dy),
    );
    await tester.enterText(
      find.byKey(const ValueKey('my-messages-filter')),
      'PROMPT  3',
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(session.reads, ['prompts', 'prompts', 'prompts']);
    expect(row(39), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('my-messages-filter')),
      'nothing like it',
    );
    await tester.pumpAndSettle();
    expect(find.text('No results'), findsOneWidget);
  });

  testWidgets('a loaded prompt is landed on without a read', (tester) async {
    final (handle: _, :session) = await _open(tester);
    await _list(tester);
    session.reads.clear();
    await _choose(tester, 385);
    await tester.pumpAndSettle();
    expect(_list$, findsNothing);
    expect(session.reads.toSet().difference({'prompts'}), isEmpty);
    expect(find.text('prompt 385'), findsOneWidget);
    expect(_newest, findsOneWidget);
    // Content that arrives does not take the reader away.
    session.turns++;
    final before = _top(tester, 'prompt 385');
    expect(before, greaterThanOrEqualTo(0));
  });

  testWidgets('one far back opens the stretch around it, at the top', (
    tester,
  ) async {
    final (:handle, :session) = await _open(tester);
    await _list(tester);
    await _choose(tester, 100);
    await tester.pumpAndSettle();
    expect(_list$, findsNothing);
    expect(session.reads.where((read) => read == 'around 100'), hasLength(1));
    expect(_top(tester, 'prompt 100'), lessThan(80));
    // What precedes it is above, and reading on reaches what follows.
    final position = _position(tester);
    expect(position.minScrollExtent, lessThan(0));
    // An arrival marks the way back and moves nothing.
    final pixels = position.pixels;
    session
      ..turns += 1
      ..first += 2;
    handle.emit(session.view());
    await tester.pumpAndSettle();
    expect(_position(tester).pixels, pixels);
    expect(find.byType(SessionJumpTimeline), findsOneWidget);
    expect(find.text('prompt 100'), findsOneWidget);
    await tester.tap(_newest);
    await tester.pumpAndSettle();
    expect(find.textContaining('answer 400'), findsOneWidget);
    expect(_newest, findsNothing);
  });

  testWidgets('reading on from the stretch reaches the newest content', (
    tester,
  ) async {
    final (:handle, :session) = await _open(tester, turns: 120);
    await _list(tester);
    await _choose(tester, 60);
    await tester.pumpAndSettle();
    var seen = 0;
    for (var i = 0; i < 400 && _newest.evaluate().isNotEmpty; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
      await tester.pumpAndSettle();
      seen++;
    }
    expect(seen, lessThan(400));
    expect(find.textContaining('answer 119'), findsOneWidget);
    // Page by page, each once, until it met the live window.
    expect(session.reads.where((read) => read.startsWith('newer')), [
      'newer 170',
    ]);
    // It follows again.
    session.turns++;
    handle.emit(session.view());
    await tester.pumpAndSettle();
    expect(find.textContaining('answer 120'), findsOneWidget);
  });

  testWidgets('reading back from the stretch pages older messages', (
    tester,
  ) async {
    final (handle: _, :session) = await _open(tester);
    await _list(tester);
    await _choose(tester, 100);
    await tester.pumpAndSettle();
    for (var i = 0; i < 40 && !session.reads.contains('older 180'); i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 500));
      await tester.pumpAndSettle();
    }
    expect(session.reads, contains('older 180'));
    session.failing = true;
    for (var i = 0; i < 40; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 500));
      await tester.pumpAndSettle();
    }
    final retry = find.byKey(const ValueKey('past-older-retry'));
    expect(retry, findsOneWidget);
    session
      ..failing = false
      ..reads.clear();
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(session.reads, hasLength(1));
    expect(retry, findsNothing);
  });

  testWidgets('a prompt that is gone leaves the list; another failure can be '
      'tried again', (tester) async {
    final (handle: _, :session) = await _open(tester);
    session.gone.add(100);
    await _list(tester);
    await _choose(tester, 100);
    expect(
      find.text('This message is no longer in the conversation.'),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _list$,
        matching: find.widgetWithText(ListTile, 'prompt 100'),
      ),
      findsNothing,
    );
    session.failing = true;
    await _choose(tester, 101);
    expect(
      find.text('History could not be read. Check the server and try again.'),
      findsOneWidget,
    );
    session.failing = false;
    await _choose(tester, 101);
    await tester.pumpAndSettle();
    expect(_top(tester, 'prompt 101'), lessThan(80));
  });

  testWidgets('closing the list drops the choice being read', (tester) async {
    final (handle: _, :session) = await _open(tester);
    await _list(tester);
    await _choose(tester, 340);
    await tester.pumpAndSettle();
    await _list(tester);
    session.gate = Completer();
    await _choose(tester, 100);
    await tester.tap(find.byKey(const ValueKey('my-messages-close')));
    await tester.pump(const Duration(seconds: 1));
    session.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('prompt 100'), findsNothing);
  });

  test('undo, rewind and fork stay with the live conversation', () {
    final kept = pastMessageActions([
      for (final id in MessageActionId.values)
        MessageAction(
          id: id,
          label: id.name,
          icon: Symbols.star,
          onSelected: (_) {},
        ),
    ]);
    expect(kept.map((action) => action.id), [
      MessageActionId.copy,
      MessageActionId.forward,
      MessageActionId.readAloud,
      MessageActionId.shareImage,
    ]);
  });

  testWidgets('an undo returns to the live conversation', (tester) async {
    final (:handle, :session) = await _open(tester);
    await _list(tester);
    await _choose(tester, 100);
    await tester.pumpAndSettle();
    session.revert = RevertState(
      kind: const OpenValue.known(RevertKind.staged),
      anchor: _Session._anchor(790),
    );
    handle.emit(session.view());
    await tester.pumpAndSettle();
    expect(find.text('prompt 100'), findsNothing);
    expect(_newest, findsNothing);
  });

  testWidgets('without the index only the loaded ones are listed, and it '
      'says so', (tester) async {
    await _open(tester, indexed: false, resident: 6);
    await _list(tester);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: _list$, matching: find.byType(ListTile)),
      findsNWidgets(3),
    );
    expect(
      find.text('Only the messages loaded in this conversation are listed.'),
      findsOneWidget,
    );
  });

  testWidgets('the prompt that originated the visible text stays on one line '
      'at the top while it is off the screen, and a tap goes to it '
      '(#731, #757)', (tester) async {
    final (handle: _, :session) = await _open(tester);
    final pinned = find.byKey(const ValueKey('pinned-prompt'));
    String? pinnedText() => tester
        .widgetList<Text>(
          find.descendant(of: pinned, matching: find.byType(Text)),
        )
        .firstOrNull
        ?.data;
    // At the bottom of a long conversation, the bar pins the prompt of the
    // visible top turn (earlier than prompt 399), never forcing prompt 399.
    final initialPinned = pinnedText();
    if (initialPinned != null) {
      expect(initialPinned, matches(RegExp(r'^prompt \d+$')));
      expect(initialPinned, isNot('prompt 399'));
    }
    await tester.drag(
      find.byType(CustomScrollView).first,
      const Offset(0, 900),
    );
    await tester.pumpAndSettle();
    final olderPrompt = pinnedText();
    expect(olderPrompt, matches(RegExp(r'^prompt \d+$')));
    expect(olderPrompt, isNot('prompt 399'));
    expect(olderPrompt, isNot(initialPinned));
    expect(tester.getSize(pinned).height, 40);
    expect(
      tester.getSemantics(pinned),
      isSemantics(isButton: true, hasTapAction: true, isFocusable: true),
    );
    await tester.tap(pinned);
    await tester.pumpAndSettle();
    expect(pinned, findsNothing);
    expect(find.text(olderPrompt!).hitTestable(), findsOneWidget);

    // Over a stretch far back, prompt 100 is unobstructed at first; scrolling
    // into its answer pins prompt 100 (not prompt 399) and tapping returns to
    // it without leaving the past stretch.
    await _list(tester);
    await _choose(tester, 100);
    await tester.pumpAndSettle();
    expect(pinned, findsNothing);
    expect(find.text('prompt 100').hitTestable(), findsOneWidget);
    final tlTop = tester.getTopLeft(find.byType(SessionLiveTimeline)).dy;
    final answerTop = tester.getTopLeft(find.textContaining('answer 100')).dy;
    await tester.drag(
      find.byType(CustomScrollView).first,
      Offset(0, -(answerTop - tlTop + 40)),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: pinned, matching: find.text('prompt 100')),
      findsOneWidget,
    );
    await tester.tap(pinned);
    await tester.pumpAndSettle();
    expect(pinned, findsNothing);
    expect(find.text('prompt 100').hitTestable(), findsOneWidget);
    // Scroll past prompt 100 into turn 101 so the pinned prompt differs from
    // past.target, and verify tapping it still scrolls inside the stretch.
    final p101Top = tester.getTopLeft(find.text('prompt 101')).dy;
    final a101Top = tester.getTopLeft(find.textContaining('answer 101')).dy;
    await tester.drag(
      find.byType(CustomScrollView).first,
      Offset(0, -(a101Top - tlTop + 40)),
    );
    await tester.pumpAndSettle();
    expect(p101Top, isPositive);
    expect(
      find.descendant(of: pinned, matching: find.text('prompt 101')),
      findsOneWidget,
    );
    await tester.tap(pinned);
    await tester.pumpAndSettle();
    expect(pinned, findsNothing);
    expect(find.text('prompt 101').hitTestable(), findsOneWidget);
    expect(find.text('prompt 399'), findsNothing);
    expect(session.reads, isNot(contains('around 399')));
  });

  testWidgets('the last prompt of a turn longer than what is loaded is asked '
      'once (#731)', (tester) async {
    final (:handle, :session) = await _open(tester, resident: 1);
    final pinned = find.byKey(const ValueKey('pinned-prompt'));
    expect(
      find.descendant(of: pinned, matching: find.text('prompt 399')),
      findsOneWidget,
    );
    handle.emit(session.view());
    await tester.pumpAndSettle();
    expect(session.reads, ['prompts']);
    await tester.tap(pinned);
    await tester.pumpAndSettle();
    expect(find.text('prompt 399').hitTestable(), findsOneWidget);
    // Clamped at the end of the conversation, an older turn may sit at the
    // top and take the bar; prompt 399 itself is no longer pinned (#757).
    expect(
      find.descendant(of: pinned, matching: find.text('prompt 399')),
      findsNothing,
    );
  });

  testWidgets(
    'the last prompt is read again once a newer one was sent (#731)',
    (tester) async {
      final (:handle, :session) = await _open(tester, resident: 1);
      final pinned = find.byKey(const ValueKey('pinned-prompt'));
      session
        ..turns = 401
        ..first = 800;
      handle.emit(session.view());
      await tester.pumpAndSettle();
      // Its turn outgrows what is loaded.
      session.first = 801;
      handle.emit(session.view());
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: pinned, matching: find.text('prompt 400')),
        findsOneWidget,
      );
      // Undone, it is no longer the last one.
      session.revert = RevertState(
        kind: const OpenValue.known(RevertKind.staged),
        anchor: _Session._anchor(800),
      );
      handle.emit(session.view());
      await tester.pumpAndSettle();
      expect(find.text('prompt 400'), findsNothing);
    },
  );

  testWidgets('an answer already shown from its start moves below a prompt '
      'known later (#731)', (tester) async {
    final gate = Completer<void>();
    await _open(tester, resident: 1, listGate: gate, longest: 900);
    final pinned = find.byKey(const ValueKey('pinned-prompt'));
    expect(pinned, findsNothing);
    gate.complete();
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.textContaining('answer 399')).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(pinned).dy),
    );
  });

  testWidgets('the first message stays unobstructed when visible (#731, #757)', (
    tester,
  ) async {
    await _open(tester, turns: 15, resident: 30);
    final pinned = find.byKey(const ValueKey('pinned-prompt'));
    await tester.drag(
      find.byType(CustomScrollView).first,
      const Offset(0, 700),
    );
    await tester.pumpAndSettle();
    final first = find.byKey(const ValueKey('live-jump-first'));
    await tester.tap(first);
    await tester.pumpAndSettle();
    expect(pinned, findsNothing);
    expect(find.text('prompt 0').hitTestable(), findsOneWidget);
    expect(_position(tester).pixels, _position(tester).minScrollExtent);
  });

  testWidgets('it is a dialog on a wide window', (tester) async {
    await _open(tester, size: const Size(1200, 900));
    await _list(tester);
    expect(
      find.ancestor(of: _list$, matching: find.byType(Dialog)),
      findsOneWidget,
    );
  });
}
