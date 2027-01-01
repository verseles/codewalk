import 'dart:async';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:harness_claude/src/claude_session_core.dart';
import 'package:harness_claude/src/claude_session_scripts.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

/// One whose recovery has little time.
final class _HurriedSessions extends ClaudeSessionsCore {
  _HurriedSessions({
    required super.runs,
    required super.harness,
    required super.history,
    required super.claudePath,
  }) : super(
         uncertainRetryDelay: const Duration(milliseconds: 20),
         startTimers: false,
       );

  @override
  Duration get recoveryReadLimit => const Duration(milliseconds: 1500);
  @override
  Duration get recoveryLimit => const Duration(seconds: 2);
}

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

  test('nor is a log that is not there', () async {
    final ended = live();
    tracking.afterOnce[claudeWriteScript] = () async {
      await end(ended);
      File('${ended.runDir}/out.jsonl').deleteSync();
      throw StateError('dropped');
    };
    final receipt = await send();
    expect(receipt.state.known, ReceiptState.uncertain);
    expect(tracking.launchCalls, 1);
  });

  test('a read that hangs does not hold the message', () async {
    final ended = live();
    tracking.beforeOnce[claudeWriteScript] = () => end(ended);
    final receipt = await send();
    expect(receipt.state.known, ReceiptState.accepted);
    expect(tracking.timeouts[claudeStateScript], everyElement(isNotNull));
    expect(tracking.timeouts[claudeLogHasScript], everyElement(isNotNull));
  });

  test('no first write once the conversation may be of another', () async {
    final watch = core.watches[ref]!;
    for (var turns = 0; turns < 24; turns++) {
      bool? unknownAtWrite;
      tracking.beforeOnce[claudeWriteScript] = () async =>
          unknownAtWrite = watch.ownershipUnknown;
      final sent = core.send(
        ref,
        CommandId('turns-$turns'),
        text: 'SCRIPT:text',
      );
      for (var i = 0; i < turns; i++) {
        await Future<void>.value();
      }
      watch.ownershipUnknown = true;
      final receipt = await sent;
      watch.ownershipUnknown = false;
      tracking.beforeOnce.remove(claudeWriteScript);
      if (unknownAtWrite == null) {
        expect(receipt.reason ?? receipt.error?.rawType, isNotNull);
      }
      expect(unknownAtWrite, isNot(isTrue), reason: 'after $turns turns');
    }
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

  test('all the reads share one limit, across the run opened meanwhile '
      '(#760)', () async {
    final hurried = _HurriedSessions(
      runs: ClaudeRuns(shell: tracking, stateRoot: harness.stateRoot),
      harness: sessionHarnessRef,
      history: FakeClaudeHistory(),
      claudePath: harness.claudePath,
    );
    addTearDown(hurried.close);
    final ref = (await hurried.create(project: projectRef(harness))).ref;
    await waitFor(() => hurried.watches[ref]?.attached ?? false);
    final first = hurried.watches[ref]!.run!;
    final launches = tracking.launchCalls;
    final sinceSecondWrite = Stopwatch();
    tracking.beforeOnce[claudeWriteScript] = () async {
      tracking.beforeOnce[claudeWriteScript] = () async {
        sinceSecondWrite.start();
        // As a connection that does not come back: before the shell counts.
        Future<void> never() {
          tracking.beforeOnce[claudeStateScript] = never;
          return Completer<void>().future;
        }

        tracking.beforeOnce[claudeStateScript] = never;
        throw StateError('dropped');
      };
      tracking.beforeOnce[claudeStateScript] = () =>
          Future<void>.delayed(const Duration(milliseconds: 1200));
      await end(first);
    };
    final receipt = await hurried.send(ref, id, text: 'SCRIPT:text');
    expect(receipt.state.known, ReceiptState.uncertain);
    expect(tracking.launchCalls, launches + 1);
    // Less than what one read may take alone: 1.2 s were spent before.
    expect(
      sinceSecondWrite.elapsed,
      lessThan(const Duration(seconds: 1, milliseconds: 400)),
    );
  });
}
