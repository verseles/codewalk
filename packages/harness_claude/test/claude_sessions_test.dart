import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

void main() {
  for (final shell in availableShells()) {
    group('[${shell.name}] live sessions', () {
      ({
        TestHarness harness,
        FakeClaudeHistory history,
        ClaudeSessions sessions,
      })
      setup({
        Map<String, String> extraEnv = const {},
        Duration stopRequestTimeout = const Duration(milliseconds: 500),
        int rotateOutBytes = 64 * 1024 * 1024,
        bool startTimers = false,
        void Function(ClaudeRuns runs)? configure,
      }) {
        final harness = makeSessionsHarness(shell, extraEnv: extraEnv);
        final history = FakeClaudeHistory();
        final sessions = makeSessions(
          harness,
          history,
          stopRequestTimeout: stopRequestTimeout,
          rotateOutBytes: rotateOutBytes,
          startTimers: startTimers,
        );
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        return (harness: harness, history: history, sessions: sessions);
      }

      test('Allow all turned off while a run starts leaves it asking, with '
          'nothing sent (#719)', () async {
        final harness = makeSessionsHarness(shell);
        final history = FakeClaudeHistory();
        var reads = 0;
        final sessions = makeSessions(
          harness,
          history,
          // Off right after the launch read it.
          skipPermissions: (_) => ++reads == 1,
        );
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        final ref = (await sessions.create(
          project: projectRef(harness),
          selection: const Selection(permissionMode: 'default'),
        )).ref;
        String? told() => [
          for (final file in Directory(
            harness.stateRoot,
          ).listSync(recursive: true).whereType<File>())
            if (file.path.endsWith('out.jsonl'))
              for (final match in RegExp(
                r'"permissionMode": ?"(\w+)"',
              ).allMatches(file.readAsStringSync()))
                match[1],
        ].lastOrNull;
        await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
        await waitFor(() => told() == 'default');
      });

      test(
        'create, watch, send streams text and completes with usage',
        () async {
          // The turn holds after its first words until they are seen here.
          final hold = File('${claudeTestTemp('cc-hold-').path}/release');
          addTearDown(() => hold.parent.deleteSync(recursive: true));
          final t = setup(
            extraEnv: {
              'FAKE_CLAUDE_SLOW_FIRST_DELAY': '0.05',
              'FAKE_CLAUDE_SLOW_DELAY': '0.02',
              'FAKE_CLAUDE_SLOW_HOLD_FILE': hold.path,
            },
          );
          final created = await t.sessions.create(
            project: projectRef(t.harness),
            selection: const Selection(
              permissionMode: 'default',
              modelId: 'sonnet',
              effort: 'high',
            ),
            title: 'fresh',
          );
          expect(created.receipt.state.known, ReceiptState.accepted);
          final ref = created.ref;
          await waitFor(() => t.sessions.phase(ref) == ClaudeWatchPhase.live);
          await waitFor(() => t.sessions.catalog(ref) != null);
          expect(t.sessions.catalog(ref)!.models, isNotEmpty);
          expect(t.sessions.ownership(ref)!.kind, OwnershipKind.liveShared);
          expect(t.sessions.isAttached(ref), isTrue);

          final cmd = CommandId('cmd-fresh-1');
          expect(claudeMessageUuid(cmd), claudeMessageUuid(cmd));
          final receipt = await t.sessions.send(ref, cmd, text: 'SCRIPT:slow');
          expect(receipt.state.known, ReceiptState.accepted);
          final uuid = claudeMessageUuid(cmd);
          await waitForStore(
            t.sessions,
            ref,
            (s) => s.timeline.whereType<AssistantText>().any(
              (item) => !item.complete && item.text.isNotEmpty,
            ),
            reason: 'streamed text',
          );
          hold.writeAsStringSync('');
          await waitForStore(
            t.sessions,
            ref,
            (s) =>
                s.timeline.whereType<AssistantText>().any(
                  (item) => item.complete && item.text.contains('word39'),
                ) &&
                s.execution?.kind.known == ExecutionKind.idle,
            reason: 'completed text',
          );
          final state = t.sessions.store.peek(ref)!;
          final inputs = state.timeline.whereType<UserInput>().toList();
          expect(inputs.map((i) => i.commandId?.value), contains(uuid));
          expect(inputs.first.delivery.known, DeliveryState.delivered);
          expect(
            state.execution?.lastOutcome?.kind.known,
            ExecutionOutcomeKind.succeeded,
          );
          await waitFor(
            () =>
                t.sessions.store.peek(ref)!.usage.any((u) => u.context != null),
            reason: 'context usage',
          );
          expect(journalLines(t.sessions.liveRun(ref)!).length, greaterThan(1));
        },
      );

      test(
        'create launches the chosen model and its default or explicit mode',
        () async {
          final harness = makeSessionsHarness(shell);
          final transport = TrackingClaudeShell(sessionsRuns(harness).shell);
          final sessions = makeSessions(
            harness,
            FakeClaudeHistory(),
            runs: ClaudeRuns(shell: transport, stateRoot: harness.stateRoot),
          );
          addTearDown(() async {
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final catalog = ClaudeInitialize.fromCatalog({
            'models': [
              {'value': 'default', 'supportsAutoMode': true},
              {'value': 'sonnet', 'supportsAutoMode': true},
              {'value': 'haiku', 'supportsAutoMode': false},
            ],
          });
          for (final (selection, mode, model) in const [
            (Selection(), 'auto', ''),
            (Selection(modelId: 'sonnet'), 'auto', 'sonnet'),
            (Selection(modelId: 'haiku'), 'default', 'haiku'),
            (
              Selection(modelId: 'sonnet', permissionMode: 'plan'),
              'plan',
              'sonnet',
            ),
          ]) {
            final result = await sessions.create(
              project: projectRef(harness),
              selection: selection,
              catalog: catalog,
            );
            expect(result.receipt.state.known, ReceiptState.accepted);
            expect(transport.launchArgs?.sublist(4, 6), [mode, model]);
            await sessions.finishCreating(result.ref);
            sessions.unwatch(result.ref);
          }
        },
      );

      test(
        'create returns while hydrate and the catalog are still pending',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final transport = TrackingClaudeShell(sessionsRuns(harness).shell);
          final gate = Completer<void>();
          transport.beforeListRuns = () => gate.future;
          final sessions = makeSessions(
            harness,
            history,
            runs: ClaudeRuns(shell: transport, stateRoot: harness.stateRoot),
            resolveLaunchDirectory: (_) async => harness.project.path,
          );
          addTearDown(() async {
            if (!gate.isCompleted) gate.complete();
            await sessions.close();
            await killAllRuns(harness);
            await harness.dispose();
          });

          final created = await sessions
              .create(
                project: ProjectRef(
                  sessionHost,
                  '${harness.project.path}-alias',
                ),
              )
              .timeout(const Duration(seconds: 3));
          expect(created.receipt.state.known, ReceiptState.accepted);
          expect(created.project, projectRef(harness));
          expect(sessions.catalog(created.ref), isNull);
          gate.complete();
          await sessions.finishCreating(created.ref);
          expect(sessions.catalog(created.ref)?.models, isNotEmpty);
        },
      );

      test('watch merges a transcript with the live log without duplicates '
          'and loads older pages', () async {
        final harness = makeSessionsHarness(shell);
        final history = FakeClaudeHistory();
        final session = claudeUuid();
        final ref = sessionRef(session);
        final run = await harness.launch(sessionId: session);
        addTearDown(() async {
          await killAllRuns(harness);
          await harness.dispose();
        });
        final attachment = await run.attach(initialize: false);
        final probe = AttachmentProbe(attachment);
        final uuid = claudeUuid();
        await run.sendLine(userLine(uuid, 'SCRIPT:text'));
        await probe.waitFor(
          () => probe.frames.any((frame) => frame is Result),
          reason: 'result',
        );
        await probe.waitFor(
          () => probe.frames.whereType<CommandLifecycle>().any(
            (frame) => frame.state == 'completed',
          ),
          reason: 'completed',
        );
        await attachment.close();
        await probe.cancel();
        final outLines = File('${run.runDir}/out.jsonl').readAsLinesSync();
        final items = historyItemsFromOut(outLines, ref);
        expect(items.whereType<AssistantText>(), isNotEmpty);
        history.setNewest(session, items, olderCursor: 'older-1');
        final olderUser = UserInput(
          meta: ItemMeta(
            id: const ItemId('older-user'),
            generation: 'older-user',
            status: const OpenValue.known(ItemStatus.completed),
            source: SourceProvenance(
              harness: sessionHarnessRef,
              version: '2.1.350',
              nativeType: 'history',
            ),
          ),
          text: 'an older prompt',
          delivery: const OpenValue.known(DeliveryState.delivered),
          commandId: const CommandId('older-user'),
          confirmed: true,
        );
        history.setOlder(session, 'older-1', [olderUser]);

        final sessions = makeSessions(harness, history);
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
        });
        sessions.watch(ref, directory: harness.project.path);
        await waitFor(() => sessions.phase(ref) == ClaudeWatchPhase.live);
        await waitFor(() => sessions.catalog(ref) != null);
        await waitForStore(
          sessions,
          ref,
          (s) =>
              s.timeline.whereType<AssistantText>().any(
                (item) => item.complete && item.text.contains('391'),
              ) &&
              s.timeline.whereType<UserInput>().any((i) => i.id.value == uuid),
          reason: 'merged history and live log',
        );
        final state = sessions.store.peek(ref)!;
        expect(
          state.timeline.whereType<AssistantText>().where(
            (item) => item.text.contains('391'),
          ),
          hasLength(1),
        );
        expect(
          state.timeline.whereType<UserInput>().where(
            (i) => i.id.value == uuid,
          ),
          hasLength(1),
        );
        expect(sessions.canLoadOlder(ref), isTrue);
        await sessions.loadOlder(ref);
        await waitForStore(
          sessions,
          ref,
          (s) => s.timeline.any((item) => item.id.value == 'older-user'),
          reason: 'older page prepended',
        );
        final after = sessions.store.peek(ref)!;
        expect(after.timeline.first.id.value, 'older-user');
        expect(after.timeline.last.id.value, isNot('older-user'));
        expect(sessions.canLoadOlder(ref), isFalse);
      });

      test('queued sends wait and cancelQueued cancels the second', () async {
        // The slow turn holds until the cancel is seen, however long each
        // send takes on this host.
        final hold = File('${claudeTestTemp('cc-hold-').path}/release');
        addTearDown(() => hold.parent.deleteSync(recursive: true));
        final t = setup(
          extraEnv: {
            'FAKE_CLAUDE_SLOW_FIRST_DELAY': '0.05',
            'FAKE_CLAUDE_SLOW_DELAY': '0.01',
            'FAKE_CLAUDE_SLOW_HOLD_FILE': hold.path,
          },
        );
        final created = await t.sessions.create(project: projectRef(t.harness));
        final ref = created.ref;
        await waitFor(() => t.sessions.catalog(ref) != null);
        final slow = await t.sessions.send(
          ref,
          const CommandId('slow'),
          text: 'SCRIPT:slow',
        );
        expect(slow.state.known, ReceiptState.accepted);
        await waitForStore(
          t.sessions,
          ref,
          (s) => s.timeline.whereType<AssistantText>().any(
            (item) => item.text.isNotEmpty,
          ),
          reason: 'slow started streaming',
        );
        final queuedA = CommandId('queued-a');
        final queuedB = CommandId('queued-b');
        expect(
          (await t.sessions.send(
            ref,
            queuedA,
            text: 'SCRIPT:text',
          )).state.known,
          ReceiptState.accepted,
        );
        expect(
          (await t.sessions.send(
            ref,
            queuedB,
            text: 'SCRIPT:text',
          )).state.known,
          ReceiptState.accepted,
        );
        final uuidB = claudeMessageUuid(queuedB);
        await waitForStore(
          t.sessions,
          ref,
          (s) => s.pending.any((item) => item.id.value == uuidB),
          reason: 'second queued',
        );
        final cancel = await t.sessions.cancelQueued(
          ref,
          const CommandId('cancel-b'),
          ItemId(uuidB),
        );
        expect(cancel.state.known, ReceiptState.accepted);
        await waitForStore(
          t.sessions,
          ref,
          (s) => s.timeline.whereType<UserInput>().any(
            (item) =>
                item.id.value == uuidB &&
                item.delivery.known == DeliveryState.cancelled,
          ),
          reason: 'second cancelled',
        );
        hold.writeAsStringSync('');
        await waitForStore(
          t.sessions,
          ref,
          (s) =>
              s.timeline.whereType<UserInput>().any(
                (item) => item.id.value == claudeMessageUuid(queuedA),
              ) &&
              s.timeline
                      .whereType<AssistantText>()
                      .where(
                        (item) => item.complete && item.text.contains('391'),
                      )
                      .length ==
                  1 &&
              s.execution?.kind.known == ExecutionKind.idle,
          reason: 'first queued ran',
        );
        // The fake runs its queue in order, so a cancelled B that ran anyway
        // would answer before this barrier does. The barrier is a slow turn,
        // whose words differ from A's and B's '391'.
        int answers(SessionState s, String marker) => s.timeline
            .whereType<AssistantText>()
            .where((item) => item.complete && item.text.contains(marker))
            .length;
        await t.sessions.send(
          ref,
          const CommandId('barrier'),
          text: 'SCRIPT:slow',
        );
        await waitForStore(
          t.sessions,
          ref,
          (s) =>
              answers(s, 'word39') == 2 &&
              s.execution?.kind.known == ExecutionKind.idle,
          reason: 'barrier answered',
        );
        final settled = t.sessions.store.peek(ref)!;
        expect(answers(settled, '391'), 1, reason: 'A only, never B');
        expect(
          settled.timeline
              .whereType<UserInput>()
              .firstWhere((item) => item.id.value == uuidB)
              .delivery
              .known,
          DeliveryState.cancelled,
        );
      });

      test('interrupt mid-turn ends with an interrupted outcome', () async {
        // Never created: only the interrupt ends the slow turn, however long
        // it takes to arrive on this host.
        final hold = File('${claudeTestTemp('cc-hold-').path}/release');
        addTearDown(() => hold.parent.deleteSync(recursive: true));
        final t = setup(extraEnv: {'FAKE_CLAUDE_SLOW_HOLD_FILE': hold.path});
        final created = await t.sessions.create(project: projectRef(t.harness));
        final ref = created.ref;
        await waitFor(() => t.sessions.catalog(ref) != null);
        await t.sessions.send(
          ref,
          const CommandId('slow'),
          text: 'SCRIPT:slow',
        );
        await waitForStore(
          t.sessions,
          ref,
          (s) => s.timeline.whereType<AssistantText>().any(
            (item) => item.text.isNotEmpty,
          ),
          reason: 'streaming',
        );
        final receipt = await t.sessions.interrupt(
          ref,
          const CommandId('stop'),
        );
        expect(receipt.state.known, ReceiptState.accepted);
        await waitForStore(
          t.sessions,
          ref,
          (s) =>
              s.execution?.kind.known == ExecutionKind.idle &&
              s.execution?.lastOutcome?.kind.known ==
                  ExecutionOutcomeKind.interrupted,
          reason: 'interrupted outcome',
        );
        final state = t.sessions.store.peek(ref)!;
        expect(
          state.timeline.whereType<TurnOutcome>().any(
            (outcome) => outcome.kind.known == OutcomeKind.interrupted,
          ),
          isTrue,
        );
        expect(t.sessions.stopRequested(ref), isFalse);
      });

      test('stop requested resends once after timeout following a new init, '
          'and leaves a silent run alone', () async {
        final t = setup(stopRequestTimeout: const Duration(milliseconds: 150));
        final created = await t.sessions.create(project: projectRef(t.harness));
        final ref = created.ref;
        await waitFor(() => t.sessions.catalog(ref) != null);
        await t.sessions.send(
          ref,
          const CommandId('stubborn'),
          text: 'SCRIPT:stubborn',
        );
        await waitForStore(
          t.sessions,
          ref,
          (s) => s.timeline.whereType<AssistantText>().any(
            (item) => item.text.isNotEmpty,
          ),
          reason: 'stubborn streaming',
        );
        final receipt = await t.sessions.interrupt(
          ref,
          const CommandId('interrupt-1'),
        );
        expect(receipt.state.known, ReceiptState.accepted);
        expect(t.sessions.stopRequested(ref), isTrue);
        final run = t.sessions.liveRun(ref)!;
        await waitForStore(
          t.sessions,
          ref,
          (s) =>
              s.execution?.kind.known == ExecutionKind.idle &&
              s.execution?.lastOutcome?.kind.known ==
                  ExecutionOutcomeKind.interrupted,
          timeout: const Duration(seconds: 8),
          reason: 'resend interrupted stubborn',
        );
        expect(t.sessions.stopRequested(ref), isFalse);
        int interruptCount(Iterable<String> lines) => lines.where((line) {
          final frame = jsonDecode(line);
          if (frame is! Map) return false;
          final request = frame['request'];
          return frame['type'] == 'control_request' &&
              request is Map &&
              request['subtype'] == 'interrupt';
        }).length;
        expect(interruptCount(journalLines(run)), 2);

        await t.sessions.send(
          ref,
          const CommandId('mute'),
          text: 'SCRIPT:mute',
        );
        await waitForStore(
          t.sessions,
          ref,
          (s) => s.timeline.whereType<UserInput>().any(
            (item) =>
                item.id.value == claudeMessageUuid(const CommandId('mute')),
          ),
          reason: 'mute turn started',
        );
        await t.sessions.interrupt(ref, const CommandId('interrupt-mute'));
        final before = interruptCount(journalLines(run));
        await Future<void>.delayed(const Duration(milliseconds: 450));
        expect(interruptCount(journalLines(run)), before);
        expect(t.sessions.stopRequested(ref), isTrue);
        await t.sessions.stopRun(ref, const CommandId('stop-mute'));
        await waitFor(() => t.sessions.liveRun(ref) == null);
      });

      /// A live run whose requests a test answers, turn after turn.
      Future<
        ({
          ClaudeSessions sessions,
          SessionRef ref,
          ClaudeRun run,
          Future<({InteractionRequest request, PermissionRequest open})>
          Function(bool Function(InteractionRequest request) predicate)
          nextRequest,
          Future<void> Function(int results) waitCompleted,
          String Function(String requestId) responseLineFor,
        })
      >
      asking() async {
        final t = setup();
        final created = await t.sessions.create(project: projectRef(t.harness));
        final ref = created.ref;
        await waitFor(() => t.sessions.catalog(ref) != null);
        final run = t.sessions.liveRun(ref)!;

        Future<({InteractionRequest request, PermissionRequest open})>
        nextRequest(bool Function(InteractionRequest request) predicate) async {
          String? id;
          await waitForStore(t.sessions, ref, (s) {
            for (final request in s.interactions) {
              if (predicate(request)) {
                id = request.id.value;
                return true;
              }
            }
            return false;
          }, reason: 'interaction request');
          final interactionId = InteractionId(id!);
          return (
            request: t.sessions.interaction(ref, interactionId)!,
            open: t.sessions.request(ref, interactionId)!,
          );
        }

        Future<void> waitCompleted(int results) => waitForStore(
          t.sessions,
          ref,
          (s) =>
              s.timeline.whereType<TurnOutcome>().length >= results &&
              s.execution?.kind.known == ExecutionKind.idle &&
              s.interactions.isEmpty,
          reason: 'turn $results completed',
        );

        String responseLineFor(String requestId) => journalLines(run).lastWhere(
          (line) =>
              line.contains('"type":"control_response"') &&
              line.contains('"request_id":"$requestId"'),
        );

        return (
          sessions: t.sessions,
          ref: ref,
          run: run,
          nextRequest: nextRequest,
          waitCompleted: waitCompleted,
          responseLineFor: responseLineFor,
        );
      }

      test('allow, deny, question and plan answer with exact lines', () async {
        final t = await asking();
        final (
          :ref,
          :run,
          :nextRequest,
          :waitCompleted,
          :responseLineFor,
          sessions: _,
        ) = t;

        await t.sessions.send(
          ref,
          const CommandId('tool-allow'),
          text: 'SCRIPT:sh',
        );
        final allow = await nextRequest(
          (r) => r.kind.known == InteractionKind.permission,
        );
        expect(allow.request.autoApprovable, isTrue);
        expect(allow.request.kind.known, InteractionKind.permission);
        final allowReceipt = await t.sessions.answer(
          ref,
          allow.request.id,
          ApprovalResponse('allow'),
        );
        expect(allowReceipt.state.known, ReceiptState.accepted);
        await waitCompleted(1);
        expect(
          responseLineFor(allow.open.requestId),
          allowLine(allow.open.requestId, allow.open.input).trimRight(),
        );
        final journal = journalLines(run).join('\n');
        expect(journal, isNot(contains('updatedPermissions')));
        expect(journal, isNot(contains('permission_suggestions')));
        expect(journal, isNot(contains('addRules')));

        await t.sessions.send(
          ref,
          const CommandId('tool-deny'),
          text: 'SCRIPT:deny',
        );
        final deny = await nextRequest(
          (r) => r.kind.known == InteractionKind.permission,
        );
        expect(
          (await t.sessions.answer(
            ref,
            deny.request.id,
            ApprovalResponse('deny', note: 'Keep the project unchanged.'),
          )).state.known,
          ReceiptState.accepted,
        );
        await waitCompleted(2);
        expect(
          responseLineFor(deny.open.requestId),
          denyLine(
            deny.open.requestId,
            'Keep the project unchanged.',
          ).trimRight(),
        );

        await t.sessions.send(
          ref,
          const CommandId('tool-ask'),
          text: 'SCRIPT:ask',
        );
        final ask = await nextRequest(
          (r) => r.kind.known == InteractionKind.form,
        );
        expect(ask.request.autoApprovable, isFalse);
        expect(ask.request.requiresInput, isTrue);
        expect(t.sessions.canAutoApprove(ref, ask.request.id), isFalse);
        expect((await t.sessions.allowAll(ref, clientAttached: true)), isEmpty);
        expect(
          journalLines(run).any(
            (line) =>
                line.contains('"request_id":"${ask.open.requestId}"') &&
                line.contains('"type":"control_response"'),
          ),
          isFalse,
        );
        expect(
          (await t.sessions.answer(
            ref,
            ask.request.id,
            FormResponse(
              FormAnswers({'Which color?': const SingleSelectAnswer('Blue')}),
            ),
          )).state.known,
          ReceiptState.accepted,
        );
        await waitCompleted(3);
        expect(
          responseLineFor(ask.open.requestId),
          answerQuestionLine(ask.open.requestId, ask.open.input, const {
            'Which color?': 'Blue',
          }).trimRight(),
        );

        await t.sessions.send(
          ref,
          const CommandId('tool-plan'),
          text: 'SCRIPT:plan',
        );
        final plan = await nextRequest(
          (r) => r.kind.known == InteractionKind.planApproval,
        );
        expect(plan.request.autoApprovable, isFalse);
        expect(t.sessions.canAutoApprove(ref, plan.request.id), isFalse);
        expect((await t.sessions.allowAll(ref, clientAttached: true)), isEmpty);
        expect(t.sessions.interaction(ref, plan.request.id), isNotNull);
        expect(
          (plan.request.subject!.value! as ClaudeJson)['plan'],
          contains('Append a line'),
        );
        expect(
          (await t.sessions.answer(
            ref,
            plan.request.id,
            ApprovalResponse('allow-acceptEdits'),
          )).state.known,
          ReceiptState.accepted,
        );
        await waitCompleted(4);
        expect(
          responseLineFor(plan.open.requestId),
          allowLine(
            plan.open.requestId,
            plan.open.input,
            permissions: [
              {
                'type': 'setMode',
                'mode': 'acceptEdits',
                'destination': 'session',
              },
            ],
          ).trimRight(),
        );
        // The mode shown follows the answer (#723).
        expect(t.sessions.selection(ref).permissionMode, 'acceptEdits');
      });

      test(
        "an MCP server's forms and pages answer with exact lines (#722)",
        () async {
          final t = await asking();
          final (
            :ref,
            :run,
            :nextRequest,
            :waitCompleted,
            :responseLineFor,
            sessions: _,
          ) = t;

          await t.sessions.send(
            ref,
            const CommandId('mcp-form'),
            text: 'SCRIPT:elicit',
          );
          final form = await nextRequest(
            (r) => r.kind.known == InteractionKind.form,
          );
          expect(form.request.title, 'elicit: Tell me about you');
          expect(form.request.autoApprovable, isFalse);
          expect(
            (await t.sessions.allowAll(ref, clientAttached: true)),
            isEmpty,
          );
          expect(
            (await t.sessions.answer(
              ref,
              form.request.id,
              FormResponse(FormAnswers({'name': const StringAnswer('Ann')})),
            )).state.known,
            ReceiptState.accepted,
          );
          await waitCompleted(1);
          expect(t.sessions.interaction(ref, form.request.id), isNull);
          expect(
            responseLineFor(form.open.requestId),
            elicitationLine(
              form.open.requestId,
              'accept',
              content: const {'name': 'Ann'},
            ).trimRight(),
          );

          // One that no field can show is refused, and the turn goes on.
          await t.sessions.send(
            ref,
            const CommandId('mcp-deep'),
            text: 'SCRIPT:elicitdeep',
          );
          await waitCompleted(2);
          expect(
            journalLines(run).where((line) => line.contains('Not supported')),
            hasLength(1),
          );
          expect(t.sessions.interaction(ref, form.request.id), isNull);

          for (final (i, accepted) in [true, false].indexed) {
            await t.sessions.send(
              ref,
              CommandId('mcp-url-$i'),
              text: 'SCRIPT:eliciturl',
            );
            final page = await nextRequest(
              (r) => r.kind.known == InteractionKind.form,
            );
            expect(
              page.request.form!.fields.single.externalUrl,
              'https://example.com/auth',
            );
            await t.sessions.answer(
              ref,
              page.request.id,
              accepted
                  ? FormResponse(FormAnswers(const {}))
                  : ApprovalResponse('deny'),
            );
            await waitCompleted(3 + i);
            expect(
              responseLineFor(page.open.requestId),
              elicitationLine(
                page.open.requestId,
                accepted ? 'accept' : 'decline',
              ).trimRight(),
            );
          }
        },
      );

      test(
        'allowAll answers only ordinary requests while a client is attached',
        () async {
          final t = setup();
          final created = await t.sessions.create(
            project: projectRef(t.harness),
          );
          final ref = created.ref;
          await waitFor(() => t.sessions.catalog(ref) != null);
          final run = t.sessions.liveRun(ref)!;
          await t.sessions.send(
            ref,
            const CommandId('tool-sh'),
            text: 'SCRIPT:sh',
          );
          await waitForStore(
            t.sessions,
            ref,
            (s) => s.interactions.any(
              (request) => request.kind.known == InteractionKind.permission,
            ),
            reason: 'permission open',
          );
          final request = t.sessions.store.peek(ref)!.interactions.single;
          expect(t.sessions.canAutoApprove(ref, request.id), isTrue);
          expect(
            await t.sessions.allowAll(ref, clientAttached: false),
            isEmpty,
          );
          expect(
            journalLines(run).any(
              (line) =>
                  line.contains('"type":"control_response"') &&
                  line.contains('"request_id":"${request.id.value}"'),
            ),
            isFalse,
          );
          final receipts = await t.sessions.allowAll(ref, clientAttached: true);
          expect(receipts, hasLength(1));
          expect(receipts.single.state.known, ReceiptState.accepted);
          await waitForStore(
            t.sessions,
            ref,
            (s) =>
                s.execution?.kind.known == ExecutionKind.idle &&
                s.interactions.isEmpty,
            reason: 'allow all completed',
          );
          final open = request.choices.first;
          expect(open.allows, isTrue);
        },
      );

      test(
        'two sessions answering the same request: one line reaches the CLI',
        () async {
          final harness = makeSessionsHarness(shell);
          final history = FakeClaudeHistory();
          final first = makeSessions(harness, history);
          final second = makeSessions(harness, history);
          addTearDown(() async {
            await first.close();
            await second.close();
            await killAllRuns(harness);
            await harness.dispose();
          });
          final created = await first.create(project: projectRef(harness));
          final ref = created.ref;
          await waitFor(() => first.catalog(ref) != null);
          second.watch(ref, directory: harness.project.path);
          await waitFor(() => second.catalog(ref) != null);
          await waitFor(() => second.isAttached(ref));
          await first.send(ref, const CommandId('tool'), text: 'SCRIPT:sh');
          InteractionId? id;
          await waitForStore(
            first,
            ref,
            (s) => s.interactions.isNotEmpty,
            reason: 'first sees request',
          );
          await waitForStore(
            second,
            ref,
            (s) => s.interactions.isNotEmpty,
            reason: 'second sees request',
          );
          id = first.store.peek(ref)!.interactions.single.id;
          expect(second.request(ref, id), isNotNull);
          final results = await Future.wait([
            first.answer(ref, id, ApprovalResponse('allow')),
            second.answer(ref, id, ApprovalResponse('deny', note: 'No')),
          ]);
          final states = results.map((r) => r.state.known).toList();
          expect(states, contains(ReceiptState.accepted));
          expect(states, contains(ReceiptState.rejected));
          final loser = results[states.indexOf(ReceiptState.rejected)];
          expect(loser.error?.rawType, 'AlreadyAnswered');
          final run = first.liveRun(ref)!;
          await waitForStore(
            first,
            ref,
            (s) => s.interactions.isEmpty,
            reason: 'first resolved',
          );
          await waitForStore(
            second,
            ref,
            (s) => s.interactions.isEmpty,
            reason: 'second resolved',
          );
          final answers = journalLines(run)
              .where((line) => line.contains('"type":"control_response"'))
              .toList();
          expect(answers, hasLength(1));
        },
      );

      test('re-attach after a dropped follow reopens a pending request from '
          'initialize', () async {
        final harness = makeSessionsHarness(shell);
        final history = FakeClaudeHistory();
        final first = makeSessions(harness, history);
        final second = makeSessions(harness, history);
        addTearDown(() async {
          await first.close();
          await second.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        final created = await first.create(project: projectRef(harness));
        final ref = created.ref;
        await waitFor(() => first.catalog(ref) != null);
        await first.send(ref, const CommandId('tool'), text: 'SCRIPT:sh');
        await waitForStore(
          first,
          ref,
          (s) => s.interactions.isNotEmpty,
          reason: 'request open',
        );
        final id = first.store.peek(ref)!.interactions.single.id;
        final runId = first.liveRun(ref)!.runId;
        first.unwatch(ref);
        final run = await second.runs.open(
          sessionId: ref.nativeId,
          runId: runId,
        );
        // The first session is gone; a new follower must find the run again.
        second.watch(ref, directory: harness.project.path);
        await waitFor(() => second.catalog(ref) != null);
        await waitForStore(
          second,
          ref,
          (s) => s.interactions.any((request) => request.id == id),
          reason: 'pending request reopened',
        );
        expect(second.request(ref, id), isNotNull);
        expect(
          journalLines(
            run,
          ).where((line) => line.contains('"subtype":"initialize"')).length,
          greaterThanOrEqualTo(2),
        );
        expect(
          (await second.answer(ref, id, ApprovalResponse('allow'))).state.known,
          ReceiptState.accepted,
        );
        await waitForStore(
          second,
          ref,
          (s) =>
              s.execution?.kind.known == ExecutionKind.idle &&
              s.interactions.isEmpty,
          reason: 'answered after reattach',
        );
      });

      test(
        'a writer killed mid-line writes nothing and the run lives',
        () async {
          final t = setup();
          final created = await t.sessions.create(
            project: projectRef(t.harness),
          );
          final ref = created.ref;
          await waitFor(() => t.sessions.catalog(ref) != null);
          final run = t.sessions.liveRun(ref)!;
          final shell = t.sessions.runs.shell;
          final beforeJournal = journalLines(run);
          final line = userLine(claudeUuid(), 'SCRIPT:text');
          final bytes = utf8.encode(line);
          final writer = await shell.start(claudeWriteScript, [
            run.runDir,
            '${bytes.length}',
            'line',
            '',
          ]);
          writer.stdin.add(bytes.sublist(0, 5));
          await Future<void>.delayed(const Duration(milliseconds: 120));
          writer.kill();
          await writer.stdin.close();
          await writer.exitCode.timeout(
            const Duration(seconds: 3),
            onTimeout: () => null,
          );
          await Future<void>.delayed(const Duration(milliseconds: 120));
          expect(journalLines(run), beforeJournal);
          expect((await run.state()).alive, isTrue);
          final receipt = await t.sessions.send(
            ref,
            const CommandId('after-kill'),
            text: 'SCRIPT:text',
          );
          expect(receipt.state.known, ReceiptState.accepted);
          await waitForStore(
            t.sessions,
            ref,
            (s) => s.timeline.whereType<AssistantText>().any(
              (item) => item.complete && item.text.contains('391'),
            ),
            reason: 'text after killed writer',
          );
        },
      );

      test('an uncertain send is resent once and runs once', () async {
        final harness = makeSessionsHarness(shell);
        final history = FakeClaudeHistory();
        final flaky = FlakyWriteShell(
          sessionsRuns(harness).shell,
          failFirstWrite: true,
          performWriteBeforeFailing: true,
        );
        final runs = ClaudeRuns(shell: flaky, stateRoot: harness.stateRoot);
        final sessions = makeSessions(harness, history, runs: runs);
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        final created = await sessions.create(project: projectRef(harness));
        final ref = created.ref;
        await waitFor(() => sessions.catalog(ref) != null);
        final cmd = const CommandId('uncertain-1');
        final receipt = await sessions.send(ref, cmd, text: 'SCRIPT:text');
        expect(receipt.state.known, ReceiptState.accepted);
        await waitForStore(
          sessions,
          ref,
          (s) =>
              s.timeline.whereType<AssistantText>().any(
                (item) => item.complete && item.text.contains('391'),
              ) &&
              s.execution?.kind.known == ExecutionKind.idle,
          reason: 'uncertain send completed',
        );
        await Future<void>.delayed(const Duration(milliseconds: 120));
        final state = sessions.store.peek(ref)!;
        expect(
          state.timeline.whereType<AssistantText>().where(
            (item) => item.complete && item.text.contains('391'),
          ),
          hasLength(1),
        );
        final run = sessions.liveRun(ref)!;
        final journal = journalLines(run);
        final uuid = claudeMessageUuid(cmd);
        expect(
          journal.where((line) => line.contains('"uuid":"$uuid"')),
          hasLength(2),
        );
        final outLines = File('${run.runDir}/out.jsonl').readAsLinesSync();
        final started = outLines.where((line) {
          final frame = jsonDecode(line);
          return frame is Map &&
              frame['type'] == 'command_lifecycle' &&
              frame['state'] == 'started';
        }).length;
        expect(started, 1);
      });

      test('process death leaves the session idle and the next send resumes '
          'in a new run with a resync', () async {
        final t = setup();
        final created = await t.sessions.create(project: projectRef(t.harness));
        final ref = created.ref;
        await waitFor(() => t.sessions.catalog(ref) != null);
        await t.sessions.send(
          ref,
          const CommandId('first'),
          text: 'SCRIPT:text',
        );
        await waitForStore(
          t.sessions,
          ref,
          (s) =>
              s.execution?.kind.known == ExecutionKind.idle &&
              s.timeline.whereType<AssistantText>().any(
                (item) => item.complete && item.text.contains('391'),
              ),
          reason: 'first turn',
        );
        final oldRun = t.sessions.liveRun(ref)!;
        final oldPid = (await oldRun.state()).meta!.pid!;
        final stop = await t.sessions.stopRun(
          ref,
          const CommandId('stop-first'),
        );
        expect(stop.state.known, ReceiptState.accepted);
        await waitFor(() => t.sessions.liveRun(ref) == null);
        expect(t.sessions.phase(ref), ClaudeWatchPhase.live);
        expect(
          t.sessions.store.peek(ref)!.execution?.kind.known,
          ExecutionKind.idle,
        );
        final historyCalls = t.history.newestCalls.length;
        final second = await t.sessions.send(
          ref,
          const CommandId('second'),
          text: 'SCRIPT:text',
        );
        expect(second.state.known, ReceiptState.accepted);
        await waitFor(() => t.sessions.liveRun(ref) != null);
        final newRun = t.sessions.liveRun(ref)!;
        expect(newRun.runId, isNot(oldRun.runId));
        expect(t.history.newestCalls.length, greaterThan(historyCalls));
        await waitForStore(
          t.sessions,
          ref,
          (s) =>
              s.execution?.kind.known == ExecutionKind.idle &&
              s.timeline.whereType<AssistantText>().any(
                (item) => item.complete && item.text.contains('391'),
              ),
          reason: 'second turn',
        );
        final newPid = (await newRun.state()).meta!.pid!;
        expect(newPid, isNot(oldPid));
        final cmdline = File('/proc/$newPid/cmdline').readAsStringSync();
        expect(cmdline, contains('--resume'));
        expect(cmdline, contains(ref.nativeId));
        expect((await oldRun.state()).alive, isFalse);
      });

      test(
        'a truncated out.jsonl triggers a resync with a fresh initialize',
        () async {
          // The run check is what sees the log shrink.
          final t = setup(startTimers: true);
          final created = await t.sessions.create(
            project: projectRef(t.harness),
          );
          final ref = created.ref;
          await waitFor(() => t.sessions.catalog(ref) != null);
          await t.sessions.send(
            ref,
            const CommandId('first'),
            text: 'SCRIPT:text',
          );
          await waitForStore(
            t.sessions,
            ref,
            (s) =>
                s.execution?.kind.known == ExecutionKind.idle &&
                s.timeline.whereType<AssistantText>().any(
                  (item) => item.complete && item.text.contains('391'),
                ),
            reason: 'first turn',
          );
          final run = t.sessions.liveRun(ref)!;
          final initializes = journalLines(
            run,
          ).where((line) => line.contains('"subtype":"initialize"')).length;
          File('${run.runDir}/out.jsonl').writeAsStringSync('{"short":true}\n');
          await waitFor(
            () =>
                journalLines(run)
                    .where((line) => line.contains('"subtype":"initialize"'))
                    .length >
                initializes,
            timeout: const Duration(seconds: 8),
            reason: 'fresh initialize after truncation',
          );
          await waitFor(() => t.sessions.catalog(ref) != null);
          expect((await run.state()).alive, isTrue);
        },
      );
    });
  }

  test('no selected model needs an identifiable default to offer Auto', () {
    final catalog = ClaudeInitialize.fromCatalog({
      'models': [
        {'value': 'sonnet', 'supportsAutoMode': true},
        {'value': 'haiku', 'supportsAutoMode': false},
      ],
    });
    expect(claudeModelSupportsAuto(const Selection(), catalog), isFalse);
    expect(claudeDefaultPermissionMode(const Selection(), catalog), 'default');
    expect(
      claudeModelSupportsAuto(const Selection(modelId: 'sonnet'), catalog),
      isTrue,
    );
    final withDefault = ClaudeInitialize.fromCatalog({
      'models': [
        {'value': 'sonnet', 'supportsAutoMode': true},
        {'value': 'default', 'supportsAutoMode': true},
      ],
    });
    expect(claudeModelSupportsAuto(const Selection(), withDefault), isTrue);
    expect(claudeDefaultPermissionMode(const Selection(), withDefault), 'auto');
  });

  test('catalog persistence keeps only model picker fields', () {
    final catalog = ClaudeInitialize.fromCatalog({
      'models': [
        {
          'value': 'default',
          'displayName': 'Default',
          'description': 'free-form model text',
          'supportsEffort': true,
          'supportedEffortLevels': ['high', 'max'],
          'supportsAutoMode': true,
          'supportsFastMode': true,
        },
      ],
      'commands': [
        {'name': 'goal', 'description': 'goal text', 'argumentHint': '<x>'},
      ],
      'agents': [
        {'name': 'helper', 'description': 'agent text'},
      ],
      'skills': [
        {'name': 'skill', 'description': 'skill text'},
      ],
    })!;
    final saved = catalog.toCatalog();
    expect(saved.keys, ['models']);
    final models = saved['models']! as List;
    final model = models.single as Map;
    expect(
      model.keys,
      unorderedEquals([
        'value',
        'displayName',
        'supportsEffort',
        'supportedEffortLevels',
        'supportsAutoMode',
      ]),
    );
    final text = jsonEncode(saved);
    expect(text, isNot(contains('commands')));
    expect(text, isNot(contains('agents')));
    expect(text, isNot(contains('skills')));
    expect(text, isNot(contains('description')));
    expect(text, isNot(contains('argumentHint')));
    final restored = ClaudeInitialize.fromCatalog(saved)!;
    expect(restored.models.single.value, 'default');
    expect(restored.models.single.supportsAutoMode, isTrue);
    expect(restored.commands, isEmpty);
    expect(restored.agents, isEmpty);
    expect(restored.skills, isEmpty);
  });
}
