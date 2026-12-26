import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:harness_claude/src/claude_session_core.dart';
import 'package:harness_claude/src/claude_session_observed.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

final class _ThrowingGoalSendSessions extends ClaudeSessionsCore {
  _ThrowingGoalSendSessions({
    required super.runs,
    required super.harness,
    required super.history,
    required super.claudePath,
  });

  @override
  Future<ClaudeSendOutcome> sendWithReconcile(
    SessionRef ref,
    ClaudeWatch watch,
    ClaudeRun run,
    String uuid,
    String line,
  ) async {
    throw StateError('send failed');
  }
}

SessionGoal _goal(
  GoalStatus status, {
  String id = 'claude:goal:g1',
  String objective = 'Say hello three times',
}) =>
    SessionGoal(id: id, objective: objective, status: OpenValue.known(status));

void main() {
  final shell = availableShells().first;
  group('goal tracking', () => _goalTrackingTests(shell));

  ({TestHarness harness, FakeClaudeHistory history, ClaudeSessions sessions})
  setup() {
    final harness = makeSessionsHarness(shell);
    final history = FakeClaudeHistory();
    final sessions = makeSessions(harness, history);
    addTearDown(() async {
      await sessions.close();
      await killAllRuns(harness);
      await harness.dispose();
    });
    return (harness: harness, history: history, sessions: sessions);
  }

  test('hydration shows the transcript goal and title over the placeholder '
      'and the listing keeps updating title and project', () async {
    final t = setup();
    final id = claudeUuid();
    final ref = sessionRef(id);
    t.history.setNewest(
      id,
      const [],
      goal: _goal(GoalStatus.complete),
      title: 'From the transcript',
    );
    t.sessions.watch(ref, title: 'From the list');
    await waitFor(() => t.sessions.phase(ref) == ClaudeWatchPhase.live);
    final hydrated = t.sessions.store.peek(ref)!;
    expect(hydrated.info!.title, 'From the transcript');
    expect(hydrated.goal?.goal?.status.known, GoalStatus.complete);
    expect(hydrated.goal?.goal?.objective, 'Say hello three times');
    expect(hydrated.info!.project, isNull);

    t.sessions.observeListed(ref, title: 'Newer', directory: '/srv/app');
    final listed = t.sessions.store.peek(ref)!.info!;
    expect(listed.title, 'Newer');
    expect(listed.project, const ProjectRef(sessionHost, '/srv/app'));

    t.sessions.observeListed(ref, title: 'Newest');
    final kept = t.sessions.store.peek(ref)!.info!;
    expect(kept.title, 'Newest');
    expect(kept.project?.canonicalDirectory, '/srv/app');
  });

  test('a watch without a directory keeps the project the store knows and '
      'names an untitled session with the placeholder only', () async {
    final t = setup();
    final ref = sessionRef(claudeUuid());
    t.sessions.watch(ref);
    await waitFor(() => t.sessions.phase(ref) == ClaudeWatchPhase.live);
    final first = t.sessions.store.peek(ref)!.info!;
    expect(first.title, claudeUntitledSessionTitle);
    expect(first.project, isNull);

    const project = ProjectRef(sessionHost, '/srv/listed');
    t.sessions.apply(
      ref,
      (meta) => SessionInfoChanged(
        meta: meta,
        info: SessionInfo(
          ref: ref,
          title: first.title,
          ownership: first.ownership,
          project: project,
        ),
      ),
    );
    t.sessions.observeListed(ref, title: 'Real title');
    final info = t.sessions.store.peek(ref)!.info!;
    expect(info.title, 'Real title');
    expect(info.project, project);
  });

  test('a turn that ends while a goal is active rereads its status from '
      'the transcript, and an inactive goal reads nothing', () async {
    final t = setup();
    final created = await t.sessions.create(project: projectRef(t.harness));
    final ref = created.ref;
    await waitFor(() => t.sessions.catalog(ref) != null);
    t.sessions.apply(
      ref,
      (meta) => GoalChanged(
        meta: meta,
        observation: GoalObservation(
          _goal(GoalStatus.active, id: 'claude:optimistic'),
        ),
      ),
    );
    t.history.setNewest(
      ref.nativeId,
      const [],
      goal: _goal(GoalStatus.active),
      title: 'First prompt',
    );
    final before = t.history.newestCalls.length;

    expect(
      (await t.sessions.send(
        ref,
        const CommandId('turn-1'),
        text: 'SCRIPT:text',
      )).state.known,
      ReceiptState.accepted,
    );
    await waitForStore(
      t.sessions,
      ref,
      (s) => s.goal?.goal?.id == 'claude:goal:g1',
      reason: 'observed active goal replaces the optimistic one',
    );
    expect(t.history.newestCalls.length, greaterThan(before));
    expect(t.sessions.store.peek(ref)!.info!.title, 'First prompt');

    t.history.setNewest(
      ref.nativeId,
      const [],
      goal: _goal(GoalStatus.complete),
    );
    await t.sessions.send(ref, const CommandId('turn-2'), text: 'SCRIPT:text');
    await waitForStore(
      t.sessions,
      ref,
      (s) => s.goal?.goal?.status.known == GoalStatus.complete,
      reason: 'met goal',
    );

    final settled = t.history.newestCalls.length;
    await t.sessions.send(ref, const CommandId('turn-3'), text: 'SCRIPT:text');
    await waitForStore(
      t.sessions,
      ref,
      (s) =>
          s.timeline
                  .whereType<AssistantText>()
                  .where((item) => item.complete && item.text.contains('391'))
                  .length ==
              3 &&
          s.execution?.kind.known == ExecutionKind.idle,
      reason: 'third turn ended',
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(t.history.newestCalls.length, settled);
  });

  test('an external owner name wins over a listed title', () async {
    final harness = makeSessionsHarness(shell);
    final agents = File('${harness.temp.path}/agents.json')
      ..writeAsStringSync('[]');
    harness.env['FAKE_CLAUDE_AGENTS_FILE'] = agents.path;
    final history = FakeClaudeHistory();
    final sessions = makeSessions(harness, history, startTimers: true);
    addTearDown(() async {
      await sessions.close();
      await killAllRuns(harness);
      await harness.dispose();
    });
    final id = claudeUuid();
    final ref = sessionRef(id);
    history.setNewest(id, const [], title: 'From the transcript');
    sessions.watch(ref, title: 'From the list');
    await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
    expect(sessions.store.peek(ref)!.info!.title, 'From the transcript');

    agents.writeAsStringSync(
      jsonEncode([
        {
          'pid': 424242,
          'sessionId': id,
          'cwd': harness.project.path,
          'status': 'busy',
          'kind': 'interactive',
          'name': 'Named elsewhere',
        },
      ]),
    );
    await waitFor(
      () => sessions.store.peek(ref)!.info!.title == 'Named elsewhere',
      reason: 'external owner title',
    );
    sessions.observeListed(ref, title: 'Listed after owner');
    expect(sessions.store.peek(ref)!.info!.title, 'Named elsewhere');
    await sessions.refresh(ref);
    expect(sessions.store.peek(ref)!.info!.title, 'Named elsewhere');
  });

  test('the name of the owner process is cleaned as any title', () {
    String? name(Object? value) =>
        ClaudeAgent.fromJson({'pid': 1, 'name': value})!.name;
    expect(name('\u{1F399}\uFE0F Fix the login'), 'Fix the login');
    expect(name('use password=hunter2-hunter2'), isNot(contains('hunter2')));
    expect(name('x' * 300), hasLength(200));
    expect(name('\u{1F399}\uFE0F'), isNull);
    expect(name(null), isNull);
  });

  test('a known /goal subcommand is not an objective', () async {
    expect(claudeGoalObjective('/goal clear'), isNull);
    expect(claudeGoalObjective('/goal pause'), isNull);
    expect(claudeGoalObjective('/goal Ship it'), 'Ship it');
    final t = setup();
    final created = await t.sessions.create(
      project: projectRef(t.harness),
      title: 'Named',
    );
    final ref = created.ref;
    await waitFor(() => t.sessions.catalog(ref) != null);
    expect(
      (await t.sessions.send(
        ref,
        const CommandId('goal-clear'),
        text: '/goal clear',
      )).state.known,
      ReceiptState.accepted,
    );
    expect(t.sessions.store.peek(ref)!.goal?.goal, isNull);
  });

  test('a send that throws clears its pending /goal uuid', () async {
    final harness = makeSessionsHarness(shell);
    final history = FakeClaudeHistory();
    final sessions = _ThrowingGoalSendSessions(
      runs: sessionsRuns(harness),
      harness: sessionHarnessRef,
      history: history,
      claudePath: harness.claudePath,
    );
    addTearDown(() async {
      await sessions.close();
      await killAllRuns(harness);
      await harness.dispose();
    });
    final created = await sessions.create(
      project: projectRef(harness),
      title: 'Named',
    );
    final ref = created.ref;
    await waitFor(() => sessions.catalog(ref) != null);
    history.setNewest(
      ref.nativeId,
      const [],
      goal: _goal(GoalStatus.complete, objective: 'Old objective'),
    );
    await expectLater(
      sessions.send(
        ref,
        const CommandId('goal-throw'),
        text: '/goal Finish later',
      ),
      throwsStateError,
    );
    expect(sessions.watches[ref]!.pendingGoals, isEmpty);
    await sessions.refresh(ref);
    expect(sessions.store.peek(ref)!.goal!.goal!.objective, 'Old objective');
  });

  test(
    'a cancelled queued /goal restores the goal it replaced, or none',
    () async {
      for (final previous in [
        _goal(GoalStatus.active, id: 'claude:old', objective: 'Old objective'),
        null,
      ]) {
        final harness = makeSessionsHarness(shell);
        final history = FakeClaudeHistory();
        final sessions = makeSessions(harness, history);
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        final created = await sessions.create(
          project: projectRef(harness),
          title: 'Named',
        );
        final ref = created.ref;
        await waitFor(() => sessions.catalog(ref) != null);
        if (previous != null) {
          sessions.apply(
            ref,
            (meta) =>
                GoalChanged(meta: meta, observation: GoalObservation(previous)),
          );
        }
        history.setNewest(ref.nativeId, const [], goal: previous);
        await sessions.send(
          ref,
          const CommandId('turn-mute'),
          text: 'SCRIPT:mute',
        );
        const objective = 'Finish later';
        final goalCommand = const CommandId('goal-cancelled');
        expect(
          (await sessions.send(
            ref,
            goalCommand,
            text: '/goal $objective',
          )).state.known,
          ReceiptState.accepted,
        );
        await waitForStore(
          sessions,
          ref,
          (s) =>
              s.goal?.goal?.objective == objective &&
              s.goal?.goal?.status.known == GoalStatus.active,
          reason: 'optimistic queued goal',
        );
        expect(
          (await sessions.cancelQueued(
            ref,
            const CommandId('cancel-goal'),
            ItemId(claudeMessageUuid(goalCommand)),
          )).state.known,
          ReceiptState.accepted,
        );
        final expected = GoalObservation(previous);
        await waitForStore(
          sessions,
          ref,
          (s) => s.goal == expected,
          reason: 'cancelled queued goal restores $previous',
        );
      }
    },
  );

  test('hydration while a /goal is pending keeps the queued goal until its '
      'turn ends', () async {
    final harness = makeSessionsHarness(shell);
    final history = FakeClaudeHistory();
    final sessions = ClaudeSessionsCore(
      runs: sessionsRuns(harness),
      harness: sessionHarnessRef,
      history: history,
      claudePath: harness.claudePath,
      startTimers: false,
    );
    addTearDown(() async {
      await sessions.close();
      await harness.dispose();
    });
    final id = claudeUuid();
    final ref = sessionRef(id);
    final old = _goal(
      GoalStatus.complete,
      id: 'claude:old',
      objective: 'Old objective',
    );
    history.setNewest(id, const [], goal: old, title: 'Named');
    sessions.watch(ref, title: 'Named');
    await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
    expect(sessions.store.peek(ref)!.goal?.goal, old);
    final watch = sessions.watches[ref]!;
    const objective = 'Finish after resync';
    final uuid = claudeUuid();
    sessions.beginGoalSend(ref, watch, uuid);
    sessions.finishGoalSend(
      ref,
      watch,
      uuid,
      objective,
      claudeAccepted(const CommandId('goal-hydrate'), ref),
    );
    expect(sessions.store.peek(ref)!.goal?.goal?.objective, objective);
    expect(
      sessions.store.peek(ref)!.goal?.goal?.status.known,
      GoalStatus.active,
    );
    await sessions.refresh(ref);
    expect(sessions.store.peek(ref)!.goal?.goal?.objective, objective);
    expect(
      sessions.store.peek(ref)!.goal?.goal?.status.known,
      GoalStatus.active,
    );
    sessions.noteGoalLifecycle(ref, watch, uuid, 'started');
    history.setNewest(
      id,
      const [],
      goal: _goal(GoalStatus.complete, objective: objective),
      title: 'Named',
    );
    await sessions.refresh(ref);
    expect(sessions.store.peek(ref)!.goal?.goal?.objective, objective);
    expect(
      sessions.store.peek(ref)!.goal?.goal?.status.known,
      GoalStatus.complete,
    );
  });

  test('a typed /goal stores the redacted objective', () async {
    final t = setup();
    final created = await t.sessions.create(
      project: projectRef(t.harness),
      title: 'Named',
    );
    final ref = created.ref;
    await waitFor(() => t.sessions.catalog(ref) != null);
    const raw = 'Ship with token=abc123 and keep going';
    final redacted = redactCredentialText(raw);
    expect(
      (await t.sessions.send(
        ref,
        const CommandId('goal-credential'),
        text: '/goal $raw',
      )).state.known,
      ReceiptState.accepted,
    );
    expect(t.sessions.store.peek(ref)!.goal!.goal!.objective, redacted);
  });

  test('a credential-like objective the transcript redacts still reaches '
      'met', () async {
    final t = setup();
    final created = await t.sessions.create(
      project: projectRef(t.harness),
      title: 'Named',
    );
    final ref = created.ref;
    await waitFor(() => t.sessions.catalog(ref) != null);
    const raw = 'Ship with token=abc123 and keep going';
    final redacted = redactCredentialText(raw);
    expect(redacted, isNot(raw));
    t.sessions.apply(
      ref,
      (meta) => GoalChanged(
        meta: meta,
        observation: GoalObservation(
          _goal(GoalStatus.active, id: 'claude:optimistic', objective: raw),
        ),
      ),
    );
    t.history.setNewest(
      ref.nativeId,
      const [],
      goal: _goal(GoalStatus.complete, objective: redacted),
    );
    expect(
      (await t.sessions.send(
        ref,
        const CommandId('turn-credential'),
        text: 'SCRIPT:text',
      )).state.known,
      ReceiptState.accepted,
    );
    await waitForStore(
      t.sessions,
      ref,
      (s) => s.goal?.goal?.status.known == GoalStatus.complete,
      reason: 'redacted objective reaching met',
    );
    expect(t.sessions.store.peek(ref)!.goal!.goal!.objective, redacted);
  });

  test('a newer transcript goal replaces an old active goal when no /goal '
      'is pending', () async {
    final t = setup();
    final created = await t.sessions.create(
      project: projectRef(t.harness),
      title: 'Named',
    );
    final ref = created.ref;
    await waitFor(() => t.sessions.catalog(ref) != null);
    t.sessions.apply(
      ref,
      (meta) => GoalChanged(
        meta: meta,
        observation: GoalObservation(
          _goal(
            GoalStatus.active,
            id: 'claude:old',
            objective: 'Old objective',
          ),
        ),
      ),
    );
    t.history.setNewest(
      ref.nativeId,
      const [],
      goal: _goal(
        GoalStatus.complete,
        id: 'claude:new',
        objective: 'New objective',
      ),
    );
    await t.sessions.send(
      ref,
      const CommandId('turn-replace'),
      text: 'SCRIPT:text',
    );
    await waitForStore(
      t.sessions,
      ref,
      (s) =>
          s.goal?.goal?.id == 'claude:new' &&
          s.goal?.goal?.status.known == GoalStatus.complete,
      reason: 'newer transcript goal replacing the old active one',
    );
  });

  test('a typed /goal prompt shows the goal at once on a titled session and '
      'the transcript later marks it met', () async {
    final t = setup();
    final created = await t.sessions.create(
      project: projectRef(t.harness),
      title: 'Titled',
    );
    final ref = created.ref;
    await waitFor(() => t.sessions.catalog(ref) != null);
    const objective = 'Finish the release';
    expect(
      (await t.sessions.send(
        ref,
        const CommandId('goal-prompt'),
        text: '/goal $objective',
      )).state.known,
      ReceiptState.accepted,
    );
    await waitForStore(
      t.sessions,
      ref,
      (s) =>
          s.goal?.goal?.objective == objective &&
          s.goal?.goal?.status.known == GoalStatus.active,
      reason: 'optimistic goal from a typed prompt',
    );
    t.history.setNewest(
      ref.nativeId,
      const [],
      goal: _goal(GoalStatus.complete, objective: objective),
    );
    await t.sessions.send(
      ref,
      const CommandId('turn-after-goal'),
      text: 'SCRIPT:text',
    );
    await waitForStore(
      t.sessions,
      ref,
      (s) => s.goal?.goal?.status.known == GoalStatus.complete,
      reason: 'typed goal met from the transcript',
    );
  });

  test('a queued /goal is not overwritten by the old transcript goal at the '
      'previous turn end', () async {
    // The slow turn holds until the queued goal shows, however long each send
    // takes on this host (#642).
    final hold = File('${claudeTestTemp('cc-hold-').path}/release');
    addTearDown(() => hold.parent.deleteSync(recursive: true));
    final harness = makeSessionsHarness(
      shell,
      extraEnv: {
        'FAKE_CLAUDE_SLOW_DELAY': '0.01',
        'FAKE_CLAUDE_SLOW_HOLD_FILE': hold.path,
      },
    );
    final history = FakeClaudeHistory();
    final sessions = makeSessions(harness, history);
    addTearDown(() async {
      await sessions.close();
      await killAllRuns(harness);
      await harness.dispose();
    });
    final created = await sessions.create(
      project: projectRef(harness),
      title: 'Named',
    );
    final ref = created.ref;
    await waitFor(() => sessions.catalog(ref) != null);
    final old = _goal(
      GoalStatus.active,
      id: 'claude:old',
      objective: 'Old objective',
    );
    sessions.apply(
      ref,
      (meta) => GoalChanged(meta: meta, observation: GoalObservation(old)),
    );
    history.setNewest(ref.nativeId, const [], goal: old);
    final reads = history.newestCalls.length;
    expect(
      (await sessions.send(
        ref,
        const CommandId('turn-slow'),
        text: 'SCRIPT:slow',
      )).state.known,
      ReceiptState.accepted,
    );
    const objective = 'SCRIPT:mute';
    expect(
      (await sessions.send(
        ref,
        const CommandId('goal-queued'),
        text: '/goal $objective',
      )).state.known,
      ReceiptState.accepted,
    );
    await waitForStore(
      sessions,
      ref,
      (s) =>
          s.goal?.goal?.objective == objective &&
          s.goal?.goal?.status.known == GoalStatus.active,
      reason: 'optimistic queued goal',
    );
    hold.writeAsStringSync('');
    await waitFor(
      () => history.newestCalls.length > reads,
      reason: 'refresh after the slow turn ended',
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final goal = sessions.store.peek(ref)!.goal!.goal!;
    expect(goal.objective, objective);
    expect(goal.status.known, GoalStatus.active);
  });
}

typedef _Shell = ({String name, String path});

typedef _Unit = ({
  ClaudeSessionsCore sessions,
  FakeClaudeHistory history,
  SessionRef ref,
  ClaudeWatch watch,
});

Future<_Unit> _unit(_Shell shell, SessionGoal? transcript) async {
  final harness = makeSessionsHarness(shell);
  final history = FakeClaudeHistory();
  final sessions = ClaudeSessionsCore(
    runs: sessionsRuns(harness),
    harness: sessionHarnessRef,
    history: history,
    claudePath: harness.claudePath,
    startTimers: false,
  );
  addTearDown(() async {
    await sessions.close();
    await harness.dispose();
  });
  final id = claudeUuid();
  final ref = sessionRef(id);
  history.setNewest(id, const [], goal: transcript, title: 'Named');
  sessions.watch(ref, title: 'Named');
  await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
  return (
    sessions: sessions,
    history: history,
    ref: ref,
    watch: sessions.watches[ref]!,
  );
}

extension on _Unit {
  SessionGoal? get shown => sessions.store.peek(ref)!.goal?.goal;

  void transcript(SessionGoal? goal) =>
      history.setNewest(ref.nativeId, const [], goal: goal, title: 'Named');

  String queue(String objective) {
    final uuid = claudeUuid();
    sessions.beginGoalSend(ref, watch, uuid);
    sessions.finishGoalSend(
      ref,
      watch,
      uuid,
      objective,
      claudeAccepted(CommandId('goal-$uuid'), ref),
    );
    return uuid;
  }
}

void _goalTrackingTests(_Shell shell) {
  final old = _goal(
    GoalStatus.active,
    id: 'claude:old',
    objective: 'Old objective',
  );

  test('a receipt that arrives after its /goal started, ran or was '
      'cancelled never makes it wait in the queue again', () async {
    for (final state in ['started', 'input', 'completed', 'cancelled']) {
      final u = await _unit(shell, old);
      final uuid = claudeUuid();
      u.sessions.beginGoalSend(u.ref, u.watch, uuid);
      if (state == 'input') {
        u.sessions.noteGoalInput(u.watch, uuid);
      } else {
        u.sessions.noteGoalLifecycle(u.ref, u.watch, uuid, state);
      }
      u.sessions.finishGoalSend(
        u.ref,
        u.watch,
        uuid,
        'Late receipt',
        claudeAccepted(const CommandId('goal-late'), u.ref),
      );
      expect(u.watch.pendingGoals, isEmpty, reason: state);
      expect(u.watch.optimisticGoals, isEmpty, reason: state);
      expect(u.watch.seenGoals, isEmpty, reason: state);
      final running = state == 'started' || state == 'input';
      // A running turn shows the hint until its end reads the transcript.
      expect(u.shown?.objective, running ? 'Late receipt' : old.objective);
      final met = _goal(GoalStatus.complete, objective: 'Late receipt');
      u.transcript(met);
      await u.sessions.refreshAfterTurn(u.ref, u.watch);
      expect(u.shown, met, reason: state);
    }
  });

  test('a run that ends for good drops queued /goals and the transcript '
      'goal applies again', () async {
    final u = await _unit(shell, old);
    u.queue('Queued objective');
    expect(u.shown?.objective, 'Queued objective');
    await u.sessions.markRunEnded(u.ref, u.watch, reason: 'follow-ended');
    expect(u.watch.pendingGoals, isNotEmpty);
    final done = _goal(GoalStatus.complete, id: 'claude:done');
    u.transcript(done);
    await u.sessions.markRunEnded(u.ref, u.watch, reason: 'dead');
    expect(u.watch.pendingGoals, isEmpty);
    expect(u.watch.optimisticGoals, isEmpty);
    await waitFor(() => u.shown == done, reason: 'transcript goal after end');
    final later = _goal(GoalStatus.active, id: 'claude:later');
    u.transcript(later);
    await u.sessions.refresh(u.ref);
    expect(u.shown, later);
  });

  test('cancelling queued /goals in either order never shows a cancelled '
      'goal', () async {
    for (final aFirst in [true, false]) {
      final u = await _unit(shell, old);
      final a = u.queue('Goal A');
      final b = u.queue('Goal B');
      expect(u.shown?.objective, 'Goal B');
      u.sessions.noteGoalLifecycle(u.ref, u.watch, aFirst ? a : b, 'cancelled');
      expect(u.shown?.objective, aFirst ? 'Goal B' : 'Goal A');
      u.sessions.noteGoalLifecycle(u.ref, u.watch, aFirst ? b : a, 'cancelled');
      await waitFor(() => u.shown == old, reason: 'transcript goal, $aFirst');
      expect(u.watch.pendingGoals, isEmpty);
    }
  });

  test('a goal the transcript marks met while a /goal waits shows met once '
      'that /goal is cancelled', () async {
    final u = await _unit(shell, old);
    final uuid = u.queue('Queued objective');
    final met = _goal(
      GoalStatus.complete,
      id: 'claude:old',
      objective: 'Old objective',
    );
    u.transcript(met);
    await u.sessions.refreshAfterTurn(u.ref, u.watch);
    expect(u.shown?.objective, 'Queued objective');
    expect(u.watch.goalRefreshWithheld, isTrue);
    u.sessions.noteGoalLifecycle(u.ref, u.watch, uuid, 'cancelled');
    await waitFor(() => u.shown == met, reason: 'met goal after cancel');
  });

  test('restarting a met objective keeps the new goal active until its own '
      'turn ends', () async {
    final metOld = _goal(GoalStatus.complete, id: 'claude:first');
    final u = await _unit(shell, metOld);
    expect(u.shown, metOld);
    final uuid = u.queue(metOld.objective);
    await u.sessions.refreshAfterTurn(u.ref, u.watch);
    expect(u.shown?.status.known, GoalStatus.active);
    u.sessions.noteGoalLifecycle(u.ref, u.watch, uuid, 'started');
    expect(u.shown?.status.known, GoalStatus.active);
    final metNew = _goal(GoalStatus.complete, id: 'claude:second');
    u.transcript(metNew);
    await u.sessions.refreshAfterTurn(u.ref, u.watch);
    expect(u.shown, metNew);
  });

  test('a resync while a /goal waits applies the transcript goal once '
      'nothing waits', () async {
    final newer = _goal(GoalStatus.complete, id: 'claude:newer');
    // The receipt has not arrived when the queued /goal is cancelled.
    final u = await _unit(shell, old);
    final uuid = claudeUuid();
    u.sessions.beginGoalSend(u.ref, u.watch, uuid);
    u.transcript(newer);
    await u.sessions.refresh(u.ref);
    expect(u.shown, old);
    u.sessions.noteGoalLifecycle(u.ref, u.watch, uuid, 'cancelled');
    await waitFor(() => u.shown == newer, reason: 'withheld refresh');
    expect(u.watch.goalRefreshWithheld, isFalse);

    // The queued /goal ran: its turn end reads the transcript.
    final v = await _unit(shell, old);
    final queued = v.queue('Queued objective');
    v.transcript(newer);
    await v.sessions.refresh(v.ref);
    expect(v.shown?.objective, 'Queued objective');
    v.sessions.noteGoalLifecycle(v.ref, v.watch, queued, 'started');
    await v.sessions.refreshAfterTurn(v.ref, v.watch);
    expect(v.shown, newer);
  });

  test('a reserved /goal word in any case is no objective', () {
    for (final word in ['clear', 'Pause', ' RESUME ']) {
      expect(claudeGoalObjective('/goal $word'), isNull, reason: word);
    }
    expect(claudeGoalObjective('/goal clear the cache'), 'clear the cache');
  });
}
