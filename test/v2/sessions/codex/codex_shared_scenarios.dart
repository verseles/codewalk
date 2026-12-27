import 'package:codewalk/platform/sessions/codex/codex_action_source.dart';
import 'package:codewalk/platform/sessions/codex/codex_catalog_source.dart';
import 'package:codewalk/platform/sessions/codex/codex_history_source.dart';
import 'package:codewalk/platform/sessions/codex/codex_live_directory.dart';
import 'package:codewalk/platform/sessions/codex/codex_live_handle.dart';
import 'package:codewalk/platform/sessions/codex/codex_servers.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/sessions/command_ids.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_goal.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_side_question.dart';
import 'package:codewalk/shared/sessions/session_stop.dart';
import 'package:codewalk/shared/sessions/session_unrestricted.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../packages/harness_codex/test/support/replay.dart'
    show rowText;
import '../../storage/storage_fakes.dart';
import 'codex_rig.dart';
import 'codex_target.dart';

typedef OutboxResult = ({CommandId id, SubmissionKind? state});

/// The app's own ports against one Codex app-server: the fake by default, the
/// installed one with `CODEX_LIVE=1`.
void defineSharedCodexScenarios({
  required String label,
  required Future<CodexUnderTest> Function() start,
}) {
  group(label, () {
    late CodexUnderTest codex;
    late CodexServers servers;
    late FixedMode mode;
    late CodexLiveDirectory directory;
    late CodexCatalogSource catalog;
    late CodexActionSource actions;

    setUpAll(() async => codex = await start());
    tearDownAll(() => codex.stop());

    setUp(() {
      servers = serversOf(codex);
      mode = FixedMode(PermissionMode.ask);
      directory = CodexLiveDirectory(
        servers: servers,
        permissionModes: mode,
        payloads: PreferencesPayloadStore(
          V2MetadataStore(backend: FakeMetadataBackend()),
        ),
        now: codex.now,
      );
      catalog = CodexCatalogSource(
        codexProfile,
        codexCredential,
        servers: servers,
      );
      actions = CodexActionSource(
        codexProfile,
        codexCredential,
        servers: servers,
      );
    });
    tearDown(() async {
      catalog.close();
      actions.close();
      await directory.close();
    });

    // A message can be in the conversation before its request is answered.
    final taken = anyOf(SubmissionKind.admitted, SubmissionKind.delivered);
    const timeout = Timeout(Duration(minutes: 3));

    Future<CodexLiveHandle> open(SessionRef ref) async =>
        await directory.open(
              profile: codexProfile,
              credential: codexCredential,
              session: ref,
            )
            as CodexLiveHandle;

    Future<CodexLiveHandle> create({
      String? title,
      Selection? selection,
    }) async {
      final made = await actions.create(
        directory: codex.project,
        title: title,
        initialSelection: selection,
      );
      expect(made.outcome, SessionActionOutcome.accepted);
      final handle = await open(made.session!);
      await until(() => handle.current.phase == SessionLivePhase.live, 'live');
      return handle;
    }

    List<String> rows(SessionLiveHandle handle) =>
        handle.current.state!.timeline.map(rowText).toList();

    Future<OutboxResult> send(
      SessionLiveHandle handle,
      String text, {
      Delivery delivery = Delivery.immediate,
    }) async {
      final id = mintCommandId();
      final sent = await handle.outbox!.submit(
        session: handle.session,
        commandId: id,
        draft: PromptDraft(text: text),
        delivery: delivery,
      );
      return (id: id, state: sent.entry?.state);
    }

    test('a new conversation opens empty, takes a prompt, and is in the '
        'list', () async {
      final handle = await create(
        title: 'Multiplying',
        selection: const Selection(
          modelId: 'gpt-6.2-sol',
          modelVariant: 'medium',
        ),
      );
      expect(rows(handle), isEmpty);
      await until(
        () => handle.selectionState.selection?.modelVariant == 'medium',
        'effort',
      );
      expect(handle.selectionState.selection!.modelId, 'gpt-6.2-sol');
      final sent = await send(handle, 'SCRIPT:text');
      expect(sent.state, taken);
      await until(() => rows(handle).length == 4, 'answer');
      expect(rows(handle).first, 'user: SCRIPT:text');
      final entry = (await handle.outbox!.entries(handle.session)).single;
      expect(entry.state, SubmissionKind.delivered);
      expect(
        handle.nativeMessageOf(handle.current.state!.timeline.first.id),
        entry.messageId,
      );
      final page = await catalog.list(SessionQuery()).result;
      final row = page.items.firstWhere((r) => r.info.ref == handle.session);
      expect(row.info.title, 'Multiplying');
      expect(row.view!.unread, isTrue);
      expect(await actions.markViewed(row), SessionActionOutcome.accepted);
      expect(
        (await catalog.read(handle.session).result).info.title,
        'Multiplying',
      );
      expect(
        (await catalog.list(SessionQuery(search: 'Multipl')).result).items.map(
          (r) => r.info.ref,
        ),
        contains(handle.session),
      );
      expect(
        (await catalog.projects().result).single.ref.canonicalDirectory,
        codex.project,
      );
      expect(
        (await catalog.listDirectory(codex.project).result).map(
          (e) => (e.ref.path, e.kind.known),
        ),
        contains(('a.txt', FileKind.file)),
      );
      final defaults = await catalog.draftDefaults(directory: codex.project);
      expect(defaults.models, isNotEmpty);
      expect(defaults.selection!.modelId, isNotNull);
      final history = CodexHistorySource(
        codexProfile,
        codexCredential,
        handle.session,
        servers: serversOf(codex),
      );
      addTearDown(history.close);
      expect(
        (await history.read().result).page.items.map(rowText),
        rows(handle),
      );
    }, timeout: timeout);

    test('steer, queue, take back and stop', () async {
      final handle = await create();
      await send(handle, 'SCRIPT:slow');
      // Once it answers: an earlier steer would join the first request.
      await until(() => rows(handle).length == 2, 'answering');
      expect(handle.canStop, isTrue);
      final steer = await send(handle, 'SCRIPT:text', delivery: Delivery.steer);
      expect(steer.state, taken);
      final first = await send(
        handle,
        'SCRIPT:text one',
        delivery: Delivery.queue,
      );
      final second = await send(
        handle,
        'SCRIPT:text two',
        delivery: Delivery.queue,
      );
      await until(() => handle.current.state!.pending.length == 2, 'queue');
      final outbox = handle.outbox!;
      final back = await outbox.cancel(
        handle.session,
        first.id,
        takeBack: true,
      );
      expect(back.entry!.state, SubmissionKind.cancelled);
      expect(back.entry!.takenBack, isTrue);
      final moved = await outbox.switchDelivery(
        handle.session,
        second.id,
        Delivery.steer,
      );
      expect(moved.entry!.state, taken);
      await until(() => handle.current.state!.pending.isEmpty, 'empty queue');
      await handle.stop(id: mintCommandId());
      await until(
        () =>
            handle.current.state!.execution?.kind.known == ExecutionKind.idle &&
            !handle.canStop,
        'stopped',
      );
      expect(handle.stopState.phase, SessionStopPhase.ready);
      expect(rows(handle).last, 'end: interrupted');
      expect(rows(handle), isNot(contains('user: SCRIPT:text one')));
    }, timeout: timeout);

    test('a lost answer is looked for, never sent again', () async {
      final handle = await create();
      await send(handle, 'SCRIPT:text');
      await until(() => rows(handle).length == 4, 'answer');
      final sending = send(handle, 'SCRIPT:text again');
      // The connection goes right after the request left.
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(const Duration(milliseconds: 1));
      codex.dropLastConnection();
      final sent = await sending;
      expect(sent.state, isNot(SubmissionKind.admitted));
      codex.advanceTime(const Duration(seconds: 3));
      final found = sent.state == SubmissionKind.uncertain
          ? (await handle.outbox!.reconcile(
              handle.session,
              sent.id,
            )).entry!.state
          : sent.state;
      expect(found, anyOf(SubmissionKind.delivered, SubmissionKind.rejected));
      await until(() => handle.current.phase == SessionLivePhase.live, 'back');
      await codex.pause(const Duration(seconds: 2));
      expect(
        rows(handle).where((row) => row == 'user: SCRIPT:text again').length,
        found == SubmissionKind.delivered ? 1 : 0,
      );
    }, timeout: timeout);

    test('Ask waits for the user; Allow all answers once each time', () async {
      final handle = await create();
      await send(handle, codex.escalated('echo one'));
      List<InteractionRequest> open() => handle.current.state!.interactions;
      await until(() => open().isNotEmpty, 'asked');
      await codex.pause(const Duration(milliseconds: 500));
      expect(open(), hasLength(1));
      await handle.reply(
        request: open().single,
        response: ApprovalResponse('cancel'),
        id: mintCommandId(),
      );
      await until(() => open().isEmpty && !handle.canStop, 'refused');
      expect(rows(handle).last, 'end: interrupted');
      mode.mode = PermissionMode.allowAll;
      for (final word in ['two', 'three']) {
        await send(handle, codex.escalated('echo $word'));
        await until(
          () =>
              rows(handle).any((row) => row.endsWith(word)) && !handle.canStop,
          'allowed $word',
        );
      }
      expect(rows(handle).last, 'end: succeeded');
    }, timeout: timeout);

    test('goal and side question', () async {
      final handle = await create();
      await send(handle, 'SCRIPT:text');
      await until(() => rows(handle).length == 4, 'answer');
      final goals = handle.goals!;
      await until(() => goals.canAct, 'goals');
      expect(
        await goals.act(SessionGoalAction.start, objective: 'SCRIPT:slow'),
        SessionGoalOutcome.done,
      );
      await until(() => handle.canStop, 'pursued');
      expect(handle.current.state!.goal!.goal!.isActive, isTrue);
      final side = await handle.sideQuestions!.ask('SCRIPT:text');
      expect(side.outcome, SessionSideQuestionOutcome.answered);
      expect(side.text, contains('391'));
      expect(await goals.act(SessionGoalAction.pause), SessionGoalOutcome.done);
      await until(() => !handle.canStop, 'at rest');
      await codex.pause(const Duration(seconds: 1));
      expect(handle.canStop, isFalse);
      expect(handle.current.state!.goal!.goal!.status.known, GoalStatus.paused);
      // Stop says the same as pause.
      expect(
        await goals.act(SessionGoalAction.resume),
        SessionGoalOutcome.done,
      );
      await until(() => handle.canStop, 'resumed');
      await handle.stop(id: mintCommandId());
      await until(() => !handle.canStop, 'stopped');
      expect(handle.current.state!.goal!.goal!.status.known, GoalStatus.paused);
      expect(await goals.act(SessionGoalAction.clear), SessionGoalOutcome.done);
      expect(handle.current.state!.goal, const GoalObservation(null));
    }, timeout: timeout);

    test('model and effort change at once, for every screen', () async {
      final handle = await create();
      await until(() => handle.selectionState.models.isNotEmpty, 'models');
      await handle.selectModel(
        modelId: 'gpt-6.2-astra',
        providerId: 'openai',
        variant: 'high',
        id: mintCommandId(),
      );
      await until(
        () => handle.selectionState.selection?.modelId == 'gpt-6.2-astra',
        'model',
      );
      expect(handle.selectionState.selection!.modelVariant, 'high');
      expect(handle.canChangeSelection, isTrue);
      expect(handle.selectionState.stances.map((mode) => mode.label), [
        'Build',
        'Plan',
      ]);
      expect(handle.selectionState.agents, isEmpty);
      for (final mode in ['plan', 'default']) {
        await handle.selectAgent(agentId: mode, id: mintCommandId());
        await until(() => handle.selectionState.stance == mode, mode);
        expect(handle.selectionState.selection!.modelId, 'gpt-6.2-astra');
        expect(handle.selectionState.selection!.modelVariant, 'high');
      }
    }, timeout: timeout);

    test('a conversation can start in Plan', () async {
      final handle = await create(
        selection: const Selection(modelId: 'gpt-6-luna', modeId: 'plan'),
      );
      await until(() => handle.selectionState.stance == 'plan', 'plan');
      await send(handle, 'SCRIPT:ask');
      await until(
        () => handle.current.state!.interactions.isNotEmpty,
        'question',
      );
      final question = handle.current.state!.interactions.single;
      await handle.replyForm(
        request: question,
        response: FormResponse(
          FormAnswers({'q1': const SingleSelectAnswer('Blue')}),
        ),
        id: mintCommandId(),
      );
      await until(
        () =>
            handle.current.state!.interactions.isEmpty &&
            rows(handle).last == 'end: succeeded',
        'answered',
      );
    }, timeout: timeout);

    test(
      'Auto-approve gives the thread full access and takes it back',
      () async {
        final handle = await create();
        final lease = servers.acquire(codexProfile, codexCredential);
        addTearDown(lease.release);
        Object? policy() => lease.server.sessions.accessSettings(
          handle.session,
        )?['approvalPolicy'];
        expect(policy(), isNot('never'));
        mode.mode = PermissionMode.allowAll;
        await until(() => policy() == 'never', 'on');
        mode.mode = PermissionMode.ask;
        await until(() => policy() != 'never', 'off');
        expect(handle.accessNotice, SessionAccessNotice.none);
      },
      timeout: timeout,
    );

    test('rename, fork, delete, and a conversation that is gone', () async {
      final handle = await create();
      await send(handle, 'SCRIPT:text');
      await until(() => rows(handle).length == 4, 'one');
      await send(handle, 'SCRIPT:text two');
      await until(() => rows(handle).length == 8, 'two');
      final row = await catalog.read(handle.session).result;
      expect(await actions.rename(row, 'Named'), SessionActionOutcome.accepted);
      await until(
        () => handle.current.state!.info!.title == 'Named',
        'renamed on screen',
      );
      final cut = handle.current.state!.timeline.whereType<UserInput>().last.id;
      final fork = await actions.fork(row, before: cut);
      final copy = await open(fork.session!);
      await until(() => copy.current.phase == SessionLivePhase.live, 'fork');
      expect(rows(copy), hasLength(4));
      // Codex keeps a conversation while a copy of it needs its history.
      expect(await actions.delete(row), SessionActionOutcome.rejected);
      final copied = await catalog.read(copy.session).result;
      expect(copied.info.lineage.fork!.source, handle.session);
      expect(await actions.delete(copied), SessionActionOutcome.accepted);
      expect(await actions.delete(row), SessionActionOutcome.accepted);
      await until(
        () => handle.current.phase == SessionLivePhase.evicted,
        'deleted',
      );
    }, timeout: timeout);
  });
}
