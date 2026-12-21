import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk/platform/sessions/antigravity/antigravity_live_handle.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_outbox.dart';
import 'package:codewalk/platform/storage/attachment_blob_store.dart';
import 'package:codewalk/platform/storage/storage_support.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_attachments.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

import 'antigravity_rig.dart';

final _png = base64.decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aJ1sAAAAASUVORK5CYII=',
);

void main() {
  test('an unavailable project refuses a prompt before recording it', () async {
    final harness = AgyHarness();
    addTearDown(harness.dispose);
    final sessions = AntigravitySessions(
      runs: AntigravityRuns(shell: harness.shell),
      harness: antigravityTestHarness,
      agyPath: harness.agy,
      startTimers: false,
    );
    addTearDown(sessions.close);
    final store = AgyMemoryStore();
    final outbox = AntigravityOutbox(
      sessions: sessions,
      profile: antigravityProfile,
      store: store,
      canSend: (_) => true,
      projectAvailable: (_) async => false,
      isCurrent: () => true,
      queue: KeySerialExecutor(),
      now: () => DateTime.utc(2026, 12, 21),
    );
    final ref = antigravityTestRef('s-missing-project');
    final result = await outbox.submit(
      session: ref,
      commandId: const CommandId('cmd_unavailable_project'),
      draft: PromptDraft(text: 'hello'),
      delivery: Delivery.steer,
    );
    expect(result.refusal, 'projectDirectoryUnavailable');
    expect(result.entry, isNull);
    expect(await outbox.entries(ref), isEmpty);
  });

  test('saved outbox rows are reconciled without resending', () async {
    final harness = AgyHarness();
    addTearDown(harness.dispose);
    final sessions = AntigravitySessions(
      runs: AntigravityRuns(shell: harness.shell),
      harness: antigravityTestHarness,
      agyPath: harness.agy,
      startTimers: false,
    );
    addTearDown(sessions.close);
    final store = AgyMemoryStore();
    final ref = antigravityTestRef('s_ledger');
    final key =
        'cw2.antigravityOutbox.${sha256.convert(utf8.encode('${antigravityProfile.bindingRevision}|${antigravityProfile.endpoint}|${ref.storageKey}'))}';
    final outbox = AntigravityOutbox(
      sessions: sessions,
      profile: antigravityProfile,
      store: store,
      canSend: (_) => true,
      projectAvailable: (_) async => fail('reconciliation attempted a send'),
      isCurrent: () => true,
      queue: KeySerialExecutor(),
      now: () => DateTime.utc(2026, 12, 21),
    );
    for (final state in ['sending', 'admitted', 'uncertain']) {
      store.values[key] =
          '[{"id":"cmd_1","text":"hello","created":"2026-12-20T00:00:00Z",'
          '"updated":"2026-12-20T00:00:00Z","state":"$state",'
          '"replays":0,"fence":"none","takenBack":false}]';
      await outbox.reconcile(ref, const CommandId('cmd_1'));
      expect(await outbox.settle(ref), isFalse);
    }
  });

  test('malformed ledgers throw StateError on reads and mutations', () async {
    final harness = AgyHarness();
    addTearDown(harness.dispose);
    final sessions = AntigravitySessions(
      runs: AntigravityRuns(shell: harness.shell),
      harness: antigravityTestHarness,
      agyPath: harness.agy,
      startTimers: false,
    );
    addTearDown(sessions.close);
    final store = AgyMemoryStore();
    final outbox = AntigravityOutbox(
      sessions: sessions,
      profile: antigravityProfile,
      store: store,
      canSend: (_) => true,
      projectAvailable: (_) async => true,
      isCurrent: () => true,
      queue: KeySerialExecutor(),
      now: () => DateTime.utc(2026, 12, 21),
    );
    final ref = antigravityTestRef('s_ledger');
    final key =
        'cw2.antigravityOutbox.${sha256.convert(utf8.encode('${antigravityProfile.bindingRevision}|${antigravityProfile.endpoint}|${ref.storageKey}'))}';
    for (final payload in [
      'not json',
      '[{"id":"cmd_1"}]',
      '[{"id":"cmd_1","text":"hi","created":"2026-12-21T00:00:00.000Z",'
          '"updated":"2026-12-21T00:00:00.000Z","state":"bogus",'
          '"replays":0,"fence":"none","takenBack":false}]',
    ]) {
      store.values[key] = payload;
      await expectLater(
        outbox.entries(ref),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('Saved prompts are unreadable'),
          ),
        ),
        reason: payload,
      );
      await expectLater(
        outbox.reconcile(ref, const CommandId('cmd_1')),
        throwsStateError,
      );
      await expectLater(
        outbox.cancel(ref, const CommandId('cmd_1')),
        throwsStateError,
      );
      await expectLater(
        outbox.dismiss(ref, const CommandId('cmd_1')),
        throwsStateError,
      );
      final submitted = await outbox.submit(
        session: ref,
        commandId: const CommandId('cmd_2'),
        draft: PromptDraft(text: 'hello'),
        delivery: Delivery.steer,
      );
      expect(submitted.refusal, 'unreadable', reason: payload);
    }
  });

  test(
    'a live prompt is recorded, delivered, settled and dismissible',
    () async {
      final harness = AgyHarness();
      addTearDown(harness.dispose);
      final servers = serversFor(harness);
      final blobs = MemoryAttachmentBlobStore();
      final directory = directoryOf(
        servers: servers,
        mode: AgyFixedMode(PermissionMode.ask),
        payloads: AgyMemoryStore(),
        blobs: blobs,
      );
      addTearDown(directory.close);
      final created = await directory
          .creationFor(antigravityProfile, antigravityCredential)
          .create(directory: harness.project, title: 'Outbox');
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
      final outbox = handle.outbox!;
      expect(outbox.cancelsPending, isFalse);
      expect(outbox.steersPending, isFalse);

      const command = CommandId('cmd_delivered');
      final submitted = await outbox.submit(
        session: ref,
        commandId: command,
        draft: PromptDraft(text: 'hello'),
        delivery: Delivery.steer,
      );
      expect(submitted.entry?.state, SubmissionKind.delivered);
      expect(await outbox.entries(ref), hasLength(1));
      await until(
        () =>
            handle.current.state?.timeline.whereType<AssistantText>().any(
              (t) => t.text.contains('hello'),
            ) ??
            false,
        'assistant',
      );
      final duplicate = await outbox.submit(
        session: ref,
        commandId: command,
        draft: PromptDraft(text: 'hello'),
        delivery: Delivery.steer,
      );
      expect(duplicate.sent, isFalse);
      expect(duplicate.entry?.state, SubmissionKind.delivered);
      expect(await outbox.entries(ref), hasLength(1));
      expect(await outbox.dismiss(ref, command), isTrue);
      expect(await outbox.entries(ref), isEmpty);
      expect(
        await outbox
            .cancel(ref, const CommandId('cmd_unknown'))
            .then((r) => r.refusal),
        'notFound',
      );
    },
  );

  test(
    'an image attachment travels through the outbox as an ACP block',
    () async {
      final harness = AgyHarness();
      addTearDown(harness.dispose);
      final servers = serversFor(harness);
      final blobs = MemoryAttachmentBlobStore();
      final directory = directoryOf(
        servers: servers,
        mode: AgyFixedMode(PermissionMode.ask),
        payloads: AgyMemoryStore(),
        blobs: blobs,
      );
      addTearDown(directory.close);
      final created = await directory
          .creationFor(antigravityProfile, antigravityCredential)
          .create(directory: harness.project, title: 'Image');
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
      final saved = await blobs.putBytes(Uint8List.fromList(_png));
      final attachment = StagedAttachment(
        id: 'image',
        name: 'pixel.png',
        kind: AttachmentKind.file,
        mimeType: 'image/png',
        byteSize: saved.byteSize,
        sha256: saved.sha256,
      ).toAttachmentRef();
      final submitted = await handle.outbox!.submit(
        session: ref,
        commandId: const CommandId('cmd_image'),
        draft: PromptDraft(text: 'see', attachments: [attachment]),
        delivery: Delivery.steer,
      );
      expect(submitted.entry, isNotNull, reason: submitted.refusal);
      expect(submitted.entry?.state, SubmissionKind.delivered);
      await until(
        () =>
            handle.current.state?.timeline.whereType<AssistantText>().any(
              (t) => t.text.contains('see'),
            ) ??
            false,
        'assistant',
      );
      expect(
        handle.current.state!.timeline
            .whereType<UserInput>()
            .single
            .attachments,
        isNotEmpty,
      );
    },
  );
}
