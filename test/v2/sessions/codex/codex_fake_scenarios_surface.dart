part of 'codex_fake_scenarios.dart';

void _fakeCodexSurfaces() {
  test('activity asks for the open projects, sub-agents included', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    // Created first and written in last.
    final old = fake.seedThread(
      fake.project,
      waiting: true,
      updatedAfter: const Duration(days: 9),
    );
    final child = fake.seedThread(
      fake.project,
      waiting: true,
      parent: old,
      updatedAfter: const Duration(days: 9),
    );
    fake
      ..seedThread('/fake/other', waiting: true)
      ..advanceTime(const Duration(days: 1));
    final second = fake.seedThread('/fake/second', waiting: true);
    fake.advanceTime(const Duration(days: 1));
    for (var i = 0; i < 160; i++) {
      fake.seedThread(i < 110 ? fake.project : '/fake/other');
    }
    final before = fake.receivedCount('thread/list');
    final open = {fake.project, '/fake/second'};
    final activity = await rig.catalog.activity(directories: open);
    expect(activity.waiting!.map((ref) => ref.nativeId).toSet(), {
      old,
      child,
      second,
    });
    // No list shows a sub-agent, so the answer names its parent (#685).
    expect(
      activity.parents.map((ref, up) => MapEntry(ref.nativeId, up.nativeId)),
      {child: old},
    );
    expect(activity.asks!.keys.toSet(), activity.waiting);
    for (final ask in activity.asks!.values.expand((asks) => asks)) {
      expect(ask.request, isNull, reason: 'the list only says it waits');
      expect(ask.directory, isNull);
    }
    expect(activity.directories, open);
    expect(activity.running, hasLength(3));
    final asked = [
      for (final frame in fake.framesOf('thread/list').skip(before))
        frame['params']! as Map<String, Object?>,
    ];
    // The sub-agents have a page of their own, beside the roots' three.
    final kinds = [for (final params in asked) params['sourceKinds']! as List];
    expect(kinds.where((kinds) => kinds.contains('subAgent')).single, [
      'subAgent',
    ]);
    expect(asked, hasLength(4), reason: '112 roots, 50 a page');
    for (final params in asked) {
      expect(params['cwd'], open.toList());
      expect(params['sortKey'], 'updated_at');
    }

    // Three pages at most, however many there are.
    for (var i = 0; i < 100; i++) {
      fake.seedThread(fake.project);
    }
    final later = await rig.catalog.activity(directories: open);
    expect(fake.receivedCount('thread/list'), before + 8);
    // Beyond them, only what the server said since it connected tells.
    expect(later.waiting!.map((ref) => ref.nativeId).toSet(), {old, child});
    fake.tellStatus(second);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final told = await rig.catalog.activity(directories: open);
    expect(told.waiting!.map((ref) => ref.nativeId).toSet(), {
      old,
      child,
      second,
    });
  });

  test('a sub-agent no list returns is told by its parent (#685)', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final root = fake.seedThread(fake.project);
    final middle = fake.seedThread(fake.project, parent: root, blank: true);
    final deep = fake.seedThread(
      fake.project,
      parent: middle,
      blank: true,
      waiting: true,
    );
    final lone = fake.seedThread(fake.project, blank: true, waiting: true);
    final open = {fake.project};
    // It worked before the app connected: nothing tells of it.
    expect((await rig.catalog.activity(directories: open)).running, isEmpty);
    expect(fake.receivedCount('thread/read'), 0);
    fake
      ..tellStatus(deep)
      ..tellStatus(lone);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    for (var i = 0; i < 2; i++) {
      final activity = await rig.catalog.activity(directories: open);
      expect(activity.running!.map((ref) => ref.nativeId).toSet(), {
        deep,
        lone,
      });
      expect(
        activity.parents.map((ref, up) => MapEntry(ref.nativeId, up.nativeId)),
        {deep: middle, middle: root},
      );
      expect(fake.receivedCount('thread/read'), 3, reason: 'each once');
    }

    // At most twenty per answer; the next one asks for the rest.
    for (var i = 0; i < 25; i++) {
      fake.tellStatus(
        fake.seedThread(fake.project, parent: root, blank: true, waiting: true),
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      (await rig.catalog.activity(directories: open)).parents,
      hasLength(22),
    );
    expect(fake.receivedCount('thread/read'), 23);
    expect(
      (await rig.catalog.activity(directories: open)).parents,
      hasLength(27),
    );
    expect(fake.receivedCount('thread/read'), 28);
  });

  test('a handle exposes its whole open and closed surface', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig, title: 'Surface');
    final owner = SessionOwner(handle.session);
    final request = InteractionRequest(
      id: const InteractionId('request-1'),
      owner: owner,
      kind: const OpenValue.known(InteractionKind.permission),
      title: 'permission',
    );
    handle
      ..prioritize()
      ..deprioritize();
    final first = await handle.updates.first.timeout(
      const Duration(seconds: 1),
    );
    expect(first.session, handle.session);
    expect(handle.replyState(const InteractionId('none')).busy, isFalse);
    expect(handle.canReply(request), isFalse);
    await handle.reply(
      request: request,
      response: ApprovalResponse('accept'),
      id: mintCommandId(),
    );
    expect(handle.canReplyForm(request), isFalse);
    await handle.replyForm(
      request: request,
      response: FormResponse(FormAnswers({})),
      id: mintCommandId(),
    );
    await handle.dismissForm(request: request, id: mintCommandId());
    // Its access follows Auto-approve; there are no rules to switch.
    expect(handle.supportsUnrestricted, isFalse);
    expect(handle.unrestrictedState.inEffect, isFalse);
    expect(handle.accessNotice, SessionAccessNotice.none);
    expect(handle.canEnableUnrestricted, isFalse);
    expect(handle.canDisableUnrestricted, isFalse);
    expect(handle.canRefreshUnrestricted, isFalse);
    await handle.refreshUnrestricted();
    expect(handle.supportsSelection, isTrue);
    expect(handle.canChangeSelection, isTrue);
    await handle.refreshSelection();
    expect(handle.olderHistory.loading, isFalse);
    expect(handle.canLoadOlderHistory, isFalse);
    await handle.loadOlderHistory();
    expect(handle.nativeMessageOf(const ItemId('user||native-1')), 'native-1');
    expect(handle.nativeMessageOf(const ItemId('item|x')), isNull);
    expect(handle.usageCapabilities.keys, contains(UsageCapabilities.tokens));
    expect(handle.goals, isNotNull);
    expect(handle.sideQuestions, isNotNull);
    expect(handle.terminalFor(fake.project), isNotNull);
    expect(handle.projectFiles(fake.project), isNotNull);
    expect(handle, isNot(isA<SessionProjectChangesSource>()));
    expect(handle.projectFileWriter(fake.project), isNotNull);
    expect(handle.fileCapabilities, isNotEmpty);
    expect(handle.terminalCapabilities, isNotEmpty);
    expect(handle.planCapabilities, isNotEmpty);
    expect(handle.supportsStageUpload, isTrue);
    expect(handle.supportsMediaRead, isTrue);
    expect(handle.composerCatalog, isNotNull);
    expect(handle.attachments, isNotNull);
    // Close once, then every branch that answers only while open.
    handle.close();
    handle.close();
    expect(handle.current.phase, SessionLivePhase.closed);
    expect(handle.outbox, isNull);
    expect(handle.canStop, isFalse);
    await handle.stop(id: mintCommandId());
    expect(handle.supportsReplies, isFalse);
    expect(handle.replyState(const InteractionId('none')).busy, isFalse);
    expect(handle.canReply(request), isFalse);
    await handle.reply(
      request: request,
      response: ApprovalResponse('accept'),
      id: mintCommandId(),
    );
    expect(handle.canReplyForm(request), isFalse);
    await handle.replyForm(
      request: request,
      response: FormResponse(FormAnswers({})),
      id: mintCommandId(),
    );
    await handle.dismissForm(request: request, id: mintCommandId());
    expect(handle.accessNotice, SessionAccessNotice.none);
    expect(handle.supportsUnrestricted, isFalse);
    expect(handle.canEnableUnrestricted, isFalse);
    expect(handle.canDisableUnrestricted, isFalse);
    expect(handle.canRefreshUnrestricted, isFalse);
    await handle.enableUnrestricted(id: mintCommandId());
    await handle.disableUnrestricted(id: mintCommandId());
    await handle.refreshUnrestricted();
    expect(handle.supportsSelection, isFalse);
    expect(handle.canChangeSelection, isFalse);
    await handle.selectModel(
      modelId: 'm',
      providerId: 'p',
      id: mintCommandId(),
    );
    await handle.selectAgent(agentId: 'a', id: mintCommandId());
    await handle.refreshSelection();
    expect(handle.olderHistory.loading, isFalse);
    expect(handle.canLoadOlderHistory, isFalse);
    await handle.loadOlderHistory();
    expect(handle.goals, isNull);
    expect(handle.sideQuestions, isNull);
    expect(handle.turnActions, isNull);
    expect(handle.shells, isNull);
    expect(handle.shellRun, isNull);
    expect(handle.terminalCapabilities, isEmpty);
    expect(handle.terminalFor(fake.project), isNull);
    expect(handle.projectFiles(fake.project), isNull);
    expect(handle.projectFileWriter(fake.project), isNull);
    expect(handle.fileCapabilities, isEmpty);
    expect(handle.planCapabilities, isEmpty);
    expect(handle.usageCapabilities, isEmpty);
    expect(handle.attachments, isNull);
    expect(handle.composerCatalog, isNull);
    expect(handle.supportsStageUpload, isFalse);
    expect(handle.supportsMediaRead, isFalse);
  });

  test('catalog extra reads, feed and directory guards', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    expect((await rig.catalog.location().result).canonicalDirectory, '/fake');
    final feed = await rig.directory.catalogChanges(
      profile: codexProfile,
      credential: codexCredential,
    );
    final signals = <SessionCatalogSignal>[];
    final sub = feed.signals.listen(signals.add);
    await _waitFor(
      () => signals.any(
        (signal) => signal is SessionCatalogConnection && signal.connected,
      ),
      'connected signal',
    );
    final handle = await _create(rig, title: 'Extra');
    await until(
      () => signals.any((signal) => signal is SessionCatalogChanged),
      'thread signal',
    );
    // Nothing was said in that one, so no list returns it.
    fake.seedThread(fake.project);
    expect(
      (await rig.catalog.location().result).canonicalDirectory,
      fake.project,
    );
    expect(
      (await rig.catalog.location(directory: fake.project).result)
          .canonicalDirectory,
      fake.project,
    );
    await expectLater(
      rig.catalog.location(directory: '${fake.project}/a.txt').result,
      throwsA(
        isA<SessionCatalogException>().having(
          (e) => e.failure,
          'failure',
          SessionCatalogFailure.notFound,
        ),
      ),
    );
    expect(
      (await rig.catalog.listDirectory(fake.project, path: 'sub').result).map(
        (entry) => entry.ref.path,
      ),
      contains('sub/a.txt'),
    );
    expect(
      await rig.catalog.findDirectories(fake.project, 'a.t').result,
      isEmpty,
    );
    expect(
      (await rig.catalog.list(SessionQuery(search: 'Extra')).result).items.map(
        (row) => row.info.ref,
      ),
      contains(handle.session),
    );
    final harness = rig.catalog.harness;
    expect(
      (await rig.catalog
              .list(
                SessionQuery(
                  parent: SessionRef(
                    harness.host,
                    harness.harness,
                    handle.session.nativeId,
                  ),
                ),
              )
              .result)
          .items,
      isEmpty,
    );
    expect(
      rig.catalog.listCapabilities.keys,
      contains(SessionListCapabilities.search),
    );
    expect(rig.catalog.composerCatalog, isNotNull);
    expect(
      (await rig.catalog.activity(directories: {fake.project})).running,
      isEmpty,
    );
    await _send(handle, 'SCRIPT:slow');
    await until(() => _rows(handle).length == 2, 'answering');
    expect(
      (await rig.catalog.activity(directories: {fake.project})).running,
      contains(handle.session),
    );
    await until(
      () => signals.any((signal) => signal is SessionActivityChanged),
      'activity signal',
    );
    rig.servers.wake(resumed: true);
    await until(() => fake.receivedCount('thread/loaded/list') >= 1, 'probe');
    expect(
      rig.servers.known(codexProfile.endpoint, codexCredential.secret)?.canUse,
      isTrue,
    );
    expect(
      rig.servers.known(Uri.parse('ssh://unknown:22/'), codexCredential.secret),
      isNull,
    );
    fake.dropLastConnection();
    await until(
      () => signals.any(
        (signal) => signal is SessionCatalogConnection && !signal.connected,
      ),
      'disconnect signal',
    );
    await until(() => handle.current.phase == SessionLivePhase.live, 'back');
    feed.close();
    await sub.cancel();
    await handle.stop(id: mintCommandId());
    await until(() => !handle.canStop, 'slow stopped');
    await _send(handle, 'SCRIPT:text');
    await until(
      () =>
          handle.current.state!.timeline.whereType<TurnOutcome>().length == 2 &&
          !handle.canStop,
      'text answered',
    );

    final rowRead = await rig.catalog.read(handle.session).result;
    expect(rig.actions.viewState(rowRead), SessionViewState.unknown);
    final listed = await rig.catalog.list(SessionQuery()).result;
    final row = listed.items.firstWhere((r) => r.info.ref == handle.session);
    expect(rig.actions.viewState(row), SessionViewState.unread);
    expect(await rig.actions.markViewed(row), SessionActionOutcome.accepted);
    final listedAgain = await rig.catalog.list(SessionQuery()).result;
    final readRow = listedAgain.items.firstWhere(
      (r) => r.info.ref == handle.session,
    );
    expect(rig.actions.viewState(readRow), SessionViewState.read);
    expect(await rig.actions.childCount(readRow), 0);
    expect(
      rig.actions.actionCapabilities.keys,
      unorderedEquals([
        ...SessionActionCapabilities.keys,
        SessionTitleCapabilities.regenerate,
      ]),
    );
    expect(
      rig.actions.actionCapabilities.values.every((c) => c.isAvailable),
      isTrue,
    );
    fake.failNext('thread/fork', FakeFailure.refused);
    expect(
      (await rig.actions.fork(readRow)).outcome,
      SessionActionOutcome.rejected,
    );
    fake.failNext('thread/delete', FakeFailure.unsupported);
    expect(await rig.actions.delete(readRow), SessionActionOutcome.rejected);
    fake.failNext('thread/name/set', FakeFailure.drop);
    expect(
      await rig.actions.rename(readRow, 'Renamed'),
      SessionActionOutcome.uncertain,
    );
    await until(() => handle.current.phase == SessionLivePhase.live, 'back2');
    await handle.stop(id: mintCommandId());
    await until(() => !handle.canStop, 'stopped');

    final badCredential = EndpointCredential(
      kind: EndpointAuthKind.sshLogin,
      secret: 'not-a-sign-in',
    );
    final badCatalog = CodexCatalogSource(
      codexProfile,
      badCredential,
      servers: serversOf(fake),
    );
    await expectLater(
      badCatalog.list(SessionQuery()).result,
      throwsA(
        isA<SessionCatalogException>().having(
          (e) => e.failure,
          'failure',
          SessionCatalogFailure.authenticationRequired,
        ),
      ),
    );
    badCatalog.close();
    final badActions = CodexActionSource(
      codexProfile,
      badCredential,
      servers: serversOf(fake),
    );
    expect(
      (await badActions.support()).reason,
      SessionActionReason.authenticationRequired,
    );
    expect(
      (await badActions.create(directory: fake.project)).outcome,
      SessionActionOutcome.unavailable,
    );
    badActions.close();

    final closedCatalog = CodexCatalogSource(
      codexProfile,
      codexCredential,
      servers: rig.servers,
    )..close();
    await expectLater(
      closedCatalog.list(SessionQuery()).result,
      throwsA(
        isA<SessionCatalogException>().having(
          (e) => e.failure,
          'failure',
          SessionCatalogFailure.cancelled,
        ),
      ),
    );
    final closedActions = CodexActionSource(
      codexProfile,
      codexCredential,
      servers: rig.servers,
    )..close();
    expect(
      (await closedActions.support()).reason,
      SessionActionReason.authenticationRequired,
    );
    expect(
      (await closedActions.create(directory: fake.project)).outcome,
      SessionActionOutcome.unavailable,
    );

    final openSession = SessionRef(
      rig.catalog.harness.host,
      rig.catalog.harness.harness,
      't',
    );
    await expectLater(
      rig.directory.open(
        profile: codexProfile,
        credential: codexCredential,
        session: SessionRef(
          const HostId('other_host'),
          rig.catalog.harness.harness,
          't',
        ),
      ),
      throwsA(
        isA<SessionLiveException>().having(
          (e) => e.failure,
          'failure',
          SessionLiveFailure.incompatibleResponse,
        ),
      ),
    );
    final badDirectory = CodexLiveDirectory(
      servers: serversOf(fake),
      payloads: PreferencesPayloadStore(
        V2MetadataStore(backend: FakeMetadataBackend()),
      ),
      now: fake.now,
    );
    addTearDown(badDirectory.close);
    await expectLater(
      badDirectory.open(
        profile: codexProfile,
        credential: badCredential,
        session: openSession,
      ),
      throwsA(
        isA<SessionLiveException>().having(
          (e) => e.failure,
          'failure',
          SessionLiveFailure.authenticationRequired,
        ),
      ),
    );
    await badDirectory.close();
    badDirectory.wake(resumed: true);
    final emptyFake = FakeCodex();
    addTearDown(emptyFake.stop);
    final emptyRig = _Rig(emptyFake);
    addTearDown(emptyRig.close);
    expect(
      (await emptyRig.catalog.draftDefaults(
        directory: emptyFake.project,
      )).models,
      isNotEmpty,
    );
    final failingFake = FakeCodex();
    addTearDown(failingFake.stop);
    final failingRig = _Rig(failingFake);
    addTearDown(failingRig.close);
    failingFake.failNext('model/list', FakeFailure.refused);
    final noModels = await failingRig.catalog.draftDefaults(
      directory: failingFake.project,
    );
    expect(noModels.models, isEmpty);
    expect(noModels.supportsAgents, isFalse);
    failingFake.failNext('collaborationMode/list', FakeFailure.refused);
    final noModes = await failingRig.catalog.draftDefaults(
      directory: failingFake.project,
    );
    expect(noModes.models, isNotEmpty);
    expect(noModes.modes, isEmpty);
  });

  test('outbox extra mutations and unreadable storage', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig);
    final outbox = handle.outbox!;
    expect(await outbox.entries(handle.session), isEmpty);
    final delivered = await _send(handle, 'SCRIPT:text');
    await until(() => _rows(handle).length == 4, 'answer');
    expect(
      (await outbox.entries(handle.session)).single.state,
      SubmissionKind.delivered,
    );
    final duplicate = await outbox.submit(
      session: handle.session,
      commandId: delivered.id,
      draft: PromptDraft(text: 'ignored'),
      delivery: Delivery.immediate,
    );
    expect(duplicate.sent, isFalse);
    expect(duplicate.entry!.commandId, delivered.id);
    expect(await outbox.dismiss(handle.session, mintCommandId()), isTrue);
    final unknown = mintCommandId();
    expect(
      (await outbox.cancel(handle.session, unknown)).refusal,
      'unknownCommand',
    );
    expect(
      (await outbox.switchDelivery(
        handle.session,
        unknown,
        Delivery.steer,
      )).refusal,
      'unknownCommand',
    );
    expect(
      (await outbox.reconcile(handle.session, unknown)).refusal,
      'unknownCommand',
    );
    expect((await outbox.reconcile(handle.session, delivered.id)).posts, 0);
    expect(
      (await outbox.cancel(handle.session, delivered.id)).refusal,
      'notPending',
    );
    await _send(handle, 'SCRIPT:slow');
    await until(() => _rows(handle).length == 6, 'slow');
    final queuedId = mintCommandId();
    final queued = await outbox.submit(
      session: handle.session,
      commandId: queuedId,
      draft: PromptDraft(text: 'SCRIPT:text queued'),
      delivery: Delivery.queue,
    );
    expect(queued.entry!.state, SubmissionKind.admitted);
    await until(() => handle.current.state!.pending.length == 1, 'pending');
    expect(
      (await outbox.switchDelivery(
        handle.session,
        queuedId,
        Delivery.queue,
      )).entry!.state,
      SubmissionKind.admitted,
    );
    expect(
      (await outbox.switchDelivery(
        handle.session,
        queuedId,
        Delivery.immediate,
      )).refusal,
      'unsupported',
    );
    expect(
      (await outbox.cancel(handle.session, queuedId)).entry!.state,
      SubmissionKind.cancelled,
    );
    final cancelledId = mintCommandId();
    final cancelled = await outbox.submit(
      session: handle.session,
      commandId: cancelledId,
      draft: PromptDraft(text: 'SCRIPT:text never'),
      delivery: Delivery.immediate,
      isCurrent: () => false,
    );
    expect(cancelled.refusal, 'cancelledBeforeSend');
    expect(
      (await outbox.entries(
        handle.session,
      )).any((entry) => entry.commandId == cancelledId),
      isFalse,
    );
    final payloads = PreferencesPayloadStore(
      V2MetadataStore(backend: FakeMetadataBackend()),
    );
    await payloads.write('cw2.codexOutbox.${codexProfile.id}', '{bad');
    final brokenFake = FakeCodex();
    addTearDown(brokenFake.stop);
    final brokenRig = _Rig(brokenFake, payloads: payloads);
    addTearDown(brokenRig.close);
    final brokenHandle = await _create(brokenRig);
    final refused = await brokenHandle.outbox!.submit(
      session: brokenHandle.session,
      commandId: mintCommandId(),
      draft: PromptDraft(text: 'SCRIPT:text'),
      delivery: Delivery.immediate,
    );
    expect(refused.refusal, 'unreadable');
    expect(
      (await brokenHandle.outbox!.reconcile(
        brokenHandle.session,
        mintCommandId(),
      )).refusal,
      'unreadable',
    );
  });

  test('selection, goal and side question failures are mapped', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig);
    await until(() => handle.selectionState.models.isNotEmpty, 'models');
    fake.failNext('thread/settings/update', FakeFailure.refused);
    await handle.selectModel(
      modelId: 'gpt-6.2-astra',
      providerId: 'openai',
      variant: 'high',
      id: mintCommandId(),
    );
    expect(handle.selectionState.notice, SessionSelectionNotice.refused);
    await handle.selectModel(
      modelId: 'gpt-6.2-astra',
      providerId: 'openai',
      variant: 'high',
      id: mintCommandId(),
    );
    await until(
      () => handle.selectionState.selection?.modelId == 'gpt-6.2-astra',
      'selected',
    );
    fake.failNext('thread/settings/update', FakeFailure.drop);
    await handle.selectModel(
      modelId: 'gpt-6.2-sol',
      providerId: 'openai',
      variant: 'medium',
      id: mintCommandId(),
    );
    await until(() => handle.current.phase == SessionLivePhase.live, 'back');
    await handle.refreshSelection();
    await _send(handle, 'SCRIPT:text');
    await until(() => _rows(handle).length == 4, 'answer');
    final side = handle.sideQuestions!;
    fake.failNext('thread/sample', FakeFailure.refused);
    expect(
      (await side.ask('SCRIPT:text')).outcome,
      SessionSideQuestionOutcome.rejected,
    );
    fake.failNext('thread/sample', FakeFailure.unsupported);
    expect(
      (await side.ask('SCRIPT:text')).outcome,
      SessionSideQuestionOutcome.notFound,
    );
    fake.failNext('thread/sample', FakeFailure.drop);
    expect(
      (await side.ask('SCRIPT:text')).outcome,
      SessionSideQuestionOutcome.failed,
    );
    await until(() => handle.current.phase == SessionLivePhase.live, 'back2');
    final goals = handle.goals!;
    await until(() => goals.canAct, 'goals');
    expect(
      await goals.act(SessionGoalAction.start, objective: '   '),
      SessionGoalOutcome.rejected,
    );
    expect(
      await goals.act(SessionGoalAction.start, objective: 'x' * 4001),
      SessionGoalOutcome.rejected,
    );
    fake.failNext('thread/goal/set', FakeFailure.refused);
    expect(
      await goals.act(SessionGoalAction.start, objective: 'SCRIPT:text'),
      SessionGoalOutcome.rejected,
    );
    fake.failNext('thread/goal/set', FakeFailure.drop);
    expect(
      await goals.act(SessionGoalAction.start, objective: 'SCRIPT:text'),
      SessionGoalOutcome.uncertain,
    );
    await until(() => handle.current.phase == SessionLivePhase.live, 'back3');
    await goals.refresh();
  });

  test('a suggested title is one sample and a rename', () async {
    final fake = FakeCodex()..sampled = '"Mixins in Dart"\nHope it helps!';
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig, title: 'Named');
    await _send(handle, 'SCRIPT:text');
    await until(() => _rows(handle).length == 4, 'answer');
    final titles = rig.actions.titleSource;
    final row = await rig.catalog.read(handle.session).result;
    String title() => handle.current.state!.info!.title;

    expect(await titles.suggest(row), SessionTitleOutcome.changed);
    await until(() => title() == 'Mixins in Dart', 'renamed on screen');
    final sample = fake.framesOf('thread/sample').single['params']! as Json;
    expect(sample['disableMcp'], isTrue);
    expect(sample['expectedTurnId'], isNotNull);
    expect(sample['prompt'], contains('Named'));
    // The open conversation keeps following the thread, with nothing added.
    expect(fake.receivedCount('thread/unsubscribe'), 0);
    expect(_rows(handle), hasLength(4));

    expect(await titles.suggest(row), SessionTitleOutcome.unchanged);
    fake.sampled = '```';
    expect(await titles.suggest(row), SessionTitleOutcome.unchanged);
    expect(fake.receivedCount('thread/name/set'), 2);

    fake.failNext('thread/sample', FakeFailure.refused);
    expect(await titles.suggest(row), SessionTitleOutcome.rejected);
    fake
      ..sampled = 'Other'
      ..failNext('thread/name/set', FakeFailure.refused);
    expect(await titles.suggest(row), SessionTitleOutcome.rejected);
    fake.failNext('thread/name/set', FakeFailure.drop);
    expect(await titles.suggest(row), SessionTitleOutcome.uncertain);
    await until(() => handle.current.phase == SessionLivePhase.live, 'back');
    fake.failNext('thread/sample', FakeFailure.drop);
    expect(await titles.suggest(row), SessionTitleOutcome.uncertain);
    await until(() => handle.current.phase == SessionLivePhase.live, 'back2');
    expect(title(), 'Mixins in Dart');
  });

  test('a thread nobody opened is loaded only for its title', () async {
    final fake = FakeCodex()..sampled = 'Better';
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final titles = rig.actions.titleSource;
    final id = fake.seedThread(fake.project, name: 'Old');
    fake.seedTurns(id, 1);
    final ref = SessionRef(
      HostId(codexProfile.id),
      HarnessInstanceId(codexProfile.id),
      id,
    );
    final row = await rig.catalog.read(ref).result;
    expect(await titles.suggest(row), SessionTitleOutcome.changed);
    expect(fake.receivedCount('thread/unsubscribe'), 1);
    expect((await rig.catalog.read(ref).result).info.title, 'Better');

    // Nothing was said in it, so there is nothing to name.
    final empty = fake.seedThread(fake.project, name: 'Empty');
    final blank = SessionRef(ref.host, ref.harness, empty);
    final emptyRow = await rig.catalog.read(blank).result;
    expect(await titles.suggest(emptyRow), SessionTitleOutcome.unavailable);
    expect(fake.receivedCount('thread/sample'), 1);
  });

  test('history source maps failures and credential errors', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final rig = _Rig(fake);
    addTearDown(rig.close);
    final handle = await _create(rig);
    await _send(handle, 'SCRIPT:text');
    await until(() => _rows(handle).length == 4, 'answer');
    final history = CodexHistorySource(
      codexProfile,
      codexCredential,
      handle.session,
      servers: rig.servers,
    );
    addTearDown(history.close);
    expect((await history.read(cursor: 'none').result).page.items, isNotEmpty);
    fake.failNext('thread/turns/list', FakeFailure.refused);
    await expectLater(
      history.read().result,
      throwsA(
        isA<SessionHistoryException>().having(
          (e) => e.failure,
          'failure',
          SessionHistoryFailure.notFound,
        ),
      ),
    );
    fake.failNext('thread/turns/list', FakeFailure.unsupported);
    await expectLater(
      history.read().result,
      throwsA(
        isA<SessionHistoryException>().having(
          (e) => e.failure,
          'failure',
          SessionHistoryFailure.incompatibleResponse,
        ),
      ),
    );
    fake.failNext('thread/turns/list', FakeFailure.drop);
    await expectLater(
      history.read().result,
      throwsA(
        isA<SessionHistoryException>().having(
          (e) => e.failure,
          'failure',
          SessionHistoryFailure.timeout,
        ),
      ),
    );
    final task = history.read();
    task.cancel();
    await expectLater(
      task.result,
      throwsA(
        isA<SessionHistoryException>().having(
          (e) => e.failure,
          'failure',
          SessionHistoryFailure.cancelled,
        ),
      ),
    );
    final badCredential = EndpointCredential(
      kind: EndpointAuthKind.sshLogin,
      secret: 'bad',
    );
    final badHistory = CodexHistorySource(
      codexProfile,
      badCredential,
      handle.session,
      servers: rig.servers,
    );
    await expectLater(
      badHistory.read().result,
      throwsA(
        isA<SessionHistoryException>().having(
          (e) => e.failure,
          'failure',
          SessionHistoryFailure.authenticationRequired,
        ),
      ),
    );
    badHistory.close();
  });
}
