import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk/features/hosts/endpoint_health_controller.dart';
import 'package:codewalk/features/sessions/composer_goal.dart';
import 'package:codewalk/features/sessions/composer_goal_icon.dart';
import 'package:codewalk/features/sessions/session_composer.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/features/sessions/session_live_page.dart';
import 'package:codewalk/platform/sessions/claude/claude_live_directory.dart';
import 'package:codewalk/platform/sessions/goal_seen_store.dart';
import 'package:codewalk/platform/sessions/quick_reply_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/quick_reply.dart';
import 'package:codewalk/shared/sessions/session_goal.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../storage/storage_fakes.dart';
import 'claude/claude_sources_support.dart';
import 'composer_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';

const _plus = ValueKey('composer-attach');
const _panel = ValueKey('composer-extras');
const _row = ValueKey('composer-goal');
const _pane = ValueKey('composer-goal-pane');
const _rings = ValueKey('composer-goal-rings');
const _objective = ValueKey('composer-goal-objective');
ValueKey<String> _action(String name) => ValueKey('composer-goal-$name');

/// Any harness: it has the actions it is given, and answers as told.
final class _Port implements SessionGoalPort {
  _Port([this.keys = GoalCapabilities.keys, this.canAct = true]);

  final List<String> keys;
  final sent = <(SessionGoalAction, String)>[];
  Completer<SessionGoalOutcome>? answer;
  SessionGoalOutcome outcome = SessionGoalOutcome.done;

  @override
  Map<String, Capability> get capabilities => {
    for (final key in keys)
      key: Capability(
        support: const OpenValue.known(Support.native),
        verified: true,
      ),
  };
  @override
  final bool canAct;
  @override
  int get objectiveLimit => 40;
  @override
  bool accepts(String objective) =>
      objective.trim().isNotEmpty &&
      objective.length <= objectiveLimit &&
      objective.trim() != 'pause';
  @override
  Future<SessionGoalOutcome> act(
    SessionGoalAction action, {
    String objective = '',
  }) {
    sent.add((action, objective));
    return answer?.future ?? Future.value(outcome);
  }

  @override
  Future<void> refresh() async {}
}

final class _PortWithoutStatus extends _Port
    implements SessionGoalPortWithoutStatus {
  _PortWithoutStatus() : super([GoalCapabilities.start]);
}

final _at = DateTime.utc(2026, 12, 17, 12);

SessionGoal _goal(
  GoalStatus? status, {
  String id = 'g1',
  String? reason = 'One file is missing.',
  int? rounds = 7,
  int? maxRounds = 50,
  bool timed = true,
}) => SessionGoal(
  id: id,
  objective: 'All tests pass',
  status: status == null
      ? OpenValue.unknown('dreaming')
      : OpenValue.known(status),
  reason: reason,
  rounds: rounds,
  maxRounds: maxRounds,
  updatedAt: timed ? _at : null,
);

void main() {
  late FakeMetadataBackend backend;
  late GoalSeenStore seen;
  late QuickReplyStore replies;
  late SessionLiveController live;
  late LiveHandle handle;
  var seq = 100;

  UserInput user(SessionRef ref, String id, DateTime? at) => UserInput(
    meta: ItemMeta(
      id: ItemId(id),
      generation: 'g',
      status: const OpenValue.known(ItemStatus.completed),
      source: SourceProvenance(
        harness: ref.harnessRef,
        version: '1',
        nativeType: 'user',
      ),
    ),
    text: 'message $id',
    delivery: const OpenValue.known(DeliveryState.delivered),
    confirmed: true,
    createdAt: at,
  );

  /// Shows [observation] with [items]; null is a harness without goals.
  Future<void> show(
    WidgetTester tester,
    GoalObservation? observation, {
    List<TimelineItem> items = const [],
    SessionLivePhase phase = SessionLivePhase.live,
  }) async {
    final ref = live.session;
    final state = reduce(
      liveState(
        ref,
        items: items,
        execution: const ExecutionState(
          kind: OpenValue.known(ExecutionKind.idle),
        ),
      ),
      GoalChanged(
        meta: EventMeta(
          owner: SessionOwner(ref),
          position: StreamPosition(
            id: 'stream',
            epoch: 'e',
            seq: BigInt.from(++seq),
          ),
          receivedAt: _at,
          source: SourceProvenance(
            harness: ref.harnessRef,
            version: '1',
            nativeType: 'goal',
          ),
        ),
        observation: observation,
      ),
    ).state;
    handle.emit(
      SessionLiveView(
        session: ref,
        phase: phase,
        lastSyncedAt: _at,
        stale: phase != SessionLivePhase.live,
        state: state,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> open(
    WidgetTester tester, {
    SessionGoalPort? port,
    GoalObservation? goal,
    Size size = const Size(390, 844),
    String? parent,
    bool reduced = false,
    bool repliesShown = false,
    Locale locale = const Locale('en'),
    EndpointHealthController? health,
    bool showPageWithoutOutbox = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    backend = FakeMetadataBackend();
    final metadata = V2MetadataStore(backend: backend);
    seen = GoalSeenStore(store: metadata);
    addTearDown(seen.dispose);
    await seen.initialize();
    replies = QuickReplyStore(store: metadata);
    addTearDown(replies.dispose);
    await replies.initialize();
    await replies.save(const QuickReply(id: 'a', text: 'Go on'));
    await replies.setListShown(repliesShown);
    final rig = CatalogRig();
    addTearDown(rig.dispose);
    await rig.save('a');
    await rig.sessions.initialize();
    final directory = LiveDirectory();
    live = SessionLiveController(
      hosts: rig.hosts,
      profile: profile('a'),
      summary: CatalogSource(
        profile('a'),
      ).row('goal', directory: '/work/alpha', parent: parent),
      directory: directory,
    );
    addTearDown(live.dispose);
    final opening = live.start();
    handle = directory.grant(
      live.session,
      outbox: showPageWithoutOutbox ? null : FakeOutbox(),
    )..goals = port;
    await opening;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ListenableProvider<QuickReplyStore?>.value(value: replies),
          ListenableProvider<GoalSeenStore?>.value(value: seen),
        ],
        child: MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          locale: locale,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: child!,
          ),
          home: showPageWithoutOutbox
              ? SessionLivePage(controller: live, ownsController: false)
              : Scaffold(
                  body: Align(
                    alignment: Alignment.bottomCenter,
                    child: SessionComposer(
                      controller: live.composer,
                      text: live.draft,
                      maxHeight: size.height * .8,
                    ),
                  ),
                ),
        ),
      ),
    );
    await show(tester, goal);
  }

  Future<void> plus(WidgetTester tester) async {
    await tester.tap(find.byKey(_plus));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Finder sign(IconData icon) =>
      find.descendant(of: find.byKey(_plus), matching: find.byIcon(icon));
  String tooltip(WidgetTester tester) => tester
      .widget<IconButton>(
        find.descendant(
          of: find.byKey(_plus),
          matching: find.byType(IconButton),
        ),
      )
      .tooltip!;

  testWidgets('a harness without goals leaves the + and its panel as they '
      'were', (tester) async {
    await open(tester, port: _Port());
    expect(sign(Symbols.add), findsOneWidget);
    await plus(tester);
    expect(find.byKey(_panel), findsOneWidget);
    expect(find.byKey(_row), findsNothing);
  });

  testWidgets('a goal command without a status read can still offer Start', (
    tester,
  ) async {
    await open(tester, port: _PortWithoutStatus());
    expect(sign(Symbols.add), findsOneWidget);
    await plus(tester);
    expect(find.byKey(_row), findsOneWidget);
  });

  testWidgets('start again by itself still waits for goal status', (
    tester,
  ) async {
    await open(
      tester,
      port: _Port([GoalCapabilities.start, GoalCapabilities.startAgain]),
    );
    await plus(tester);
    expect(find.byKey(_row), findsNothing);
  });

  testWidgets('Claude Code shows its native Goal tile even when another '
      'process owns the conversation', (tester) async {
    final observed = await tester.runAsync(() async {
      final harness = makeClaudeHarness();
      addTearDown(harness.dispose);
      final agents = File('${harness.temp.path}/agents.json')
        ..writeAsStringSync(
          jsonEncode([
            {
              'pid': 424242,
              'sessionId': textSessionId,
              'kind': 'interactive',
              'cwd': harness.project.path,
              'status': 'busy',
            },
          ]),
        );
      harness.env['FAKE_CLAUDE_AGENTS_FILE'] = agents.path;
      final directory = ClaudeLiveDirectory(
        servers: serversFor(connectionFor(harness)),
      );
      addTearDown(directory.close);
      final handle = await directory.open(
        profile: claudeTestProfile,
        credential: claudeTestCredential,
        session: claudeTestRef(textSessionId),
      );
      addTearDown(handle.close);
      final view = await handle.updates
          .firstWhere((view) => view.phase == SessionLivePhase.live)
          .timeout(const Duration(seconds: 5));
      final goals = (handle as SessionGoalSource).goals;
      expect(goals, isNotNull);
      expect(goals!.canAct, isFalse);
      expect(
        goals.capabilities.keys,
        unorderedEquals([GoalCapabilities.start, GoalCapabilities.startAgain]),
      );
      return (goals, view.state?.goal);
    });
    await open(
      tester,
      port: observed!.$1,
      goal: GoalObservation(_goal(GoalStatus.active)),
      showPageWithoutOutbox: true,
    );
    await plus(tester);
    expect(find.byKey(_pane), findsOneWidget);
    expect(find.text('All tests pass'), findsOneWidget);
    expect(find.byKey(_action('start')), findsNothing);
    expect(find.byKey(_objective), findsNothing);
    expect(find.byKey(_action('pause')), findsNothing);
    expect(find.byKey(_action('resume')), findsNothing);
    expect(find.byKey(_action('clear')), findsNothing);
  });

  testWidgets('a read-only goal port with no goal shows no Goal tile', (
    tester,
  ) async {
    await open(
      tester,
      port: _Port(GoalCapabilities.keys, false),
      goal: const GoalObservation(null),
    );
    expect(sign(Symbols.add), findsOneWidget);
    await plus(tester);
    expect(find.byKey(_row), findsNothing);
    expect(find.byKey(_pane), findsNothing);
  });

  testWidgets('a read-only goal port with a goal shows its status tile', (
    tester,
  ) async {
    await open(
      tester,
      port: _Port(GoalCapabilities.keys, false),
      goal: GoalObservation(_goal(GoalStatus.active)),
    );
    await plus(tester);
    expect(find.byKey(_row), findsOneWidget);
    expect(find.byKey(_pane), findsOneWidget);
    expect(find.text('All tests pass'), findsOneWidget);
    expect(find.byKey(_action('start')), findsNothing);
    expect(find.byKey(_objective), findsNothing);
    expect(find.byKey(_action('pause')), findsNothing);
    expect(find.byKey(_action('resume')), findsNothing);
    expect(find.byKey(_action('clear')), findsNothing);
  });

  testWidgets('the + follows the goal', (tester) async {
    await open(tester, port: _Port(), goal: const GoalObservation(null));
    expect(sign(Symbols.add), findsOneWidget);
    await show(tester, GoalObservation(_goal(GoalStatus.active)));
    expect(find.byKey(_rings), findsOneWidget);
    expect(tooltip(tester), contains('Goal active'));
    for (final (status, label) in [
      (GoalStatus.paused, 'Goal paused'),
      (GoalStatus.blocked, 'Goal blocked'),
      (GoalStatus.limited, 'Goal stopped by a limit'),
      (null, 'Goal stopped'),
    ]) {
      await show(tester, GoalObservation(_goal(status)));
      expect(sign(Symbols.pause), findsOneWidget, reason: label);
      expect(tooltip(tester), contains(label));
    }
    await show(tester, GoalObservation(_goal(GoalStatus.complete)));
    expect(sign(Symbols.check), findsOneWidget);
    await show(tester, const GoalObservation(null));
    expect(sign(Symbols.add), findsOneWidget);
  });

  group('the check of a met goal', () {
    final met = GoalObservation(_goal(GoalStatus.complete));

    testWidgets('goes with a tap, which opens the goal, and stays gone', (
      tester,
    ) async {
      await open(tester, port: _Port(), goal: met);
      await tester.pump(const Duration(hours: 5));
      expect(sign(Symbols.check), findsOneWidget);
      await plus(tester);
      expect(find.byKey(_pane), findsOneWidget);
      expect(sign(Symbols.check), findsNothing);
      await plus(tester);
      // The goal is still there, one tap further.
      await plus(tester);
      expect(find.byKey(_pane), findsNothing);
      await tester.tap(find.byKey(_row));
      await tester.pump();
      expect(find.text('Goal met'), findsOneWidget);
      // Another launch remembers it.
      final again = GoalSeenStore(store: V2MetadataStore(backend: backend));
      addTearDown(again.dispose);
      await again.initialize();
      expect(
        again.seen(live.session.storageKey, 'g1@${_at.millisecondsSinceEpoch}'),
        isTrue,
      );
      // Another goal met is another check.
      await show(tester, GoalObservation(_goal(GoalStatus.complete, id: 'g2')));
      expect(sign(Symbols.check), findsOneWidget);
    });

    testWidgets('goes with a newer message from anywhere, also once undone', (
      tester,
    ) async {
      await open(tester, port: _Port());
      final old = user(
        live.session,
        'old',
        _at.subtract(const Duration(minutes: 1)),
      );
      await show(tester, met, items: [old]);
      expect(sign(Symbols.check), findsOneWidget);
      await show(
        tester,
        met,
        items: [
          old,
          user(live.session, 'new', _at.add(const Duration(minutes: 1))),
        ],
      );
      expect(sign(Symbols.check), findsNothing);
      await show(tester, met, items: [old]);
      expect(sign(Symbols.check), findsNothing);
    });

    testWidgets('without times, with a message seen to arrive after it', (
      tester,
    ) async {
      await open(tester, port: _Port());
      final untimed = GoalObservation(_goal(GoalStatus.complete, timed: false));
      final old = user(live.session, 'old', null);
      await show(tester, untimed, items: [old]);
      expect(sign(Symbols.check), findsOneWidget);
      await show(
        tester,
        untimed,
        items: [old, user(live.session, 'new', null)],
      );
      expect(sign(Symbols.check), findsNothing);
    });
  });

  group('the rings', () {
    testWidgets('breathe only while the goal is pursued here and now', (
      tester,
    ) async {
      await open(
        tester,
        port: _Port(),
        goal: GoalObservation(_goal(GoalStatus.active)),
      );
      expect(tester.hasRunningAnimations, isTrue);
      await show(
        tester,
        GoalObservation(_goal(GoalStatus.active)),
        phase: SessionLivePhase.reconnecting,
      );
      expect(find.byKey(_rings), findsOneWidget);
      expect(
        tester
            .widget<ComposerGoalIcon>(find.byType(ComposerGoalIcon))
            .breathing,
        isFalse,
      );
    });

    testWidgets('hold still with reduced motion and in a hidden tab', (
      tester,
    ) async {
      Future<void> icon({bool reduced = false, bool ticks = true}) =>
          tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(disableAnimations: reduced),
                child: TickerMode(
                  enabled: ticks,
                  child: const ComposerGoalIcon(sign: ComposerGoalSign.active),
                ),
              ),
            ),
          );
      await icon();
      expect(tester.binding.hasScheduledFrame, isTrue);
      await icon(reduced: true);
      await tester.pumpAndSettle();
      expect(find.byKey(_rings), findsOneWidget);
      await icon(ticks: false);
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  });

  group('the panel', () {
    testWidgets('sets a goal and keeps the words that did not go', (
      tester,
    ) async {
      final port = _Port();
      await open(tester, port: port, goal: const GoalObservation(null));
      await plus(tester);
      // Without a goal it opens as it was left.
      expect(find.byKey(_pane), findsNothing);
      await tester.tap(find.byKey(_row));
      await tester.pump();
      FilledButton start() => tester.widget(find.byKey(_action('start')));
      expect(start().onPressed, isNull);
      await tester.enterText(find.byKey(_objective), 'pause');
      await tester.pump();
      expect(start().onPressed, isNull);
      expect(find.textContaining('reads as a command'), findsOneWidget);
      await tester.enterText(find.byKey(_objective), 'All tests pass');
      await tester.pump();
      port.answer = Completer();
      await tester.tap(find.byKey(_action('start')));
      await tester.pump();
      expect(start().onPressed, isNull);
      port.answer!.complete(SessionGoalOutcome.uncertain);
      await tester.pump();
      expect(port.sent, [(SessionGoalAction.start, 'All tests pass')]);
      expect(find.byKey(_action('failed')), findsOneWidget);
      expect(find.text('All tests pass'), findsOneWidget);
      port.answer = null;
      await tester.tap(find.byKey(_action('start')));
      await tester.pump();
      expect(port.sent, hasLength(2));
      expect(find.byKey(_action('failed')), findsNothing);
      expect(find.text('All tests pass'), findsNothing);
    });

    testWidgets('an action of the conversation left behind tells nothing', (
      tester,
    ) async {
      final port = _Port()..answer = Completer();
      await open(tester, port: port);
      final goal = ComposerGoal(live: () => live, seen: () => seen);
      addTearDown(goal.dispose);
      await show(tester, const GoalObservation(null));
      goal.objective.text = 'Ship it';
      final late = goal.act(SessionGoalAction.start);
      expect(goal.busy, SessionGoalAction.start);
      goal.reset();
      goal.objective.text = 'Ship it';
      port.answer!.complete(SessionGoalOutcome.uncertain);
      await late;
      expect(goal.failed, isNull);
      expect(goal.objective.text, 'Ship it');
    });

    testWidgets('Enter sends nothing while the conversation is not current', (
      tester,
    ) async {
      final port = _Port();
      await open(tester, port: port, goal: const GoalObservation(null));
      await plus(tester);
      await tester.tap(find.byKey(_row));
      await tester.pump();
      await tester.enterText(find.byKey(_objective), 'Ship it');
      await show(
        tester,
        const GoalObservation(null),
        phase: SessionLivePhase.reconnecting,
      );
      if (find.byKey(_objective).evaluate().isNotEmpty) {
        await tester.testTextInput.receiveAction(TextInputAction.go);
        await tester.pump();
      }
      expect(port.sent, isEmpty);
    });

    testWidgets('a tap that closes it sees a goal met meanwhile', (
      tester,
    ) async {
      await open(
        tester,
        port: _Port(),
        goal: GoalObservation(_goal(GoalStatus.active)),
      );
      await plus(tester);
      await show(tester, GoalObservation(_goal(GoalStatus.complete)));
      expect(sign(Symbols.check), findsOneWidget);
      await plus(tester);
      expect(find.byKey(_panel), findsNothing);
      expect(sign(Symbols.check), findsNothing);
    });

    testWidgets('opens on the goal and offers what fits its state', (
      tester,
    ) async {
      final port = _Port();
      await open(
        tester,
        port: port,
        goal: GoalObservation(_goal(GoalStatus.active)),
        repliesShown: true,
      );
      await plus(tester);
      expect(find.text('All tests pass'), findsOneWidget);
      expect(find.text('One file is missing.'), findsOneWidget);
      expect(find.text('Round 7 of 50'), findsOneWidget);
      expect(find.byKey(_action('resume')), findsNothing);
      await tester.tap(find.byKey(_action('pause')));
      await tester.pump();
      await show(tester, GoalObservation(_goal(GoalStatus.paused)));
      expect(find.byKey(_action('pause')), findsNothing);
      await tester.tap(find.byKey(_action('resume')));
      await tester.pump();
      await tester.tap(find.byKey(_action('clear')));
      await tester.pump();
      expect(
        [for (final (action, _) in port.sent) action],
        [
          SessionGoalAction.pause,
          SessionGoalAction.resume,
          SessionGoalAction.clear,
        ],
      );
      // The quick replies take its place, and were never turned off.
      expect(replies.listShown, isTrue);
      await tester.tap(find.byKey(const ValueKey('composer-quick-replies')));
      await tester.pump();
      expect(find.byKey(_pane), findsNothing);
      expect(find.byKey(const ValueKey('quick-reply-a')), findsOneWidget);
      expect(replies.listShown, isTrue);
    });

    testWidgets('a harness that can start again offers start with a goal', (
      tester,
    ) async {
      final port = _Port(const [
        GoalCapabilities.start,
        GoalCapabilities.startAgain,
      ]);
      await open(
        tester,
        port: port,
        goal: GoalObservation(_goal(GoalStatus.active)),
      );
      await plus(tester);
      expect(find.byKey(_objective), findsOneWidget);
      expect(find.byKey(_action('start')), findsOneWidget);
      await tester.enterText(find.byKey(_objective), 'All tests passed');
      await tester.pump();
      await tester.ensureVisible(find.byKey(_action('start')));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byKey(_action('start')));
      await tester.pump();
      expect(port.sent, [(SessionGoalAction.start, 'All tests passed')]);
    });

    testWidgets(
      'a harness without startAgain hides start while a goal exists',
      (tester) async {
        final port = _Port();
        await open(
          tester,
          port: port,
          goal: GoalObservation(_goal(GoalStatus.active)),
        );
        await plus(tester);
        expect(find.byKey(_objective), findsNothing);
        expect(find.byKey(_action('start')), findsNothing);
      },
    );

    testWidgets('another harness: no rounds, no reason, stopped by a limit', (
      tester,
    ) async {
      await open(
        tester,
        port: _Port(const [GoalCapabilities.start, GoalCapabilities.clear]),
        goal: GoalObservation(
          _goal(
            GoalStatus.limited,
            reason: null,
            rounds: null,
            maxRounds: null,
            timed: false,
          ),
        ),
      );
      await plus(tester);
      expect(find.text('Goal stopped by a limit'), findsOneWidget);
      expect(find.text('Reason'), findsNothing);
      expect(find.textContaining('Round'), findsNothing);
      expect(find.byKey(_action('resume')), findsNothing);
      expect(find.byKey(_action('clear')), findsOneWidget);
    });

    testWidgets('a harness that cannot pause offers no pause', (tester) async {
      await open(
        tester,
        port: _Port(const [GoalCapabilities.start, GoalCapabilities.clear]),
        goal: GoalObservation(_goal(GoalStatus.active)),
      );
      await plus(tester);
      expect(find.byKey(_action('pause')), findsNothing);
      expect(find.byKey(_action('clear')), findsOneWidget);
    });

    testWidgets('a harness that only reports goals shows them alone', (
      tester,
    ) async {
      await open(tester, port: _Port(const []));
      await show(tester, const GoalObservation(null));
      await plus(tester);
      expect(find.byKey(_row), findsNothing);
      await plus(tester);
      await show(tester, GoalObservation(_goal(GoalStatus.active)));
      await plus(tester);
      expect(find.text('All tests pass'), findsOneWidget);
      for (final action in SessionGoalAction.values) {
        expect(find.byKey(_action(action.name)), findsNothing);
      }
    });

    testWidgets('a sub-conversation starts no goal', (tester) async {
      await open(
        tester,
        port: _Port(),
        goal: const GoalObservation(null),
        parent: 'ses_parent',
      );
      await plus(tester);
      expect(find.byKey(_row), findsNothing);
    });

    testWidgets('keys in the objective are its own; Escape closes', (
      tester,
    ) async {
      final port = _Port();
      await open(
        tester,
        port: port,
        goal: const GoalObservation(null),
        size: const Size(1200, 800),
      );
      await plus(tester);
      await tester.tap(find.byKey(_row));
      await tester.pump();
      await tester.tap(find.byKey(_objective));
      await tester.pump();
      await tester.enterText(find.byKey(_objective), 'Ship it');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();
      expect(port.sent, [(SessionGoalAction.start, 'Ship it')]);
      await tester.tap(find.byKey(_objective));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(_panel), findsNothing);
    });

    for (final locale in const [Locale('de'), Locale('ar'), Locale('pt')]) {
      testWidgets('fits a small phone with large text in $locale', (
        tester,
      ) async {
        await open(
          tester,
          port: _Port(),
          goal: GoalObservation(_goal(GoalStatus.paused)),
          size: const Size(320, 480),
          locale: locale,
        );
        await plus(tester);
        expect(find.byKey(_pane), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
