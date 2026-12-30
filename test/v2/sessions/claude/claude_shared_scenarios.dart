import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/sessions/claude/claude_live_directory.dart';
import 'package:codewalk/platform/sessions/claude/claude_live_handle.dart';
import 'package:codewalk/platform/sessions/claude/claude_servers.dart';
import 'package:codewalk/platform/storage/attachment_blob_store.dart';
import 'package:codewalk/shared/sessions/command_ids.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/prompt_outbox.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_stop.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'claude_rig.dart';
import 'claude_target.dart';

typedef ClaudeHarness = ({
  ClaudeUnderTest target,
  ClaudeServers servers,
  ClaudeFixedMode mode,
  ClaudeMemoryStore payloads,
  MemoryAttachmentBlobStore blobs,
  ClaudeLiveDirectory directory,
});

final _onePixelPng = base64.decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aJ1sAAAAASUVORK5CYII=',
);

/// Runs the scenarios that must behave the same against the fake CLI and
/// the installed one (`CLAUDE_LIVE=1`).
void defineSharedClaudeScenarios({
  required String label,
  required Future<ClaudeUnderTest> Function() start,
}) {
  group(label, () {
    late ClaudeUnderTest target;

    setUpAll(() async => target = await start());
    tearDownAll(() => target.stop());

    setUp(() {
      if (target.isFake) {
        target.setSignedIn(true);
        target.setAgents(const []);
      }
    });

    tearDown(() async {
      for (final pid in target.runPids) {
        try {
          Process.killPid(pid, ProcessSignal.sigkill);
        } on Object {
          // Already gone.
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });

    Future<ClaudeHarness> openHarness({
      ClaudeMemoryStore? store,
      ClaudeServers? servers,
    }) async {
      final activeServers = servers ?? serversOf(target);
      final mode = ClaudeFixedMode(PermissionMode.ask);
      final payloads = store ?? ClaudeMemoryStore();
      final blobs = MemoryAttachmentBlobStore();
      final directory = directoryOf(
        target: target,
        servers: activeServers,
        mode: mode,
        payloads: payloads,
        blobs: blobs,
      );
      addTearDown(directory.close);
      return (
        target: target,
        servers: activeServers,
        mode: mode,
        payloads: payloads,
        blobs: blobs,
        directory: directory,
      );
    }

    SessionCreationPort creation(ClaudeHarness h) =>
        h.directory.creationFor(claudeProfile, claudeCredential);

    Future<ClaudeLiveHandle> open(ClaudeHarness h, SessionRef ref) async {
      final handle =
          await h.directory.open(
                profile: claudeProfile,
                credential: claudeCredential,
                session: ref,
              )
              as ClaudeLiveHandle;
      addTearDown(handle.close);
      await until(
        () => handle.current.phase == SessionLivePhase.live,
        'live view',
      );
      return handle;
    }

    Future<(SessionRef, ClaudeLiveHandle)> create(
      ClaudeHarness h, {
      String? directory,
      Selection? selection,
    }) async {
      final created = await creation(h).create(
        directory: directory ?? target.project,
        title: 'Scenario',
        initialSelection: selection,
      );
      expect(created.outcome, SessionActionOutcome.accepted);
      final ref = created.session!;
      return (ref, await open(h, ref));
    }

    Future<OutboxSubmission> send(
      ClaudeHarness h,
      ClaudeLiveHandle handle,
      String text,
    ) => handle.outbox!.submit(
      session: handle.session,
      commandId: mintCommandId(),
      draft: PromptDraft(text: text),
      delivery: Delivery.immediate,
    );

    int answers(ClaudeLiveHandle handle) =>
        handle.current.state?.timeline
            .whereType<AssistantText>()
            .where((item) => item.complete && item.text.contains('391'))
            .length ??
        0;

    Future<void> waitAnswer(ClaudeLiveHandle handle, {int count = 1}) =>
        until(() => answers(handle) >= count, 'streamed answer $count');

    Future<InteractionRequest> waitInteraction(
      ClaudeLiveHandle handle,
      bool Function(InteractionRequest) test, {
      String what = 'interaction',
    }) async {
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

    Future<void> waitNoInteraction(ClaudeLiveHandle handle) => until(
      () => (handle.current.state?.interactions ?? const []).isEmpty,
      'no open interaction',
    );

    test('a new project creates and answers without a trust prompt', () async {
      final h = await openHarness();
      final api = creation(h);
      final created = await api.create(directory: target.project);
      expect(created.outcome, SessionActionOutcome.accepted);
      final handle = await open(h, created.session!);
      final submitted = await send(h, handle, 'SCRIPT:text');
      expect(submitted.entry, isNotNull, reason: submitted.refusal);
      await waitAnswer(handle);
      expect(
        handle.current.state!.timeline.whereType<UserInput>().single.text,
        'SCRIPT:text',
      );
    });

    test(
      'approval allows the original tool input and denies with a note',
      () async {
        final h = await openHarness();
        final (_, handle) = await create(h);
        await send(h, handle, 'SCRIPT:sh');
        final allow = await waitInteraction(
          handle,
          (request) => request.kind.known == InteractionKind.permission,
        );
        expect(
          allow.choices.map((choice) => choice.id),
          containsAll(['allow', 'deny']),
        );
        await handle.reply(
          request: allow,
          response: ApprovalResponse('allow'),
          id: mintCommandId(),
        );
        await waitAnswer(handle);
        await waitNoInteraction(handle);

        await send(h, handle, 'SCRIPT:deny');
        final deny = await waitInteraction(
          handle,
          (request) =>
              request.kind.known == InteractionKind.permission &&
              request.id != allow.id,
        );
        await handle.reply(
          request: deny,
          response: ApprovalResponse('deny', note: 'Not now'),
          id: mintCommandId(),
        );
        await waitAnswer(handle, count: 2);
        await waitNoInteraction(handle);
      },
    );

    test('a question is answered through the canonical form', () async {
      final h = await openHarness();
      final (_, handle) = await create(h);
      await send(h, handle, 'SCRIPT:ask');
      final form = await waitInteraction(
        handle,
        (request) => request.form != null,
        what: 'question form',
      );
      expect(form.kind.known, InteractionKind.form);
      expect(
        form.form!.fields.map((field) => field.key),
        contains('Which color?'),
      );
      await handle.replyForm(
        request: form,
        response: FormResponse(
          FormAnswers({'Which color?': const SingleSelectAnswer('Blue')}),
        ),
        id: mintCommandId(),
      );
      await waitAnswer(handle);
      await waitNoInteraction(handle);
    });

    test('plan approval allows or keeps planning with feedback', () async {
      final h = await openHarness();
      final (_, handle) = await create(h);
      await handle.selectAgent(agentId: 'plan', id: mintCommandId());
      await until(
        () => handle.selectionState.selection?.modeId == 'plan',
        'plan mode',
      );
      await send(h, handle, 'SCRIPT:plan');
      final first = await waitInteraction(
        handle,
        (request) => request.kind.known == InteractionKind.planApproval,
        what: 'plan approval',
      );
      await handle.reply(
        request: first,
        response: ApprovalResponse('allow'),
        id: mintCommandId(),
      );
      await waitAnswer(handle);
      await waitNoInteraction(handle);

      await handle.selectAgent(agentId: 'plan', id: mintCommandId());
      await until(
        () => handle.selectionState.selection?.modeId == 'plan',
        'plan mode again',
      );
      await send(h, handle, 'SCRIPT:plan');
      final second = await waitInteraction(
        handle,
        (request) =>
            request.kind.known == InteractionKind.planApproval &&
            request.id != first.id,
        what: 'second plan approval',
      );
      await handle.reply(
        request: second,
        response: ApprovalResponse('deny', note: 'Please add tests first'),
        id: mintCommandId(),
      );
      await waitAnswer(handle, count: 2);
      await waitNoInteraction(handle);
    });

    test('Allow all answers an ordinary tool once, never a question', () async {
      final h = await openHarness();
      h.mode.mode = PermissionMode.allowAll;
      final (_, handle) = await create(h);
      if (!target.isFake) {
        final made = File('${target.project}/made.txt');
        if (made.existsSync()) made.deleteSync();
      }
      await send(h, handle, 'SCRIPT:sh');
      await waitAnswer(handle);
      await waitNoInteraction(handle);
      if (!target.isFake) {
        expect(File('${target.project}/made.txt').existsSync(), isTrue);
      }

      await send(h, handle, 'SCRIPT:ask');
      final question = await waitInteraction(
        handle,
        (request) => request.form != null,
        what: 'manual question under Allow all',
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(
        handle.current.state!.interactions.any((r) => r.id == question.id),
        isTrue,
        reason: 'Allow all never answers a question',
      );
      await handle.replyForm(
        request: question,
        response: FormResponse(
          FormAnswers({'Which color?': const SingleSelectAnswer('Red')}),
        ),
        id: mintCommandId(),
      );
      await waitAnswer(handle, count: 2);
      await waitNoInteraction(handle);

      await send(h, handle, 'SCRIPT:plan');
      final plan = await waitInteraction(
        handle,
        (request) => request.kind.known == InteractionKind.planApproval,
        what: 'manual plan approval under Allow all',
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(
        handle.current.state!.interactions.any((r) => r.id == plan.id),
        isTrue,
        reason: 'Allow all never answers a plan',
      );
      await handle.reply(
        request: plan,
        response: ApprovalResponse('allow'),
        id: mintCommandId(),
      );
      await waitAnswer(handle, count: 3);
      await waitNoInteraction(handle);
    });

    test(
      'two handles share a session and a second device wins the answer',
      () async {
        final h = await openHarness();
        final (ref, first) = await create(h);
        final second = await open(h, ref);
        expect(second.session, ref);
        await send(h, first, 'SCRIPT:sh');
        final seen = await waitInteraction(
          first,
          (request) => request.kind.known == InteractionKind.permission,
        );
        final other = await waitInteraction(
          second,
          (request) => request.id == seen.id,
        );
        await second.reply(
          request: other,
          response: ApprovalResponse('allow'),
          id: mintCommandId(),
        );
        await waitAnswer(first);
        await waitNoInteraction(first);
        await waitNoInteraction(second);

        // A separate directory is another device: its own slot, same run.
        final store = h.payloads;
        final device = await openHarness(
          store: store,
          servers: serversOf(target),
        );
        final elsewhere = await open(device, ref);
        await send(h, first, 'SCRIPT:deny');
        final request = await waitInteraction(
          first,
          (q) => q.kind.known == InteractionKind.permission && q.id != seen.id,
          what: 'request for both devices',
        );
        final remote = await waitInteraction(
          elsewhere,
          (q) => q.id == request.id,
          what: 'request on second device',
        );
        final localReply = first.reply(
          request: request,
          response: ApprovalResponse('allow'),
          id: mintCommandId(),
        );
        await elsewhere.reply(
          request: remote,
          response: ApprovalResponse('deny', note: 'Answered remotely'),
          id: mintCommandId(),
        );
        await localReply;
        await waitAnswer(first, count: 2);
        await waitNoInteraction(first);
        await waitNoInteraction(elsewhere);
      },
    );

    test(
      'stop mid-turn ends in one settled stop and the session still works',
      () async {
        // Only the stop ends the fake's slow turn; the live rig ignores this.
        final temp = (Directory(
          '/tmp/opencode',
        )..createSync(recursive: true)).createTempSync('cc-hold-');
        target.environment['FAKE_CLAUDE_SLOW_HOLD_FILE'] =
            '${temp.path}/release';
        addTearDown(() {
          target.environment.remove('FAKE_CLAUDE_SLOW_HOLD_FILE');
          temp.deleteSync(recursive: true);
        });
        final h = await openHarness();
        final (_, handle) = await create(h);
        await send(h, handle, 'SCRIPT:slow');
        await until(
          () =>
              handle.canStop &&
              handle.current.state?.execution?.kind.known ==
                  ExecutionKind.running,
          'turn running',
        );
        await handle.stop(id: mintCommandId());
        expect({
          SessionStopPhase.idle,
          SessionStopPhase.requesting,
          SessionStopPhase.requested,
        }, contains(handle.stopState.phase));
        await until(
          () => !handle.stopState.busy && !handle.canStop,
          'stop settled',
        );
        expect(handle.stopState.phase, isNot(SessionStopPhase.unconfirmed));
        expect(handle.stopState.phase, isNot(SessionStopPhase.requested));
        final user = handle.current.state!.timeline
            .whereType<UserInput>()
            .lastWhere((item) => item.text == 'SCRIPT:slow');
        expect(user.delivery.known, isNot(DeliveryState.uncertain));
        await send(h, handle, 'SCRIPT:text');
        await waitAnswer(handle);
      },
    );

    test('a second send while busy is queued and can be cancelled', () async {
      // The fake's slow turn holds until the cancel is seen, however long
      // each send takes on this host; the live rig ignores the variable.
      final temp = (Directory(
        '/tmp/opencode',
      )..createSync(recursive: true)).createTempSync('cc-hold-');
      final hold = File('${temp.path}/release');
      target.environment['FAKE_CLAUDE_SLOW_HOLD_FILE'] = hold.path;
      addTearDown(() {
        target.environment.remove('FAKE_CLAUDE_SLOW_HOLD_FILE');
        temp.deleteSync(recursive: true);
      });
      final h = await openHarness();
      final (_, handle) = await create(h);
      await send(h, handle, 'SCRIPT:slow');
      await until(() => handle.canStop, 'first turn busy');
      final secondId = mintCommandId();
      final second = await handle.outbox!.submit(
        session: handle.session,
        commandId: secondId,
        draft: PromptDraft(text: 'SCRIPT:text'),
        delivery: Delivery.immediate,
      );
      expect(second.entry, isNotNull, reason: second.refusal);
      await until(
        () => handle.current.state!.timeline.whereType<UserInput>().any(
          (item) =>
              item.text == 'SCRIPT:text' &&
              item.delivery.known == DeliveryState.queued,
        ),
        'second prompt queued',
      );
      final cancelled = await handle.outbox!.cancel(handle.session, secondId);
      expect(cancelled.entry, isNotNull, reason: cancelled.refusal);
      await until(
        () => handle.current.state!.timeline.whereType<UserInput>().any(
          (item) =>
              item.text == 'SCRIPT:text' &&
              item.delivery.known == DeliveryState.cancelled,
        ),
        'queued prompt cancelled',
      );
      hold.writeAsStringSync('');
      await until(
        () =>
            !handle.canStop &&
            handle.current.state?.execution?.kind.known == ExecutionKind.idle,
        'slow turn ended',
      );
      expect(answers(handle), 0, reason: 'the cancelled prompt never ran');
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      OutboxEntry? entry;
      while (DateTime.now().isBefore(deadline)) {
        entry = (await handle.outbox!.entries(
          handle.session,
        )).where((item) => item.commandId == secondId).firstOrNull;
        if (entry?.state == SubmissionKind.cancelled) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(entry?.state, SubmissionKind.cancelled);
      await send(h, handle, 'SCRIPT:text');
      await waitAnswer(handle);
    });

    test('wake re-attaches without losing or repeating rows', () async {
      final h = await openHarness();
      final (_, handle) = await create(h);
      await send(h, handle, 'SCRIPT:text');
      await waitAnswer(handle);
      await until(
        () => handle.current.state?.execution?.kind.known == ExecutionKind.idle,
        'first turn settled',
      );
      final before = handle.current.state!.timeline.length;
      final usersBefore = handle.current.state!.timeline
          .whereType<UserInput>()
          .length;
      h.directory.wake(resumed: true);
      await until(
        () => handle.current.phase == SessionLivePhase.live,
        'wake reattached',
      );
      // The reconnection may only begin now, and take long on a busy machine.
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await until(
        () => handle.current.phase == SessionLivePhase.live,
        'live after the wake',
      );
      expect(handle.current.state!.timeline.length, before);
      expect(
        handle.current.state!.timeline.whereType<UserInput>().length,
        usersBefore,
      );
      await send(h, handle, 'SCRIPT:text');
      await waitAnswer(handle, count: 2);
    });

    test('a dead run is resumed by the next send', () async {
      final h = await openHarness();
      final (_, handle) = await create(h);
      await send(h, handle, 'SCRIPT:text');
      await waitAnswer(handle);
      await until(
        () => handle.current.state?.execution?.kind.known == ExecutionKind.idle,
        'turn settled before kill',
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final pids = target.runPids;
      expect(pids, isNotEmpty);
      for (final pid in pids) {
        Process.killPid(pid, ProcessSignal.sigkill);
      }
      await until(() => target.runPids.isEmpty, 'run process dead');
      await until(() => !handle.canStop, 'dead turn settled');
      await send(h, handle, 'SCRIPT:text');
      await until(
        () =>
            answers(handle) >= 1 &&
            handle.current.state!.timeline
                    .whereType<UserInput>()
                    .where((item) => item.text == 'SCRIPT:text')
                    .length >=
                2 &&
            handle.current.state?.execution?.kind.known == ExecutionKind.idle,
        'resumed answer',
      );
    });

    test(
      'models, modes and agents change on a live session and without one',
      () async {
        final h = await openHarness();
        final (_, handle) = await create(h);
        await until(
          () => handle.selectionState.models.isNotEmpty,
          'model catalog',
        );
        final state = handle.selectionState;
        final models = state.models;
        final model = models.first;
        final variant = model.variants.isEmpty ? null : model.variants.first;
        await handle.selectModel(
          modelId: model.id,
          providerId: model.providerId,
          variant: variant,
          id: mintCommandId(),
        );
        await until(
          () => handle.selectionState.selection?.modelId == model.id,
          'model applied',
        );
        expect(handle.selectionState.selection?.modelVariant, variant);
        expect(
          handle.selectionState.modes.map((entry) => entry.id),
          containsAll(['default', 'acceptEdits', 'plan']),
        );
        expect(
          handle.selectionState.modes.map((entry) => entry.id),
          isNot(contains('bypassPermissions')),
        );
        await handle.selectAgent(agentId: 'plan', id: mintCommandId());
        await until(
          () => handle.selectionState.selection?.modeId == 'plan',
          'mode applied',
        );
        if (handle.selectionState.agents.isNotEmpty) {
          final agent = handle.selectionState.agents.first;
          await handle.selectAgent(agentId: agent.id, id: mintCommandId());
          await until(
            () => handle.selectionState.selection?.agentId == agent.id,
            'agent applied',
          );
          expect(handle.selectionState.selection?.modeId, 'plan');
        }
        await send(h, handle, 'SCRIPT:text');
        await waitAnswer(handle);

        // Without a live run the change is stored for the next launch.
        final fixture = File(
          'test/contract/fixtures/claude/2.1.350/transcripts-linux/text/'
          'projects/-recording-project/0d552a1b-27b4-4db7-8bb2-e59e44fee865.jsonl',
        );
        expect(fixture.existsSync(), isTrue);
        final targetFile = File(
          '${target.configRoot}/projects/-recording-project/'
          '0d552a1b-27b4-4db7-8bb2-e59e44fee865.jsonl',
        );
        targetFile.parent.createSync(recursive: true);
        targetFile.writeAsStringSync(fixture.readAsStringSync());
        final beforeRuns = target.runPids.length;
        final saved = await openHarness();
        final ref = SessionRef(
          HostId(claudeProfile.id),
          HarnessInstanceId(claudeProfile.id),
          '0d552a1b-27b4-4db7-8bb2-e59e44fee865',
        );
        final offline = await open(saved, ref);
        expect(saved.target.runPids.length, beforeRuns);
        await offline.selectAgent(agentId: 'plan', id: mintCommandId());
        await until(
          () => offline.selectionState.selection?.modeId == 'plan',
          'stored mode without run',
        );
      },
    );

    test(
      'an image prompt reaches the model as an image block and completes',
      () async {
        final h = await openHarness();
        final (_, handle) = await create(h);
        expect(handle.attachments, isNotNull);
        expect(handle.attachments!.acceptsImages, isTrue);
        expect(handle.attachments!.acceptsFiles, isTrue);
        expect(handle.attachments!.acceptsAudio, isTrue);
        expect(handle.attachments!.acceptsLocation, isTrue);
        expect(handle.supportsStageUpload, isTrue);
        expect(handle.supportsMediaRead, isTrue);
        final saved = await h.blobs.putBytes(_onePixelPng);
        final image = AttachmentRef(
          id: 'dot',
          name: 'dot.png',
          mimeType: 'image/png',
          content: OutputRef(id: 'local:${saved.sha256}'),
        );
        final submitted = await handle.outbox!.submit(
          session: handle.session,
          commandId: mintCommandId(),
          draft: PromptDraft(text: 'SCRIPT:text', attachments: [image]),
          delivery: Delivery.immediate,
        );
        expect(submitted.entry, isNotNull, reason: submitted.refusal);
        await waitAnswer(handle);
        if (!target.isFake) {
          expect(target.mockRequestLog, contains('images=base64:image/png'));
        } else {
          final said = handle.current.state!.timeline
              .whereType<UserInput>()
              .single;
          expect(said.attachments, hasLength(1));
          expect(said.attachments.single.kind.known, AttachmentKind.image);
          final read = await handle.attachments!.read(said.attachments.single);
          expect(read!.bytes, _onePixelPng);
        }
      },
    );

    test('history and the live log merge without duplicate rows', () async {
      final h = await openHarness();
      final (ref, handle) = await create(h);
      await send(h, handle, 'SCRIPT:text');
      await waitAnswer(handle);
      handle.close();
      final reopened = await open(h, ref);
      await waitAnswer(reopened);
      final timeline = reopened.current.state!.timeline;
      expect(
        timeline
            .whereType<UserInput>()
            .where((item) => item.text == 'SCRIPT:text')
            .length,
        1,
      );
      final merged = timeline
          .whereType<AssistantText>()
          .where((item) => item.text.contains('391'))
          .length;
      expect(merged, 1);
    });
  });
}
