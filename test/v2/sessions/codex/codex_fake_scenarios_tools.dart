part of 'codex_fake_scenarios.dart';

final _onePixelPng = base64.decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGA'
  'WjR9awAAAABJRU5ErkJggg==',
);

final class _TooBigBlobs implements AttachmentBlobRepository {
  @override
  Future<({String sha256, int byteSize, Uint8List head})> putStream(
    Stream<List<int>> stream, {
    required int maxBytes,
    String? holder,
  }) async => throw UnimplementedError();
  @override
  Future<({String sha256, int byteSize})> putBytes(Uint8List bytes) async =>
      throw UnimplementedError();
  @override
  Future<Uint8List?> readBytes(String sha256, {int? maxBytes}) async => null;
  @override
  Stream<List<int>>? openRead(String sha256) => null;
  @override
  Future<int?> byteSizeOf(String sha256) async =>
      CodexAttachmentsMax.forTest + 1;
  @override
  Future<void> pin(String ownerId, Iterable<String> digests) async {}
  @override
  Future<void> unpin(String ownerId) async {}
}

abstract final class CodexAttachmentsMax {
  static const forTest = 20 * 1024 * 1024;
}

void _fakeCodexTools() {
  test(
    'a terminal turns stale on a dropped connection and opens again',
    () async {
      final fake = FakeCodex();
      addTearDown(fake.stop);
      final rig = _Rig(fake);
      addTearDown(rig.close);
      final handle = await _create(rig);
      final port = handle.terminalFor(fake.project)!;
      final terminal = await port.open(cols: 90, rows: 20);
      await _waitFor(() => terminal.phase == SessionTerminalPhase.live, 'live');
      fake.dropLastConnection();
      await _waitFor(
        () => terminal.phase == SessionTerminalPhase.stale,
        'stale',
      );
      expect(port.current, isNull);
      await until(() => handle.current.phase == SessionLivePhase.live, 'back');
      await _waitFor(() => port.canOpen, 'can open');
      final again = await port.open(cols: 80, rows: 24);
      expect(again.id, isNot(terminal.id));
      await _waitFor(
        () => again.phase == SessionTerminalPhase.live,
        'new live',
      );
      await port.closeTerminal();
      await _waitFor(
        () => again.phase == SessionTerminalPhase.exited,
        'closed',
      );
    },
  );

  test('terminal input fails once and is never typed twice', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig);
    final port = handle.terminalFor(fake.project)!;
    final terminal = await port.open();
    await _waitFor(() => terminal.phase == SessionTerminalPhase.live, 'live');
    fake.failNext('process/writeStdin', FakeFailure.refused);
    await expectLater(
      terminal.sendText('abcdef\n'),
      throwsA(
        isA<SessionTerminalException>().having(
          (e) => e.failure,
          'failure',
          SessionTerminalFailure.refused,
        ),
      ),
    );
    expect(fake.receivedCount('process/writeStdin'), 1);
    await terminal.sendText('echo ok\n');
    expect(fake.receivedCount('process/writeStdin'), 2);
    await _waitFor(() => terminal.phase == SessionTerminalPhase.live, 'alive');
    fake.failNext('process/writeStdin', FakeFailure.drop);
    await expectLater(
      terminal.sendText('lost\n'),
      throwsA(
        isA<SessionTerminalException>().having(
          (e) => e.failure,
          'failure',
          SessionTerminalFailure.unavailable,
        ),
      ),
    );
    expect(fake.receivedCount('process/writeStdin'), 3);
    await until(() => handle.current.phase == SessionLivePhase.live, 'back');
  });

  test('two quick terminal opens spawn one process', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig);
    final port = handle.terminalFor(fake.project)!;
    final first = port.open(cols: 90, rows: 20);
    final second = port.open(cols: 100, rows: 30);
    final sessions = await Future.wait([first, second]);
    expect(identical(sessions[0], sessions[1]), isTrue);
    expect(fake.receivedCount('process/spawn'), 1);
    await _waitFor(
      () => sessions.first.phase == SessionTerminalPhase.live,
      'live',
    );
    await port.closeTerminal();
  });

  test('attachment refusals: missing, too large and upload failed', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig);
    final missing = PromptDraft(
      text: 'SCRIPT:text',
      attachments: [
        AttachmentRef(
          id: 'gone',
          name: 'gone.txt',
          mimeType: 'text/plain',
          content: OutputRef(id: 'local:${'0' * 64}'),
        ),
      ],
    );
    final refusedMissing = await handle.outbox!.submit(
      session: handle.session,
      commandId: mintCommandId(),
      draft: missing,
      delivery: Delivery.immediate,
    );
    expect(refusedMissing.refusal, 'attachmentMissing');
    expect(refusedMissing.entry, isNull);

    final put = await (rig.blobs as MemoryAttachmentBlobStore).putBytes(
      Uint8List.fromList([1, 2, 3]),
    );
    final upload = PromptDraft(
      text: 'SCRIPT:text',
      attachments: [
        AttachmentRef(
          id: 'upload',
          name: 'upload.bin',
          mimeType: 'application/octet-stream',
          content: OutputRef(id: 'local:${put.sha256}'),
        ),
      ],
    );
    fake.failNext('fs/writeFile', FakeFailure.refused);
    final refusedUpload = await handle.outbox!.submit(
      session: handle.session,
      commandId: mintCommandId(),
      draft: upload,
      delivery: Delivery.immediate,
    );
    expect(refusedUpload.refusal, 'uploadFailed');
    expect(refusedUpload.entry, isNull);

    final bigFake = FakeCodex();
    addTearDown(bigFake.stop);
    final bigRig = _Rig(bigFake, blobs: _TooBigBlobs());
    addTearDown(bigRig.close);
    final bigHandle = await _create(bigRig);
    final tooLarge = PromptDraft(
      text: 'SCRIPT:text',
      attachments: [
        AttachmentRef(
          id: 'big',
          name: 'big.bin',
          mimeType: 'application/octet-stream',
          content: OutputRef(id: 'local:${'a' * 64}'),
        ),
      ],
    );
    final refusedBig = await bigHandle.outbox!.submit(
      session: bigHandle.session,
      commandId: mintCommandId(),
      draft: tooLarge,
      delivery: Delivery.immediate,
    );
    expect(refusedBig.refusal, 'attachmentTooLarge');
    expect(refusedBig.entry, isNull);
  });

  test('a model without image input sends the image as a file', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig);
    await until(() => handle.selectionState.models.isNotEmpty, 'models');
    await handle.selectModel(
      modelId: 'gpt-6.2-text',
      providerId: 'openai',
      variant: 'low',
      id: mintCommandId(),
    );
    await until(
      () => handle.selectionState.selection?.modelId == 'gpt-6.2-text',
      'selected',
    );
    final image = await (rig.blobs as MemoryAttachmentBlobStore).putBytes(
      _onePixelPng,
    );
    final sent = await handle.outbox!.submit(
      session: handle.session,
      commandId: mintCommandId(),
      draft: PromptDraft(
        text: 'SCRIPT:text',
        attachments: [
          AttachmentRef(
            id: 'dot',
            name: 'dot.png',
            mimeType: 'image/png',
            content: OutputRef(id: 'local:${image.sha256}'),
          ),
        ],
      ),
      delivery: Delivery.immediate,
    );
    expect(sent.entry, isNotNull, reason: sent.refusal);
    await until(() => _rows(handle).length == 4, 'answer');
    final said = handle.current.state!.timeline.whereType<UserInput>().single;
    expect(said.attachments, hasLength(1));
    expect(said.attachments.single.kind.known, AttachmentKind.file);
    expect(said.attachments.single.name, 'dot.png');
    final read = await handle.attachments!.read(said.attachments.single);
    expect(read!.bytes, _onePixelPng);
  });

  test('writing through a link is untrusted', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    fake.putFile('/fake/outside.txt', utf8.encode('outside\n'));
    fake.putSymlink('${fake.project}/link.txt', '/fake/outside.txt');
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig);
    await until(() => handle.current.state?.info?.project != null, 'project');
    final writer = handle.projectFileWriter(fake.project)!;
    await expectLater(
      writer
          .write(
            'link.txt',
            bytes: Uint8List.fromList(utf8.encode('evil')),
            forceOverwrite: true,
          )
          .result,
      throwsA(
        isA<ProjectFileWriteException>().having(
          (e) => e.failure,
          'failure',
          ProjectFileWriteFailure.untrusted,
        ),
      ),
    );
    final files = handle.projectFiles(fake.project)!;
    expect(
      utf8.decode((await files.read('link.txt', maxBytes: 100).result).bytes),
      'outside\n',
    );
    // Whole files only: no pieces are promised, and a copy reads one within
    // what a message bears.
    expect(handle.fileCapabilities.keys, [FileCapabilities.write]);
    final exporter = projectFileExporterOf(handle, files)!;
    expect(exporter.maxExportBytes, 32 * 1024 * 1024);
    final copy = await exporter.download('a.txt', maxBytes: 1 << 40).result;
    expect(copy.size, await copy.chunks.fold<int>(0, (n, c) => n + c.length));
    // A size this server does not tell is never risked past 8 MiB: the file
    // would come in one message that could end the shared link.
    fake.hidesFileSizes = true;
    final reads = fake.receivedCount('fs/readFile');
    await expectLater(
      files.read('a.txt', maxBytes: 8 * 1024 * 1024 + 1).result,
      throwsA(
        isA<ProjectFileException>().having(
          (e) => e.failure,
          'failure',
          ProjectFileFailure.unknownSize,
        ),
      ),
    );
    expect(fake.receivedCount('fs/readFile'), reads);
    await files.read('a.txt', maxBytes: 8 * 1024 * 1024).result;
    expect(fake.receivedCount('fs/readFile'), reads + 1);
  });

  test(
    'file calls fail stale after the lease closes and cancelled in flight',
    () async {
      final fake = FakeCodex();
      addTearDown(fake.stop);
      final rig = _Rig(fake);
      addTearDown(rig.close);
      final handle = await _create(rig);
      await until(() => handle.current.state?.info?.project != null, 'project');
      final files = handle.projectFiles(fake.project)!;
      final writer = handle.projectFileWriter(fake.project)!;
      final reading = files.read('a.txt', maxBytes: 100);
      reading.cancel();
      await expectLater(
        reading.result,
        throwsA(
          isA<ProjectFileException>().having(
            (e) => e.failure,
            'failure',
            ProjectFileFailure.cancelled,
          ),
        ),
      );
      final writing = writer.write(
        'a.txt',
        bytes: Uint8List.fromList(utf8.encode('changed\n')),
        expectedBaseline: Uint8List.fromList(utf8.encode('hello\n')),
      );
      writing.cancel();
      await expectLater(
        writing.result,
        throwsA(
          isA<ProjectFileWriteException>().having(
            (e) => e.failure,
            'failure',
            ProjectFileWriteFailure.cancelled,
          ),
        ),
      );
      expect(
        utf8.decode((await files.read('a.txt', maxBytes: 100).result).bytes),
        'hello\n',
      );
      final pending = files.read('a.txt', maxBytes: 100);
      handle.close();
      await expectLater(
        pending.result,
        throwsA(
          isA<ProjectFileException>().having(
            (e) => e.failure,
            'failure',
            ProjectFileFailure.stale,
          ),
        ),
      );
      await expectLater(
        files.list().result,
        throwsA(
          isA<ProjectFileException>().having(
            (e) => e.failure,
            'failure',
            ProjectFileFailure.stale,
          ),
        ),
      );
      await expectLater(
        writer
            .write('a.txt', bytes: Uint8List.fromList(utf8.encode('x')))
            .result,
        throwsA(
          isA<ProjectFileWriteException>().having(
            (e) => e.failure,
            'failure',
            ProjectFileWriteFailure.stale,
          ),
        ),
      );
    },
  );

  test('quota windows of a signed-in account and an older server', () async {
    final fake = FakeCodex(signedIn: true);
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final quotas = CodexQuotaSource(
      codexProfile,
      codexCredential,
      servers: rig.servers,
      now: fake.now,
    );
    addTearDown(quotas.close);
    final detected = await quotas.detect();
    expect(detected.availability, ProviderLoginAvailability.available);
    expect(detected.connected, {QuotaProvider.chatGpt});
    final fetch = await quotas.read({QuotaProvider.chatGpt}).result;
    expect(fetch.availability, ProviderLoginAvailability.available);
    final report = fetch.reports.single;
    expect(report.status, ProviderQuotaStatus.ok);
    expect(report.windows.map((w) => (w.kind, w.length, w.usedPercent)), [
      (QuotaWindowKind.rolling, const Duration(hours: 5), 42),
      (QuotaWindowKind.weekly, null, 7.5),
    ]);
    fake.failNext('account/rateLimits/read', FakeFailure.unsupported);
    final older = await quotas.read({QuotaProvider.chatGpt}).result;
    expect(older.availability, ProviderLoginAvailability.notOffered);
    expect(older.reports, isEmpty);
    fake.failNext('account/read', FakeFailure.unsupported);
    final olderDetect = await quotas.detect();
    expect(olderDetect.availability, ProviderLoginAvailability.notOffered);
    expect(olderDetect.connected, isEmpty);
    fake.failNext('account/rateLimits/read', FakeFailure.refused);
    expect(
      (await quotas.read({QuotaProvider.chatGpt}).result).reports.single.status,
      ProviderQuotaStatus.unsupportedLogin,
    );
    fake.failNext('account/rateLimits/read', FakeFailure.drop);
    expect(
      (await quotas.read({QuotaProvider.chatGpt}).result).reports.single.status,
      ProviderQuotaStatus.network,
    );
    final noConsent = await quotas.read({
      QuotaProvider.chatGpt,
    }, stillEnabled: (_) async => null).result;
    expect(
      noConsent.reports.single.status,
      ProviderQuotaStatus.consentUnavailable,
    );
    final refused = await quotas.read({
      QuotaProvider.chatGpt,
    }, stillEnabled: (_) async => false).result;
    expect(refused.reports, isEmpty);
    final otherProvider = await quotas.read({QuotaProvider.anthropic}).result;
    expect(otherProvider.reports, isEmpty);
    final cancelled = quotas.read({QuotaProvider.chatGpt});
    cancelled.cancel();
    await expectLater(cancelled.result, throwsA(isA<ProviderQuotaCancelled>()));
    quotas.close();
    await expectLater(quotas.detect(), throwsA(isA<ProviderQuotaCancelled>()));
    final badCredential = EndpointCredential(
      kind: EndpointAuthKind.sshLogin,
      secret: 'bad',
    );
    final bad = CodexQuotaSource(
      codexProfile,
      badCredential,
      servers: rig.servers,
    );
    await expectLater(bad.detect(), throwsA(isA<ProviderQuotaCancelled>()));
    bad.close();
  });

  test(
    'usage is told again after reopening only while its turn is last',
    () async {
      final fake = FakeCodex();
      addTearDown(fake.stop);
      final rig = _Rig(fake);
      addTearDown(rig.close);
      final handle = await _create(rig);
      await _send(handle, 'SCRIPT:text');
      await until(
        () =>
            handle.current.state!.timeline
                .whereType<TurnOutcome>()
                .isNotEmpty &&
            !handle.canStop,
        'answer',
      );
      final used = handle.current.state!.usage.single.context!.used;
      expect(used, greaterThan(0));
      final ref = handle.session;
      handle.close();
      final again = await _open(rig, ref);
      await until(() => again.current.phase == SessionLivePhase.live, 'live');
      await _waitFor(
        () => again.current.state?.usage.singleOrNull?.context?.used == used,
        'usage again',
      );
      expect(
        again.shellRun!.run('echo hi'),
        completion(SessionShellRunOutcome.accepted),
      );
      await _waitFor(
        () => again.current.state!.timeline.whereType<ShellRun>().any(
          (run) => run.exitCode == 0,
        ),
        'shell turn',
      );
      again.close();
      final third = await _open(rig, ref);
      await until(() => third.current.phase == SessionLivePhase.live, 'third');
      await _waitFor(
        () => third.current.state!.timeline.whereType<ShellRun>().isNotEmpty,
        'history',
      );
      expect(third.current.state!.usage, isEmpty);
    },
  );

  test('shell stop refused, unanswered and not found', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig);
    final shells = handle.shells!;
    await _send(handle, 'SCRIPT:bg');
    await until(() => handle.current.state!.shells.length == 1, 'shell');
    final shell = handle.current.state!.shells.single;
    expect(await shells.readOutput('none'), isNull);
    expect(
      await shells.stop('none'),
      anyOf(
        SessionShellStopOutcome.notFound,
        SessionShellStopOutcome.unavailable,
      ),
    );
    fake.failNext('thread/backgroundTerminals/terminate', FakeFailure.refused);
    expect(await shells.stop(shell.id), SessionShellStopOutcome.rejected);
    expect(shells.isStopping(shell.id), isFalse);
    fake.failNext('thread/backgroundTerminals/terminate', FakeFailure.drop);
    expect(await shells.stop(shell.id), SessionShellStopOutcome.uncertain);
    expect(shells.isStopping(shell.id), isFalse);
    await until(() => handle.current.phase == SessionLivePhase.live, 'back');
    await shells.refresh();
    expect(handle.current.state!.shells, isNotEmpty);
    expect(
      await shells.stop(handle.current.state!.shells.single.id),
      SessionShellStopOutcome.accepted,
    );
    await until(() => handle.current.state!.shells.isEmpty, 'stopped');
  });

  test('composer catalog, file errors and terminal error paths', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final catalog = CodexCatalogSource(
      codexProfile,
      codexCredential,
      servers: rig.servers,
      now: fake.now,
    );
    addTearDown(catalog.close);
    final composer = catalog.composerCatalog!;
    expect(
      composer.composerCapabilities(connectedVersion: '0.173.0').keys,
      contains(ComposerCapabilities.skills),
    );
    expect(await composer.readCommands(fake.project), isEmpty);
    expect(await composer.readMentionAgents(fake.project), isEmpty);
    final skills = await composer.readSkills(fake.project);
    expect(skills, hasLength(2));
    expect(skills.last.description, 'Only a long description');
    expect(await composer.findFiles(fake.project, 'sub'), contains('sub/'));
    expect(await composer.findFiles(fake.project, 'config'), isEmpty);

    final handle = await _create(rig);
    await until(() => handle.current.state?.info?.project != null, 'project');
    final files = handle.projectFiles(fake.project)!;
    final writer = handle.projectFileWriter(fake.project)!;
    expect(files.canFind, isTrue);
    expect(
      (await files.list(path: 'sub').result).map((e) => e.ref.path),
      contains('sub/a.txt'),
    );
    expect(
      (await files.list(path: 'sub/').result).map((e) => e.ref.path),
      contains('sub/a.txt'),
    );
    expect(await files.find('config').result, isEmpty);
    fake.failNext('fs/getMetadata', FakeFailure.refused);
    await expectLater(
      files.read('a.txt', maxBytes: 100).result,
      throwsA(
        isA<ProjectFileException>().having(
          (e) => e.failure,
          'failure',
          ProjectFileFailure.unavailable,
        ),
      ),
    );
    fake.failNext('fs/getMetadata', FakeFailure.unsupported);
    await expectLater(
      files.read('a.txt', maxBytes: 100).result,
      throwsA(
        isA<ProjectFileException>().having(
          (e) => e.failure,
          'failure',
          ProjectFileFailure.incompatible,
        ),
      ),
    );
    fake.failNext('fs/getMetadata', FakeFailure.drop);
    await expectLater(
      files.read('a.txt', maxBytes: 100).result,
      throwsA(
        isA<ProjectFileException>().having(
          (e) => e.failure,
          'failure',
          ProjectFileFailure.timeout,
        ),
      ),
    );
    await until(() => handle.current.phase == SessionLivePhase.live, 'back');
    final baseline = Uint8List.fromList(utf8.encode('hello\n'));
    final same = await writer
        .write('a.txt', bytes: baseline, expectedBaseline: baseline)
        .result;
    expect(same.reconciled, isTrue);
    fake.failNext('fs/readFile', FakeFailure.refused);
    await expectLater(
      writer.write('a.txt', bytes: Uint8List(0)).result,
      throwsA(
        isA<ProjectFileWriteException>().having(
          (e) => e.failure,
          'failure',
          ProjectFileWriteFailure.unauthorized,
        ),
      ),
    );
    fake.failNext('fs/readFile', FakeFailure.unsupported);
    await expectLater(
      writer.write('a.txt', bytes: Uint8List(0)).result,
      throwsA(
        isA<ProjectFileWriteException>().having(
          (e) => e.failure,
          'failure',
          ProjectFileWriteFailure.unsupported,
        ),
      ),
    );
    fake.failNext('fs/readFile', FakeFailure.drop);
    await expectLater(
      writer.write('a.txt', bytes: Uint8List(0)).result,
      throwsA(
        isA<ProjectFileWriteException>().having(
          (e) => e.failure,
          'failure',
          ProjectFileWriteFailure.timeout,
        ),
      ),
    );
    await until(() => handle.current.phase == SessionLivePhase.live, 'back2');

    final port = handle.terminalFor(fake.project)!;
    fake.failNext('process/spawn', FakeFailure.refused);
    await expectLater(
      port.open(),
      throwsA(
        isA<SessionTerminalException>().having(
          (e) => e.failure,
          'failure',
          SessionTerminalFailure.refused,
        ),
      ),
    );
    expect(port.current, isNull);
    final terminal = await port.open();
    await _waitFor(() => terminal.phase == SessionTerminalPhase.live, 'live');
    expect(terminal.cursor, 0);
    expect(terminal.phases, emitsInOrder([SessionTerminalPhase.exited]));
    await terminal.reconnect();
    fake.failNext('process/resizePty', FakeFailure.refused);
    await terminal.resize(cols: 100, rows: 30);
    await terminal.sendBytes(utf8.encode('echo bytes\n'));
    fake.failNext('process/kill', FakeFailure.refused);
    await port.closeTerminal();
    expect(terminal.phase, SessionTerminalPhase.exited);
    await expectLater(
      terminal.reconnect(),
      throwsA(
        isA<SessionTerminalException>().having(
          (e) => e.failure,
          'failure',
          SessionTerminalFailure.notFound,
        ),
      ),
    );
    final second = await port.open();
    await _waitFor(() => second.phase == SessionTerminalPhase.live, 'second');
    fake.failNext('process/kill', FakeFailure.drop);
    await expectLater(
      second.detach(),
      throwsA(
        isA<SessionTerminalException>().having(
          (e) => e.failure,
          'failure',
          SessionTerminalFailure.unavailable,
        ),
      ),
    );
    handle.close();
    await expectLater(
      port.open(),
      throwsA(
        isA<SessionTerminalException>().having(
          (e) => e.failure,
          'failure',
          SessionTerminalFailure.unavailable,
        ),
      ),
    );
  });

  test('callOnTurn gives up at once when the turn is already over', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final servers = serversOf(fake);
    final lease = servers.acquire(codexProfile, codexCredential);
    addTearDown(lease.release);
    final harness = lease.server.harness;
    final session = SessionRef(harness.host, harness.harness, 't');
    fake.failNext('turn/interrupt', FakeFailure.refused);
    await expectLater(
      lease.server.callOnTurn(
        session,
        'gone-turn',
        'turn/interrupt',
        () => lease.server.link.call('turn/interrupt', const {}),
      ),
      throwsA(
        isA<CodexCallException>().having(
          (e) => e.failure,
          'failure',
          CodexCallFailure.refused,
        ),
      ),
    );
  });
}
