part of 'codex_fake_scenarios.dart';

String _originFor(EndpointProfile profile) =>
    '${profile.endpoint}#${profile.bindingRevision}';

void _fakeCodexRegression2() {
  test('terminal spawn races and old detach', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig);
    final port = handle.terminalFor(fake.project)!;
    fake.spawnExitBeforeAnswer = 7;
    final ended = await port.open();
    expect(ended.phase, SessionTerminalPhase.exited);
    expect(ended.exitCode, 7);
    expect(port.current, isNull);

    final closingFake = FakeCodex();
    addTearDown(closingFake.stop);
    final closingRig = _Rig(closingFake);
    addTearDown(closingRig.close);
    final closingHandle = await _create(closingRig);
    final closingPort = closingHandle.terminalFor(closingFake.project)!;
    final gate = Completer<void>();
    closingFake.spawnGate = gate;
    final opening = closingPort.open();
    await _waitFor(
      () => closingFake.receivedCount('process/spawn') == 1,
      'spawn asked',
    );
    await closingPort.closeTerminal();
    gate.complete();
    await expectLater(
      opening,
      throwsA(
        isA<SessionTerminalException>().having(
          (e) => e.failure,
          'failure',
          SessionTerminalFailure.stale,
        ),
      ),
    );
    await _waitFor(() => closingFake.activeProcesses == 0, 'killed');

    final detachFake = FakeCodex();
    addTearDown(detachFake.stop);
    final detachRig = _Rig(detachFake);
    addTearDown(detachRig.close);
    final detachHandle = await _create(detachRig);
    final detachPort = detachHandle.terminalFor(detachFake.project)!;
    final old = await detachPort.open();
    await _waitFor(() => old.phase == SessionTerminalPhase.live, 'old live');
    detachFake.dropLastConnection();
    await _waitFor(() => old.phase == SessionTerminalPhase.stale, 'old stale');
    await until(
      () => detachHandle.current.phase == SessionLivePhase.live,
      'back',
    );
    final current = await detachPort.open();
    await _waitFor(
      () => current.phase == SessionTerminalPhase.live,
      'new live',
    );
    expect(detachPort.current, same(current));
    await old.detach();
    expect(detachPort.current, same(current));
    expect(current.phase, SessionTerminalPhase.live);
    expect(detachFake.activeProcesses, 1);
    await detachPort.closeTerminal();
  });

  test(
    'outbox take-back keeps attachments and mentions; pinning lasts',
    () async {
      final fake = FakeCodex();
      addTearDown(fake.stop);
      final store = MemoryAttachmentBlobStore(maxBytes: 10);
      final rig = _Rig(fake, blobs: store);
      addTearDown(rig.close);
      final handle = await _create(rig);
      await _send(handle, 'SCRIPT:slow');
      await until(() => _rows(handle).length == 2, 'answering');
      final put = await store.putBytes(Uint8List.fromList(utf8.encode('note')));
      final draft = PromptDraft(
        text: 'SCRIPT:text',
        attachments: [
          AttachmentRef(
            id: 'note',
            name: 'note.txt',
            mimeType: 'text/plain',
            content: OutputRef(id: 'local:${put.sha256}'),
          ),
        ],
        mentions: [
          MentionRef(
            id: 'm1',
            kind: const OpenValue.known(MentionKind.skill),
            label: 'demo-skill',
            target: '/fake/home/skills/demo/SKILL.md',
          ),
        ],
      );
      final id = mintCommandId();
      final queued = await handle.outbox!.submit(
        session: handle.session,
        commandId: id,
        draft: draft,
        delivery: Delivery.queue,
      );
      expect(queued.entry!.state, SubmissionKind.admitted);
      await until(() => handle.current.state!.pending.length == 1, 'pending');
      expect(await store.readBytes(put.sha256), isNotNull);
      await store.putBytes(Uint8List.fromList(List.filled(8, 1)));
      expect(await store.readBytes(put.sha256), isNotNull);
      final back = await handle.outbox!.cancel(
        handle.session,
        id,
        takeBack: true,
      );
      expect(back.entry!.takenBack, isTrue);
      expect(back.entry!.attachments, hasLength(1));
      expect(back.entry!.attachments.single.id, 'note');
      expect(back.entry!.mentions, draft.mentions);
      expect(await store.readBytes(put.sha256), isNotNull);
      expect(await handle.outbox!.dismiss(handle.session, id), isTrue);
      await store.putBytes(Uint8List.fromList(List.filled(8, 2)));
      expect(await store.readBytes(put.sha256), isNull);
    },
  );

  test(
    'outbox makes room when storage is full or past the entry limit',
    () async {
      final fullFake = FakeCodex();
      addTearDown(fullFake.stop);
      final store = _SizedPayloadStore();
      final fullRig = _Rig(fullFake, payloads: store);
      addTearDown(fullRig.close);
      final fullHandle = await _create(fullRig);
      await _send(fullHandle, 'SCRIPT:text ${'x' * 200}');
      await until(() => _rows(fullHandle).length == 4, 'first answer');
      final firstEntries = await fullHandle.outbox!.entries(fullHandle.session);
      expect(firstEntries.single.state, SubmissionKind.delivered);
      final key = 'cw2.codexOutbox.${codexProfile.id}';
      store.maxChars = store.values[key]!.length + 10;
      final second = await fullHandle.outbox!.submit(
        session: fullHandle.session,
        commandId: mintCommandId(),
        draft: PromptDraft(text: 'SCRIPT:text'),
        delivery: Delivery.immediate,
      );
      expect(second.entry, isNotNull, reason: second.refusal);
      final after = await fullHandle.outbox!.entries(fullHandle.session);
      expect(after.single.commandId, second.entry!.commandId);
      expect(
        after.any((entry) => entry.commandId == firstEntries.single.commandId),
        isFalse,
      );

      final limitFake = FakeCodex();
      addTearDown(limitFake.stop);
      final limitRig = _Rig(limitFake);
      addTearDown(limitRig.close);
      final limitHandle = await _create(limitRig);
      final limitKey = 'cw2.codexOutbox.${codexProfile.id}';
      final stamp = DateTime.utc(2026, 12, 17).toIso8601String();
      await limitRig.payloads.write(
        limitKey,
        jsonEncode({
          'version': 1,
          'entries': [
            for (var i = 0; i < 50; i++)
              {
                'thread': limitHandle.session.nativeId,
                'id': 'cmd_old_$i',
                'text': 'old $i',
                'origin': _originFor(codexProfile),
                'delivery': 'immediate',
                'state': 'delivered',
                'created': stamp,
                'updated': stamp,
                'fence': 'none',
                'takenBack': false,
                'forwarded': false,
              },
          ],
        }),
      );
      final newId = mintCommandId();
      final newest = await limitHandle.outbox!.submit(
        session: limitHandle.session,
        commandId: newId,
        draft: PromptDraft(text: 'SCRIPT:text'),
        delivery: Delivery.immediate,
      );
      expect(newest.entry, isNotNull, reason: newest.refusal);
      final kept = await limitHandle.outbox!.entries(limitHandle.session);
      expect(kept, hasLength(50));
      expect(kept.any((entry) => entry.commandId == newId), isTrue);
      expect(
        kept.any((entry) => entry.commandId == const CommandId('cmd_old_0')),
        isFalse,
      );
    },
  );

  test(
    'outbox store answering null but containing the key is unreadable',
    () async {
      final fake = FakeCodex();
      addTearDown(fake.stop);
      final rig = _Rig(fake, payloads: _NullContainsStore());
      addTearDown(rig.close);
      final handle = await _create(rig);
      final refused = await handle.outbox!.submit(
        session: handle.session,
        commandId: mintCommandId(),
        draft: PromptDraft(text: 'SCRIPT:text'),
        delivery: Delivery.immediate,
      );
      expect(refused.refusal, 'unreadable');
      expect(fake.turnStartFrames, 0);
      final rec = await handle.outbox!.reconcile(
        handle.session,
        mintCommandId(),
      );
      expect(rec.refusal, 'unreadable');
    },
  );

  test('outbox two submits with one id send once', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig);
    final id = mintCommandId();
    final results = await Future.wait([
      for (var i = 0; i < 2; i++)
        handle.outbox!.submit(
          session: handle.session,
          commandId: id,
          draft: PromptDraft(text: 'SCRIPT:text'),
          delivery: Delivery.immediate,
        ),
    ]);
    expect(fake.turnStartFrames, 1);
    expect(results.map((r) => r.entry?.commandId), everyElement(id));
    expect(results.where((r) => r.sent), hasLength(1));
  });

  test('a send goes on after its conversation closes, and one opened again '
      'keeps its record', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig);
    final ref = handle.session;
    // Nothing else holds the connection.
    rig.catalog.close();
    rig.actions.close();
    final gate = fake.turnGate = Completer<void>();
    final outbox = handle.outbox!;
    final id = mintCommandId();
    final sending = outbox.submit(
      session: ref,
      commandId: id,
      draft: PromptDraft(text: 'SCRIPT:text'),
      delivery: Delivery.immediate,
    );
    await _waitFor(() => fake.receivedCount('turn/start') == 1, 'sending');
    handle.close();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final again = await _open(rig, ref);
    await until(() => again.current.phase == SessionLivePhase.live, 'live');
    expect(
      (await again.outbox!.entries(ref)).single.state,
      SubmissionKind.sending,
    );
    gate.complete();
    expect((await sending).entry!.state, SubmissionKind.admitted);
    await until(() => _rows(again).length == 4, 'answered');
    expect(
      (await again.outbox!.entries(ref)).single.state,
      SubmissionKind.delivered,
    );
    expect(fake.receivedCount('turn/start'), 1);
  });

  test('two outboxes of one server keep one list', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final first = await _create(rig);
    final old = first.outbox!;
    await _send(first, 'SCRIPT:text');
    final ref = first.session;
    first.close();
    final again = await _open(rig, ref);
    await until(() => again.current.phase == SessionLivePhase.live, 'live');
    expect(identical(again.outbox, old), isFalse);
    final id = (await _send(again, 'SCRIPT:text two')).id;
    final known = (await old.entries(ref)).first.commandId;
    expect(await old.dismiss(ref, known), isTrue);
    expect((await again.outbox!.entries(ref)).single.commandId, id);
  });

  test('a prompt being cancelled is not sent another way', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig);
    await _send(handle, 'SCRIPT:slow');
    await until(() => _rows(handle).length == 2, 'answering');
    final id = (await _send(
      handle,
      'SCRIPT:text queued',
      delivery: Delivery.queue,
    )).id;
    final outbox = handle.outbox!;
    fake.failNext('thread/queue/delete', FakeFailure.refused);
    final kept = await outbox.cancel(handle.session, id);
    expect(kept.entry!.fence, CancellationFence.requested);
    final steers = fake.receivedCount('turn/steer');
    final moved = await outbox.switchDelivery(
      handle.session,
      id,
      Delivery.steer,
    );
    expect(moved.refusal, 'notPending');
    expect(fake.receivedCount('turn/steer'), steers);
    // Asked once more, it goes.
    final gone = await outbox.cancel(handle.session, id);
    expect(gone.entry!.state, SubmissionKind.cancelled);
  });

  test('a prompt that never left the queue is still a queued one', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig);
    await _send(handle, 'SCRIPT:slow');
    await until(() => _rows(handle).length == 2, 'answering');
    final id = (await _send(
      handle,
      'SCRIPT:text queued',
      delivery: Delivery.queue,
    )).id;
    // The connection goes instead of the answer.
    fake.failNext('thread/queue/delete', FakeFailure.drop);
    final moved = await handle.outbox!.switchDelivery(
      handle.session,
      id,
      Delivery.steer,
    );
    expect(moved.entry!.state, SubmissionKind.admitted);
    expect(moved.entry!.delivery, Delivery.queue);
    expect(fake.receivedCount('turn/steer'), 0);
  });

  test('prompts saved without their server belong to another one', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig);
    final stamp = DateTime.utc(2026, 12, 17).toIso8601String();
    await rig.payloads.write(
      'cw2.codexOutbox.${codexProfile.id}',
      jsonEncode({
        'version': 1,
        'entries': [
          {
            'thread': handle.session.nativeId,
            'id': 'cmd_old',
            'text': 'old',
            'delivery': 'queue',
            'state': 'admitted',
            'created': stamp,
            'updated': stamp,
            'fence': 'none',
            'takenBack': false,
            'forwarded': false,
          },
        ],
      }),
    );
    final entries = await handle.outbox!.entries(handle.session);
    expect(entries.single.source, OutboxSource.changed);
    expect((await _send(handle, 'SCRIPT:text')).state, isNotNull);
  });

  test('switchDelivery leaves queue untouched when queue list fails', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig);
    await _send(handle, 'SCRIPT:slow');
    await until(() => _rows(handle).length == 2, 'answering');
    final id = mintCommandId();
    await handle.outbox!.submit(
      session: handle.session,
      commandId: id,
      draft: PromptDraft(text: 'SCRIPT:text queued'),
      delivery: Delivery.queue,
    );
    await until(() => handle.current.state!.pending.length == 1, 'pending');
    final deletes = fake.receivedCount('thread/queue/delete');
    final steers = fake.receivedCount('turn/steer');
    fake.failNext('thread/queue/list', FakeFailure.refused);
    final moved = await handle.outbox!.switchDelivery(
      handle.session,
      id,
      Delivery.steer,
    );
    expect(moved.entry!.state, SubmissionKind.admitted);
    expect(moved.entry!.delivery, Delivery.queue);
    expect(fake.receivedCount('thread/queue/delete'), deletes);
    expect(fake.receivedCount('turn/steer'), steers);
    expect(handle.current.state!.pending.length, 1);
  });

  test(
    'outbox entries of another binding are changed and refuse cancel',
    () async {
      final fake = FakeCodex();
      addTearDown(fake.stop);
      final rig = _Rig(fake);
      addTearDown(rig.close);
      final handle = await _create(rig);
      final stamp = DateTime.utc(2026, 12, 17).toIso8601String();
      await rig.payloads.write(
        'cw2.codexOutbox.${codexProfile.id}',
        jsonEncode({
          'version': 1,
          'entries': [
            {
              'thread': handle.session.nativeId,
              'id': 'cmd_foreign',
              'text': 'foreign',
              'origin': 'ssh://elsewhere:22/#3',
              'delivery': 'queue',
              'state': 'admitted',
              'created': stamp,
              'updated': stamp,
              'fence': 'none',
              'takenBack': false,
              'forwarded': false,
            },
          ],
        }),
      );
      final entries = await handle.outbox!.entries(handle.session);
      expect(entries.single.source, OutboxSource.changed);
      expect(
        (await handle.outbox!.cancel(
          handle.session,
          const CommandId('cmd_foreign'),
        )).refusal,
        'sourceChanged',
      );
      expect(
        (await handle.outbox!.switchDelivery(
          handle.session,
          const CommandId('cmd_foreign'),
          Delivery.steer,
        )).refusal,
        'sourceChanged',
      );
    },
  );

  test('partial reconcile keeps the conversations left out', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final other = EndpointProfile(
      id: 'profile_other',
      label: 'Other',
      endpoint: Uri.parse('ssh://other:22/'),
      harnessKind: 'codex',
    );
    rig.directory.reconcileProfiles(
      profiles: [codexProfile, other],
      credentials: {
        codexProfile.id: codexCredential,
        other.id: codexCredential,
      },
      available: true,
    );
    final handle = await _create(rig);
    rig.directory.reconcileProfiles(
      profiles: [other],
      credentials: {other.id: codexCredential},
      available: true,
      complete: false,
    );
    await fake.pause(const Duration(milliseconds: 20));
    expect(handle.current.phase, SessionLivePhase.live);
    final again = await _open(rig, handle.session);
    await until(() => again.current.phase == SessionLivePhase.live, 'again');
  });

  test(
    'additionalPermissions is not auto approved and its card lists them',
    () async {
      final fake = FakeCodex();
      addTearDown(fake.stop);
      final rig = _Rig(fake);
      addTearDown(rig.close);
      rig.mode.mode = PermissionMode.allowAll;
      final handle = await _create(rig);
      await _send(handle, 'SCRIPT:permissions');
      await until(() => handle.current.state!.interactions.isNotEmpty, 'asked');
      await fake.pause(const Duration(milliseconds: 30));
      final request = handle.current.state!.interactions.single;
      expect(request.automaticChoice, isNull);
      final subject = request.subject!.value! as Map;
      expect(subject['command'], 'echo outside');
      final resources = (subject['resources']! as List).cast<String>();
      expect(
        resources,
        containsAll(['write: /outside.txt', 'read: /etc/hosts', 'network']),
      );
      await handle.reply(
        request: request,
        response: ApprovalResponse('cancel'),
        id: mintCommandId(),
      );
      await until(
        () => handle.current.state!.interactions.isEmpty && !handle.canStop,
        'done',
      );
    },
  );

  test(
    'an answered approval stays busy when another conversation changes',
    () async {
      final fake = FakeCodex();
      addTearDown(fake.stop);
      final rig = _Rig(fake);
      addTearDown(rig.close);
      final first = await _create(rig);
      final second = await _create(rig);
      await _send(first, fake.escalated('echo one'));
      await until(() => first.current.state!.interactions.isNotEmpty, 'asked');
      final request = first.current.state!.interactions.single;
      fake.holdClientReplies = true;
      await first.reply(
        request: request,
        response: ApprovalResponse('cancel'),
        id: mintCommandId(),
      );
      expect(first.replyState(request.id).busy, isTrue);
      await _send(second, 'SCRIPT:text');
      await until(() => _rows(second).length == 4 && !second.canStop, 'other');
      expect(first.replyState(request.id).busy, isTrue);
    },
  );

  test('history pages go oldest to newest across pages', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig);
    fake.seedTurns(handle.session.nativeId, 25, prefix: 'history');
    final history = CodexHistorySource(
      codexProfile,
      codexCredential,
      handle.session,
      servers: rig.servers,
    );
    addTearDown(history.close);
    final first = await history.read().result;
    expect(first.page.items.whereType<UserInput>().map((turn) => turn.text), [
      for (var i = 0; i < 20; i++) 'history $i',
    ]);
    expect(first.page.nextCursor, isNotNull);
    final second = await history.read(cursor: first.page.nextCursor).result;
    expect(second.page.items.whereType<UserInput>().map((turn) => turn.text), [
      for (var i = 20; i < 25; i++) 'history $i',
    ]);
    expect(second.page.nextCursor, isNull);
  });

  test('NoSshDirectory and ssh routing answer unsupportedPlatform', () async {
    const noSsh = NoSshDirectory();
    final session = SessionRef(
      HostId(codexProfile.id),
      HarnessInstanceId(codexProfile.id),
      't',
    );
    for (final call in [
      () => noSsh.open(
        profile: codexProfile,
        credential: codexCredential,
        session: session,
      ),
      () => noSsh.catalogChanges(
        profile: codexProfile,
        credential: codexCredential,
      ),
    ]) {
      await expectLater(
        call(),
        throwsA(
          isA<SessionLiveException>().having(
            (e) => e.failure,
            'failure',
            SessionLiveFailure.unsupportedPlatform,
          ),
        ),
      );
    }
    noSsh.reconcileProfiles(
      profiles: [codexProfile],
      credentials: {codexProfile.id: codexCredential},
      available: true,
    );
    noSsh.wake(resumed: true);
    await noSsh.close();
    final spy = _SpyDirectory();
    final routed = RoutedLiveDirectory(web: spy, ssh: noSsh);
    await expectLater(
      routed.open(
        profile: codexProfile,
        credential: codexCredential,
        session: session,
      ),
      throwsA(
        isA<SessionLiveException>().having(
          (e) => e.failure,
          'failure',
          SessionLiveFailure.unsupportedPlatform,
        ),
      ),
    );
    expect(spy.opened, isEmpty);
    await expectLater(
      routed.catalogChanges(profile: codexProfile, credential: codexCredential),
      throwsA(
        isA<SessionLiveException>().having(
          (e) => e.failure,
          'failure',
          SessionLiveFailure.unsupportedPlatform,
        ),
      ),
    );
    final (phase, failure) = codexRefusal(
      const EndpointAssessment(EndpointStatus.sshUnsupported),
    );
    expect(phase, SessionLivePhase.incompatible);
    expect(failure, SessionLiveFailure.unsupportedPlatform);
  });

  test('projects come from more than one hundred threads', () async {
    final fake = FakeCodex();
    const png =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
    final batches = <List<String>>[];
    fake.runIcons = (roots, timeout) async {
      batches.add(roots);
      return '${roots.indexOf('/fake/old') + 1} $png\n';
    };
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    fake.seedThread('/fake/old', name: 'old');
    for (var i = 0; i < 100; i++) {
      fake.seedThread('/fake/project', name: 'p$i');
    }
    final projects = await rig.catalog.projects().result;
    expect(batches.single, unorderedEquals(['/fake/project', '/fake/old']));
    final icons = {for (final p in projects) p.ref.canonicalDirectory: p.icon};
    expect(icons['/fake/old']?.data?.contentAsBytes(), base64Decode(png));
    expect(icons['/fake/project'], isNull);
    expect(
      projects.map((project) => project.ref.canonicalDirectory),
      containsAll(['/fake/project', '/fake/old']),
    );
  });

  test('failed favicon discovery keeps the projects visible', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    fake.runIcons = (_, _) async => throw TimeoutException('icons');
    final rig = _Rig(fake);
    addTearDown(rig.close);
    fake.seedThread('/fake/project', name: 'one');
    final project = (await rig.catalog.projects().result).single;
    expect(project.ref.canonicalDirectory, '/fake/project');
    expect(project.icon, isNull);
  });

  test('a failed model list says serviceUnavailable, not loading', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    fake.failNext('model/list', FakeFailure.refused);
    final handle = await _create(rig);
    await _waitFor(() => !handle.selectionState.loading, 'settled');
    expect(
      handle.selectionState.modelUnavailable,
      SessionSelectionUnavailable.serviceUnavailable,
    );
    expect(handle.selectionState.models, isEmpty);
  });
}

final class _SizedPayloadStore implements PayloadStore {
  final values = <String, String>{};
  int maxChars = 1 << 20;
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<bool> contains(String key) async => values.containsKey(key);
  @override
  Future<PayloadWriteResult> write(String key, String value) async {
    if (value.length > maxChars) return PayloadWriteResult.refusedOversized;
    final existed = values.containsKey(key);
    values[key] = value;
    return existed ? PayloadWriteResult.unchanged : PayloadWriteResult.written;
  }

  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }
}

final class _NullContainsStore implements PayloadStore {
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<bool> contains(String key) async => true;
  @override
  Future<PayloadWriteResult> write(String key, String value) async =>
      PayloadWriteResult.written;
  @override
  Future<void> remove(String key) async {}
}
