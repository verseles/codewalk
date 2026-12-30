@TestOn('linux || mac-os')
library;

import 'dart:async';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

/// Does [whileAsked] while the app asks how a run is.
final class _SlowStateShell implements ClaudeShell {
  _SlowStateShell(this.inner);

  final ClaudeShell inner;
  Future<void> Function()? whileAsked;

  @override
  Future<ClaudeProcess> start(String script, List<String> args) =>
      inner.start(script, args);

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    final result = await inner.run(
      script,
      args,
      stdin: stdin,
      timeout: timeout,
    );
    if (script == claudeStateScript) {
      final then = whileAsked;
      whileAsked = null;
      await then?.call();
    }
    return result;
  }
}

void main() {
  test('a turn that ends while its stop is on the way needs none, and the next '
      'one is not stopped (#775)', () async {
    final hold = File('${claudeTestTemp('cc-hold-').path}/release');
    addTearDown(() => hold.parent.deleteSync(recursive: true));
    final harness = makeSessionsHarness(
      availableShells().first,
      extraEnv: {'FAKE_CLAUDE_SLOW_HOLD_FILE': hold.path},
    );
    final shell = _SlowStateShell(sessionsRuns(harness).shell);
    final sessions = makeSessions(
      harness,
      FakeClaudeHistory(),
      runs: ClaudeRuns(shell: shell, stateRoot: harness.stateRoot),
    );
    addTearDown(() async {
      await sessions.close();
      await killAllRuns(harness);
      await harness.dispose();
    });
    final ref = (await sessions.create(project: projectRef(harness))).ref;
    bool idle(SessionState s) => s.execution?.kind.known == ExecutionKind.idle;
    int answers(SessionState s) => s.timeline.whereType<TurnOutcome>().length;
    await sessions.send(ref, const CommandId('slow'), text: 'SCRIPT:slow');
    await waitForStore(
      sessions,
      ref,
      (s) => s.timeline.whereType<AssistantText>().any(
        (item) => item.text.isNotEmpty,
      ),
      reason: 'streaming',
    );

    shell.whileAsked = () async {
      hold.createSync();
      await waitForStore(sessions, ref, idle, reason: 'turn ended');
    };
    final receipt = await sessions.interrupt(ref, const CommandId('stop'));
    expect(receipt.state.known, ReceiptState.accepted);
    expect(sessions.stopRequested(ref), isFalse);
    expect(idle(sessions.store.peek(ref)!), isTrue);

    // Longer than the wait after which a stop is sent again.
    await Future<void>.delayed(const Duration(milliseconds: 700));
    final before = answers(sessions.store.peek(ref)!);
    await sessions.send(ref, const CommandId('next'), text: 'SCRIPT:text');
    await waitForStore(
      sessions,
      ref,
      (s) => idle(s) && answers(s) > before,
      reason: 'next turn ended',
    );
    expect(
      sessions.store
          .peek(ref)!
          .timeline
          .whereType<TurnOutcome>()
          .map((outcome) => outcome.kind.known),
      isNot(contains(OutcomeKind.interrupted)),
    );
    expect(
      journalLines(
        sessions.liveRun(ref)!,
      ).where((line) => line.contains('"interrupt"')),
      isEmpty,
    );
  });
}
