import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:harness_claude/src/claude_session_core.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

// The shared sessions' ownership tick is pushed out of reach, so only the owner
// reads under test can notice a foreign `claude` taking the session.
void main() {
  for (final shell in availableShells()) {
    group('[${shell.name}] owner re-reads', () {
      late TestHarness harness;
      late File agentsFile;
      late TrackingClaudeShell tracking;
      late FakeClaudeHistory history;
      late ClaudeSessionsCore sessions;

      setUp(() {
        harness = makeSessionsHarness(shell);
        agentsFile = File('${harness.temp.path}/agents.json')
          ..writeAsStringSync('[]');
        harness.env['FAKE_CLAUDE_AGENTS_FILE'] = agentsFile.path;
        tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
        history = FakeClaudeHistory();
        sessions = ClaudeSessionsCore(
          runs: ClaudeRuns(shell: tracking, stateRoot: harness.stateRoot),
          harness: sessionHarnessRef,
          history: history,
          claudePath: harness.claudePath,
          ownershipInterval: const Duration(hours: 1),
          runCheckInterval: const Duration(milliseconds: 100),
          attachRetryDelay: const Duration(milliseconds: 20),
          uncertainRetryDelay: const Duration(milliseconds: 20),
        );
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
      });

      Future<SessionRef> created() async {
        final ref = (await sessions.create(project: projectRef(harness))).ref;
        await waitFor(() => sessions.catalog(ref) != null);
        await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
        expect(sessions.ownership(ref)!.kind, OwnershipKind.liveShared);
        return ref;
      }

      String foreignJson(SessionRef ref) => jsonEncode([
        {
          'pid': 424242,
          'sessionId': ref.nativeId,
          'cwd': harness.project.path,
          'status': 'busy',
          'kind': 'interactive',
        },
      ]);

      void foreignOwner(SessionRef ref) =>
          agentsFile.writeAsStringSync(foreignJson(ref));

      /// Holds the next run listing until the returned completer completes,
      /// and reports once it and the [others] listings started meanwhile
      /// returned.
      (Completer<void>, Future<void> Function()) holdNextListing({
        int others = 1,
      }) {
        final gate = Completer<void>();
        final held = Completer<void>();
        tracking.beforeOnce[claudeRunsScript] = () {
          held.complete();
          return gate.future;
        };
        final done = (tracking.finished[claudeRunsScript] ?? 0) + 1 + others;
        return (
          gate,
          () async {
            await held.future;
            await waitFor(
              () => (tracking.finished[claudeRunsScript] ?? 0) >= done,
              reason: 'held listing returned',
            );
            // Its result is applied, or not, within the next turns.
            await Future<void>.delayed(const Duration(milliseconds: 50));
          },
        );
      }

      Future<void> waitElsewhere(SessionRef ref) => waitFor(
        () =>
            sessions.ownership(ref)?.kind == OwnershipKind.runningElsewhere &&
            sessions.isReadOnly(ref),
        timeout: const Duration(seconds: 10),
        reason: 'foreign owner seen',
      );

      test('reusing a held watch re-reads owners once per burst', () async {
        final ref = await created();
        foreignOwner(ref);
        final before = tracking.counts[claudeAgentsScript] ?? 0;
        for (var i = 0; i < 3; i++) {
          sessions.watch(ref, directory: harness.project.path);
        }
        await waitElsewhere(ref);
        // One read plus at most one follow-up for the overlapping requests.
        final reads = (tracking.counts[claudeAgentsScript] ?? 0) - before;
        expect(reads, inInclusiveRange(1, 2));
        final receipt = await sessions.send(
          ref,
          const CommandId('blocked'),
          text: 'SCRIPT:text',
        );
        expect(receipt.unavailable?.reason, 'ownershipUnavailable');
      });

      test('an older listing finishing after a newer foreign owner keeps '
          'the session read-only', () async {
        final ref = await created();
        tracking.agentsOverride = '[]';
        final (gate, returned) = holdNextListing();
        final agentsBefore = tracking.counts[claudeAgentsScript] ?? 0;
        sessions.watch(ref, directory: harness.project.path);
        await waitFor(
          () => (tracking.counts[claudeAgentsScript] ?? 0) > agentsBefore,
          reason: 'held read started',
        );
        tracking.agentsOverride = foreignJson(ref);
        expect(await sessions.refreshOwnership(ref), isTrue);
        gate.complete();
        await returned();
        expect(sessions.isReadOnly(ref), isTrue);
        expect(sessions.ownership(ref)!.kind, OwnershipKind.runningElsewhere);
      });

      test('a stale listing finishing during a launch keeps the run', () async {
        final session = claudeUuid();
        final ref = sessionRef(session);
        history.setNewest(session, []);
        sessions.watch(ref, directory: harness.project.path);
        await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
        expect(sessions.liveRun(ref), isNull);
        // The held background listing saw a foreign owner that has gone by
        // the time the send launches; it returns while the launch runs.
        tracking.agentsOverride = foreignJson(ref);
        final (gate, returned) = holdNextListing();
        final agentsBefore = tracking.counts[claudeAgentsScript] ?? 0;
        sessions.watch(ref, directory: harness.project.path);
        await waitFor(
          () => (tracking.counts[claudeAgentsScript] ?? 0) > agentsBefore,
          reason: 'held read started',
        );
        tracking
          ..agentsOverride = '[]'
          ..beforeOnce[claudeLaunchScript] = () async {
            gate.complete();
            await returned();
          };
        final receipt = await sessions.send(
          ref,
          const CommandId('after-stale'),
          text: 'SCRIPT:text',
        );
        expect(receipt.state.known, ReceiptState.accepted);
        final run = sessions.liveRun(ref);
        expect(run, isNotNull);
        expect((await run!.state()).alive, isTrue);
        expect(tracking.counts[claudeStopScript] ?? 0, 0);
        expect(sessions.isReadOnly(ref), isFalse);
      });

      test('an owner seen while our launch places its run does not stop '
          'it', () async {
        final session = claudeUuid();
        final ref = sessionRef(session);
        history.setNewest(session, []);
        sessions.watch(ref, directory: harness.project.path);
        await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
        tracking
          ..agentsOverride = '[]'
          ..beforeOnce[claudeLaunchScript] = () async {
            // The newest read begins inside the launch and sees an owner, as
            // our new process looks before its run is listed.
            tracking.agentsOverride = foreignJson(ref);
            final (gate, returned) = holdNextListing(others: 0);
            final agentsBefore = tracking.counts[claudeAgentsScript] ?? 0;
            sessions.watch(ref, directory: harness.project.path);
            await waitFor(
              () => (tracking.counts[claudeAgentsScript] ?? 0) > agentsBefore,
              reason: 'read inside the launch started',
            );
            tracking.agentsOverride = '[]';
            gate.complete();
            await returned();
          };
        final receipt = await sessions.send(
          ref,
          const CommandId('owner-during-launch'),
          text: 'SCRIPT:text',
        );
        expect(receipt.state.known, ReceiptState.accepted);
        expect((await sessions.liveRun(ref)!.state()).alive, isTrue);
        expect(tracking.counts[claudeStopScript] ?? 0, 0);
        expect(sessions.isReadOnly(ref), isFalse);
      });

      /// A watched session without a run.
      Future<SessionRef> idle() async {
        final ref = sessionRef(claudeUuid());
        history.setNewest(ref.nativeId, []);
        sessions.watch(ref, directory: harness.project.path);
        await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
        return ref;
      }

      Future<CommandReceipt> prompt(SessionRef ref, String id) =>
          sessions.send(ref, CommandId(id), text: 'SCRIPT:text');

      test('a launch that hangs stalls no owner read', () async {
        final ref = await idle();
        final other = await idle();
        final entered = Completer<void>();
        final release = Completer<void>();
        tracking.beforeOnce[claudeLaunchScript] = () {
          entered.complete();
          return release.future;
        };
        final sending = prompt(ref, 'hung');
        await entered.future;
        tracking.agentsOverride = jsonEncode([
          ...jsonDecode(foreignJson(ref)) as List,
          ...jsonDecode(foreignJson(other)) as List,
        ]);
        await sessions.ownershipTick().timeout(const Duration(seconds: 10));
        expect(sessions.isReadOnly(other), isTrue);
        expect(sessions.isReadOnly(ref), isFalse, reason: 'dropped');
        expect(await sessions.refreshOwnership(ref), isTrue);
        tracking.agentsOverride = '[]';
        release.complete();
        expect((await sending).state.known, ReceiptState.accepted);
      });

      test('a foreign owner that stays through a launch stops our run and '
          'refuses the send', () async {
        final ref = await idle();
        tracking.beforeOnce[claudeLaunchScript] = () async {
          tracking.agentsOverride = foreignJson(ref);
          expect(await sessions.refreshOwnership(ref), isTrue);
        };
        final receipt = await prompt(ref, 'taken');
        expect(receipt.state.known, ReceiptState.unavailable);
        expect(receipt.unavailable?.reason, 'ownershipUnavailable');
        expect(tracking.launchCalls, 1);
        expect(tracking.counts[claudeStopScript] ?? 0, 1);
        expect(sessions.isReadOnly(ref), isTrue);
        expect(sessions.liveRun(ref), isNull);
        final infos = await sessions.runs.listRuns();
        expect(infos.where((info) => info.alive), isEmpty);
      });

      test('concurrent sends share one launch', () async {
        final ref = await idle();
        final receipts = await Future.wait([
          prompt(ref, 'one'),
          prompt(ref, 'two'),
        ]);
        for (final receipt in receipts) {
          expect(receipt.state.known, ReceiptState.accepted);
        }
        expect(tracking.launchCalls, 1);
      });

      test('a hydration does not undo a foreign owner seen while it read '
          'history', () async {
        final ref = await created();
        final hold = history.holdNewest = Completer<void>();
        final refreshing = sessions.refresh(ref);
        await waitFor(() => history.holdNewest == null);
        tracking.agentsOverride = foreignJson(ref);
        expect(await sessions.refreshOwnership(ref), isTrue);
        hold.complete();
        await refreshing;
        expect(sessions.phase(ref), ClaudeWatchPhase.live);
        expect(sessions.isReadOnly(ref), isTrue);
        expect(sessions.ownership(ref)!.kind, OwnershipKind.runningElsewhere);
        expect(sessions.liveRun(ref), isNull);
      });

      test('a hydration overlapping a launch keeps the launched run', () async {
        final ref = await idle();
        final hold = Completer<void>();
        late Future<void> refreshing;
        tracking.beforeOnce[claudeLaunchScript] = () async {
          history.holdNewest = hold;
          refreshing = sessions.refresh(ref);
          await waitFor(() => history.holdNewest == null);
        };
        expect(
          (await prompt(ref, 'overlap')).state.known,
          ReceiptState.accepted,
        );
        final run = sessions.liveRun(ref)!;
        final follows = tracking.followStarts;
        hold.complete();
        await refreshing;
        expect(sessions.liveRun(ref), same(run));
        expect(sessions.isAttached(ref), isTrue);
        expect(tracking.followStarts, follows);
        expect(sessions.isReadOnly(ref), isFalse);
      });

      test('a late failed tick does not undo a newer read', () async {
        final ref = await created();
        final held = Completer<void>();
        final gate = Completer<void>();
        tracking.beforeOnce[claudeRunsScript] = () async {
          held.complete();
          await gate.future;
          throw StateError('late failure');
        };
        final tick = sessions.ownershipTick();
        await held.future;
        expect(await sessions.refreshOwnership(ref), isFalse);
        gate.complete();
        await tick;
        expect(sessions.watches[ref]!.ownershipUnknown, isFalse);
      });

      test('an owner seen while adopting a run stands', () async {
        final ref = await created();
        sessions.unwatch(ref);
        tracking.failAgents = true;
        sessions.watch(ref, directory: harness.project.path);
        await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
        expect(sessions.liveRun(ref), isNull);
        tracking.failAgents = false;
        final held = Completer<void>();
        final gate = Completer<void>();
        tracking.beforeOnce[claudeFollowScript] = () {
          held.complete();
          return gate.future;
        };
        final adopting = sessions.refreshOwnership(ref);
        await held.future;
        tracking.agentsOverride = foreignJson(ref);
        expect(await sessions.refreshOwnership(ref), isTrue);
        gate.complete();
        expect(await adopting, isTrue);
        expect(sessions.isReadOnly(ref), isTrue);
        expect(sessions.ownership(ref)!.kind, OwnershipKind.runningElsewhere);
      });

      test('a listing from before a run ended does not adopt it', () async {
        final ref = await created();
        final listed = Completer<void>();
        final gate = Completer<void>();
        tracking.afterOnce[claudeRunsScript] = () {
          listed.complete();
          return gate.future;
        };
        final reading = sessions.refreshOwnership(ref);
        await listed.future;
        final stopped = await sessions.stopRun(ref, const CommandId('end'));
        expect(stopped.state.known, ReceiptState.accepted);
        final follows = tracking.followStarts;
        gate.complete();
        expect(await reading, isFalse);
        expect(tracking.followStarts, follows);
        expect(sessions.liveRun(ref), isNull);
      });

      test('reads repeated for a changing run are bounded', () async {
        final ref = await created();
        final before = tracking.counts[claudeAgentsScript] ?? 0;
        tracking.beforeListRuns = () async => sessions.watches[ref]!.runEpoch++;
        final blocked = await sessions
            .refreshOwnership(ref)
            .timeout(const Duration(seconds: 10));
        expect(blocked, isTrue, reason: 'unsettled owners refuse');
        // Two re-reads; the background one may have begun too.
        final reads = (tracking.counts[claudeAgentsScript] ?? 0) - before;
        expect(reads, inInclusiveRange(3, 4));
        tracking.beforeListRuns = null;
        expect(await sessions.refreshOwnership(ref), isFalse);
      });

      test('adopting a run launched elsewhere bounds its listing', () async {
        final ref = await idle();
        var from = 0;
        tracking.beforeOnce[claudeLaunchScript] = () async {
          await harness.launch(sessionId: ref.nativeId);
          from = tracking.timeouts[claudeRunsScript]!.length;
        };
        expect((await prompt(ref, 'adopt')).state.known, ReceiptState.accepted);
        final timeouts = tracking.timeouts[claudeRunsScript]!.skip(from);
        expect(timeouts, isNotEmpty);
        expect(timeouts, everyElement(const Duration(seconds: 20)));
      });

      test('a run that ends on its own re-reads owners', () async {
        final ref = await created();
        final run = sessions.liveRun(ref)!;
        foreignOwner(ref);
        Process.killPid((await run.state()).meta!.pid!, ProcessSignal.sigkill);
        await waitFor(
          () => sessions.liveRun(ref) == null,
          timeout: const Duration(seconds: 10),
          reason: 'run end noticed',
        );
        await waitElsewhere(ref);
      });

      test(
        'ownership tick calls agents only while a session is watched',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
          final runs = ClaudeRuns(
            shell: tracking,
            stateRoot: harness.stateRoot,
          );
          final sessions = makeSessions(
            harness,
            history,
            runs: runs,
            startTimers: true,
          );
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          await Future<void>.delayed(const Duration(milliseconds: 400));
          expect(tracking.counts[claudeAgentsScript] ?? 0, 0);
          final ref = sessionRef(claudeUuid());
          sessions.watch(ref, directory: harness.project.path);
          await waitFor(
            () => (tracking.counts[claudeAgentsScript] ?? 0) >= 2,
            timeout: const Duration(seconds: 5),
            reason: 'agents read while watched',
          );
          await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
          sessions.unwatch(ref);
          await Future<void>.delayed(const Duration(milliseconds: 150));
          final afterUnwatch = tracking.counts[claudeAgentsScript] ?? 0;
          await Future<void>.delayed(const Duration(milliseconds: 350));
          expect(tracking.counts[claudeAgentsScript] ?? 0, afterUnwatch);
        },
      );

      test(
        'ownership turning external during a delayed resolver refuses launch',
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
          final entered = Completer<void>();
          final release = Completer<void>();
          final sessions = makeSessions(
            harness,
            history,
            runs: runs,
            resolveLaunchDirectory: (_) async {
              entered.complete();
              await release.future;
              return harness.project.path;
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
            const CommandId('delayed-resolver'),
            text: 'SCRIPT:text',
          );
          await entered.future;
          agentsFile.writeAsStringSync(
            jsonEncode([
              {
                'pid': 424242,
                'sessionId': session,
                'cwd': harness.project.path,
                'status': 'busy',
                'kind': 'interactive',
              },
            ]),
          );
          expect(await sessions.refreshOwnership(ref), isTrue);
          expect(sessions.isReadOnly(ref), isTrue);
          release.complete();
          final receipt = await sending;
          expect(receipt.state.known, ReceiptState.unavailable);
          expect(receipt.unavailable?.reason, 'ownershipUnavailable');
          expect(tracking.launchCalls, 0);
          expect(await runs.listRuns(), isEmpty);
        },
      );
    });
  }
}
