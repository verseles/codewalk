import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:harness_claude/src/claude_session_core.dart';
import 'package:harness_claude/src/claude_session_observed.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

ClaudeSessionsCore _core(
  TestHarness harness,
  ClaudeHistoryPages history, {
  ClaudeRuns? runs,
  Future<String?> Function(String directory)? resolveLaunchDirectory,
  Duration ownershipInterval = const Duration(hours: 1),
  bool startTimers = false,
}) => ClaudeSessionsCore(
  runs: runs ?? sessionsRuns(harness),
  harness: sessionHarnessRef,
  history: history,
  claudePath: harness.claudePath,
  resolveLaunchDirectory: resolveLaunchDirectory,
  ownershipInterval: ownershipInterval,
  runCheckInterval: const Duration(milliseconds: 100),
  stopRequestTimeout: const Duration(milliseconds: 500),
  controlAnswerTimeout: const Duration(seconds: 4),
  attachRetryDelay: const Duration(milliseconds: 20),
  uncertainRetryDelay: const Duration(milliseconds: 20),
  startTimers: startTimers,
);

final class _GatedHistory implements ClaudeHistoryPages {
  _GatedHistory(this.inner);

  final FakeClaudeHistory inner;
  Completer<void>? gate;
  Completer<void>? entered;

  @override
  Future<ClaudeHistoryPage?> newest(String sessionId) async {
    final waiting = gate;
    if (waiting != null) {
      entered?.complete();
      await waiting.future;
      gate = null;
    }
    return inner.newest(sessionId);
  }

  @override
  Future<ClaudeHistoryPage> older(String sessionId, HistoryCursor cursor) =>
      inner.older(sessionId, cursor);
}

final class _GatedLaunchShell implements ClaudeShell {
  _GatedLaunchShell(this.inner);

  final ClaudeShell inner;
  Completer<void>? entered;
  Completer<void>? release;
  FutureOr<void> Function()? afterLaunch;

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
    if (script == claudeLaunchScript) {
      entered?.complete();
      await release!.future;
      final result = await inner.run(
        script,
        args,
        stdin: stdin,
        timeout: timeout,
      );
      await afterLaunch?.call();
      return result;
    }
    return inner.run(script, args, stdin: stdin, timeout: timeout);
  }
}

final class _DroppableFollowShell implements ClaudeShell {
  _DroppableFollowShell(this.inner);

  final ClaudeShell inner;
  final follows = <ClaudeProcess>[];

  @override
  Future<ClaudeProcess> start(String script, List<String> args) async {
    final process = await inner.start(script, args);
    if (identical(script, claudeFollowScript)) follows.add(process);
    return process;
  }

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) => inner.run(script, args, stdin: stdin, timeout: timeout);

  void dropLatest() {
    if (follows.isNotEmpty) follows.last.kill();
  }
}

bool _hasAssistant(ClaudeSessionsCore sessions, SessionRef ref) {
  final state = sessions.store.peek(ref);
  return state != null &&
      state.timeline.whereType<AssistantText>().any(
        (item) => item.complete && item.text.contains('391'),
      );
}

Future<void> _waitForStore(
  ClaudeSessionsCore sessions,
  SessionRef ref,
  bool Function(SessionState state) condition, {
  Duration timeout = const Duration(seconds: 15),
  String reason = 'store state',
}) async {
  final deadline = DateTime.now().add(timeout);
  while (true) {
    final state = sessions.store.peek(ref);
    if (state != null && condition(state)) return;
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('Timed out waiting for $reason');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  for (final shell in availableShells()) {
    group('[${shell.name}] ownership recovery', () {
      test('an attached own run re-attaches after a dropped follower while '
          'ownership was unknown', () async {
        final harness = makeSessionsHarness(shell);
        final history = FakeClaudeHistory();
        final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
        final dropper = _DroppableFollowShell(tracking);
        final runs = ClaudeRuns(shell: dropper, stateRoot: harness.stateRoot);
        final sessions = _core(harness, history, runs: runs);
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        final created = await sessions.create(project: projectRef(harness));
        final ref = created.ref;
        await waitFor(() => sessions.catalog(ref) != null);
        await waitFor(() => sessions.isAttached(ref));
        final run = sessions.liveRun(ref)!;

        tracking.failAgents = true;
        expect(await sessions.refreshOwnership(ref), isTrue);
        dropper.dropLatest();
        await waitFor(() => !sessions.isAttached(ref), reason: 'follower drop');
        expect(sessions.liveRun(ref)?.runId, run.runId);
        await Future<void>.delayed(const Duration(milliseconds: 250));
        expect(sessions.liveRun(ref)?.runId, run.runId);

        tracking.failAgents = false;
        await waitFor(
          () => sessions.isAttached(ref),
          timeout: const Duration(seconds: 8),
          reason: 'reattached after ownership read recovered',
        );
        expect(sessions.liveRun(ref)?.runId, run.runId);
        expect(
          (await sessions.send(
            ref,
            const CommandId('after-reattach'),
            text: 'SCRIPT:text',
          )).state.known,
          ReceiptState.accepted,
        );
        await waitFor(
          () => _hasAssistant(sessions, ref),
          timeout: const Duration(seconds: 8),
          reason: 'answer after reattach',
        );
      });

      test('wake keeps a working follower while ownership is unknown and a '
          'send re-probes once', () async {
        final harness = makeSessionsHarness(shell);
        final history = FakeClaudeHistory();
        final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
        final runs = ClaudeRuns(shell: tracking, stateRoot: harness.stateRoot);
        final sessions = _core(harness, history, runs: runs);
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        final created = await sessions.create(project: projectRef(harness));
        final ref = created.ref;
        await waitFor(() => sessions.catalog(ref) != null);
        await waitFor(() => sessions.isAttached(ref));
        final run = sessions.liveRun(ref)!;

        tracking.failAgents = true;
        expect(await sessions.refreshOwnership(ref), isTrue);
        await sessions.reattach(ref);
        expect(sessions.isAttached(ref), isTrue);
        expect(sessions.liveRun(ref)?.runId, run.runId);

        final reads = tracking.counts[claudeAgentsScript] ?? 0;
        final refused = await sessions.send(
          ref,
          const CommandId('probe'),
          text: 'SCRIPT:text',
        );
        expect(refused.state.known, ReceiptState.unavailable);
        expect(refused.unavailable?.reason, 'ownershipUnavailable');
        expect(tracking.counts[claudeAgentsScript] ?? 0, reads + 1);
        expect(sessions.liveRun(ref)?.runId, run.runId);

        tracking.failAgents = false;
        final accepted = await sessions.send(
          ref,
          const CommandId('after-read'),
          text: 'SCRIPT:text',
        );
        expect(accepted.state.known, ReceiptState.accepted);
        await waitFor(
          () => _hasAssistant(sessions, ref),
          timeout: const Duration(seconds: 8),
          reason: 'answer after ownership read',
        );

        expect(await sessions.refreshOwnership(ref), isFalse);
        final followsBefore = tracking.followStarts;
        await sessions.reattach(ref);
        await waitFor(
          () =>
              tracking.followStarts == followsBefore + 1 &&
              sessions.isAttached(ref),
          timeout: const Duration(seconds: 8),
          reason: 'fresh follower on normal wake',
        );
        expect(sessions.liveRun(ref)?.runId, run.runId);
      });

      test('interrupt, stopRun, cancelQueued and answer succeed on an attached '
          'own run while ownership is unknown', () async {
        // Never created: only the interrupt ends the slow turn (#642).
        final hold = File('${claudeTestTemp('cc-hold-').path}/release');
        addTearDown(() => hold.parent.deleteSync(recursive: true));
        final harness = makeSessionsHarness(
          shell,
          extraEnv: {'FAKE_CLAUDE_SLOW_HOLD_FILE': hold.path},
        );
        final history = FakeClaudeHistory();
        final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
        final runs = ClaudeRuns(shell: tracking, stateRoot: harness.stateRoot);
        final sessions = _core(harness, history, runs: runs);
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        final created = await sessions.create(project: projectRef(harness));
        final ref = created.ref;
        await waitFor(() => sessions.catalog(ref) != null);
        await waitFor(() => sessions.isAttached(ref));

        expect(
          (await sessions.send(
            ref,
            const CommandId('slow'),
            text: 'SCRIPT:slow',
          )).state.known,
          ReceiptState.accepted,
        );
        await _waitForStore(
          sessions,
          ref,
          (s) => s.timeline.whereType<AssistantText>().any(
            (item) => item.text.isNotEmpty,
          ),
          reason: 'slow turn streaming',
        );
        final queuedId = const CommandId('queued');
        expect(
          (await sessions.send(ref, queuedId, text: 'SCRIPT:text')).state.known,
          ReceiptState.accepted,
        );
        final queuedUuid = claudeMessageUuid(queuedId);
        await _waitForStore(
          sessions,
          ref,
          (s) => s.pending.any((item) => item.id.value == queuedUuid),
          reason: 'second prompt queued',
        );

        tracking.failAgents = true;
        expect(await sessions.refreshOwnership(ref), isTrue);
        final cancelled = await sessions.cancelQueued(
          ref,
          const CommandId('cancel-queued'),
          ItemId(queuedUuid),
        );
        expect(cancelled.state.known, ReceiptState.accepted);
        await _waitForStore(
          sessions,
          ref,
          (s) => s.timeline.whereType<UserInput>().any(
            (item) =>
                item.id.value == queuedUuid &&
                item.delivery.known == DeliveryState.cancelled,
          ),
          reason: 'queued prompt cancelled while unknown',
        );
        final interrupted = await sessions.interrupt(
          ref,
          const CommandId('interrupt'),
        );
        expect(interrupted.state.known, ReceiptState.accepted);
        await _waitForStore(
          sessions,
          ref,
          (s) =>
              s.execution?.kind.known == ExecutionKind.idle &&
              s.execution?.lastOutcome?.kind.known ==
                  ExecutionOutcomeKind.interrupted,
          timeout: const Duration(seconds: 8),
          reason: 'turn interrupted while unknown',
        );
        final stopped = await sessions.stopRun(
          ref,
          const CommandId('stop-run'),
        );
        expect(stopped.state.known, ReceiptState.accepted);
        await waitFor(
          () => sessions.liveRun(ref) == null,
          timeout: const Duration(seconds: 8),
          reason: 'run stopped while unknown',
        );

        tracking.failAgents = false;
        final second = await sessions.create(project: projectRef(harness));
        final answerRef = second.ref;
        await waitFor(() => sessions.catalog(answerRef) != null);
        await waitFor(() => sessions.isAttached(answerRef));
        expect(
          (await sessions.send(
            answerRef,
            const CommandId('ask'),
            text: 'SCRIPT:sh',
          )).state.known,
          ReceiptState.accepted,
        );
        InteractionRequest? request;
        await _waitForStore(sessions, answerRef, (s) {
          for (final open in s.interactions) {
            if (open.kind.known == InteractionKind.permission) {
              request = open;
              return true;
            }
          }
          return false;
        }, reason: 'permission request open');
        tracking.failAgents = true;
        expect(await sessions.refreshOwnership(answerRef), isTrue);
        final answered = await sessions.answer(
          answerRef,
          request!.id,
          ApprovalResponse('allow'),
        );
        expect(answered.state.known, ReceiptState.accepted);
        await _waitForStore(
          sessions,
          answerRef,
          (s) =>
              s.interactions.isEmpty &&
              s.execution?.kind.known == ExecutionKind.idle,
          timeout: const Duration(seconds: 8),
          reason: 'answered while unknown',
        );
      });

      test(
        'a send that would launch is refused until an ownership read succeeds',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final tracking = TrackingClaudeShell(sessionsRuns(harness).shell)
            ..failAgents = true;
          final runs = ClaudeRuns(
            shell: tracking,
            stateRoot: harness.stateRoot,
          );
          final sessions = _core(harness, history, runs: runs);
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final session = claudeUuid();
          final ref = sessionRef(session);
          sessions.watch(ref, directory: harness.project.path);
          await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
          final refused = await sessions.send(
            ref,
            const CommandId('blocked'),
            text: 'SCRIPT:text',
          );
          expect(refused.state.known, ReceiptState.unavailable);
          expect(refused.unavailable?.reason, 'ownershipUnavailable');
          expect(sessions.liveRun(ref), isNull);

          tracking.failAgents = false;
          expect(await sessions.refreshOwnership(ref), isFalse);
          final accepted = await sessions.send(
            ref,
            const CommandId('allowed'),
            text: 'SCRIPT:text',
          );
          expect(accepted.state.known, ReceiptState.accepted);
          await waitFor(
            () => _hasAssistant(sessions, ref),
            timeout: const Duration(seconds: 8),
            reason: 'answer after ownership read',
          );
        },
      );

      test('a listRuns failure leaves a detached own run unknown instead of an '
          'external owner and recovers on the next read', () async {
        final harness = makeSessionsHarness(shell);
        final history = FakeClaudeHistory();
        final agentsFile = File('${harness.temp.path}/agents.json')
          ..writeAsStringSync('[]');
        harness.env['FAKE_CLAUDE_AGENTS_FILE'] = agentsFile.path;
        final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
        final runs = ClaudeRuns(shell: tracking, stateRoot: harness.stateRoot);
        final sessions = _core(harness, history, runs: runs);
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        final session = claudeUuid();
        final ref = sessionRef(session);
        sessions.watch(ref, directory: harness.project.path);
        await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
        final run = await harness.launch(sessionId: session, manager: runs);
        final watch = sessions.watches[ref]!;
        expect(watch.run, isNull);
        agentsFile.writeAsStringSync(
          jsonEncode([
            {
              'pid': run.pid,
              'sessionId': session,
              'cwd': harness.project.path,
              'status': 'busy',
              'kind': 'interactive',
            },
          ]),
        );
        tracking.failListRuns = true;
        expect(await sessions.refreshOwnership(ref), isTrue);
        expect(watch.ownershipUnknown, isTrue);
        expect(sessions.externalOwner(ref), isNull);
        expect(sessions.isReadOnly(ref), isFalse);
        expect(
          (await sessions.send(
            ref,
            const CommandId('blocked'),
            text: 'SCRIPT:text',
          )).state.known,
          ReceiptState.unavailable,
        );
        expect(sessions.liveRun(ref), isNull);

        tracking.failListRuns = false;
        expect(await sessions.refreshOwnership(ref), isFalse);
        expect(watch.ownershipUnknown, isFalse);
        expect(sessions.externalOwner(ref), isNull);
        await waitFor(
          () => sessions.liveRun(ref)?.runId == run.runId,
          reason: 'own run adopted after listRuns recovered',
        );
        await waitFor(
          () => sessions.isAttached(ref),
          reason: 'own run attached after listRuns recovered',
        );
        expect(
          (await sessions.send(
            ref,
            const CommandId('allowed'),
            text: 'SCRIPT:text',
          )).state.known,
          ReceiptState.accepted,
        );
      });

      test(
        'an ownership tick that clears unknown starts the follower for a held '
        'run',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
          final runs = ClaudeRuns(
            shell: tracking,
            stateRoot: harness.stateRoot,
          );
          final sessions = _core(harness, history, runs: runs);
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final created = await sessions.create(project: projectRef(harness));
          final ref = created.ref;
          await waitFor(() => sessions.catalog(ref) != null);
          await waitFor(() => sessions.isAttached(ref));
          final watch = sessions.watches[ref]!;
          final run = watch.run!;

          tracking.failAgents = true;
          expect(await sessions.refreshOwnership(ref), isTrue);
          await sessions.detach(ref, watch);
          expect(watch.run?.runId, run.runId);
          expect(watch.attached, isFalse);
          expect(watch.reattachPending, isFalse);

          tracking.failAgents = false;
          await sessions.ownershipTick();
          await waitFor(
            () => watch.attached && sessions.isAttached(ref),
            timeout: const Duration(seconds: 8),
            reason: 'follower restarted by ownership tick',
          );
          expect(sessions.liveRun(ref)?.runId, run.runId);
        },
      );

      test(
        'adoption resets the previous run state, cost baseline and requests',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
          final runs = ClaudeRuns(
            shell: tracking,
            stateRoot: harness.stateRoot,
          );
          final sessions = _core(
            harness,
            history,
            runs: runs,
            ownershipInterval: const Duration(milliseconds: 100),
            startTimers: true,
          );
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final session = claudeUuid();
          final ref = sessionRef(session);
          sessions.watch(ref, directory: harness.project.path);
          await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
          expect(sessions.liveRun(ref), isNull);

          final first = await harness.launch(sessionId: session, manager: runs);
          await waitFor(
            () =>
                sessions.liveRun(ref)?.runId == first.runId &&
                sessions.isAttached(ref),
            timeout: const Duration(seconds: 8),
            reason: 'first run adopted',
          );
          expect(
            (await sessions.send(
              ref,
              const CommandId('first-turn'),
              text: 'SCRIPT:text',
            )).state.known,
            ReceiptState.accepted,
          );
          await _waitForStore(
            sessions,
            ref,
            (s) =>
                s.execution?.kind.known == ExecutionKind.idle &&
                s.usage.any((u) => u.cost != null),
            timeout: const Duration(seconds: 8),
            reason: 'first run cost observed',
          );
          final costsBefore = [
            for (final usage in sessions.store.peek(ref)!.usage)
              if (usage.cost != null) usage.cost!.amount,
          ];
          expect(costsBefore, isNotEmpty);

          final pid = (await first.state()).meta!.pid!;
          Process.killPid(pid, ProcessSignal.sigkill);
          await waitFor(
            () => sessions.liveRun(ref) == null,
            timeout: const Duration(seconds: 8),
            reason: 'first run ended',
          );

          final watch = sessions.watches[ref]!;
          final oldEvents = watch.events;
          final staleControl = Completer<ControlAnswer?>();
          final staleTimer = Timer(const Duration(hours: 1), () {});
          final staleRequest =
              ClaudeFrame.parse(
                    jsonEncode({
                      'type': 'control_request',
                      'request_id': 'stale-request',
                      'request': {
                        'subtype': 'can_use_tool',
                        'tool_name': 'Bash',
                        'input': <String, Object?>{},
                      },
                    }),
                  )
                  as PermissionRequest;
          watch
            ..requests['stale-request'] = staleRequest
            ..resolved.add('stale-resolved')
            ..stopRequested = true
            ..stopTimer = staleTimer
            ..pendingControls['stale-control'] = staleControl
            ..cursor = ClaudeCursor(runId: first.runId, offset: 1);

          final second = await harness.launch(
            sessionId: session,
            manager: runs,
          );
          await waitFor(
            () =>
                sessions.liveRun(ref)?.runId == second.runId &&
                sessions.isAttached(ref),
            timeout: const Duration(seconds: 8),
            reason: 'second run adopted',
          );
          expect(identical(watch.events, oldEvents), isFalse);
          expect(watch.requests.containsKey('stale-request'), isFalse);
          expect(watch.resolved, isNot(contains('stale-resolved')));
          expect(watch.stopRequested, isFalse);
          expect(staleTimer.isActive, isFalse);
          expect(staleControl.isCompleted, isTrue);
          expect(watch.cursor?.runId, second.runId);

          expect(
            (await sessions.send(
              ref,
              const CommandId('second-turn'),
              text: 'SCRIPT:text',
            )).state.known,
            ReceiptState.accepted,
          );
          await _waitForStore(
            sessions,
            ref,
            (s) =>
                s.execution?.kind.known == ExecutionKind.idle &&
                s.usage.where((u) => u.cost != null).length >
                    costsBefore.length,
            timeout: const Duration(seconds: 8),
            reason: 'second run cost observed',
          );
          final costsAfter = [
            for (final usage in sessions.store.peek(ref)!.usage)
              if (usage.cost != null) usage.cost!.amount,
          ];
          expect(costsAfter.skip(costsBefore.length), [0.0025]);

          expect(
            (await sessions.send(
              ref,
              const CommandId('second-sh'),
              text: 'SCRIPT:sh',
            )).state.known,
            ReceiptState.accepted,
          );
          InteractionRequest? request;
          await _waitForStore(
            sessions,
            ref,
            (s) {
              for (final open in s.interactions) {
                if (open.kind.known == InteractionKind.permission) {
                  request = open;
                  return true;
                }
              }
              return false;
            },
            timeout: const Duration(seconds: 8),
            reason: 'permission request on adopted run',
          );
          final answered = await sessions.answer(
            ref,
            request!.id,
            ApprovalResponse('allow'),
          );
          expect(answered.state.known, ReceiptState.accepted);
          await _waitForStore(
            sessions,
            ref,
            (s) =>
                s.interactions.isEmpty &&
                s.execution?.kind.known == ExecutionKind.idle,
            timeout: const Duration(seconds: 8),
            reason: 'permission answer on adopted run',
          );
        },
      );

      test(
        'an ended run resolves its open interactions as cancelled',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
          final runs = ClaudeRuns(
            shell: tracking,
            stateRoot: harness.stateRoot,
          );
          final sessions = _core(harness, history, runs: runs);
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final created = await sessions.create(project: projectRef(harness));
          final ref = created.ref;
          await waitFor(() => sessions.catalog(ref) != null);
          await waitFor(() => sessions.isAttached(ref));
          expect(
            (await sessions.send(
              ref,
              const CommandId('permission'),
              text: 'SCRIPT:sh',
            )).state.known,
            ReceiptState.accepted,
          );
          await _waitForStore(
            sessions,
            ref,
            (s) => s.interactions.any(
              (item) => item.kind.known == InteractionKind.permission,
            ),
            reason: 'open permission interaction',
          );
          final run = sessions.liveRun(ref)!;
          final pid = (await run.state()).meta!.pid!;
          Process.killPid(pid, ProcessSignal.sigkill);
          final deadline = DateTime.now().add(const Duration(seconds: 8));
          while ((await run.state()).alive &&
              DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          await sessions.runTick();
          await _waitForStore(
            sessions,
            ref,
            (s) => s.interactions.isEmpty,
            reason: 'open interaction resolved when the run ended',
          );
          expect(sessions.watches[ref]!.requests, isEmpty);
          final next = await harness.launch(
            sessionId: ref.nativeId,
            manager: runs,
          );
          await sessions.refreshOwnership(ref);
          await waitFor(
            () => sessions.liveRun(ref)?.runId == next.runId,
            reason: 'run after the ended one adopted',
          );
          expect(
            sessions.store.peek(ref)!.interactions,
            isEmpty,
            reason: 'no stale card after adoption',
          );
        },
      );

      test(
        'an external owner cancels the open request and adoption restores it',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final agentsFile = File('${harness.temp.path}/agents.json')
            ..writeAsStringSync('[]');
          harness.env['FAKE_CLAUDE_AGENTS_FILE'] = agentsFile.path;
          final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
          final runs = ClaudeRuns(
            shell: tracking,
            stateRoot: harness.stateRoot,
          );
          final sessions = _core(harness, history, runs: runs);
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final created = await sessions.create(project: projectRef(harness));
          final ref = created.ref;
          await waitFor(() => sessions.catalog(ref) != null);
          await waitFor(() => sessions.isAttached(ref));
          expect(
            (await sessions.send(
              ref,
              const CommandId('permission'),
              text: 'SCRIPT:sh',
            )).state.known,
            ReceiptState.accepted,
          );
          await _waitForStore(
            sessions,
            ref,
            (s) => s.interactions.any(
              (item) => item.kind.known == InteractionKind.permission,
            ),
            reason: 'open permission interaction',
          );
          final watch = sessions.watches[ref]!;
          final request = watch.requests.values.single;
          final run = sessions.liveRun(ref)!;

          agentsFile.writeAsStringSync(
            jsonEncode([
              {
                'pid': 555002,
                'sessionId': ref.nativeId,
                'cwd': harness.project.path,
                'status': 'busy',
                'kind': 'interactive',
              },
            ]),
          );
          expect(await sessions.refreshOwnership(ref), isTrue);
          expect(watch.run, isNull);
          expect(watch.requests, isEmpty);
          expect(sessions.store.peek(ref)!.interactions, isEmpty);
          expect(sessions.isReadOnly(ref), isTrue);

          agentsFile.writeAsStringSync('[]');
          expect(await sessions.refreshOwnership(ref), isFalse);
          await waitFor(
            () =>
                sessions.liveRun(ref)?.runId == run.runId &&
                sessions.isAttached(ref),
            timeout: const Duration(seconds: 8),
            reason: 'run adopted after external owner ended',
          );
          await _waitForStore(
            sessions,
            ref,
            (s) => s.interactions.any(
              (item) => item.id.value == request.requestId,
            ),
            timeout: const Duration(seconds: 8),
            reason: 'pending permission restored after adoption',
          );
          final restored = sessions.store
              .peek(ref)!
              .interactions
              .where((item) => item.id.value == request.requestId)
              .toList();
          expect(restored, hasLength(1));
          expect(watch.requests.containsKey(request.requestId), isTrue);
          final answered = await sessions.answer(
            ref,
            restored.single.id,
            ApprovalResponse('allow'),
          );
          expect(answered.state.known, ReceiptState.accepted);
          await _waitForStore(
            sessions,
            ref,
            (s) =>
                s.interactions.isEmpty &&
                s.execution?.kind.known == ExecutionKind.idle,
            timeout: const Duration(seconds: 8),
            reason: 'permission answer after adoption',
          );
        },
      );

      test('an external owner appearing during the resync history read blocks '
          'the launch', () async {
        final harness = makeSessionsHarness(shell);
        final agentsFile = File('${harness.temp.path}/agents.json')
          ..writeAsStringSync('[]');
        harness.env['FAKE_CLAUDE_AGENTS_FILE'] = agentsFile.path;
        final history = _GatedHistory(FakeClaudeHistory());
        final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
        final runs = ClaudeRuns(shell: tracking, stateRoot: harness.stateRoot);
        final sessions = _core(harness, history, runs: runs);
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        final ref = sessionRef(claudeUuid());
        sessions.watch(ref, directory: harness.project.path);
        await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
        final watch = sessions.watches[ref]!;
        watch.diedNeedsResync = true;
        history
          ..gate = Completer<void>()
          ..entered = Completer<void>();
        final sending = sessions.send(
          ref,
          const CommandId('resync-owner'),
          text: 'SCRIPT:text',
        );
        await history.entered!.future;
        agentsFile.writeAsStringSync(
          jsonEncode([
            {
              'pid': 555123,
              'sessionId': ref.nativeId,
              'cwd': harness.project.path,
              'status': 'busy',
              'kind': 'interactive',
            },
          ]),
        );
        history.gate!.complete();
        await sending;
        expect(tracking.launchCalls, 0);
        expect(sessions.liveRun(ref), isNull);
        expect(sessions.isReadOnly(ref), isTrue);
      });

      test('a failed resync history read with an external holder blocks the '
          'launch', () async {
        final harness = makeSessionsHarness(shell);
        final agentsFile = File('${harness.temp.path}/agents.json')
          ..writeAsStringSync('[]');
        harness.env['FAKE_CLAUDE_AGENTS_FILE'] = agentsFile.path;
        final history = FakeClaudeHistory();
        final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
        final runs = ClaudeRuns(shell: tracking, stateRoot: harness.stateRoot);
        final sessions = _core(harness, history, runs: runs);
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        final ref = sessionRef(claudeUuid());
        sessions.watch(ref, directory: harness.project.path);
        await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
        sessions.watches[ref]!.diedNeedsResync = true;
        history.failNewest = true;
        agentsFile.writeAsStringSync(
          jsonEncode([
            {
              'pid': 555124,
              'sessionId': ref.nativeId,
              'cwd': harness.project.path,
              'status': 'busy',
              'kind': 'interactive',
            },
          ]),
        );
        final receipt = await sessions.send(
          ref,
          const CommandId('resync-failed'),
          text: 'SCRIPT:text',
        );
        expect(receipt.state.known, isNot(ReceiptState.accepted));
        expect(tracking.launchCalls, 0);
        expect(sessions.liveRun(ref), isNull);
        expect(sessions.isReadOnly(ref), isTrue);
      });

      test(
        'a run launched while ownership flips to read-only is stopped',
        () async {
          final harness = makeSessionsHarness(shell);
          final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
          final gateShell = _GatedLaunchShell(tracking)
            ..entered = Completer<void>()
            ..release = Completer<void>();
          final runs = ClaudeRuns(
            shell: gateShell,
            stateRoot: harness.stateRoot,
          );
          final sessions = _core(harness, FakeClaudeHistory(), runs: runs);
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final ref = sessionRef(claudeUuid());
          sessions.watch(ref, directory: harness.project.path);
          await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
          final watch = sessions.watches[ref]!;
          gateShell.afterLaunch = () => watch.readOnly = true;
          final sending = sessions.send(
            ref,
            const CommandId('flip-readonly'),
            text: 'SCRIPT:text',
          );
          await gateShell.entered!.future;
          gateShell.release!.complete();
          final receipt = await sending;
          expect(receipt.state.known, isNot(ReceiptState.accepted));
          expect(sessions.liveRun(ref), isNull);
          expect(tracking.counts[claudeStopScript] ?? 0, 1);
        },
      );

      test(
        'a run launched while ownership is unknown stays recorded',
        () async {
          final harness = makeSessionsHarness(shell);
          final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
          final gateShell = _GatedLaunchShell(tracking)
            ..entered = Completer<void>()
            ..release = Completer<void>();
          final runs = ClaudeRuns(
            shell: gateShell,
            stateRoot: harness.stateRoot,
          );
          final sessions = _core(harness, FakeClaudeHistory(), runs: runs);
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final ref = sessionRef(claudeUuid());
          sessions.watch(ref, directory: harness.project.path);
          await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
          final watch = sessions.watches[ref]!;
          gateShell.afterLaunch = () => watch.ownershipUnknown = true;
          final sending = sessions.send(
            ref,
            const CommandId('flip-unknown'),
            text: 'SCRIPT:text',
          );
          await gateShell.entered!.future;
          gateShell.release!.complete();
          final receipt = await sending;
          expect(receipt.state.known, isNot(ReceiptState.accepted));
          expect(sessions.liveRun(ref), isNotNull);
          expect(tracking.counts[claudeStopScript] ?? 0, 0);
        },
      );

      test(
        'create closed during its launch is uncertain with its minted ref and '
        'keeps the run for reopen',
        () async {
          final harness = makeSessionsHarness(shell);
          final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
          final gateShell = _GatedLaunchShell(tracking)
            ..entered = Completer<void>()
            ..release = Completer<void>();
          final runs = ClaudeRuns(
            shell: gateShell,
            stateRoot: harness.stateRoot,
          );
          final sessions = _core(harness, FakeClaudeHistory(), runs: runs);
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final creating = sessions.create(project: projectRef(harness));
          await gateShell.entered!.future;
          await sessions.close();
          gateShell.release!.complete();
          final made = await creating;
          expect(made.receipt.state.known, ReceiptState.uncertain);
          expect(made.ref.host, sessionHost);
          expect(made.ref.harness, sessionHarness);
          expect(tracking.counts[claudeStopScript] ?? 0, 0);

          final reopened = _core(harness, FakeClaudeHistory(), runs: runs);
          addTearDown(() async {
            await reopened.close();
          });
          reopened.watch(made.ref, directory: harness.project.path);
          await waitFor(
            () => reopened.phase(made.ref) == ClaudeWatchPhase.live,
          );
          await waitFor(
            () => reopened.liveRun(made.ref) != null,
            reason: 'reopened session adopted its run',
          );
          expect(tracking.counts[claudeStopScript] ?? 0, 0);
        },
      );

      test(
        'an ownership tick during a launch adopts and stops nothing, and the '
        'send succeeds',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
          final gateShell = _GatedLaunchShell(tracking)
            ..entered = Completer<void>()
            ..release = Completer<void>();
          final runs = ClaudeRuns(
            shell: gateShell,
            stateRoot: harness.stateRoot,
          );
          final sessions = _core(harness, history, runs: runs);
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final ref = sessionRef(claudeUuid());
          sessions.watch(ref, directory: harness.project.path);
          await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
          var ticked = false;
          gateShell.afterLaunch = () async {
            await sessions.ownershipTick();
            expect(sessions.watches[ref]?.run, isNull);
            ticked = true;
          };
          final sending = sessions.send(
            ref,
            const CommandId('adopted-during-launch'),
            text: 'SCRIPT:text',
          );
          await gateShell.entered!.future;
          gateShell.release!.complete();
          final receipt = await sending;
          expect(receipt.state.known, ReceiptState.accepted);
          expect(ticked, isTrue);
          expect(sessions.liveRun(ref), isNotNull);
          expect(tracking.counts[claudeStopScript] ?? 0, 0);
          await waitFor(
            () => _hasAssistant(sessions, ref),
            timeout: const Duration(seconds: 8),
            reason: 'answer on the launched run',
          );
        },
      );

      test('a run adopted by a replacement watch during its launch is not '
          'stopped', () async {
        final harness = makeSessionsHarness(shell);
        final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
        final gateShell = _GatedLaunchShell(tracking)
          ..entered = Completer<void>()
          ..release = Completer<void>();
        final runs = ClaudeRuns(shell: gateShell, stateRoot: harness.stateRoot);
        final sessions = _core(harness, FakeClaudeHistory(), runs: runs);
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        final ref = sessionRef(claudeUuid());
        sessions.watch(ref, directory: harness.project.path);
        await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
        String? adoptedId;
        gateShell.afterLaunch = () async {
          sessions.unwatch(ref);
          sessions.watch(ref, directory: harness.project.path);
          await waitFor(
            () =>
                sessions.phase(ref) == ClaudeWatchPhase.live &&
                sessions.watches[ref]?.run != null,
            reason: 'replacement watch adopted the run',
          );
          await sessions.ownershipTick();
          adoptedId = sessions.watches[ref]?.run?.runId;
        };
        final sending = sessions.send(
          ref,
          const CommandId('replaced-during-launch'),
          text: 'SCRIPT:text',
        );
        await gateShell.entered!.future;
        gateShell.release!.complete();
        await sending;
        expect(adoptedId, isNotNull);
        expect(sessions.liveRun(ref)?.runId, adoptedId);
        expect(tracking.counts[claudeStopScript] ?? 0, 0);
      });

      test(
        'a run launched after its watch was removed is stopped, not orphaned',
        () async {
          final harness = makeSessionsHarness(shell);
          final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
          final gateShell = _GatedLaunchShell(tracking)
            ..entered = Completer<void>()
            ..release = Completer<void>();
          final runs = ClaudeRuns(
            shell: gateShell,
            stateRoot: harness.stateRoot,
          );
          final sessions = _core(harness, FakeClaudeHistory(), runs: runs);
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final ref = sessionRef(claudeUuid());
          sessions.watch(ref, directory: harness.project.path);
          await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
          final sending = sessions.send(
            ref,
            const CommandId('flip-removed'),
            text: 'SCRIPT:text',
          );
          await gateShell.entered!.future;
          sessions.unwatch(ref);
          gateShell.release!.complete();
          await sending;
          expect(tracking.counts[claudeStopScript] ?? 0, 1);
          expect(sessions.liveRun(ref), isNull);
        },
      );

      test(
        'a transient history failure keeps items and interactions and leaves '
        'a retryable degraded state',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
          final runs = ClaudeRuns(
            shell: tracking,
            stateRoot: harness.stateRoot,
          );
          final sessions = _core(harness, history, runs: runs);
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final created = await sessions.create(project: projectRef(harness));
          final ref = created.ref;
          await waitFor(() => sessions.catalog(ref) != null);
          await waitFor(() => sessions.isAttached(ref));
          expect(
            (await sessions.send(
              ref,
              const CommandId('permission'),
              text: 'SCRIPT:sh',
            )).state.known,
            ReceiptState.accepted,
          );
          await _waitForStore(
            sessions,
            ref,
            (s) =>
                s.interactions.isNotEmpty &&
                s.timeline.isNotEmpty &&
                s.execution?.kind.known == ExecutionKind.waitingForApproval,
            reason: 'visible conversation waiting for approval',
          );
          final before = sessions.store.peek(ref)!;
          final timelineCount = before.timeline.length;
          final interactionCount = before.interactions.length;
          history.failNewest = true;
          await sessions.refresh(ref);
          expect(sessions.phase(ref), ClaudeWatchPhase.failed);
          final after = sessions.store.peek(ref)!;
          expect(after.timeline.length, greaterThanOrEqualTo(timelineCount));
          expect(after.interactions.length, interactionCount);
          expect(after.execution?.kind.known, ExecutionKind.waitingForApproval);
          history.failNewest = false;
          await sessions.refresh(ref);
          await waitFor(
            () => sessions.phase(ref) == ClaudeWatchPhase.live,
            reason: 'live after history read recovered',
          );
        },
      );

      test('an own run appearing during a failing resolver is used instead of '
          'refusing', () async {
        final harness = makeSessionsHarness(shell);
        final history = FakeClaudeHistory();
        final agentsFile = File('${harness.temp.path}/agents.json')
          ..writeAsStringSync('[]');
        harness.env['FAKE_CLAUDE_AGENTS_FILE'] = agentsFile.path;
        final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
        final runs = ClaudeRuns(shell: tracking, stateRoot: harness.stateRoot);
        final entered = Completer<void>();
        final release = Completer<void>();
        final sessions = _core(
          harness,
          history,
          runs: runs,
          resolveLaunchDirectory: (_) async {
            entered.complete();
            await release.future;
            return null;
          },
        );
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        final session = claudeUuid();
        final ref = sessionRef(session);
        sessions.watch(ref, directory: harness.project.path);
        await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
        final sending = sessions.send(
          ref,
          const CommandId('adopted-run'),
          text: 'SCRIPT:text',
        );
        await entered.future;
        final runA = await harness.launch(sessionId: session);
        expect(await sessions.refreshOwnership(ref), isFalse);
        expect(sessions.liveRun(ref)?.runId, runA.runId);
        release.complete();
        final receipt = await sending;
        expect(receipt.state.known, ReceiptState.accepted);
        expect(sessions.liveRun(ref)?.runId, runA.runId);
        expect(tracking.launchCalls, 0);
        final uuid = claudeMessageUuid(const CommandId('adopted-run'));
        expect(
          journalLines(runA).any((line) => line.contains('"uuid":"$uuid"')),
          isTrue,
        );
      });

      test(
        'reattach attaches once when the ownership refresh already restarted '
        'the follower',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
          final runs = ClaudeRuns(
            shell: tracking,
            stateRoot: harness.stateRoot,
          );
          final sessions = _core(harness, history, runs: runs);
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final created = await sessions.create(project: projectRef(harness));
          final ref = created.ref;
          await waitFor(() => sessions.catalog(ref) != null);
          await waitFor(() => sessions.isAttached(ref));
          final watch = sessions.watches[ref]!;
          final run = watch.run!;
          final followsBefore = tracking.followStarts;
          tracking.failAgents = true;
          expect(await sessions.refreshOwnership(ref), isTrue);
          await sessions.detach(ref, watch);
          expect(watch.attached, isFalse);
          tracking.failAgents = false;
          await sessions.reattach(ref);
          await waitFor(
            () => sessions.isAttached(ref),
            reason: 'attached after reattach',
          );
          expect(tracking.followStarts, followsBefore + 1);
          expect(sessions.liveRun(ref)?.runId, run.runId);
        },
      );
    });
  }
}
