import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

SessionGoal _goal(
  GoalStatus status, {
  String id = 'claude:goal:g1',
  String objective = 'Say hello three times',
}) =>
    SessionGoal(id: id, objective: objective, status: OpenValue.known(status));

void main() {
  final shell = availableShells().first;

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
    final sessions = makeSessions(harness, history);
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
    final harness = makeSessionsHarness(
      shell,
      extraEnv: {
        'FAKE_CLAUDE_SLOW_FIRST_DELAY': '0.5',
        'FAKE_CLAUDE_SLOW_DELAY': '0.01',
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
