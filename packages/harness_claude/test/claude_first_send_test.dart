import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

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
            execs: tracking.counts.values.fold(0, (sum, count) => sum + count),
            followers: tracking.followStarts,
          ),
          (agents: 1, runs: 1, execs: 6, followers: 1),
        );
        final journal = journalLines(sessions.liveRun(ref)!);
        expect(journal.first, contains('"subtype":"initialize"'));
        expect(journal[1], contains('SCRIPT:text'));
      },
    );
  }
}
