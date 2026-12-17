part of 'codex_fake_scenarios.dart';

void _fakeCodexBasics() {
  test('a connection drop during a running turn recovers it', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig);
    await _send(handle, 'SCRIPT:slow');
    await until(() => _rows(handle).length == 2, 'answering');
    expect(handle.canStop, isTrue);
    fake.dropLastConnection();
    await until(
      () => fake.receivedCount('initialize') >= 2,
      'second connection',
    );
    await until(() => handle.current.phase == SessionLivePhase.live, 'back');
    expect(handle.canStop, isTrue);
    expect(
      _rows(handle).where((row) => row == 'user: SCRIPT:slow'),
      hasLength(1),
    );
    await handle.stop(id: mintCommandId());
    await until(
      () => !handle.canStop && _rows(handle).last == 'end: interrupted',
      'stopped',
    );
  });

  for (final take in [true, false]) {
    test('a lost turn/start answer: '
        '${take ? 'taken' : 'not taken'}, never sent twice', () async {
      final fake = FakeCodex();
      addTearDown(fake.stop);
      final rig = _Rig(fake);
      addTearDown(rig.close);
      final handle = await _create(rig);
      fake.loseNextTurnStart(take: take);
      final before = fake.turnStartFrames;
      final id = mintCommandId();
      final sent = await handle.outbox!.submit(
        session: handle.session,
        commandId: id,
        draft: PromptDraft(text: 'SCRIPT:text lost'),
        delivery: Delivery.immediate,
      );
      expect(sent.entry!.state, SubmissionKind.uncertain);
      fake.advanceTime(const Duration(seconds: 3));
      final found = await handle.outbox!.reconcile(handle.session, id);
      expect(
        found.entry!.state,
        take ? SubmissionKind.delivered : SubmissionKind.rejected,
      );
      expect(fake.turnStartFrames - before, 1);
      await until(() => handle.current.phase == SessionLivePhase.live, 'back');
      await fake.pause(const Duration(milliseconds: 100));
      expect(
        _rows(handle).where((row) => row == 'user: SCRIPT:text lost'),
        hasLength(take ? 1 : 0),
      );
    });
  }

  test('a refused login is authenticationRequired everywhere', () async {
    final servers = CodexServers(
      linger: Duration.zero,
      connect: (_, _) => CodexLink(
        clientVersion: '2',
        backoff: const [0],
        dial: () async =>
            throw const CodexSshException(CodexSshFailure.refusedLogin),
      ),
    );
    final mode = FixedMode(PermissionMode.ask);
    final directory = CodexLiveDirectory(
      servers: servers,
      permissionModes: mode,
      payloads: PreferencesPayloadStore(
        V2MetadataStore(backend: FakeMetadataBackend()),
      ),
    );
    final catalog = CodexCatalogSource(
      codexProfile,
      codexCredential,
      servers: servers,
    );
    final actions = CodexActionSource(
      codexProfile,
      codexCredential,
      servers: servers,
    );
    addTearDown(() async {
      catalog.close();
      actions.close();
      await directory.close();
    });
    final harness = HarnessRef(
      HostId(codexProfile.id),
      HarnessInstanceId(codexProfile.id),
    );
    final session = SessionRef(harness.host, harness.harness, 't1');
    await expectLater(
      directory.open(
        profile: codexProfile,
        credential: codexCredential,
        session: session,
      ),
      throwsA(
        isA<SessionLiveException>().having(
          (e) => e.failure,
          'failure',
          SessionLiveFailure.authenticationRequired,
        ),
      ),
    );
    await expectLater(
      catalog.list(SessionQuery()).result,
      throwsA(
        isA<SessionCatalogException>().having(
          (e) => e.failure,
          'failure',
          SessionCatalogFailure.authenticationRequired,
        ),
      ),
    );
    expect(
      (await actions.support()).reason,
      SessionActionReason.authenticationRequired,
    );
  });

  test('a server below the minimum version is incompatible', () async {
    final fake = FakeCodex(version: '0.165.9');
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final harness = HarnessRef(
      HostId(codexProfile.id),
      HarnessInstanceId(codexProfile.id),
    );
    final session = SessionRef(harness.host, harness.harness, 't1');
    await expectLater(
      rig.directory.open(
        profile: codexProfile,
        credential: codexCredential,
        session: session,
      ),
      throwsA(
        isA<SessionLiveException>().having(
          (e) => e.failure,
          'failure',
          SessionLiveFailure.incompatibleResponse,
        ),
      ),
    );
    await expectLater(
      rig.catalog.list(SessionQuery()).result,
      throwsA(
        isA<SessionCatalogException>().having(
          (e) => e.failure,
          'failure',
          SessionCatalogFailure.incompatibleResponse,
        ),
      ),
    );
    expect(
      (await rig.actions.support()).reason,
      SessionActionReason.versionUnverified,
    );
  });

  test('catalog failures are mapped to SessionCatalogFailure', () async {
    expect(
      codexCatalogFailure(
        const CodexCallException(CodexCallFailure.refused, 'x'),
        null,
      ),
      SessionCatalogFailure.unavailable,
    );
    expect(
      codexCatalogFailure(
        const CodexCallException(CodexCallFailure.unsupported, 'x'),
        null,
      ),
      SessionCatalogFailure.incompatibleResponse,
    );
    expect(
      codexCatalogFailure(
        const CodexCallException(CodexCallFailure.unanswered, 'x'),
        null,
      ),
      SessionCatalogFailure.timeout,
    );
    for (final status in [
      EndpointStatus.authenticationRequired,
      EndpointStatus.credentialUnusable,
      EndpointStatus.identityUnconfirmed,
      EndpointStatus.identityChanged,
    ]) {
      expect(
        codexCatalogFailure(
          const CodexCallException(CodexCallFailure.disconnected, 'x'),
          status,
        ),
        SessionCatalogFailure.authenticationRequired,
      );
    }
    for (final status in [
      EndpointStatus.belowMinimum,
      EndpointStatus.harnessMissing,
    ]) {
      expect(
        codexCatalogFailure(
          const CodexCallException(CodexCallFailure.disconnected, 'x'),
          status,
        ),
        SessionCatalogFailure.incompatibleResponse,
      );
    }
    expect(
      codexCatalogFailure(
        const CodexCallException(CodexCallFailure.disconnected, 'x'),
        EndpointStatus.sshUnsupported,
      ),
      SessionCatalogFailure.unsupportedPlatform,
    );
    expect(
      codexCatalogFailure(
        const CodexCallException(CodexCallFailure.disconnected, 'x'),
        EndpointStatus.unreachable,
      ),
      SessionCatalogFailure.connection,
    );

    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    fake.failNext('thread/list', FakeFailure.refused);
    await expectLater(
      rig.catalog.list(SessionQuery()).result,
      throwsA(
        isA<SessionCatalogException>().having(
          (e) => e.failure,
          'failure',
          SessionCatalogFailure.unavailable,
        ),
      ),
    );
    fake.failNext('thread/list', FakeFailure.unsupported);
    await expectLater(
      rig.catalog.list(SessionQuery()).result,
      throwsA(
        isA<SessionCatalogException>().having(
          (e) => e.failure,
          'failure',
          SessionCatalogFailure.incompatibleResponse,
        ),
      ),
    );
    final missing = SessionRef(
      rig.catalog.harness.host,
      rig.catalog.harness.harness,
      'missing',
    );
    await expectLater(
      rig.catalog.read(missing).result,
      throwsA(
        isA<SessionCatalogException>().having(
          (e) => e.failure,
          'failure',
          SessionCatalogFailure.notFound,
        ),
      ),
    );
    fake.failNext('thread/list', FakeFailure.drop);
    await expectLater(
      rig.catalog.list(SessionQuery()).result,
      throwsA(
        isA<SessionCatalogException>().having(
          (e) => e.failure,
          'failure',
          SessionCatalogFailure.timeout,
        ),
      ),
    );
  });

  test('reconcileProfiles closes a changed profile', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    rig.directory.reconcileProfiles(
      profiles: [codexProfile],
      credentials: {codexProfile.id: codexCredential},
      available: true,
    );
    final handle = await _create(rig);
    final changed = codexProfileWith(
      codexProfile.id,
      endpoint: 'ssh://other:22/',
    );
    rig.directory.reconcileProfiles(
      profiles: [changed],
      credentials: {codexProfile.id: codexCredential},
      available: true,
    );
    await until(
      () => handle.current.phase == SessionLivePhase.closed,
      'closed',
    );
    await expectLater(
      rig.directory.open(
        profile: codexProfile,
        credential: codexCredential,
        session: handle.session,
      ),
      throwsA(
        isA<SessionLiveException>().having(
          (e) => e.failure,
          'failure',
          SessionLiveFailure.sourceChanged,
        ),
      ),
    );
  });

  test('RoutedLiveDirectory sends each profile to its side', () async {
    final web = _SpyDirectory();
    final ssh = _SpyDirectory();
    final routed = RoutedLiveDirectory(web: web, ssh: ssh);
    final sshProfile = codexProfileWith('profile_ssh1');
    final webProfile = codexProfileWith(
      'profile_web1',
      endpoint: 'https://desk.example/',
    );
    final credentials = {
      sshProfile.id: codexCredential,
      webProfile.id: codexCredential,
    };
    routed.reconcileProfiles(
      profiles: [sshProfile, webProfile],
      credentials: credentials,
      available: true,
      changingProfile: sshProfile.id,
    );
    expect(ssh.reconciledProfiles, [
      [sshProfile.id],
    ]);
    expect(web.reconciledProfiles, [
      [webProfile.id],
    ]);
    await expectLater(
      routed.open(
        profile: sshProfile,
        credential: codexCredential,
        session: SessionRef(
          HostId(sshProfile.id),
          HarnessInstanceId(sshProfile.id),
          't',
        ),
      ),
      throwsA(isA<StateError>()),
    );
    expect(ssh.opened, [sshProfile.id]);
    expect(web.opened, isEmpty);
    await expectLater(
      routed.open(
        profile: webProfile,
        credential: codexCredential,
        session: SessionRef(
          HostId(webProfile.id),
          HarnessInstanceId(webProfile.id),
          't',
        ),
      ),
      throwsA(isA<StateError>()),
    );
    expect(web.opened, [webProfile.id]);
    await expectLater(
      routed.catalogChanges(profile: sshProfile, credential: codexCredential),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      routed.catalogChanges(profile: webProfile, credential: codexCredential),
      throwsA(isA<StateError>()),
    );
    expect(ssh.catalogued, [sshProfile.id]);
    expect(web.catalogued, [webProfile.id]);
    expect(
      await routed.kept(
        profile: sshProfile,
        session: SessionRef(
          HostId(sshProfile.id),
          HarnessInstanceId(sshProfile.id),
          't',
        ),
      ),
      isNull,
    );
    expect(ssh.keptProfiles, [sshProfile.id]);
    routed.wake(resumed: true);
    expect(ssh.wakes, [true]);
    expect(web.wakes, [true]);
    await routed.close();
    expect(ssh.closed, 1);
    expect(web.closed, 1);
  });

  test('outbox records survive a restart, sending becomes uncertain', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final payloads = PreferencesPayloadStore(
      V2MetadataStore(backend: FakeMetadataBackend()),
    );
    final first = _Rig(fake, payloads: payloads);
    final handle = await _create(first, title: 'Restart');
    final sent = await _send(handle, 'SCRIPT:text restart');
    expect(
      sent.state,
      anyOf(SubmissionKind.admitted, SubmissionKind.delivered),
    );
    await until(() => _rows(handle).length == 4, 'answer');
    expect(
      (await handle.outbox!.entries(handle.session)).single.state,
      SubmissionKind.delivered,
    );
    await first.close();

    final second = _Rig(fake, payloads: payloads);
    final reopened = await _open(second, handle.session);
    await until(() => reopened.current.phase == SessionLivePhase.live, 'live');
    final afterRestart = await reopened.outbox!.entries(handle.session);
    expect(afterRestart.single.commandId, sent.id);
    expect(afterRestart.single.state, SubmissionKind.delivered);
    await second.close();

    final key = 'cw2.codexOutbox.${codexProfile.id}';
    final raw = jsonDecode((await payloads.read(key))!) as Map<String, Object?>;
    final entries = (raw['entries']! as List).cast<Map<String, Object?>>();
    entries.add({
      'thread': handle.session.nativeId,
      'id': 'cmd_restart_sending',
      'text': 'unfinished',
      'delivery': 'immediate',
      'state': 'sending',
      'created': DateTime.utc(2026, 12, 17).toIso8601String(),
      'updated': DateTime.utc(2026, 12, 17).toIso8601String(),
      'fence': 'none',
      'takenBack': false,
      'forwarded': false,
    });
    await payloads.write(key, jsonEncode(raw));

    final third = _Rig(fake, payloads: payloads);
    addTearDown(third.close);
    final again = await _open(third, handle.session);
    await until(() => again.current.phase == SessionLivePhase.live, 'live');
    final settled = await again.outbox!.entries(handle.session);
    final unfinished = settled.singleWhere(
      (entry) => entry.commandId == const CommandId('cmd_restart_sending'),
    );
    expect(unfinished.state, SubmissionKind.uncertain);
    expect(unfinished.reason, 'restarted');
    expect(
      settled.singleWhere((entry) => entry.commandId == sent.id).state,
      SubmissionKind.delivered,
    );
  });

  test('the fake keeps the facts of Codex 0.173.0', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final link = CodexLink(
      clientVersion: '2',
      dial: fake.dial,
      backoff: fake.backoff,
    );
    addTearDown(link.close);
    await link.ready();
    final messages = <CodexMessage>[];
    final subscription = link.messages.listen(messages.add);
    addTearDown(subscription.cancel);

    await expectLater(
      link.call('codewalk/noSuchMethod', const {}),
      throwsA(
        isA<CodexCallException>().having(
          (e) => e.failure,
          'failure',
          CodexCallFailure.unsupported,
        ),
      ),
    );

    final started = await link.call('thread/start', {'cwd': fake.project});
    final freshId = (started['thread']! as Map)['id']! as String;
    expect((started['thread']! as Map)['preview'], '');
    final freshRead = await link.call('thread/read', {'threadId': freshId});
    expect((freshRead['thread']! as Map)['preview'], isNull);
    expect(freshRead.containsKey('model'), isFalse);
    expect(freshRead.containsKey('collaborationMode'), isFalse);
    await expectLater(
      link.call('thread/resume', {
        'threadId': freshId,
        'excludeTurns': true,
        'initialTurnsPage': {
          'limit': 20,
          'sortDirection': 'desc',
          'itemsView': 'full',
        },
      }),
      throwsA(
        isA<CodexCallException>().having(
          (e) => e.failure,
          'failure',
          CodexCallFailure.refused,
        ),
      ),
    );

    var completed = 0;
    Future<void> sendText(String clientId, String text) async {
      final before = completed;
      await link.call('turn/start', {
        'threadId': freshId,
        'clientUserMessageId': clientId,
        'input': [
          {'type': 'text', 'text': text},
        ],
      });
      await _waitFor(
        () =>
            messages
                .where(
                  (m) =>
                      m.method == 'turn/completed' &&
                      m.params['threadId'] == freshId,
                )
                .length >
            before,
        'turn completion',
      );
      completed++;
    }

    await sendText('same-id', 'SCRIPT:text');
    await sendText('same-id', 'SCRIPT:text');
    final listed = await link.call('thread/turns/list', {
      'threadId': freshId,
      'limit': 20,
      'itemsView': 'full',
    });
    final turns = (listed['data']! as List).cast<Map<String, Object?>>();
    expect(turns, hasLength(2));
    final sameClient = [
      for (final turn in turns)
        for (final item
            in (turn['items']! as List).cast<Map<String, Object?>>())
          if (item['type'] == 'userMessage' && item['clientId'] == 'same-id')
            item,
    ];
    expect(sameClient, hasLength(2));

    final busyStarted = await link.call('thread/start', {'cwd': fake.project});
    final busyId = (busyStarted['thread']! as Map)['id']! as String;
    final slow = await link.call('turn/start', {
      'threadId': busyId,
      'input': [
        {'type': 'text', 'text': 'SCRIPT:slow'},
      ],
    });
    final slowTurn = (slow['turn']! as Map)['id']! as String;
    final second = await link.call('turn/start', {
      'threadId': busyId,
      'clientUserMessageId': 'steer-start',
      'input': [
        {'type': 'text', 'text': 'SCRIPT:text'},
      ],
    });
    expect((second['turn']! as Map)['id'], slowTurn);
    final busyTurns = await link.call('thread/turns/list', {
      'threadId': busyId,
      'limit': 20,
      'itemsView': 'full',
    });
    final busyData = (busyTurns['data']! as List).cast<Map<String, Object?>>();
    expect(busyData, hasLength(1));
    expect(
      (busyData.single['items']! as List).cast<Map<String, Object?>>().where(
        (item) =>
            item['type'] == 'userMessage' && item['clientId'] == 'steer-start',
      ),
      hasLength(1),
    );
    await expectLater(
      link.call('turn/interrupt', {'threadId': busyId, 'turnId': slowTurn}),
      throwsA(
        isA<CodexCallException>()
            .having((e) => e.failure, 'failure', CodexCallFailure.refused)
            .having(
              (e) => e.message,
              'message',
              contains('no active turn to interrupt'),
            ),
      ),
    );
    expect(
      await link.call('turn/interrupt', {
        'threadId': busyId,
        'turnId': slowTurn,
      }),
      isEmpty,
    );
    await _waitFor(
      () => messages.any(
        (m) =>
            m.method == 'turn/completed' &&
            m.params['threadId'] == busyId &&
            ((m.params['turn'] as Map?)?['status'] == 'interrupted'),
      ),
      'interrupted turn',
    );

    Future<List<Map<String, Object?>>> turnsOf(String threadId) async {
      final answer = await link.call('thread/turns/list', {
        'threadId': threadId,
        'limit': 20,
        'itemsView': 'full',
      });
      return (answer['data']! as List).cast<Map<String, Object?>>();
    }

    final goalStarted = await link.call('thread/start', {'cwd': fake.project});
    final goalId = (goalStarted['thread']! as Map)['id']! as String;
    await link.call('thread/goal/set', {
      'threadId': goalId,
      'objective': 'SCRIPT:slow',
      'status': 'active',
    });
    await _waitFor(
      () => messages.any(
        (m) => m.method == 'turn/started' && m.params['threadId'] == goalId,
      ),
      'goal turn',
    );
    await link.call('thread/goal/set', {
      'threadId': goalId,
      'status': 'paused',
    });
    var goalTurns = await turnsOf(goalId);
    expect(goalTurns.single['status'], 'inProgress');
    await link.call('thread/goal/clear', {'threadId': goalId});
    goalTurns = await turnsOf(goalId);
    expect(goalTurns.single['status'], 'inProgress');
    final goalTurn = goalTurns.single['id']! as String;
    await expectLater(
      link.call('turn/interrupt', {'threadId': goalId, 'turnId': goalTurn}),
      throwsA(isA<CodexCallException>()),
    );
    await link.call('turn/interrupt', {'threadId': goalId, 'turnId': goalTurn});
    await _waitFor(
      () => messages.any(
        (m) =>
            m.method == 'turn/completed' &&
            m.params['threadId'] == goalId &&
            ((m.params['turn'] as Map?)?['status'] == 'interrupted'),
      ),
      'goal turn stopped',
    );

    final activeGoal = await link.call('thread/start', {'cwd': fake.project});
    final activeGoalId = (activeGoal['thread']! as Map)['id']! as String;
    await link.call('thread/goal/set', {
      'threadId': activeGoalId,
      'objective': 'SCRIPT:slow',
      'status': 'active',
    });
    await _waitFor(
      () => messages.any(
        (m) =>
            m.method == 'turn/started' && m.params['threadId'] == activeGoalId,
      ),
      'active goal turn',
    );
    final activeGoalTurn =
        (await turnsOf(activeGoalId)).single['id']! as String;
    await expectLater(
      link.call('turn/interrupt', {
        'threadId': activeGoalId,
        'turnId': activeGoalTurn,
      }),
      throwsA(isA<CodexCallException>()),
    );
    await link.call('turn/interrupt', {
      'threadId': activeGoalId,
      'turnId': activeGoalTurn,
    });
    await _waitFor(
      () => messages.any(
        (m) =>
            m.method == 'turn/completed' &&
            m.params['threadId'] == activeGoalId &&
            ((m.params['turn'] as Map?)?['status'] == 'interrupted'),
      ),
      'active goal stopped',
    );
    final goal = await link.call('thread/goal/get', {'threadId': activeGoalId});
    expect((goal['goal']! as Map)['status'], 'active');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(await turnsOf(activeGoalId), hasLength(1));

    final other = CodexLink(
      clientVersion: '2',
      dial: fake.dial,
      backoff: fake.backoff,
    );
    addTearDown(other.close);
    await other.ready();
    final otherMessages = <CodexMessage>[];
    final otherSub = other.messages.listen(otherMessages.add);
    addTearDown(otherSub.cancel);
    final approvalStarted = await link.call('thread/start', {
      'cwd': fake.project,
    });
    final approvalId = (approvalStarted['thread']! as Map)['id']! as String;
    await link.call('turn/start', {
      'threadId': approvalId,
      'input': [
        {'type': 'text', 'text': fake.escalated('echo subscribed')},
      ],
    });
    await _waitFor(
      () => messages.any(
        (m) =>
            m is CodexServerRequest &&
            m.method == 'item/commandExecution/requestApproval' &&
            m.params['threadId'] == approvalId,
      ),
      'approval asked',
    );
    expect(
      otherMessages.where(
        (m) =>
            m.method == 'item/commandExecution/requestApproval' &&
            m.params['threadId'] == approvalId,
      ),
      isEmpty,
    );
    final request = messages.whereType<CodexServerRequest>().lastWhere(
      (m) =>
          m.method == 'item/commandExecution/requestApproval' &&
          m.params['threadId'] == approvalId,
    );
    (await link.ready()).reply(request, {'decision': 'accept'});
    await _waitFor(
      () => messages.any(
        (m) =>
            m.method == 'turn/completed' &&
            m.params['threadId'] == approvalId &&
            ((m.params['turn'] as Map?)?['status'] == 'completed'),
      ),
      'approval turn done',
    );
  });
}
