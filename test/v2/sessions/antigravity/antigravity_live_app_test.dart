@Timeout(Duration(minutes: 4))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk/features/hosts/endpoint_health_controller.dart';
import 'package:codewalk/features/sessions/composer_goal.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_catalog_source.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_live_directory.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_live_handle.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_servers.dart';
import 'package:codewalk/platform/storage/attachment_blob_store.dart';
import 'package:codewalk/shared/sessions/command_ids.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/prompt_outbox.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_goal.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_project_changes.dart';
import 'package:codewalk/shared/sessions/session_turn_actions.dart';
import 'package:codewalk/shared/sessions/session_unrestricted.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

import '../fakes.dart' show CatalogRig;
import 'antigravity_rig.dart';

Future<bool> _goalAvailable(
  SessionLiveDirectory directory,
  SessionLiveHandle handle,
) async {
  final rig = CatalogRig();
  addTearDown(rig.dispose);
  await rig.repository.saveCredential(
    antigravityProfile,
    antigravityCredential,
  );
  await rig.hosts.load();
  final live = SessionLiveController(
    hosts: rig.hosts,
    profile: antigravityProfile,
    summary: SessionSummary(info: handle.current.state!.info!),
    directory: directory,
  );
  final goal = ComposerGoal(live: () => live, seen: () => null);
  try {
    await live.start();
    await until(() => live.phase == SessionLivePhase.live);
    return goal.available;
  } finally {
    goal.dispose();
    live.dispose();
  }
}

void main() {
  test('Auto-approve starts agy without permission requests (#745)', () async {
    final harness = AgyHarness(extra: {'FAKE_AGY_VERSION': '1.6.4'});
    addTearDown(harness.dispose);
    final mode = AgyFixedMode(PermissionMode.allowAll);
    final servers = serversFor(harness);
    final directory = directoryOf(
      servers: servers,
      mode: mode,
      payloads: AgyMemoryStore(),
    );
    addTearDown(directory.close);
    harness.writeSession(id: 'one', cwd: harness.project);
    final catalog = AntigravityCatalogSource(
      antigravityProfile,
      antigravityCredential,
      servers: servers,
    );
    addTearDown(catalog.close);
    await catalog
        .list(
          SessionQuery(
            project: ProjectRef(antigravityTestHarness.host, harness.project),
          ),
        )
        .result;
    final handle =
        await directory.open(
              profile: antigravityProfile,
              credential: antigravityCredential,
              session: antigravityTestRef('one'),
            )
            as AntigravityLiveHandle;
    addTearDown(handle.close);
    await until(
      () => handle.current.phase == SessionLivePhase.live,
      'conversation read',
    );
    Future<OutboxSubmission> send(String text) => handle.outbox!.submit(
      session: handle.session,
      commandId: mintCommandId(),
      draft: PromptDraft(text: text),
      delivery: Delivery.immediate,
    );
    Future<bool> skips() async {
      final status = await harness.shell.run(antigravityStatusScript, const []);
      final run = const LineSplitter()
          .convert(status.stdoutText)
          .map((line) => jsonDecode(line) as Map<String, Object?>)
          .singleWhere((run) => run['alive'] == true);
      return run['skips'] == true;
    }

    // An existing conversation, from the first message sent here.
    await send('slow');
    expect(await skips(), isTrue);
    expect(handle.accessNotice, SessionAccessNotice.none);

    mode.mode = PermissionMode.ask;
    expect(handle.accessNotice, SessionAccessNotice.nextMessage);
    final refused = await send('hello');
    expect(refused.entry?.state, SubmissionKind.rejected);
    expect(refused.entry?.reason, 'permissionsUnsettled');

    await handle.stop(id: mintCommandId());
    await until(() => !handle.canStop, 'stopped');
    // Until the stopped run settled, a message is refused rather than given to
    // a run that skips the requests.
    var sent = await send('hello');
    for (
      var i = 0;
      i < 50 && sent.entry?.state == SubmissionKind.rejected;
      i++
    ) {
      expect(sent.entry?.reason, 'permissionsUnsettled');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      sent = await send('hello');
    }
    expect(await skips(), isFalse);
    expect(handle.accessNotice, SessionAccessNotice.none);
  });

  test('two watches return live when reconnects overlap', () async {
    final harness = AgyHarness();
    addTearDown(harness.dispose);
    final loadStarted = Completer<void>();
    final finishSlowLoad = Completer<void>();
    const fast = 'fast';
    const slow = 'slow';
    final first = harness.connect();
    final second = harness.connect()
      ..beforeRun = (_, stdin) async {
        if (stdin == null) return;
        final request = utf8.decode(stdin);
        if (request.contains('"method":"session/load"') &&
            request.contains('"sessionId":"$slow"') &&
            !loadStarted.isCompleted) {
          loadStarted.complete();
          await finishSlowLoad.future;
        }
      };
    final third = harness.connect();
    final connections = [first, second, third].iterator;
    final servers = AntigravityServers(
      linger: Duration.zero,
      backoff: const [0],
      connect: (_, _) async {
        if (!connections.moveNext()) throw StateError('Unexpected reconnect');
        return connections.current;
      },
    );
    final lease = servers.acquire(antigravityProfile, antigravityCredential);
    addTearDown(lease.release);
    final catalog = AntigravityCatalogSource(
      antigravityProfile,
      antigravityCredential,
      servers: servers,
    );
    addTearDown(catalog.close);
    for (final id in [fast, slow]) {
      harness.writeSession(id: id, cwd: harness.project);
    }
    final project = ProjectRef(antigravityTestHarness.host, harness.project);
    await catalog.list(SessionQuery(project: project)).result;
    final directory = AntigravityLiveDirectory(servers: servers);
    addTearDown(directory.close);
    addTearDown(() {
      if (!finishSlowLoad.isCompleted) finishSlowLoad.complete();
    });
    final phases = <String, List<SessionLivePhase>>{};
    for (final id in [fast, slow]) {
      final handle = await directory.open(
        profile: antigravityProfile,
        credential: antigravityCredential,
        session: antigravityTestRef(id),
      );
      addTearDown(handle.close);
      final observed = phases[id] = [];
      final subscription = handle.updates.listen((view) {
        if (observed.lastOrNull != view.phase) observed.add(view.phase);
      });
      addTearDown(subscription.cancel);
    }
    SessionLivePhase? phaseOf(String id) => phases[id]!.lastOrNull;
    bool bothLive() =>
        phaseOf(fast) == SessionLivePhase.live &&
        phaseOf(slow) == SessionLivePhase.live;
    await until(bothLive, 'both initial views');

    first.drop();
    await loadStarted.future.timeout(const Duration(seconds: 10));
    await until(
      () =>
          phases[fast]!
              .where((phase) => phase == SessionLivePhase.live)
              .length ==
          2,
      'first watch reattached while the second load was blocked',
    );
    second.drop();
    await until(
      () =>
          identical(lease.server.connection, third) &&
          phaseOf(fast) == SessionLivePhase.reconnecting,
      'latest reconnect while the previous wake was still running',
    );
    finishSlowLoad.complete();
    await until(
      bothLive,
      'both views published live after the latest reconnect',
    );
  });

  test('an Antigravity send during resume grace waits and goes out', () async {
    final harness = AgyHarness();
    addTearDown(harness.dispose);
    final first = harness.connect();
    final reconnect = Completer<AntigravityTestConnection>();
    addTearDown(() {
      if (!reconnect.isCompleted) reconnect.complete(harness.connect());
    });
    var dialed = false;
    final servers = serversFor(
      harness,
      connect: (_, _) async {
        if (dialed) return reconnect.future;
        dialed = true;
        return first;
      },
    );
    final directory = directoryOf(
      servers: servers,
      mode: AgyFixedMode(PermissionMode.ask),
      payloads: AgyMemoryStore(),
    );
    addTearDown(directory.close);
    final project = ProjectRef(antigravityTestHarness.host, harness.project);
    final created = await directory
        .creationFor(antigravityProfile, antigravityCredential)
        .create(directory: project.canonicalDirectory);
    expect(created.outcome, SessionActionOutcome.accepted);

    final rig = CatalogRig();
    addTearDown(rig.dispose);
    await rig.repository.saveCredential(
      antigravityProfile,
      antigravityCredential,
    );
    await rig.hosts.load();
    final clock = DateTime.utc(2026, 12, 21);
    final health = EndpointHealthController(hosts: rig.hosts, now: () => clock);
    addTearDown(health.dispose);
    health.start(foreground: true);
    final live = SessionLiveController(
      hosts: rig.hosts,
      health: health,
      profile: antigravityProfile,
      summary: SessionSummary(
        info: SessionInfo(
          ref: created.session!,
          title: 'Resume',
          project: project,
          ownership: const OwnershipInfo.unknown(reason: 'not observed'),
        ),
      ),
      directory: directory,
      now: () => clock,
    );
    addTearDown(live.dispose);
    await live.start();
    await until(
      () => live.phase == SessionLivePhase.live && live.turn.port != null,
    );
    expect(live.turn.port!.state.revert?.kind.known, RevertKind.none);
    expect(live.turn.port!.state.redoSupported, isFalse);

    health.setForeground(false);
    first.drop();
    await until(
      () =>
          live.view?.phase == SessionLivePhase.reconnecting &&
          live.view?.failure == null,
    );
    directory.wake(resumed: true);
    health.setForeground(true);
    await until(() => live.resumeGrace);
    expect(live.turn.port, isNotNull);
    expect(live.composer.canSend, isTrue);
    final phases = <SessionLivePhase>[];
    void observePhase() {
      if (phases.lastOrNull != live.phase) phases.add(live.phase);
    }

    observePhase();
    live.addListener(observePhase);
    final sending = live.composer.send('send after reconnect');
    expect(live.composer.sending, isTrue);
    expect(live.state?.timeline.whereType<UserInput>(), isEmpty);

    reconnect.complete(harness.connect());
    expect(
      await sending,
      isTrue,
      reason: 'Reconnect phases: $phases, send notice: ${live.composer.notice}',
    );
    live.removeListener(observePhase);
    expect(phases, [
      SessionLivePhase.reconnecting,
      SessionLivePhase.hydrating,
      SessionLivePhase.live,
    ]);
    await until(
      () =>
          live.state?.timeline.whereType<UserInput>().any(
            (input) => input.text == 'send after reconnect',
          ) ==
          true,
    );
  });

  test('idle opened session offers commands and reapplies its model', () async {
    final harness = AgyHarness(
      extra: {
        'FAKE_AGY_COMMANDS': 'compact,goal',
        'FAKE_AGY_PARTIAL_RESUME': '1',
      },
    );
    addTearDown(harness.dispose);
    harness.writeSession(id: 'external', cwd: harness.project);
    final servers = serversFor(harness);
    final catalog = AntigravityCatalogSource(
      antigravityProfile,
      antigravityCredential,
      servers: servers,
    );
    addTearDown(catalog.close);
    final rows = await catalog
        .list(
          SessionQuery(
            project: ProjectRef(antigravityTestHarness.host, harness.project),
          ),
        )
        .result;
    final directory = directoryOf(
      servers: servers,
      mode: AgyFixedMode(PermissionMode.ask),
      payloads: AgyMemoryStore(),
    );
    addTearDown(directory.close);
    final handle = await directory.open(
      profile: antigravityProfile,
      credential: antigravityCredential,
      session: rows.items.single.info.ref,
    );
    addTearDown(handle.close);
    await until(() => handle.current.phase == SessionLivePhase.live);
    expect(handle.selectionState.models.map((model) => model.id), [
      'gemini-4-neon',
      'claude-sonnet-5-5',
    ]);
    await handle.selectModel(
      modelId: 'claude-sonnet-5-5',
      providerId: 'antigravity',
      variant: 'high',
      id: mintCommandId(),
    );
    expect(handle.selectionState.selection?.modelId, 'claude-sonnet-5-5');
    final status = await harness.shell.run(antigravityStatusScript, const []);
    expect(status.stdoutText, isEmpty);

    final turns = handle.turnActions!;
    expect(turns.unavailable(SessionTurnAction.compact), isNull);
    for (final action in SessionTurnAction.values.where(
      (action) => action != SessionTurnAction.compact,
    )) {
      expect(turns.unavailable(action), SessionTurnUnavailable.noRevert);
    }
    final compacting = handle.updates.firstWhere((_) => turns.state.compacting);
    final compact = turns.compact(id: mintCommandId());
    expect(
      (await turns.compact(id: mintCommandId())).unavailable,
      SessionTurnUnavailable.pending,
    );
    expect((await compact).applied, isTrue);
    await compacting;
    await until(() => !turns.state.compacting);
    expect(turns.unavailable(SessionTurnAction.compact), isNull);
    expect(handle.selectionState.selection?.modelId, 'claude-sonnet-5-5');
    expect(handle.selectionState.models, hasLength(2));
    final recorded =
        jsonDecode(
              File(
                '${harness.fakeState}/sessions/external.json',
              ).readAsStringSync(),
            )
            as Map<String, Object?>;
    expect(recorded['config'], containsPair('model', 'claude-sonnet-5-5'));

    final goal = (handle as SessionGoalSource).goals!;
    expect(await _goalAvailable(directory, handle), isTrue);
    expect(goal.capabilities.keys, {
      GoalCapabilities.start,
      GoalCapabilities.startAgain,
    });
    expect(
      await goal.act(SessionGoalAction.pause),
      SessionGoalOutcome.unavailable,
    );
    expect(
      await goal.act(SessionGoalAction.start, objective: ' /compact '),
      SessionGoalOutcome.rejected,
    );
    expect(
      await goal.act(SessionGoalAction.start, objective: '  Write the guide  '),
      SessionGoalOutcome.done,
    );
    await until(
      () =>
          handle.current.state?.timeline.whereType<UserInput>().last.text ==
          '/goal Write the guide',
    );
    expect(handle.current.state?.goal, isNull);
  });

  test('cold New Chat reads models before creating or sending', () async {
    final harness = AgyHarness(extra: {'FAKE_AGY_COMMANDS': ''});
    addTearDown(harness.dispose);
    final servers = serversFor(harness);
    final catalog = AntigravityCatalogSource(
      antigravityProfile,
      antigravityCredential,
      servers: servers,
    );
    addTearDown(catalog.close);
    final defaults = await catalog.draftDefaults(directory: harness.project);
    final model = defaults.models.singleWhere(
      (model) => model.id.startsWith('claude-sonnet'),
    );
    expect(model.variants, contains('high'));
    expect(defaults.selection?.modelId, isNull);
    expect(Directory('${harness.fakeState}/sessions').existsSync(), isFalse);

    final directory = directoryOf(
      servers: servers,
      mode: AgyFixedMode(PermissionMode.ask),
      payloads: AgyMemoryStore(),
    );
    addTearDown(directory.close);
    final created = await directory
        .creationFor(antigravityProfile, antigravityCredential)
        .create(
          directory: harness.project,
          initialSelection: Selection(
            modelId: model.id,
            modelProviderId: model.providerId,
            modelVariant: 'high',
          ),
        );
    expect(created.outcome, SessionActionOutcome.accepted);
    final handle = await directory.open(
      profile: antigravityProfile,
      credential: antigravityCredential,
      session: created.session!,
    );
    addTearDown(handle.close);
    await until(() => handle.current.phase == SessionLivePhase.live);
    expect(handle.current.state?.timeline, isEmpty);
    expect(handle.selectionState.models, hasLength(2));
    expect(handle.selectionState.selection?.modelId, model.id);
    expect(handle.selectionState.selection?.modelVariant, 'high');
    expect(handle.turnActions, isNull);
    expect((handle as SessionGoalSource).goals, isNull);
    expect(await _goalAvailable(directory, handle), isFalse);
  });

  test(
    'create, stream, approve, allow all, form, stop, steer and selection',
    () async {
      final harness = AgyHarness();
      addTearDown(harness.dispose);
      final servers = serversFor(harness);
      final mode = AgyFixedMode(PermissionMode.ask);
      final payloads = AgyMemoryStore();
      final blobs = MemoryAttachmentBlobStore();
      final directory = directoryOf(
        servers: servers,
        mode: mode,
        payloads: payloads,
        blobs: blobs,
      );
      addTearDown(directory.close);

      final created = await directory
          .creationFor(antigravityProfile, antigravityCredential)
          .create(
            directory: harness.project,
            title: 'Scenario',
            initialSelection: const Selection(
              modelId: 'gemini-4-neon',
              effort: 'low',
              modeId: 'plan',
            ),
          );
      expect(created.outcome, SessionActionOutcome.accepted);
      final ref = created.session!;
      final handle =
          await directory.open(
                profile: antigravityProfile,
                credential: antigravityCredential,
                session: ref,
              )
              as AntigravityLiveHandle;
      addTearDown(handle.close);
      await until(
        () => handle.current.phase == SessionLivePhase.live,
        'live view',
      );
      expect(handle.current.state?.timeline, isEmpty);
      expect(handle, isNot(isA<SessionProjectChangesSource>()));

      // Selection: modes only, no agents, no auto, usage has tokens/context.
      final selection = handle.selectionState;
      expect(selection.agentsSupported, isFalse);
      expect(selection.modes.map((m) => m.id), [
        'default',
        'accept-edits',
        'plan',
      ]);
      expect(selection.models.map((m) => m.id), contains('gemini-4-neon'));
      expect(selection.selection?.modeId, 'plan');
      expect(selection.selection?.modelVariant, 'low');
      expect(handle.planCapabilities, isEmpty);
      expect(handle.goals, isNull);
      expect(
        handle.turnActions!.unavailable(SessionTurnAction.compact),
        isNull,
      );
      expect(handle.workStop, isNull);
      expect(handle.usageCapabilities.keys, {
        UsageCapabilities.tokens,
        UsageCapabilities.context,
      });
      expect(
        handle.usageCapabilities.containsKey(UsageCapabilities.cost),
        isFalse,
      );

      final outbox = handle.outbox!;
      Future<OutboxSubmission> send(String text) => outbox.submit(
        session: ref,
        commandId: mintCommandId(),
        draft: PromptDraft(text: text),
        delivery: Delivery.steer,
      );
      Future<void> waitAssistant(String needle) => until(
        () =>
            handle.current.state?.timeline.whereType<AssistantText>().any(
              (i) => i.complete && i.text.contains(needle),
            ) ??
            false,
        'assistant "$needle"',
      );
      Future<void> waitText(String needle) => until(
        () =>
            handle.current.state?.timeline.whereType<AssistantText>().any(
              (i) => i.text.contains(needle),
            ) ??
            false,
        'streamed "$needle"',
      );
      Future<InteractionRequest> waitInteraction(
        bool Function(InteractionRequest) test,
        String what,
      ) async {
        InteractionRequest? found;
        await until(() {
          for (final request
              in handle.current.state?.interactions ??
                  const <InteractionRequest>[]) {
            if (test(request)) {
              found = request;
              return true;
            }
          }
          return false;
        }, what);
        return found!;
      }

      Future<void> waitNoInteraction() => until(
        () => (handle.current.state?.interactions ?? const []).isEmpty,
        'no open interaction',
      );

      final hello = await send('hello');
      expect(hello.entry, isNotNull, reason: hello.refusal);
      await waitAssistant('hello');
      expect(hello.entry?.state, SubmissionKind.delivered);
      expect(
        handle.current.state!.timeline.whereType<UserInput>().single.text,
        'hello',
      );

      // Approval: allow once, answered by the user.
      await send('approval');
      final permission = await waitInteraction(
        (r) => r.kind.known == InteractionKind.permission,
        'permission request',
      );
      expect(
        permission.choices.map((c) => c.id),
        containsAll(['allow', 'deny']),
      );
      expect(
        permission.choices.every((c) => c.allows == (c.id == 'allow')),
        isTrue,
      );
      expect(permission.automaticChoice?.id, 'allow');
      await handle.reply(
        request: permission,
        response: ApprovalResponse('allow'),
        id: mintCommandId(),
      );
      await waitAssistant('approved');
      await waitNoInteraction();

      // Allow all answers the next allow_once request by itself, but never a
      // question.
      mode.mode = PermissionMode.allowAll;
      await send('approval');
      // Plan is only an instruction to agy, so there the user answers.
      await waitInteraction(
        (r) => r.kind.known == InteractionKind.permission,
        'request in Plan',
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(handle.current.state!.interactions, hasLength(1));
      await handle.selectAgent(agentId: 'default', id: mintCommandId());
      await until(
        () =>
            handle.current.state!.timeline
                .whereType<AssistantText>()
                .where((i) => i.text == 'approved')
                .length ==
            2,
        'auto approved request',
      );
      await waitNoInteraction();

      await send('question');
      final form = await waitInteraction(
        (r) => r.form != null,
        'question form',
      );
      expect(form.kind.known, InteractionKind.form);
      expect(form.form!.fields.map((f) => f.key), contains('q1'));
      await handle.replyForm(
        request: form,
        response: FormResponse(
          FormAnswers({'q1': const SingleSelectAnswer('red')}),
        ),
        id: mintCommandId(),
      );
      await waitAssistant('answered:red');
      await waitNoInteraction();

      // A dismissed form declines instead of cancelling.
      await send('question');
      final declined = await waitInteraction(
        (r) => r.form != null && r.id != form.id,
        'second question form',
      );
      await handle.dismissForm(request: declined, id: mintCommandId());
      await waitAssistant('declined');
      await waitNoInteraction();
      mode.mode = PermissionMode.ask;

      // Stop cancels the running turn.
      await send('slow');
      await waitText('working');
      await until(() => handle.canStop, 'can stop');
      await handle.stop(id: mintCommandId());
      await until(
        () =>
            handle.current.state?.execution?.kind.known == ExecutionKind.idle &&
            handle.current.state!.timeline.whereType<TurnOutcome>().isNotEmpty,
        'turn stopped',
      );
      expect(
        handle.current.state!.timeline.whereType<TurnOutcome>().last.kind.known,
        OutcomeKind.interrupted,
      );

      // Selection switches model, effort and mode through the facade.
      await handle.selectAgent(agentId: 'accept-edits', id: mintCommandId());
      await until(
        () => handle.selectionState.selection?.modeId == 'accept-edits',
        'mode changed',
      );
      await handle.selectModel(
        modelId: 'claude-sonnet-5-5',
        providerId: 'antigravity',
        variant: 'high',
        id: mintCommandId(),
      );
      await until(
        () =>
            handle.selectionState.selection?.modelId == 'claude-sonnet-5-5' &&
            handle.selectionState.selection?.modelVariant == 'high',
        'model changed',
      );
      await handle.selectAgent(agentId: 'auto', id: mintCommandId());
      expect(handle.selectionState.selection?.modeId, 'accept-edits');

      // Steering: a prompt sent while busy continues the turn.
      await send('slow');
      await waitText('working');
      final outcomesBefore = handle.current.state!.timeline
          .whereType<TurnOutcome>()
          .length;
      await send('hello');
      await until(
        () =>
            handle.current.state!.timeline.whereType<TurnOutcome>().length >
            outcomesBefore,
        'steered turn finished',
      );
      await waitAssistant('hello');
      expect(
        handle.current.state!.timeline.whereType<TurnOutcome>().last.kind.known,
        OutcomeKind.succeeded,
      );
    },
  );

  test('a held external session refuses writes until closed', () async {
    final harness = AgyHarness(extra: {'FAKE_AGY_COMMANDS': 'compact,goal'});
    addTearDown(harness.dispose);
    const id = 's-external-live';
    final pdir = Directory('${harness.home}/.gemini/antigravity-cli/presence')
      ..createSync(recursive: true);
    final lockPath = '${pdir.path}/$id.lock';
    File(lockPath).writeAsStringSync('');
    final holder = await Process.start('flock', [
      '-x',
      lockPath,
      'sh',
      '-c',
      'echo ready; read _',
    ]);
    addTearDown(holder.kill);
    await holder.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first;
    harness.writeSession(
      id: id,
      cwd: harness.project,
      title: 'External live',
      messages: [
        {'role': 'user', 'text': 'FIRST'},
        {'role': 'assistant', 'text': 'ANSWER'},
      ],
    );
    final servers = serversFor(harness);
    final catalog = AntigravityCatalogSource(
      antigravityProfile,
      antigravityCredential,
      servers: servers,
    );
    addTearDown(catalog.close);
    await catalog
        .list(
          SessionQuery(
            project: ProjectRef(antigravityTestHarness.host, harness.project),
          ),
        )
        .result;
    final directory = directoryOf(
      servers: servers,
      mode: AgyFixedMode(PermissionMode.ask),
      payloads: AgyMemoryStore(),
    );
    addTearDown(directory.close);
    final handle =
        await directory.open(
              profile: antigravityProfile,
              credential: antigravityCredential,
              session: antigravityTestRef(id),
            )
            as AntigravityLiveHandle;
    addTearDown(handle.close);
    await until(
      () => handle.current.phase == SessionLivePhase.live,
      'external history live',
    );
    expect(handle.outbox, isNull);
    expect(handle.supportsReplies, isFalse);
    expect(handle.canRun, isFalse);
    expect(handle.canStop, isFalse);
    expect(handle.supportsSelection, isFalse);
    final commands = await handle.composerCatalog!.readCommands(
      harness.project,
    );
    expect(
      commands.map((command) => command.id),
      containsAll(['compact', 'goal']),
    );
    expect(handle.turnActions, isNull);
    expect(await _goalAvailable(directory, handle), isFalse);
    expect(handle.current.state!.timeline, hasLength(2));
    expect(
      handle.current.state!.info?.ownership.kind,
      OwnershipKind.runningElsewhere,
    );
    holder.stdin.writeln();
    await holder.exitCode;
    handle.close();
    final reopened =
        await directory.open(
              profile: antigravityProfile,
              credential: antigravityCredential,
              session: antigravityTestRef(id),
            )
            as AntigravityLiveHandle;
    addTearDown(reopened.close);
    await until(
      () =>
          reopened.current.phase == SessionLivePhase.live &&
          reopened.outbox != null,
      'external session unlocked',
    );
    expect(reopened.canRun, isTrue);
    expect(reopened.supportsSelection, isTrue);
    expect(reopened.turnActions, isNotNull);
    expect(
      reopened.current.state!.info?.ownership.kind,
      OwnershipKind.savedHistory,
    );
  });

  test('creating refuses a missing project directory', () async {
    final harness = AgyHarness();
    addTearDown(harness.dispose);
    final servers = serversFor(harness);
    final directory = directoryOf(
      servers: servers,
      mode: AgyFixedMode(PermissionMode.ask),
      payloads: AgyMemoryStore(),
    );
    addTearDown(directory.close);
    final result = await directory
        .creationFor(antigravityProfile, antigravityCredential)
        .create(directory: '${harness.project}/missing-dir');
    expect(result.outcome, SessionActionOutcome.unavailable);
  });
}
