part of 'codex_fake_scenarios.dart';

void _fakeCodexRegression() {
  test('undo cuts turns past the page, notice first, and refusals', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final made = await rig.actions.create(directory: fake.project);
    fake.seedTurns(made.session!.nativeId, 26, prefix: 'message');
    final handle = await _open(rig, made.session!);
    await until(() => handle.current.phase == SessionLivePhase.live, 'live');
    await _waitFor(
      () => handle.current.state!.timeline.whereType<UserInput>().length == 20,
      'page',
    );
    List<UserInput> turns() =>
        handle.current.state!.timeline.whereType<UserInput>().toList();
    expect(turns().last.text, 'message 25');
    final first = await (handle.turnActions! as SessionConversationRevert)
        .stageConversation(turns().last.id, id: mintCommandId());
    expect(first.applied, isTrue);
    expect(first.restored!.text, 'message 25');
    await _waitFor(
      () => turns().every((turn) => turn.text != 'message 25'),
      'cut normal',
    );
    await _waitFor(() => turns().last.text == 'message 24', 'next page');
    fake.revertNoticeFirst = true;
    final second = await handle.turnActions!.stage(
      turns().last.id,
      id: mintCommandId(),
    );
    expect(second.applied, isTrue);
    expect(second.restored!.text, 'message 24');
    await _waitFor(
      () => turns().every((turn) => turn.text != 'message 24'),
      'cut notice first',
    );
    await _waitFor(() => turns().last.text == 'message 23', 'second page');
    final rowsBefore = _rows(handle);
    fake.failNext('thread/revert', FakeFailure.refused);
    final refused = await handle.turnActions!.stage(
      turns().last.id,
      id: mintCommandId(),
    );
    expect(refused.applied, isFalse);
    expect(refused.receipt?.state.known, ReceiptState.rejected);
    expect(_rows(handle), rowsBefore);
    expect(turns().last.text, 'message 23');
  });

  test(
    'a turn stopped with no answer can go back to the field (#682)',
    () async {
      final fake = FakeCodex();
      addTearDown(fake.stop);
      final rig = _Rig(fake);
      addTearDown(rig.close);
      final handle = await _create(rig);
      await _send(handle, 'SCRIPT:ask');
      SessionState state() => handle.current.state!;
      await until(
        () => stoppedPrompt(state(), ended: false)?.text == 'SCRIPT:ask',
        'running',
      );
      expect(stoppedPrompt(state(), ended: true), isNull);
      await handle.stop(id: mintCommandId());
      await until(
        () => stoppedPrompt(state(), ended: true) != null && !handle.canStop,
        'stopped',
      );
      final cut = await (handle.turnActions! as SessionConversationRevert)
          .stageConversation(
            stoppedPrompt(state(), ended: true)!.id,
            id: mintCommandId(),
          );
      expect(cut.applied, isTrue);
      expect(handle.turnActions!.state.staged, isFalse);
      expect(state().timeline.whereType<UserInput>(), isEmpty);
    },
  );

  test('undo restores every text of a turn with a steer', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    Future<CodexLiveHandle> steered() async {
      final handle = await _create(rig);
      await _send(handle, 'SCRIPT:slow');
      await until(() => _rows(handle).length == 2, 'answering');
      await _send(handle, 'SCRIPT:text steered', delivery: Delivery.steer);
      await until(
        () => handle.current.state!.timeline.whereType<UserInput>().length == 2,
        'steered',
      );
      await handle.stop(id: mintCommandId());
      await until(
        () =>
            handle.current.state!.timeline
                .whereType<TurnOutcome>()
                .isNotEmpty &&
            !handle.canStop,
        'stopped',
      );
      return handle;
    }

    final handle = await steered();
    final target = handle.current.state!.timeline.whereType<UserInput>().first;
    // The cut a Stop asks for takes no other prompt along (#682).
    final rows = _rows(handle);
    for (final said
        in handle.current.state!.timeline.whereType<UserInput>().toList()) {
      final kept = await (handle.turnActions! as SessionConversationRevert)
          .stageConversation(said.id, id: mintCommandId());
      expect(kept.applied, isFalse);
      expect(kept.unavailable, SessionTurnUnavailable.targetUnknown);
    }
    expect(_rows(handle), rows);
    final result = await handle.turnActions!.stage(
      target.id,
      id: mintCommandId(),
    );
    expect(result.applied, isTrue);
    expect(result.restored!.text, 'SCRIPT:slow\n\nSCRIPT:text steered');
  });

  test(
    'known tells only live links; recovered and wake dial as they must',
    () async {
      final fake = FakeCodex();
      addTearDown(fake.stop);
      var attempts = 0;
      final servers = CodexServers(
        linger: Duration.zero,
        connect: (_, _) => CodexLink(
          clientVersion: '2',
          backoff: const [60],
          dial: () async {
            attempts++;
            return fake.dial();
          },
        ),
      );
      final lease = servers.acquire(codexProfile, codexCredential);
      addTearDown(lease.release);
      final link = lease.server.link;
      expect(
        servers.known(codexProfile.endpoint, codexCredential.secret),
        isNull,
      );
      await link.ready();
      expect(
        servers.known(codexProfile.endpoint, codexCredential.secret)?.canUse,
        isTrue,
      );
      fake.dropLastConnection();
      await until(() => link.phase == CodexLinkPhase.waiting, 'waiting');
      expect(
        servers.known(codexProfile.endpoint, codexCredential.secret),
        isNull,
      );
      link.wake();
      await until(() => link.phase == CodexLinkPhase.live, 'redial waiting');
      expect(attempts, 2);

      final fake2 = FakeCodex();
      addTearDown(fake2.stop);
      var attempts2 = 0;
      var refuse = true;
      final servers2 = CodexServers(
        linger: Duration.zero,
        connect: (_, _) => CodexLink(
          clientVersion: '2',
          backoff: const [60],
          dial: () async {
            attempts2++;
            if (refuse) {
              throw const CodexSshException(CodexSshFailure.refusedLogin);
            }
            return fake2.dial();
          },
        ),
      );
      final lease2 = servers2.acquire(codexProfile, codexCredential);
      addTearDown(lease2.release);
      final link2 = lease2.server.link;
      await until(() => link2.phase == CodexLinkPhase.refused, 'refused');
      expect(attempts2, 1);
      expect(
        servers2.known(codexProfile.endpoint, codexCredential.secret),
        isNull,
      );
      link2.wake();
      link2.wake(resumed: true);
      await fake2.pause(const Duration(milliseconds: 30));
      expect(attempts2, 1);
      refuse = false;
      servers2.recovered(codexProfile.endpoint, codexCredential.secret);
      await until(() => link2.phase == CodexLinkPhase.live, 'recovered');
      expect(attempts2, 2);
      expect(
        servers2.known(codexProfile.endpoint, codexCredential.secret)?.canUse,
        isTrue,
      );
    },
  );

  test(
    'a slot closes when its last holder leaves, not while open waits',
    () async {
      final fake = FakeCodex();
      addTearDown(fake.stop);
      final rig = _Rig(fake);
      addTearDown(rig.close);
      final made = await rig.actions.create(directory: fake.project);
      rig.actions.close();
      rig.catalog.close();
      final first = await _open(rig, made.session!);
      await until(() => first.current.phase == SessionLivePhase.live, 'live');
      final initialized = fake.receivedCount('initialize');
      first.close();
      await fake.pause(const Duration(milliseconds: 20));
      final second = await _open(rig, made.session!);
      await until(() => second.current.phase == SessionLivePhase.live, 'live2');
      expect(fake.receivedCount('initialize'), greaterThan(initialized));
      final feed = await rig.directory.catalogChanges(
        profile: codexProfile,
        credential: codexCredential,
      );
      final withFeed = fake.receivedCount('initialize');
      second.close();
      await fake.pause(const Duration(milliseconds: 20));
      final third = await _open(rig, made.session!);
      await until(() => third.current.phase == SessionLivePhase.live, 'live3');
      expect(fake.receivedCount('initialize'), withFeed);
      feed.close();
      third.close();
      await fake.pause(const Duration(milliseconds: 20));
      final fourth = await _open(rig, made.session!);
      await until(() => fourth.current.phase == SessionLivePhase.live, 'live4');
      expect(fake.receivedCount('initialize'), greaterThan(withFeed));
      fourth.close();
      await fake.pause(const Duration(milliseconds: 20));

      final slowFake = FakeCodex();
      addTearDown(slowFake.stop);
      final gate = Completer<void>();
      var hold = false;
      var dials = 0;
      final servers = CodexServers(
        linger: Duration.zero,
        connect: (_, _) => CodexLink(
          clientVersion: '2',
          backoff: const [60],
          dial: () async {
            dials++;
            if (hold) await gate.future;
            return slowFake.dial();
          },
        ),
      );
      final directory = CodexLiveDirectory(
        servers: servers,
        permissionModes: FixedMode(PermissionMode.ask),
        payloads: PreferencesPayloadStore(
          V2MetadataStore(backend: FakeMetadataBackend()),
        ),
        now: slowFake.now,
      );
      final actions = CodexActionSource(
        codexProfile,
        codexCredential,
        servers: servers,
      );
      addTearDown(() async {
        actions.close();
        await directory.close();
        if (!gate.isCompleted) gate.complete();
      });
      final created = await actions.create(directory: slowFake.project);
      final open =
          await directory.open(
                profile: codexProfile,
                credential: codexCredential,
                session: created.session!,
              )
              as CodexLiveHandle;
      await until(() => open.current.phase == SessionLivePhase.live, 'initial');
      hold = true;
      slowFake.dropLastConnection();
      await until(
        () => open.current.phase == SessionLivePhase.reconnecting,
        'reconnecting',
      );
      final waiting = directory.open(
        profile: codexProfile,
        credential: codexCredential,
        session: created.session!,
      );
      await slowFake.pause(const Duration(milliseconds: 20));
      open.close();
      gate.complete();
      final again = await waiting as CodexLiveHandle;
      await until(() => again.current.phase == SessionLivePhase.live, 'again');
      expect(again.current.phase, SessionLivePhase.live);
      expect(dials, 2);
      again.close();
      await slowFake.pause(const Duration(milliseconds: 20));
    },
  );

  test(
    'a lost steer stays uncertain until delivered; an endless scan too',
    () async {
      final fake = FakeCodex();
      addTearDown(fake.stop);
      final rig = _Rig(fake);
      addTearDown(rig.close);
      final handle = await _create(rig);
      await _send(handle, 'SCRIPT:slow');
      await until(() => _rows(handle).length == 2, 'answering');
      fake.loseNextTurnSteer();
      final id = mintCommandId();
      final sent = await handle.outbox!.submit(
        session: handle.session,
        commandId: id,
        draft: PromptDraft(text: 'SCRIPT:text steer lost'),
        delivery: Delivery.steer,
      );
      expect(sent.entry!.state, SubmissionKind.uncertain);
      fake.advanceTime(const Duration(seconds: 3));
      final whileRunning = await handle.outbox!.reconcile(handle.session, id);
      expect(whileRunning.entry!.state, SubmissionKind.uncertain);
      await until(() => handle.current.phase == SessionLivePhase.live, 'back');
      await handle.stop(id: mintCommandId());
      await until(
        () =>
            handle.current.state!.timeline
                .whereType<TurnOutcome>()
                .isNotEmpty &&
            !handle.canStop,
        'stopped',
      );
      final found = await handle.outbox!.reconcile(handle.session, id);
      expect(found.entry!.state, SubmissionKind.delivered);
      expect(fake.receivedCount('turn/steer'), 1);

      final scanFake = FakeCodex();
      addTearDown(scanFake.stop);
      final scanRig = _Rig(scanFake);
      addTearDown(scanRig.close);
      final scanHandle = await _create(scanRig);
      scanFake.loseNextTurnStart(take: false);
      final scanId = mintCommandId();
      final lost = await scanHandle.outbox!.submit(
        session: scanHandle.session,
        commandId: scanId,
        draft: PromptDraft(text: 'SCRIPT:text absent'),
        delivery: Delivery.immediate,
      );
      expect(lost.entry!.state, SubmissionKind.uncertain);
      scanFake.advanceTime(const Duration(seconds: 3));
      scanFake.endlessTurnPages = true;
      final scanned = await scanHandle.outbox!.reconcile(
        scanHandle.session,
        scanId,
      );
      expect(scanned.entry!.state, SubmissionKind.uncertain);
    },
  );

  test('a dropped page read asks for fewer turns next time', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final threadId = fake.seedThread(fake.project, name: 'paged');
    fake.seedTurns(threadId, 1, prefix: 'message');
    final harness = HarnessRef(
      HostId(codexProfile.id),
      HarnessInstanceId(codexProfile.id),
    );
    final link = CodexLink(
      clientVersion: '2',
      dial: fake.dial,
      backoff: fake.backoff,
    );
    final sessions = CodexSessions(link: link, harness: harness);
    addTearDown(link.close);
    addTearDown(sessions.close);
    await link.ready();
    final ref = SessionRef(harness.host, harness.harness, threadId);
    fake.holdNextResume = true;
    sessions.watch(ref);
    await _waitFor(
      () =>
          sessions.phase(ref) == CodexWatchPhase.reading &&
          fake.receivedCount('thread/resume') == 1,
      'reading',
    );
    fake.sendTooLarge();
    await until(
      () => sessions.phase(ref) == CodexWatchPhase.live,
      'live again',
    );
    final resumes = fake.framesOf('thread/resume');
    expect(resumes.length, greaterThanOrEqualTo(2));
    final page = (resumes.last['params']! as Map)['initialTurnsPage']! as Map;
    expect(page['limit'], 5);
  });

  test('a page cut off by a lost connection is asked for whole', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final made = await rig.actions.create(directory: fake.project);
    fake.seedTurns(made.session!.nativeId, 2);
    fake.holdNextResume = true;
    final handle = await _open(rig, made.session!);
    await _waitFor(() => fake.receivedCount('thread/resume') == 1, 'reading');
    fake.dropLastConnection();
    await until(() => handle.current.phase == SessionLivePhase.live, 'live');
    final page =
        (fake.framesOf('thread/resume').last['params']!
                as Map)['initialTurnsPage']!
            as Map;
    expect(page['limit'], 20);
  });

  test('turns cut while nobody listened leave the screen', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final other = CodexLink(
      clientVersion: '2',
      dial: fake.dial,
      backoff: fake.backoff,
    );
    addTearDown(other.close);
    await other.ready();
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final made = await rig.actions.create(directory: fake.project);
    fake.seedTurns(made.session!.nativeId, 30);
    final handle = await _open(rig, made.session!);
    await until(() => handle.current.phase == SessionLivePhase.live, 'live');
    List<UserInput> said() =>
        handle.current.state!.timeline.whereType<UserInput>().toList();
    final cut = said()[said().length - 2];
    fake.dropLastConnection();
    await other.call('thread/revert', {
      'threadId': made.session!.nativeId,
      'beforeTurnId': cut.turnId!.value,
    });
    await until(
      () =>
          handle.current.phase == SessionLivePhase.live &&
          said().last.text == 'message 27',
      'cut',
    );
  });

  test('create refuses when the settings update is refused', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    fake.failNext('thread/settings/update', FakeFailure.refused);
    final made = await rig.actions.create(
      directory: fake.project,
      title: 'Refused',
      initialSelection: const Selection(
        modelId: 'gpt-6-luna',
        modelVariant: 'low',
      ),
    );
    expect(made.outcome, SessionActionOutcome.rejected);
    expect(made.session, isNull);
    expect(fake.receivedCount('thread/name/set'), 0);
  });

  test('an unconfirmed selection settles once the link is back', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig);
    await until(() => handle.selectionState.models.isNotEmpty, 'models');
    fake.failNext('thread/settings/update', FakeFailure.drop);
    await handle.selectModel(
      modelId: 'gpt-6.2-astra',
      providerId: 'openai',
      variant: 'high',
      id: mintCommandId(),
    );
    await until(() => handle.current.phase == SessionLivePhase.live, 'back');
    await _waitFor(
      () =>
          handle.selectionState.phase == SessionSelectionPhase.idle &&
          handle.selectionState.notice == SessionSelectionNotice.none,
      'settled',
    );
    expect(handle.canChangeSelection, isTrue);
  });

  test(
    'search is scoped to its project and a failing list is caught',
    () async {
      final fake = FakeCodex();
      addTearDown(fake.stop);
      final rig = _Rig(fake);
      addTearDown(rig.close);
      final here = await rig.actions.create(
        directory: fake.project,
        title: 'Scoped',
      );
      final other = await rig.actions.create(
        directory: '/fake/other',
        title: 'Scoped',
      );
      final page = await rig.catalog
          .list(
            SessionQuery(
              search: 'Scoped',
              project: ProjectRef(rig.catalog.harness.host, fake.project),
            ),
          )
          .result;
      expect(page.items.map((row) => row.info.ref), contains(here.session));
      expect(
        page.items.map((row) => row.info.ref),
        isNot(contains(other.session)),
      );
      fake.failNext('thread/list', FakeFailure.refused);
      await expectLater(
        rig.catalog.list(SessionQuery(search: 'Scoped')).result,
        throwsA(
          isA<SessionCatalogException>().having(
            (e) => e.failure,
            'failure',
            SessionCatalogFailure.unavailable,
          ),
        ),
      );
      await fake.pause(const Duration(milliseconds: 20));
    },
  );
}
