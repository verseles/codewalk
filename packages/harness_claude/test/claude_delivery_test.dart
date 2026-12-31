import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:harness_claude/src/claude_session_core.dart';
import 'package:harness_claude/src/claude_session_scripts.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

/// What the connection loses while a message is on its way, and what that
/// message may become (#760).
void main() {
  final shell = availableShells().first;
  const id = CommandId('delivered-once');
  final uuid = claudeMessageUuid(id);

  late TestHarness harness;
  late TrackingClaudeShell tracking;
  late ClaudeSessionsCore core;
  late SessionRef ref;
  var there = true;

  setUp(() async {
    there = true;
    harness = makeSessionsHarness(shell);
    tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
    core = ClaudeSessionsCore(
      runs: ClaudeRuns(shell: tracking, stateRoot: harness.stateRoot),
      harness: sessionHarnessRef,
      history: FakeClaudeHistory(),
      claudePath: harness.claudePath,
      resolveLaunchDirectory: (path) async => there ? path : null,
      uncertainRetryDelay: const Duration(milliseconds: 20),
      startTimers: false,
    );
    ref = (await core.create(project: projectRef(harness))).ref;
    await waitFor(() => core.watches[ref]?.attached ?? false);
  });
  tearDown(() async {
    await core.close();
    await killAllRuns(harness);
    await harness.dispose();
  });

  Future<CommandReceipt> send() => core.send(ref, id, text: 'SCRIPT:text');

  ClaudeRun live() => core.watches[ref]!.run!;

  Future<void> end(ClaudeRun run) async {
    Process.killPid(run.pid!, ProcessSignal.sigkill);
    await waitFor(() => !Directory('/proc/${run.pid}').existsSync());
  }

  int taken(ClaudeRun run) =>
      journalLines(run).where((line) => line.contains(uuid)).length;

  /// Every call of [script] fails until it is taken off.
  void failing(String script) {
    Future<void> fail() async {
      tracking.beforeOnce[script] = fail;
      throw StateError('dropped');
    }

    tracking.beforeOnce[script] = fail;
  }

  /// Someone else took the conversation.
  void takeAway() => core.watches[ref]!
    ..readOnly = true
    ..run = null;

  test('a read that fails is not a message that did not arrive', () async {
    final ended = live();
    // The run takes the message and ends, and nobody hears of it.
    tracking.afterOnce[claudeWriteScript] = () async {
      await waitFor(
        () =>
            File('${ended.runDir}/out.jsonl').readAsStringSync().contains(uuid),
      );
      await end(ended);
      throw StateError('dropped');
    };
    failing(claudeLogHasScript);
    final receipt = await send();
    expect(receipt.state.known, ReceiptState.uncertain);
    expect(tracking.launchCalls, 1, reason: 'no other run to repeat it in');
  });

  test('one failed read is read again', () async {
    final ended = live();
    tracking.beforeOnce[claudeWriteScript] = () => end(ended);
    tracking.beforeOnce[claudeLogHasScript] = () async =>
        throw StateError('dropped');
    final receipt = await send();
    expect(receipt.state.known, ReceiptState.accepted);
    expect(tracking.launchCalls, 2);
    expect(taken(ended), 0);
    expect(taken(live()), 1);
  });

  test('a run that took the message and ended is not repeated', () async {
    final ended = live();
    tracking.afterOnce[claudeWriteScript] = () async {
      await waitFor(
        () =>
            File('${ended.runDir}/out.jsonl').readAsStringSync().contains(uuid),
      );
      await end(ended);
      throw StateError('dropped');
    };
    final receipt = await send();
    expect(receipt.state.known, ReceiptState.accepted);
    expect(tracking.launchCalls, 1);
  });

  test('a message moves to another run once', () async {
    final first = live();
    ClaudeRun? second;
    tracking.beforeOnce[claudeWriteScript] = () async {
      tracking.beforeOnce[claudeWriteScript] = () async {
        second = live();
        await end(second!);
      };
      await end(first);
    };
    final receipt = await send();
    expect(receipt.state.known, ReceiptState.unavailable);
    expect(receipt.error?.rawType ?? receipt.reason, isNot('launchFailed'));
    expect(tracking.launchCalls, 2);
    expect(taken(first) + taken(second!), 0);
  });

  test('a conversation taken away meanwhile gets no second write', () async {
    final run = live();
    tracking.beforeOnce[claudeWriteScript] = () async {
      tracking.beforeOnce[claudeStateScript] = () async => takeAway();
      throw StateError('dropped');
    };
    final receipt = await send();
    expect(receipt.state.known, ReceiptState.uncertain);
    expect(taken(run), 0);
    expect(tracking.counts[claudeWriteScript], 1);
  });

  test('nor one in the run opened to repeat it', () async {
    final ended = live();
    tracking.beforeOnce[claudeWriteScript] = () => end(ended);
    tracking.beforeOnce[claudeFollowScript] = () async => takeAway();
    final receipt = await send();
    expect(receipt.state.known, ReceiptState.unavailable);
    expect(tracking.counts[claudeWriteScript], 1);
  });

  test('without its project, a message that may have arrived is not '
      'refused', () async {
    final ended = live();
    tracking.afterOnce[claudeWriteScript] = () async {
      await end(ended);
      throw StateError('dropped');
    };
    failing(claudeLogHasScript);
    there = false;
    final receipt = await send();
    expect(receipt.state.known, ReceiptState.uncertain);
  });
}
