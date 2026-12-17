import 'dart:convert';

import 'package:codewalk/platform/quotas/codex_quota_source.dart';
import 'package:codewalk/platform/sessions/codex/codex_action_source.dart';
import 'package:codewalk/platform/sessions/codex/codex_catalog_source.dart';
import 'package:codewalk/platform/sessions/codex/codex_live_directory.dart';
import 'package:codewalk/platform/sessions/codex/codex_live_handle.dart';
import 'package:codewalk/platform/sessions/codex/codex_servers.dart';
import 'package:codewalk/platform/storage/attachment_blob_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/sessions/command_ids.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/prompt_outbox.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk/shared/sessions/session_shells.dart';
import 'package:codewalk/shared/sessions/session_terminal.dart';
import 'package:codewalk/shared/sessions/session_turn_actions.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../packages/harness_codex/test/support/replay.dart'
    show rowText;
import '../../storage/storage_fakes.dart';
import 'codex_rig.dart';
import 'codex_target.dart';

void testTool(String name, Future<void> Function() body) =>
    test(name, body, timeout: const Timeout(Duration(minutes: 3)));

final _png = base64.decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGA'
  'WjR9awAAAABJRU5ErkJggg==',
);

void defineCodexToolsScenarios({
  required String label,
  required Future<CodexUnderTest> Function() start,
}) {
  group(label, () {
    late CodexUnderTest codex;
    setUpAll(() async => codex = await start());
    tearDownAll(() => codex.stop());
    late CodexServers servers;
    late MemoryAttachmentBlobStore blobs;
    late CodexLiveDirectory directory;
    late CodexActionSource actions;

    setUp(() {
      servers = serversOf(codex);
      blobs = MemoryAttachmentBlobStore();
      directory = CodexLiveDirectory(
        servers: servers,
        blobs: blobs,
        permissionModes: FixedMode(PermissionMode.allowAll),
        payloads: PreferencesPayloadStore(
          V2MetadataStore(backend: FakeMetadataBackend()),
        ),
        now: codex.now,
      );
      actions = CodexActionSource(
        codexProfile,
        codexCredential,
        servers: servers,
      );
    });
    tearDown(() async {
      actions.close();
      await directory.close();
    });

    Future<CodexLiveHandle> create() async {
      final made = await actions.create(directory: codex.project);
      final handle = await directory.open(
        profile: codexProfile,
        credential: codexCredential,
        session: made.session!,
      );
      await until(() => handle.current.phase == SessionLivePhase.live, 'live');
      return handle as CodexLiveHandle;
    }

    List<TimelineItem> timeline(SessionLiveHandle handle) =>
        handle.current.state!.timeline;
    List<String> rows(SessionLiveHandle handle) =>
        timeline(handle).map(rowText).toList();

    Future<OutboxEntry> send(
      SessionLiveHandle handle,
      PromptDraft draft, {
      Delivery delivery = Delivery.immediate,
    }) async {
      final sent = await handle.outbox!.submit(
        session: handle.session,
        commandId: mintCommandId(),
        draft: draft,
        delivery: delivery,
      );
      expect(sent.entry, isNotNull, reason: sent.refusal);
      return sent.entry!;
    }

    Future<void> say(SessionLiveHandle handle, String text) async {
      final before = timeline(handle).whereType<TurnOutcome>().length;
      await send(handle, PromptDraft(text: text));
      await until(
        () =>
            timeline(handle).whereType<TurnOutcome>().length == before + 1 &&
            !handle.canStop,
        text,
      );
    }

    testTool(
      'undo goes back one turn at a time and gives the words back',
      () async {
        final handle = await create();
        final turns = handle.turnActions!;
        expect(
          turns.unavailable(SessionTurnAction.undo),
          SessionTurnUnavailable.targetUnknown,
        );
        for (final text in ['one', 'two', 'three']) {
          await say(handle, 'SCRIPT:text $text');
        }
        expect(turns.unavailable(SessionTurnAction.undo), isNull);
        expect(
          turns.unavailable(SessionTurnAction.redoNext),
          SessionTurnUnavailable.noRevert,
        );
        final said = confirmedSessionTurns(handle.current.state);
        expect(said, hasLength(3));
        final result = await turns.stage(said[1].id, id: mintCommandId());
        expect(result.applied, isTrue);
        expect(result.restored!.text, 'SCRIPT:text two');
        await until(() => rows(handle).length == 4, 'cut');
        expect(rows(handle).first, 'user: SCRIPT:text one');
        expect(turns.state.phase, SessionTurnPhase.idle);
        await say(handle, 'SCRIPT:text again');
        expect(rows(handle), hasLength(8));
      },
    );

    testTool('compact says so while it runs and leaves a notice', () async {
      final handle = await create();
      await say(handle, 'SCRIPT:text');
      var seen = false;
      final watching = handle.updates.listen(
        (_) => seen |= handle.turnActions?.state.compacting ?? false,
      );
      addTearDown(watching.cancel);
      final result = await handle.turnActions!.compact(id: mintCommandId());
      expect(result.applied, isTrue);
      await until(
        () => timeline(handle).any(
          (item) => item is Notice && item.kind.known == NoticeKind.compaction,
        ),
        'compacted',
      );
      await until(() => !handle.canStop, 'idle');
      expect(seen, isTrue);
      expect(handle.turnActions!.state.compacting, isFalse);
    });

    testTool(
      'the context in use is known when a conversation opens again',
      () async {
        final handle = await create();
        await say(handle, 'SCRIPT:text');
        final ref = handle.session;
        final used = handle.current.state!.usage.single.context!.used;
        expect(used, greaterThan(0));
        handle.close();
        final again = await directory.open(
          profile: codexProfile,
          credential: codexCredential,
          session: ref,
        );
        await until(
          () => again.current.state?.usage.singleOrNull?.context?.used == used,
          'usage',
        );
        again.close();
      },
    );

    testTool('a command of the user runs in the project', () async {
      final handle = await create();
      await say(handle, 'SCRIPT:text');
      expect(
        await handle.shellRun!.run('cat a.txt'),
        SessionShellRunOutcome.accepted,
      );
      await until(
        () => timeline(handle).whereType<ShellRun>().any(
          (run) => run.outputText?.trim() == 'hello' && run.exitCode == 0,
        ),
        'ran',
      );
    });

    testTool('a command left running is listed and can be stopped', () async {
      final handle = await create();
      final shells = handle.shells!;
      await say(handle, 'SCRIPT:bg');
      await until(
        () => handle.current.state!.shells.length == 1,
        'left running',
      );
      final shell = handle.current.state!.shells.single;
      expect(shell.command, contains('bgdone'));
      expect(shell.isRunning, isTrue);
      expect(shells.canObserve, isTrue);
      expect((await shells.readOutput(shell.id))!.output, isEmpty);
      expect(await shells.stop(shell.id), SessionShellStopOutcome.accepted);
      await until(() => handle.current.state!.shells.isEmpty, 'stopped');
      expect(shells.isStopping(shell.id), isFalse);
    });

    testTool('an image and a file travel with the message, also from the '
        'queue', () async {
      final handle = await create();
      final image = await blobs.putBytes(_png);
      final note = await blobs.putBytes(
        Uint8List.fromList(utf8.encode('note!')),
      );
      AttachmentRef file(String sha, String name, String mime) => AttachmentRef(
        id: name,
        name: name,
        mimeType: mime,
        content: OutputRef(id: 'local:$sha'),
      );
      final draft = PromptDraft(
        text: 'SCRIPT:text',
        attachments: [
          file(image.sha256, 'dot.png', 'image/png'),
          file(note.sha256, 'note.txt', 'text/plain'),
          AttachmentRef(
            id: 'here',
            mimeType: 'application/geo+json',
            kind: const OpenValue.known(AttachmentKind.location),
            content: OutputRef(id: 'geo:here'),
            location: GeoPoint(latitude: -23.5, longitude: -46.6),
          ),
        ],
      );
      Future<void> check(UserInput said) async {
        expect(said.text, 'SCRIPT:text');
        expect(said.attachments.map((a) => a.kind.known), [
          AttachmentKind.image,
          AttachmentKind.file,
          AttachmentKind.location,
        ]);
        expect(said.attachments[1].name, 'note.txt');
        expect(said.attachments[2].location!.latitude, -23.5);
        final facet = handle.attachments!;
        expect((await facet.read(said.attachments[0]))!.bytes, _png);
        expect(
          utf8.decode((await facet.read(said.attachments[1]))!.bytes),
          'note!',
        );
      }

      await send(handle, draft);
      await until(() => rows(handle).length == 4, 'answered');
      await check(timeline(handle).whereType<UserInput>().single);

      await send(handle, PromptDraft(text: 'SCRIPT:slow'));
      await until(
        () => rows(handle).length == 6 && handle.canStop,
        'answering',
      );
      final queued = await send(handle, draft, delivery: Delivery.queue);
      await until(() => handle.current.state!.pending.length == 1, 'queued');
      final moved = await handle.outbox!.switchDelivery(
        handle.session,
        queued.commandId,
        Delivery.steer,
      );
      expect(moved.entry!.state, isNot(SubmissionKind.rejected));
      await until(
        () => timeline(handle).whereType<UserInput>().length == 3,
        'steered',
      );
      await check(timeline(handle).whereType<UserInput>().last);
      await handle.stop(id: mintCommandId());
      await until(() => !handle.canStop, 'stopped');
    });

    testTool('files can be listed, found, read and overwritten', () async {
      final handle = await create();
      await until(() => handle.current.state?.info?.project != null, 'project');
      expect(handle.projectFiles('/elsewhere'), isNull);
      final files = handle.projectFiles(codex.project)!;
      final listed = await files.list().result;
      expect(
        listed.map((e) => (e.ref.path, e.kind.known)),
        containsAll([('a.txt', FileKind.file), ('.git', FileKind.directory)]),
      );
      expect(
        (await files.find('a.txt').result).map((e) => e.ref.path),
        contains('a.txt'),
      );
      Future<String> text() async =>
          utf8.decode((await files.read('a.txt', maxBytes: 1000).result).bytes);
      final before = await text();
      ProjectFileException failure(ProjectFileFailure failure) =>
          ProjectFileException(failure);
      Matcher fails(ProjectFileFailure reason) => throwsA(
        isA<ProjectFileException>().having(
          (e) => e.failure,
          'failure',
          failure(reason).failure,
        ),
      );
      expect(
        files.read('../a.txt', maxBytes: 9).result,
        fails(ProjectFileFailure.invalid),
      );
      expect(
        files.read('none.txt', maxBytes: 9).result,
        fails(ProjectFileFailure.notFound),
      );
      expect(
        files.read('a.txt', maxBytes: 2).result,
        fails(ProjectFileFailure.tooLarge),
      );
      final writer = handle.projectFileWriter(codex.project)!;
      Uint8List bytes(String text) => Uint8List.fromList(utf8.encode(text));
      final written = await writer
          .write(
            'a.txt',
            bytes: bytes('new\n'),
            expectedBaseline: bytes(before),
          )
          .result;
      expect(written.reconciled, isFalse);
      expect(await text(), 'new\n');
      await expectLater(
        writer
            .write('a.txt', bytes: bytes('x'), expectedBaseline: bytes(before))
            .result,
        throwsA(
          isA<ProjectFileWriteException>().having(
            (e) => e.failure,
            'failure',
            ProjectFileWriteFailure.conflict,
          ),
        ),
      );
      await writer
          .write('a.txt', bytes: bytes(before), forceOverwrite: true)
          .result;
      expect(await text(), before);
    });

    testTool(
      'a terminal opens in the project and ends with its shell',
      () async {
        final handle = await create();
        final port = handle.terminalFor(codex.project)!;
        expect(port.canOpen, isTrue);
        expect(port.persistent, isFalse);
        final terminal = await port.open(cols: 90, rows: 20);
        expect(
          identical(await port.open(cols: 100, rows: 30), terminal),
          isTrue,
        );
        final said = StringBuffer();
        final listening = terminal.output.listen(said.write);
        addTearDown(listening.cancel);
        await terminal.sendText('pwd; stty size; echo "\$((6*7))-é"\n');
        await until(
          () =>
              said.toString().contains(codex.project) &&
              said.toString().contains('30 100') &&
              said.toString().contains('42-é'),
          'answers: $said',
        );
        // Typed faster than the server answers, key by key.
        final line = 'echo ${'abcdefghij' * 8}';
        for (final key in '$line\n'.split('')) {
          terminal.sendText(key).ignore();
        }
        await until(
          () => said.toString().contains('\r${'abcdefghij' * 8}\r\n'),
          'in order: $said',
        );
        await terminal.sendText('exit 3\n');
        await until(
          () => terminal.phase == SessionTerminalPhase.exited,
          'exited',
        );
        expect(terminal.exitCode, 3);
        expect(port.current, isNull);
        final again = await port.open();
        expect(again.id, isNot(terminal.id));
        await port.closeTerminal();
        expect(again.phase, SessionTerminalPhase.exited);
      },
    );

    testTool('skills, files to name and quotas', () async {
      final catalog = CodexCatalogSource(
        codexProfile,
        codexCredential,
        servers: servers,
      );
      addTearDown(catalog.close);
      final composer = catalog.composerCatalog!;
      final skills = await composer.readSkills(codex.project);
      expect(skills, isNotEmpty);
      expect(skills.first.id, endsWith('SKILL.md'));
      expect(await composer.findFiles(codex.project, ''), contains('a.txt'));
      expect(await composer.findFiles(codex.project, 'a.t'), contains('a.txt'));
      final handle = await create();
      await send(
        handle,
        PromptDraft(
          text: 'SCRIPT:text with @${skills.first.label}',
          mentions: [
            MentionRef(
              id: 'm1',
              kind: const OpenValue.known(MentionKind.skill),
              label: skills.first.label,
              target: skills.first.id,
            ),
          ],
        ),
      );
      await until(() => rows(handle).length == 4, 'answered');
      final quotas = CodexQuotaSource(
        codexProfile,
        codexCredential,
        servers: servers,
      );
      addTearDown(quotas.close);
      // The test's Codex is signed in to nothing.
      expect((await quotas.detect()).connected, isEmpty);
      final read = await quotas.read({QuotaProvider.chatGpt}).result;
      expect(read.reports.single.status, ProviderQuotaStatus.unsupportedLogin);
    });
  });
}
