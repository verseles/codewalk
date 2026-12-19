import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:harness_claude/src/claude_session_core.dart';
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

      test(
        'a failed state read keeps the run and follower; dead ends it',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
          final runs = ClaudeRuns(
            shell: tracking,
            stateRoot: harness.stateRoot,
          );
          final sessions = makeSessions(harness, history, runs: runs);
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
          tracking.failStateOnce = true;
          await Future<void>.delayed(const Duration(milliseconds: 300));
          expect(sessions.liveRun(ref)?.runId, run.runId);
          expect(sessions.isAttached(ref), isTrue);
          final pid = (await run.state()).meta!.pid!;
          Process.killPid(pid, ProcessSignal.sigkill);
          await waitFor(
            () => sessions.liveRun(ref) == null,
            timeout: const Duration(seconds: 5),
            reason: 'confirmed dead ends the run',
          );
        },
      );

      test(
        'custom model ids and agent names launch from the selection',
        () async {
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
          expect(
            (await sessions.setModel(
              ref,
              'claude-custom-9',
              const CommandId('custom-model'),
            )).state.known,
            ReceiptState.accepted,
          );
          expect(
            (await sessions.setAgent(
              ref,
              'custom-agent_2',
              const CommandId('custom-agent'),
            )).state.known,
            ReceiptState.accepted,
          );
          final sent = await sessions.send(
            ref,
            const CommandId('custom-send'),
            text: 'SCRIPT:text',
          );
          expect(sent.state.known, ReceiptState.accepted);
          await waitForStore(
            sessions,
            ref,
            (s) => s.timeline.whereType<AssistantText>().any(
              (item) => item.complete && item.text.contains('391'),
            ),
            reason: 'custom selection launch',
          );
          final run = sessions.liveRun(ref)!;
          final pid = (await run.state()).meta!.pid!;
          final cmdline = File('/proc/$pid/cmdline').readAsStringSync();
          expect(cmdline, contains('--model'));
          expect(cmdline, contains('claude-custom-9'));
          expect(cmdline, contains('--agent'));
          expect(cmdline, contains('custom-agent_2'));
        },
      );

      test(
        'ownership read failures fail closed and keep history readable',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final session = claudeUuid();
          final ref = sessionRef(session);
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
          final tracking = TrackingClaudeShell(sessionsRuns(harness).shell)
            ..failAgents = true;
          final runs = ClaudeRuns(
            shell: tracking,
            stateRoot: harness.stateRoot,
          );
          final sessions = makeSessions(harness, history, runs: runs);
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          sessions.watch(ref, directory: harness.project.path);
          await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
          expect(
            sessions.store
                .peek(ref)!
                .timeline
                .any((item) => item.id.value == 'history-user'),
            isTrue,
          );
          final blocked = await sessions.send(
            ref,
            const CommandId('blocked'),
            text: 'SCRIPT:text',
          );
          expect(blocked.state.known, ReceiptState.unavailable);
          expect(blocked.unavailable?.reason, 'ownershipUnavailable');
          expect(sessions.liveRun(ref), isNull);

          expect(await sessions.refreshOwnership(ref), isTrue);
          tracking.failAgents = false;
          tracking.timeoutAgents = true;
          expect(await sessions.refreshOwnership(ref), isTrue);
          tracking.timeoutAgents = false;
          tracking.agentsOverride = 'not json';
          expect(await sessions.refreshOwnership(ref), isTrue);
          expect(sessions.liveRun(ref), isNull);
          final stillBlocked = await sessions.send(
            ref,
            const CommandId('still-blocked'),
            text: 'SCRIPT:text',
          );
          expect(stillBlocked.unavailable?.reason, 'ownershipUnavailable');

          tracking.agentsOverride = null;
          expect(await sessions.refreshOwnership(ref), isFalse);
          final sent = await sessions.send(
            ref,
            const CommandId('unblocked'),
            text: 'SCRIPT:text',
          );
          expect(sent.state.known, ReceiptState.accepted);
          await waitForStore(
            sessions,
            ref,
            (s) => s.timeline.whereType<AssistantText>().any(
              (item) => item.complete && item.text.contains('391'),
            ),
            reason: 'sent after ownership read recovers',
          );
        },
      );

      test(
        'a previous external owner stays read-only when ownership fails',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final agentsFile = File('${harness.temp.path}/agents.json')
            ..writeAsStringSync(
              jsonEncode([
                {
                  'pid': 424242,
                  'sessionId': '00000000-0000-4000-8000-000000000099',
                  'status': 'busy',
                  'kind': 'interactive',
                },
              ]),
            );
          harness.env['FAKE_CLAUDE_AGENTS_FILE'] = agentsFile.path;
          final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
          final runs = ClaudeRuns(
            shell: tracking,
            stateRoot: harness.stateRoot,
          );
          final sessions = makeSessions(harness, history, runs: runs);
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final session = claudeUuid();
          final ref = sessionRef(session);
          agentsFile.writeAsStringSync(
            jsonEncode([
              {
                'pid': 424242,
                'sessionId': session,
                'status': 'busy',
                'kind': 'interactive',
              },
            ]),
          );
          sessions.watch(ref, directory: harness.project.path);
          await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
          expect(sessions.isReadOnly(ref), isTrue);
          final reason = sessions.readOnlyReason(ref);
          final owner = sessions.externalOwner(ref);
          tracking.failAgents = true;
          expect(await sessions.refreshOwnership(ref), isTrue);
          expect(sessions.isReadOnly(ref), isTrue);
          expect(sessions.externalOwner(ref)?.pid, owner?.pid);
          expect(sessions.readOnlyReason(ref), reason);
        },
      );

      test('device B adopts the live run device A started', () async {
        final harness = makeSessionsHarness(shell);
        final history = FakeClaudeHistory();
        final sessionsB = makeSessions(harness, history);
        addTearDown(() async {
          await sessionsB.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        final session = claudeUuid();
        final ref = sessionRef(session);
        sessionsB.watch(ref, directory: harness.project.path);
        await waitFor(() => sessionsB.phase(ref) == ClaudeWatchPhase.live);
        expect(sessionsB.liveRun(ref), isNull);
        final runA = await harness.launch(sessionId: session);
        await waitFor(
          () =>
              sessionsB.liveRun(ref)?.runId == runA.runId &&
              sessionsB.isAttached(ref),
          timeout: const Duration(seconds: 8),
          reason: 'B adopted A run',
        );
        final sent = await sessionsB.send(
          ref,
          const CommandId('b-send'),
          text: 'SCRIPT:sh',
        );
        expect(sent.state.known, ReceiptState.accepted);
        await waitForStore(
          sessionsB,
          ref,
          (s) => s.interactions.any(
            (request) => request.kind.known == InteractionKind.permission,
          ),
          reason: 'B follows request',
        );
        final uuid = claudeMessageUuid(const CommandId('b-send'));
        expect(
          journalLines(runA).any((line) => line.contains('"uuid":"$uuid"')),
          isTrue,
        );
        final request = sessionsB.store.peek(ref)!.interactions.single;
        await sessionsB.answer(ref, request.id, ApprovalResponse('allow'));
        await waitForStore(
          sessionsB,
          ref,
          (s) =>
              s.execution?.kind.known == ExecutionKind.idle &&
              s.timeline.whereType<AssistantText>().any(
                (item) => item.complete && item.text.contains('391'),
              ),
          reason: 'B sees output after answer',
        );
        final stopped = await sessionsB.stopRun(ref, const CommandId('b-stop'));
        expect(stopped.state.known, ReceiptState.accepted);
        final stopDeadline = DateTime.now().add(const Duration(seconds: 5));
        while ((await runA.state()).alive &&
            DateTime.now().isBefore(stopDeadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect((await runA.state()).alive, isFalse);
      });

      test('an adopted run keeps image attachments on later prompts', () async {
        final harness = makeSessionsHarness(shell);
        final history = FakeClaudeHistory();
        const image = ClaudeImage(
          mediaType: 'image/png',
          base64Data: 'iVBORw==',
        );
        final sessionsB = makeSessions(
          harness,
          history,
          rememberImage: (id, picture) => AttachmentRef(
            id: id,
            mimeType: picture.mediaType,
            kind: const OpenValue.known(AttachmentKind.image),
            availability: const OpenValue.known(AttachmentAvailability.ready),
            content: OutputRef(
              id: 'claude-image:$id',
              mimeType: picture.mediaType,
            ),
          ),
        );
        addTearDown(() async {
          await sessionsB.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        final session = claudeUuid();
        final ref = sessionRef(session);
        sessionsB.watch(ref, directory: harness.project.path);
        await waitFor(() => sessionsB.phase(ref) == ClaudeWatchPhase.live);
        expect(sessionsB.liveRun(ref), isNull);
        final runA = await harness.launch(sessionId: session);
        await waitFor(
          () =>
              sessionsB.liveRun(ref)?.runId == runA.runId &&
              sessionsB.isAttached(ref),
          timeout: const Duration(seconds: 8),
          reason: 'B adopted A run',
        );
        const command = CommandId('b-image');
        final sent = await sessionsB.send(
          ref,
          command,
          text: 'Look',
          images: const [image],
        );
        expect(sent.state.known, ReceiptState.accepted);
        final uuid = claudeMessageUuid(command);
        await waitForStore(
          sessionsB,
          ref,
          (s) => s.timeline.whereType<UserInput>().any(
            (item) => item.id.value == uuid,
          ),
          reason: 'adopted image prompt',
        );
        final prompt = sessionsB.store
            .peek(ref)!
            .timeline
            .whereType<UserInput>()
            .singleWhere((item) => item.id.value == uuid);
        expect(prompt.text, 'Look');
        expect(prompt.attachments, hasLength(1));
        expect(
          prompt.attachments.single.content.id,
          'claude-image:${claudeImageAttachmentId(uuid, 1)}',
        );
        expect((await runA.state()).alive, isTrue);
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
          final sessions = makeSessions(harness, history, runs: runs);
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
        'create launches a fresh session without a pre-launch agents read',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final tracking = TrackingClaudeShell(sessionsRuns(harness).shell)
            ..failAgentsBeforeLaunch = true;
          final runs = ClaudeRuns(
            shell: tracking,
            stateRoot: harness.stateRoot,
          );
          final sessions = makeSessions(harness, history, runs: runs);
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final created = await sessions.create(project: projectRef(harness));
          expect(created.receipt.state.known, ReceiptState.accepted);
          await waitFor(() => sessions.catalog(created.ref) != null);
          expect(sessions.liveRun(created.ref), isNotNull);
        },
      );

      test(
        'stop growth between idle check and relaunch keeps the live run',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
          final runs = ClaudeRuns(
            shell: tracking,
            stateRoot: harness.stateRoot,
          );
          final sessions = makeSessions(harness, history, runs: runs);
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final created = await sessions.create(project: projectRef(harness));
          final ref = created.ref;
          await waitFor(() => sessions.catalog(ref) != null);
          final first = await sessions.send(
            ref,
            const CommandId('first'),
            text: 'SCRIPT:text',
          );
          expect(first.state.known, ReceiptState.accepted);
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
          final run = sessions.liveRun(ref)!;
          tracking.beforeStop = (args) {
            File('${args[0]}/in.jsonl').writeAsStringSync(
              '{"type":"user","uuid":"other-client"}\n',
              mode: FileMode.append,
            );
          };
          expect(
            (await sessions.setEffort(
              ref,
              'high',
              const CommandId('effort'),
            )).state.known,
            ReceiptState.accepted,
          );
          final second = await sessions.send(
            ref,
            const CommandId('second'),
            text: 'SCRIPT:text',
          );
          expect(second.state.known, ReceiptState.accepted);
          expect(sessions.liveRun(ref)?.runId, run.runId);
          final uuid = claudeMessageUuid(const CommandId('second'));
          expect(
            journalLines(run).any((line) => line.contains('"uuid":"$uuid"')),
            isTrue,
          );
          await waitForStore(
            sessions,
            ref,
            (s) => s.timeline.whereType<UserInput>().any(
              (item) =>
                  item.commandId?.value == uuid &&
                  item.delivery.known == DeliveryState.delivered,
            ),
            reason: 'second message delivered to live run',
          );
        },
      );

      test('a launch directory resolver can refuse before launch', () async {
        final harness = makeSessionsHarness(shell);
        final history = FakeClaudeHistory();
        final sessions = makeSessions(
          harness,
          history,
          resolveLaunchDirectory: (_) async => null,
        );
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        final created = await sessions.create(project: projectRef(harness));
        expect(created.receipt.state.known, ReceiptState.unavailable);
        expect(
          created.receipt.unavailable?.reason,
          'projectDirectoryUnavailable',
        );
        expect(await sessionsRuns(harness).listRuns(), isEmpty);
      });

      test('a throwing launch directory resolver refuses create', () async {
        final harness = makeSessionsHarness(shell);
        final history = FakeClaudeHistory();
        final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
        final runs = ClaudeRuns(shell: tracking, stateRoot: harness.stateRoot);
        final sessions = makeSessions(
          harness,
          history,
          runs: runs,
          resolveLaunchDirectory: (_) async => throw StateError('sftp down'),
        );
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        final created = await sessions.create(project: projectRef(harness));
        expect(created.receipt.state.known, ReceiptState.unavailable);
        expect(
          created.receipt.unavailable?.reason,
          'projectDirectoryUnavailable',
        );
        expect(tracking.launchCalls, 0);
        expect(await runs.listRuns(), isEmpty);
      });

      test(
        'a resume directory refusal is a definite send unavailable',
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
            resolveLaunchDirectory: (_) async => null,
          );
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final ref = sessionRef(claudeUuid());
          sessions.watch(ref, directory: harness.project.path);
          await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
          final receipt = await sessions.send(
            ref,
            const CommandId('refused-resume'),
            text: 'SCRIPT:text',
          );
          expect(receipt.state.known, ReceiptState.unavailable);
          expect(receipt.unavailable?.reason, 'projectDirectoryUnavailable');
          expect(tracking.launchCalls, 0);
          expect(await runs.listRuns(), isEmpty);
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

      test(
        'an invalid selection is rejected before any relaunch stop',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final tracking = TrackingClaudeShell(sessionsRuns(harness).shell);
          final runs = ClaudeRuns(
            shell: tracking,
            stateRoot: harness.stateRoot,
          );
          final core = ClaudeSessionsCore(
            runs: runs,
            harness: sessionHarnessRef,
            history: history,
            claudePath: harness.claudePath,
            ownershipInterval: const Duration(milliseconds: 100),
            runCheckInterval: const Duration(milliseconds: 100),
          );
          addTearDown(() async {
            await core.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final created = await core.create(project: projectRef(harness));
          final ref = created.ref;
          await waitFor(() => core.catalog(ref) != null);
          final watch = core.watches[ref]!;
          final run = watch.run!;
          watch.selection = const Selection(
            permissionMode: 'default',
            agentId: 'bad agent',
          );
          watch.relaunchPending = true;
          final receipt = await core.send(
            ref,
            const CommandId('invalid-selection'),
            text: 'SCRIPT:text',
          );
          expect(receipt.state.known, ReceiptState.rejected);
          expect(receipt.error?.rawType, 'invalidSelection');
          expect(tracking.counts[claudeStopScript] ?? 0, 0);
          expect(watch.run?.runId, run.runId);
          expect((await run.state()).alive, isTrue);
        },
      );

      test('a catch-up result does not send context usage', () async {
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
        await sessions.send(ref, const CommandId('first'), text: 'SCRIPT:text');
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
        final run = sessions.liveRun(ref)!;
        await Future<void>.delayed(const Duration(milliseconds: 150));
        int usageRequests() => journalLines(run)
            .where((line) => line.contains('"subtype":"get_context_usage"'))
            .length;
        final before = usageRequests();
        expect(before, 1);
        await sessions.refresh(ref);
        await waitFor(() => sessions.isAttached(ref));
        await Future<void>.delayed(const Duration(milliseconds: 250));
        expect(usageRequests(), before);
        await sessions.send(
          ref,
          const CommandId('second'),
          text: 'SCRIPT:text',
        );
        await waitFor(
          () => usageRequests() > before,
          timeout: const Duration(seconds: 5),
          reason: 'context usage after a new result',
        );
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
