import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

/// The reads of the context usage, which follow a turn on their own.
int contextReads(TrackingClaudeShell shell) =>
    shell.lines.where((line) => line.contains('"get_context_usage"')).length;

void main() {
  for (final shell in availableShells()) {
    test(
      '[${shell.name}] first saved-session send makes one ownership pass',
      () async {
        final harness = makeSessionsHarness(shell);
        final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
        final runs = ClaudeRuns(shell: tracking, stateRoot: harness.stateRoot);
        final sessions = makeSessions(
          harness,
          FakeClaudeHistory(),
          runs: runs,
          startTimers: false,
        );
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        final ref = sessionRef(claudeUuid());
        sessions.watch(ref, directory: harness.project.path);
        await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
        tracking.counts.clear();
        final receipt = await sessions.send(
          ref,
          const CommandId('first-resume'),
          text: 'SCRIPT:text',
        );
        expect(receipt.state.known, ReceiptState.accepted);
        expect(
          (
            agents: tracking.counts[claudeAgentsScript],
            runs: tracking.counts[claudeRunsScript],
            execs:
                tracking.counts.values.fold(0, (sum, count) => sum + count) -
                contextReads(tracking),
            followers: tracking.followStarts,
          ),
          // The owners, the launch, which carries the initialize, and the
          // line.
          (agents: 1, runs: 1, execs: 4, followers: 1),
        );
        final journal = journalLines(sessions.liveRun(ref)!);
        expect(journal.first, contains('"subtype":"initialize"'));
        expect(journal[1], contains('SCRIPT:text'));
      },
    );

    /// Conversations over a shell that counts, and nothing else running.
    (TestHarness, TrackingClaudeShell, ClaudeSessions) make({
      Future<String?> Function(String directory)? resolveLaunchDirectory,
    }) {
      final harness = makeSessionsHarness(shell);
      final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
      final sessions = makeSessions(
        harness,
        FakeClaudeHistory(),
        runs: ClaudeRuns(shell: tracking, stateRoot: harness.stateRoot),
        resolveLaunchDirectory: resolveLaunchDirectory,
      );
      addTearDown(() async {
        await sessions.close();
        await killAllRuns(harness);
        await harness.dispose();
      });
      return (harness, tracking, sessions);
    }

    Future<SessionRef> created(
      TestHarness harness,
      ClaudeSessions sessions,
    ) async {
      final ref = (await sessions.create(project: projectRef(harness))).ref;
      await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
      return ref;
    }

    test('[${shell.name}] a new conversation asks only for its launch '
        '(#760)', () async {
      final (harness, tracking, sessions) = make();
      final ref = await created(harness, sessions);
      expect(tracking.counts, {claudeLaunchScript: 1});
      expect(tracking.followStarts, 1);
      // The one the launch sent is answered to its follower.
      await waitFor(() => sessions.catalog(ref) != null);
      expect(
        journalLines(
          sessions.liveRun(ref)!,
        ).where((line) => line.contains('"subtype":"initialize"')),
        hasLength(1),
      );
    });

    test('[${shell.name}] a followed run takes a message in one trip '
        '(#760)', () async {
      final (harness, tracking, sessions) = make();
      final ref = await created(harness, sessions);
      tracking
        ..counts.clear()
        ..lines.clear();
      final receipt = await sessions.send(
        ref,
        const CommandId('one-trip'),
        text: 'SCRIPT:text',
      );
      expect(receipt.state.known, ReceiptState.accepted);
      expect(tracking.counts[claudeWriteScript], 1 + contextReads(tracking));
      expect(tracking.counts[claudeStateScript], isNull);
      expect(tracking.counts[claudeRunsScript], isNull);
    });

    test('[${shell.name}] a message for a run that just ended goes once, to '
        'the next one (#760)', () async {
      final (harness, tracking, sessions) = make();
      final ref = await created(harness, sessions);
      final ended = sessions.liveRun(ref)!;
      Process.killPid(ended.pid!, ProcessSignal.sigkill);
      await waitFor(() => !Directory('/proc/${ended.pid}').existsSync());
      expect(sessions.liveRun(ref), same(ended), reason: 'not noticed yet');
      final receipt = await sessions.send(
        ref,
        const CommandId('after-end'),
        text: 'SCRIPT:text',
      );
      expect(receipt.state.known, ReceiptState.accepted);
      final next = sessions.liveRun(ref)!;
      expect(next.runId, isNot(ended.runId));
      expect(tracking.launchCalls, 2);
      final uuid = claudeMessageUuid(const CommandId('after-end'));
      Iterable<String> lines(ClaudeRun run) =>
          journalLines(run).where((line) => line.contains(uuid));
      expect(lines(ended), isEmpty);
      expect(lines(next), hasLength(1));
    });

    test('[${shell.name}] without its project the ended run says why '
        '(#760)', () async {
      var there = true;
      final (harness, _, sessions) = make(
        resolveLaunchDirectory: (path) async => there ? path : null,
      );
      final ref = await created(harness, sessions);
      final ended = sessions.liveRun(ref)!;
      there = false;
      Process.killPid(ended.pid!, ProcessSignal.sigkill);
      await waitFor(() => !Directory('/proc/${ended.pid}').existsSync());
      final receipt = await sessions.send(
        ref,
        const CommandId('no-project'),
        text: 'SCRIPT:text',
      );
      expect(receipt.state.known, ReceiptState.unavailable);
      expect(
        receipt.error?.rawType ?? receipt.reason,
        'projectDirectoryUnavailable',
      );
    });
  }
}
