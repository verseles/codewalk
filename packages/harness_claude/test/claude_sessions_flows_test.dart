import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

void main() {
  for (final shell in availableShells()) {
    group('[${shell.name}] session flows', () {
      test(
        'an external owner makes the session read-only until it ends',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final agentsFile = File('${harness.temp.path}/agents.json')
            ..writeAsStringSync('[]');
          harness.env['FAKE_CLAUDE_AGENTS_FILE'] = agentsFile.path;
          final sessions = makeSessions(harness, history);
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final session = claudeUuid();
          final ref = sessionRef(session);
          const foreignPid = 424242;
          history.setNewest(session, [
            UserInput(
              meta: ItemMeta(
                id: const ItemId('history-user'),
                generation: 'history-user',
                status: const OpenValue.known(ItemStatus.completed),
                source: SourceProvenance(
                  harness: sessionHarnessRef,
                  version: '2.1.350',
                  nativeType: 'history',
                ),
              ),
              text: 'from history',
              delivery: const OpenValue.known(DeliveryState.delivered),
              commandId: const CommandId('history-user'),
              confirmed: true,
            ),
          ]);
          agentsFile.writeAsStringSync(
            jsonEncode([
              {
                'pid': foreignPid,
                'sessionId': session,
                'cwd': harness.project.path,
                'status': 'busy',
                'kind': 'interactive',
              },
            ]),
          );
          sessions.watch(ref, directory: harness.project.path);
          await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
          expect(sessions.isReadOnly(ref), isTrue);
          expect(sessions.ownership(ref)!.kind, OwnershipKind.runningElsewhere);
          expect(sessions.readOnlyReason(ref), contains('$foreignPid'));
          expect(
            sessions.store
                .peek(ref)!
                .timeline
                .any((item) => item.id.value == 'history-user'),
            isTrue,
          );
          final receipt = await sessions.send(
            ref,
            const CommandId('blocked'),
            text: 'SCRIPT:text',
          );
          expect(receipt.state.known, ReceiptState.unavailable);
          expect(receipt.unavailable?.reason, 'ownershipUnavailable');
          expect(
            (await sessions.interrupt(
              ref,
              const CommandId('stop'),
            )).state.known,
            ReceiptState.unavailable,
          );
          expect(
            (await sessions.stopRun(
              ref,
              const CommandId('stop-run'),
            )).state.known,
            ReceiptState.unavailable,
          );
          expect(
            (await sessions.setModel(
              ref,
              'haiku',
              const CommandId('model'),
            )).state.known,
            ReceiptState.unavailable,
          );
          expect(await sessions.runs.listRuns(), isEmpty);

          agentsFile.writeAsStringSync('[]');
          await sessions.refreshOwnership(ref);
          await waitFor(() => !sessions.isReadOnly(ref));
          expect(sessions.ownership(ref)!.kind, OwnershipKind.savedHistory);
          final sent = await sessions.send(
            ref,
            const CommandId('allowed'),
            text: 'SCRIPT:text',
          );
          expect(sent.state.known, ReceiptState.accepted);
          await waitForStore(
            sessions,
            ref,
            (s) =>
                s.execution?.kind.known == ExecutionKind.idle &&
                s.timeline.whereType<AssistantText>().any(
                  (item) => item.complete && item.text.contains('391'),
                ),
            reason: 'send after external owner ended',
          );
          final run = sessions.liveRun(ref)!;
          final pid = (await run.state()).meta!.pid!;
          final cmdline = File('/proc/$pid/cmdline').readAsStringSync();
          expect(cmdline, contains('--resume'));
          expect(cmdline, contains(session));
        },
      );

      test(
        'our own run shown as kind interactive is not a foreign owner',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final agentsFile = File('${harness.temp.path}/agents.json')
            ..writeAsStringSync('[]');
          harness.env['FAKE_CLAUDE_AGENTS_FILE'] = agentsFile.path;
          final sessions = makeSessions(harness, history);
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final created = await sessions.create(project: projectRef(harness));
          final ref = created.ref;
          await waitFor(() => sessions.catalog(ref) != null);
          final run = sessions.liveRun(ref)!;
          final pid = (await run.state()).meta!.pid!;
          agentsFile.writeAsStringSync(
            jsonEncode([
              {
                'pid': pid,
                'sessionId': ref.nativeId,
                'cwd': harness.project.path,
                'status': 'busy',
                'kind': 'interactive',
              },
            ]),
          );
          expect(await sessions.refreshOwnership(ref), isFalse);
          expect(sessions.isReadOnly(ref), isFalse);
          expect(
            (await sessions.send(
              ref,
              const CommandId('own-pid'),
              text: 'SCRIPT:text',
            )).state.known,
            ReceiptState.accepted,
          );
          await waitForStore(
            sessions,
            ref,
            (s) => s.timeline.whereType<AssistantText>().any(
              (item) => item.complete && item.text.contains('391'),
            ),
            reason: 'own run still writable',
          );
        },
      );

      test('a foreign owner appearing on a followed run detaches it until '
          'it goes away', () async {
        final harness = makeSessionsHarness(shell);
        final history = FakeClaudeHistory();
        final agentsFile = File('${harness.temp.path}/agents.json')
          ..writeAsStringSync('[]');
        harness.env['FAKE_CLAUDE_AGENTS_FILE'] = agentsFile.path;
        final sessions = makeSessions(harness, history);
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        final created = await sessions.create(project: projectRef(harness));
        final ref = created.ref;
        await waitFor(() => sessions.catalog(ref) != null);
        expect(sessions.isAttached(ref), isTrue);
        agentsFile.writeAsStringSync(
          jsonEncode([
            {
              'pid': 555001,
              'sessionId': ref.nativeId,
              'cwd': harness.project.path,
              'status': 'idle',
              'kind': 'interactive',
            },
          ]),
        );
        await waitFor(() => sessions.isReadOnly(ref));
        expect(sessions.isAttached(ref), isFalse);
        expect(sessions.liveRun(ref), isNull);
        expect(
          (await sessions.send(
            ref,
            const CommandId('blocked'),
            text: 'x',
          )).state.known,
          ReceiptState.unavailable,
        );
        agentsFile.writeAsStringSync('[]');
        await waitFor(
          () => !sessions.isReadOnly(ref),
          timeout: const Duration(seconds: 8),
          reason: 'owner went away',
        );
        await waitFor(
          () => sessions.liveRun(ref) != null && sessions.isAttached(ref),
          timeout: const Duration(seconds: 8),
          reason: 'reattached own run',
        );
        expect(
          (await sessions.send(
            ref,
            const CommandId('unblocked'),
            text: 'SCRIPT:text',
          )).state.known,
          ReceiptState.accepted,
        );
      });

      test('modes, model, effort and agent are stored without a live run and '
          'passed at launch', () async {
        final harness = makeSessionsHarness(shell);
        final history = FakeClaudeHistory();
        final sessions = makeSessions(harness, history);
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
        expect(
          (await sessions.setPermissionMode(
            ref,
            'acceptEdits',
            const CommandId('mode'),
          )).state.known,
          ReceiptState.accepted,
        );
        expect(
          (await sessions.setModel(
            ref,
            'haiku',
            const CommandId('model'),
          )).state.known,
          ReceiptState.accepted,
        );
        expect(
          (await sessions.setEffort(
            ref,
            'high',
            const CommandId('effort'),
          )).state.known,
          ReceiptState.accepted,
        );
        expect(
          (await sessions.setAgent(
            ref,
            'Plan',
            const CommandId('agent'),
          )).state.known,
          ReceiptState.accepted,
        );
        final selection = sessions.selection(ref);
        expect(selection.permissionMode, 'acceptEdits');
        expect(selection.modelId, 'haiku');
        expect(selection.effort, 'high');
        expect(selection.agentId, 'Plan');
        expect(await sessions.runs.listRuns(), isEmpty);
        final sent = await sessions.send(
          ref,
          const CommandId('first'),
          text: 'SCRIPT:text',
        );
        expect(sent.state.known, ReceiptState.accepted);
        await waitForStore(
          sessions,
          ref,
          (s) => s.timeline.whereType<AssistantText>().any(
            (item) => item.complete && item.text.contains('391'),
          ),
          reason: 'launched with stored selection',
        );
        await waitFor(() => sessions.catalog(ref) != null);
        expect(sessions.catalog(ref)!.currentPermissionMode, 'acceptEdits');
        final run = sessions.liveRun(ref)!;
        final pid = (await run.state()).meta!.pid!;
        final cmdline = File('/proc/$pid/cmdline').readAsStringSync();
        expect(cmdline, contains('--permission-mode'));
        expect(cmdline, contains('acceptEdits'));
        expect(cmdline, contains('--model'));
        expect(cmdline, contains('haiku'));
        expect(cmdline, contains('--effort'));
        expect(cmdline, contains('high'));
        expect(cmdline, contains('--agent'));
        expect(cmdline, contains('Plan'));
        expect(cmdline, contains('--resume'));
      });

      test(
        'modes and model change on a live run through control requests',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final sessions = makeSessions(harness, history);
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final created = await sessions.create(project: projectRef(harness));
          final ref = created.ref;
          await waitFor(() => sessions.catalog(ref) != null);
          final run = sessions.liveRun(ref)!;
          final plan = await sessions.setPermissionMode(
            ref,
            'plan',
            const CommandId('mode-plan'),
          );
          expect(plan.state.known, ReceiptState.accepted);
          await waitFor(
            () => sessions.store.peek(ref)?.selection?.permissionMode == 'plan',
          );
          final model = await sessions.setModel(
            ref,
            'sonnet',
            const CommandId('model-sonnet'),
          );
          expect(model.state.known, ReceiptState.accepted);
          expect(sessions.selection(ref).modelId, 'sonnet');
          final auto = await sessions.setPermissionMode(
            ref,
            'auto',
            const CommandId('mode-auto'),
          );
          expect(auto.state.known, ReceiptState.accepted);
          final bypass = await sessions.setPermissionMode(
            ref,
            'bypassPermissions',
            const CommandId('mode-bypass'),
          );
          expect(bypass.state.known, ReceiptState.rejected);
          final badModel = await sessions.setModel(
            ref,
            'not-a-model',
            const CommandId('model-bad'),
          );
          expect(badModel.state.known, ReceiptState.rejected);
          final journal = journalLines(run).join('\n');
          expect(journal, contains('"subtype":"set_permission_mode"'));
          expect(journal, contains('"mode":"plan"'));
          expect(journal, contains('"subtype":"set_model"'));
          expect(journal, contains('"model":"sonnet"'));
          expect(journal, isNot(contains('bypassPermissions')));
          expect(journal, isNot(contains('updatedPermissions')));

          final noAuto = makeSessionsHarness(
            shell,
            extraEnv: {'FAKE_CLAUDE_NO_AUTO': '1'},
          );
          final noAutoHistory = FakeClaudeHistory();
          final noAutoSessions = makeSessions(noAuto, noAutoHistory);
          addTearDown(() async {
            await noAutoSessions.close();
            await killAllRuns(noAuto);
            await noAuto.dispose();
          });
          final created2 = await noAutoSessions.create(
            project: projectRef(noAuto),
          );
          await waitFor(() => noAutoSessions.catalog(created2.ref) != null);
          final noAutoReceipt = await noAutoSessions.setPermissionMode(
            created2.ref,
            'auto',
            const CommandId('auto-no'),
          );
          expect(noAutoReceipt.state.known, ReceiptState.rejected);
          expect(noAutoReceipt.error?.rawType, 'autoModeUnsupported');
        },
      );

      test(
        'changing effort and agent relaunches an idle run on the next send',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final sessions = makeSessions(harness, history);
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final created = await sessions.create(project: projectRef(harness));
          final ref = created.ref;
          await waitFor(() => sessions.catalog(ref) != null);
          await sessions.send(
            ref,
            const CommandId('first'),
            text: 'SCRIPT:text',
          );
          await waitForStore(
            sessions,
            ref,
            (s) =>
                s.execution?.kind.known == ExecutionKind.idle &&
                s.timeline.whereType<AssistantText>().any(
                  (item) => item.complete && item.text.contains('391'),
                ),
            reason: 'first turn idle',
          );
          final oldRun = sessions.liveRun(ref)!;
          expect(
            (await sessions.setEffort(
              ref,
              'high',
              const CommandId('effort'),
            )).state.known,
            ReceiptState.accepted,
          );
          expect(
            (await sessions.setAgent(
              ref,
              'Explore',
              const CommandId('agent'),
            )).state.known,
            ReceiptState.accepted,
          );
          expect(sessions.liveRun(ref)!.runId, oldRun.runId);
          final second = await sessions.send(
            ref,
            const CommandId('second'),
            text: 'SCRIPT:text',
          );
          expect(second.state.known, ReceiptState.accepted);
          await waitFor(
            () =>
                sessions.liveRun(ref) != null &&
                sessions.liveRun(ref)!.runId != oldRun.runId,
            timeout: const Duration(seconds: 8),
            reason: 'relaunched run',
          );
          final newRun = sessions.liveRun(ref)!;
          expect((await oldRun.state()).alive, isFalse);
          final newPid = (await newRun.state()).meta!.pid!;
          final cmdline = File('/proc/$newPid/cmdline').readAsStringSync();
          expect(cmdline, contains('--effort'));
          expect(cmdline, contains('high'));
          expect(cmdline, contains('--agent'));
          expect(cmdline, contains('Explore'));
          expect(cmdline, contains('--resume'));
          await waitForStore(
            sessions,
            ref,
            (s) =>
                s.execution?.kind.known == ExecutionKind.idle &&
                s.timeline
                        .whereType<AssistantText>()
                        .where(
                          (item) => item.complete && item.text.contains('391'),
                        )
                        .length >=
                    2,
            reason: 'second turn after relaunch',
          );
        },
      );

      test(
        'idle rotation and unwatched eviction stop runs; watched runs stay',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final sessions = makeSessions(
            harness,
            history,
            rotateOutBytes: 128,
            idleUnwatchedLimit: const Duration(hours: 2),
          );
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final first = await sessions.create(project: projectRef(harness));
          await waitFor(() => sessions.catalog(first.ref) != null);
          await sessions.send(
            first.ref,
            const CommandId('a'),
            text: 'SCRIPT:text',
          );
          await waitForStore(
            sessions,
            first.ref,
            (s) =>
                s.execution?.kind.known == ExecutionKind.idle &&
                s.timeline.whereType<AssistantText>().any(
                  (item) => item.complete,
                ),
            reason: 'first turn done',
          );
          final firstRun = sessions.liveRun(first.ref)!;
          history.setNewest(
            first.ref.nativeId,
            historyItemsFromOut(
              File('${firstRun.runDir}/out.jsonl').readAsLinesSync(),
              first.ref,
            ),
          );
          final sweep = await sessions.sweepIdleRuns();
          expect(sweep.stoppedRunIds, contains(firstRun.runId));
          await waitFor(
            () =>
                sessions.liveRun(first.ref) == null &&
                sessions.phase(first.ref) == ClaudeWatchPhase.live,
          );
          expect((await firstRun.state()).alive, isFalse);
          final next = await sessions.send(
            first.ref,
            const CommandId('b'),
            text: 'SCRIPT:text',
          );
          expect(next.state.known, ReceiptState.accepted);
          await waitFor(
            () =>
                sessions.liveRun(first.ref) != null &&
                sessions.liveRun(first.ref)!.runId != firstRun.runId,
            reason: 'new run after rotation',
          );
          await waitForStore(
            sessions,
            first.ref,
            (s) =>
                s.timeline
                    .whereType<AssistantText>()
                    .where((item) => item.complete && item.text.contains('391'))
                    .length >=
                2,
            reason: 'second turn after rotation',
          );
        },
      );

      test(
        'unwatched old idle runs are stopped while watched ones stay',
        () async {
          // Now rotate the threshold out of the way and test age eviction.
          final secondHarness = makeSessionsHarness(shell);
          final secondHistory = FakeClaudeHistory();
          final secondSessions = makeSessions(
            secondHarness,
            secondHistory,
            rotateOutBytes: 64 * 1024 * 1024,
            idleUnwatchedLimit: const Duration(hours: 2),
          );
          addTearDown(() async {
            await secondSessions.close();
            await killAllRuns(secondHarness);
            await secondHarness.dispose();
          });
          final watched = await secondSessions.create(
            project: projectRef(secondHarness),
          );
          await waitFor(() => secondSessions.catalog(watched.ref) != null);
          await secondSessions.send(
            watched.ref,
            const CommandId('w'),
            text: 'SCRIPT:text',
          );
          await waitForStore(
            secondSessions,
            watched.ref,
            (s) =>
                s.execution?.kind.known == ExecutionKind.idle &&
                s.timeline.whereType<AssistantText>().any(
                  (item) => item.complete,
                ),
            reason: 'watched turn done',
          );
          final watchedRun = secondSessions.liveRun(watched.ref)!;
          final unwatchedSession = claudeUuid();
          final unwatchedRef = sessionRef(unwatchedSession);
          secondHistory.setNewest(unwatchedSession, []);
          secondSessions.watch(
            unwatchedRef,
            directory: secondHarness.project.path,
          );
          await waitFor(
            () => secondSessions.phase(unwatchedRef) == ClaudeWatchPhase.live,
          );
          await secondSessions.send(
            unwatchedRef,
            const CommandId('u'),
            text: 'SCRIPT:text',
          );
          await waitForStore(
            secondSessions,
            unwatchedRef,
            (s) =>
                s.execution?.kind.known == ExecutionKind.idle &&
                s.timeline.whereType<AssistantText>().any(
                  (item) => item.complete,
                ),
            reason: 'unwatched turn done',
          );
          final unwatchedRun = secondSessions.liveRun(unwatchedRef)!;
          secondSessions.unwatch(unwatchedRef);
          await Future<void>.delayed(const Duration(milliseconds: 300));
          for (final run in [watchedRun, unwatchedRun]) {
            final touched = Process.runSync('touch', [
              '-d',
              '3 hours ago',
              '${run.runDir}/out.jsonl',
            ]);
            expect(touched.exitCode, 0);
          }
          final evicted = await secondSessions.sweepIdleRuns();
          expect(evicted.stoppedRunIds, contains(unwatchedRun.runId));
          expect(evicted.stoppedRunIds, isNot(contains(watchedRun.runId)));
          expect((await unwatchedRun.state()).alive, isFalse);
          expect((await watchedRun.state()).alive, isTrue);
          await secondSessions.sweepIdleRuns();
          expect((await watchedRun.state()).alive, isTrue);
        },
      );

      test('images are sent as base64 blocks in the user line', () async {
        final harness = makeSessionsHarness(shell);
        final history = FakeClaudeHistory();
        final sessions = makeSessions(harness, history);
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        final created = await sessions.create(project: projectRef(harness));
        final ref = created.ref;
        await waitFor(() => sessions.catalog(ref) != null);
        final receipt = await sessions.send(
          ref,
          const CommandId('image'),
          text: 'look',
          images: const [
            ClaudeImage(mediaType: 'image/png', base64Data: 'iVBORw0KGgo='),
          ],
        );
        expect(receipt.state.known, ReceiptState.accepted);
        await waitForStore(
          sessions,
          ref,
          (s) =>
              s.execution?.kind.known == ExecutionKind.idle &&
              s.timeline.whereType<AssistantText>().any(
                (item) => item.complete,
              ),
          reason: 'image turn completed',
        );
        final run = sessions.liveRun(ref)!;
        final userLineText = journalLines(
          run,
        ).firstWhere((line) => line.startsWith('{"type":"user"'));
        expect(userLineText, contains('"type":"image"'));
        expect(userLineText, contains('"media_type":"image/png"'));
        expect(userLineText, contains('"data":"iVBORw0KGgo="'));
      });
    });

    test(
      '[${shell.name}] launch watchdog ends a run idle past its timeout',
      () async {
        final harness = TestHarness.create(
          shell,
          extraEnv: {
            'CODEWALK_CLAUDE_WATCHDOG_MINUTES': '1',
            'CODEWALK_CLAUDE_WATCHDOG_INTERVAL': '0.1',
          },
        );
        addTearDown(() async {
          await killAllRuns(harness);
          await harness.dispose();
        });
        final manager = harness.runs();
        final stale = await manager.launch(
          claudePath: harness.claudePath,
          sessionId: claudeUuid(),
          runId: claudeUuid(),
          projectDir: harness.project.path,
        );
        for (final name in ['in.jsonl', 'out.jsonl']) {
          final touched = Process.runSync('touch', [
            '-d',
            '2 minutes ago',
            '${stale.runDir}/$name',
          ]);
          expect(touched.exitCode, 0);
        }
        final deadline = DateTime.now().add(const Duration(seconds: 8));
        while ((await stale.state()).alive &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect((await stale.state()).alive, isFalse);

        final fresh = await manager.launch(
          claudePath: harness.claudePath,
          sessionId: claudeUuid(),
          runId: claudeUuid(),
          projectDir: harness.project.path,
        );
        await Future<void>.delayed(const Duration(milliseconds: 700));
        expect((await fresh.state()).alive, isTrue);
        await fresh.stop();
        final stopDeadline = DateTime.now().add(const Duration(seconds: 5));
        while ((await fresh.state()).alive &&
            DateTime.now().isBefore(stopDeadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect((await fresh.state()).alive, isFalse);
      },
    );
  }
}
