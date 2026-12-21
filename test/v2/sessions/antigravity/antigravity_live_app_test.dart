@Timeout(Duration(minutes: 4))
library;

import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/sessions/antigravity/antigravity_catalog_source.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_live_handle.dart';
import 'package:codewalk/platform/storage/attachment_blob_store.dart';
import 'package:codewalk/shared/sessions/command_ids.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/prompt_outbox.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'antigravity_rig.dart';

void main() {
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
      expect(handle.turnActions, isNull);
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
    final harness = AgyHarness();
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
    expect(handle.composerCatalog, isNotNull);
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
