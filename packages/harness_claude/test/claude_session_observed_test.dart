import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

SessionGoal _goal(GoalStatus status, {String id = 'claude:goal:g1'}) =>
    SessionGoal(
      id: id,
      objective: 'Say hello three times',
      status: OpenValue.known(status),
    );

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
}
