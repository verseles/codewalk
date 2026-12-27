part of 'codex_fake_scenarios.dart';

const _onAccess = {
  'approvalPolicy': 'never',
  'sandboxPolicy': {'type': 'dangerFullAccess'},
};
const _offAccess = {
  'approvalPolicy': 'on-request',
  'sandboxPolicy': {'type': 'workspaceWrite'},
};

void _fakeCodexUnrestricted() {
  group('Codex access under Auto-approve', () {
    late FakeCodex fake;
    late _Rig rig;

    setUp(() {
      fake = FakeCodex();
      rig = _Rig(fake);
      addTearDown(fake.stop);
      addTearDown(rig.close);
      rig.mode.mode = PermissionMode.allowAll;
    });

    /// A thread that another client began, and that client's own hold on it.
    (CodexLease, SessionRef) seeded() {
      final id = fake.seedThread(fake.project);
      fake.seedTurns(id, 1);
      final lease = rig.servers.acquire(codexProfile, codexCredential);
      addTearDown(lease.release);
      return (lease, lease.server.ref(id));
    }

    Future<CodexLiveHandle> open(SessionRef ref) async {
      final handle = await _open(rig, ref);
      await until(
        () => handle.current.phase == SessionLivePhase.live,
        'thread resumed',
      );
      return handle;
    }

    Future<void> external(CodexLease lease, SessionRef ref, Json access) =>
        lease.server.link.call('thread/settings/update', {
          'threadId': ref.nativeId,
          ...access,
        });

    List<Object?> writes() => [
      for (final frame in fake.framesOf('thread/settings/update'))
        {...frame['params']! as Map}..remove('threadId'),
    ];

    test('a new conversation has full access before its first turn', () async {
      final handle = await _create(rig);
      expect(writes(), isEmpty);
      final sent = await _send(handle, 'SCRIPT:text');
      expect(sent.state, SubmissionKind.admitted);
      expect(writes(), [_onAccess]);
      await until(() => !handle.canStop, 'first turn');
      await _send(handle, 'SCRIPT:text again');
      expect(writes(), hasLength(1), reason: 'already so');
      expect(handle.accessNotice, SessionAccessNotice.none);
    });

    test('a thread is left alone until this device sends', () async {
      final (_, ref) = seeded();
      final handle = await open(ref);
      await fake.pause(const Duration(milliseconds: 30));
      expect(writes(), isEmpty);
      expect(handle.accessNotice, SessionAccessNotice.nextMessage);
      await _send(handle, 'SCRIPT:text');
      expect(writes(), [_onAccess]);
      expect(handle.accessNotice, SessionAccessNotice.none);
    });

    test('Ask leaves the thread as the user set it', () async {
      rig.mode.mode = PermissionMode.ask;
      final handle = await _create(rig);
      await _send(handle, 'SCRIPT:text');
      expect(writes(), isEmpty);
      expect(handle.accessNotice, SessionAccessNotice.none);
    });

    test('turning it off restores the exact access from before', () async {
      final (lease, ref) = seeded();
      const previous = {
        'approvalPolicy': {
          'granular': {
            'sandbox_approval': true,
            'rules': false,
            'skill_approval': false,
            'request_permissions': false,
            'mcp_elicitations': true,
          },
        },
        'permissions': 'review-only',
      };
      await external(lease, ref, previous);
      final handle = await open(ref);
      await _send(handle, 'SCRIPT:text');
      await until(() => !handle.canStop, 'turn');
      rig.mode.mode = PermissionMode.ask;
      await until(() => writes().length == 3, 'restored');
      expect(writes().skip(1), [_onAccess, previous]);
      expect(fake.receivedCount('config/read'), 0);
      await until(
        () => handle.accessNotice == SessionAccessNotice.none,
        'settled',
      );
    });

    for (final unrestrictedConfig in [false, true]) {
      test(
        unrestrictedConfig
            ? 'Ask falls back to restricted when the config itself is open'
            : 'Ask restores the config of the thread directory',
        () async {
          final (lease, ref) = seeded();
          await external(lease, ref, _onAccess);
          fake.configsByDirectory[fake.project] = unrestrictedConfig
              ? {
                  'approval_policy': 'never',
                  'sandbox_mode': 'danger-full-access',
                }
              : {'approval_policy': 'untrusted', 'sandbox_mode': 'read-only'};
          rig.mode.mode = PermissionMode.ask;
          final handle = await open(ref);
          // Looking changes nothing, but says that it does not ask yet.
          expect(handle.accessNotice, SessionAccessNotice.nextMessage);
          expect(writes(), hasLength(1));
          final sent = await _send(handle, 'SCRIPT:text');
          expect(sent.state, SubmissionKind.admitted);
          expect(
            writes().last,
            unrestrictedConfig
                ? _offAccess
                : {
                    'approvalPolicy': 'untrusted',
                    'sandboxPolicy': {'type': 'readOnly'},
                  },
          );
        },
      );
    }

    test('nothing is sent while Codex may still act against Ask', () async {
      final (lease, ref) = seeded();
      await external(lease, ref, _onAccess);
      rig.mode.mode = PermissionMode.ask;
      final handle = await open(ref);
      fake.failNext('thread/settings/update', FakeFailure.refused);
      final sent = await handle.outbox!.submit(
        session: ref,
        commandId: mintCommandId(),
        draft: PromptDraft(text: 'SCRIPT:text'),
        delivery: Delivery.immediate,
      );
      expect(sent.refusal, 'permissionsUnsettled');
      expect(fake.receivedCount('turn/start'), 0);
      expect(await handle.outbox!.entries(ref), isEmpty);
      expect((await _send(handle, 'SCRIPT:text')).state, isNotNull);
      expect(fake.receivedCount('turn/start'), 1);
    });

    test('a switch changed during a turn says so until it ends', () async {
      final handle = await _create(rig);
      await _send(handle, 'SCRIPT:slow');
      await until(() => handle.canStop, 'running');
      rig.mode.mode = PermissionMode.ask;
      await until(() => writes().length == 2, 'restricted');
      expect(handle.accessNotice, SessionAccessNotice.nextMessage);
      expect(fake.receivedCount('turn/interrupt'), 0);

      // That turn still acts without asking, so nothing joins it.
      Future<OutboxSubmission> say(Delivery delivery) => handle.outbox!.submit(
        session: handle.session,
        commandId: mintCommandId(),
        draft: PromptDraft(text: 'SCRIPT:text'),
        delivery: delivery,
      );
      final steer = await say(Delivery.steer);
      expect(steer.refusal, 'permissionsUnsettled');
      expect(fake.receivedCount('turn/steer'), 0);
      final queued = await say(Delivery.queue);
      expect(queued.entry?.state, SubmissionKind.admitted);
      final moved = await handle.outbox!.switchDelivery(
        handle.session,
        queued.entry!.commandId,
        Delivery.steer,
      );
      expect(moved.entry?.state, SubmissionKind.admitted);
      expect(moved.entry?.delivery, Delivery.queue);

      await handle.stop(id: mintCommandId());
      await until(
        () => handle.accessNotice == SessionAccessNotice.none,
        'turn over',
      );
    });

    Future<void> pick(CodexLiveHandle handle, String mode) async {
      await handle.selectAgent(agentId: mode, id: mintCommandId());
      await until(() => handle.selectionState.selection?.modeId == mode, mode);
    }

    test('Plan mode keeps the access of the user', () async {
      final handle = await _create(rig);
      await _send(handle, 'SCRIPT:text');
      await until(() => !handle.canStop, 'turn');
      expect(writes(), [_onAccess]);

      await pick(handle, 'plan');
      // Before the mode, not only before the next message.
      expect((writes()[1]! as Map)['approvalPolicy'], 'on-request');
      expect((writes()[2]! as Map)['collaborationMode'], isNotNull);
      await _send(handle, 'SCRIPT:text plan');
      expect(writes(), hasLength(3));
      await until(() => !handle.canStop, 'planned');
      await pick(handle, 'default');
      expect(writes(), hasLength(4), reason: 'leaving Plan lifts nothing');
      await _send(handle, 'SCRIPT:text build');
      expect(writes().last, _onAccess);
    });

    for (final goal in [false, true]) {
      test('${goal ? 'a goal goes on' : 'a queued message runs'} restricted '
          'once Plan is picked', () async {
        fake.goesOn = true;
        final handle = await _create(rig);
        if (goal) {
          await until(() => handle.goals!.canAct, 'goal known');
          await handle.goals!.act(
            SessionGoalAction.start,
            objective: 'SCRIPT:slow',
          );
        } else {
          await _send(handle, 'SCRIPT:slow');
        }
        await until(() => handle.canStop, 'running');
        if (!goal) {
          await _send(handle, 'SCRIPT:slow', delivery: Delivery.queue);
        }
        await pick(handle, 'plan');
        expect(handle.accessNotice, SessionAccessNotice.nextMessage);
        fake.finishTurn(handle.session.nativeId);
        await until(() => fake.turnAccess.length == 2, 'next turn');
        expect(fake.turnAccess, [('never', 'default'), ('on-request', 'plan')]);
        await until(
          () => handle.accessNotice == SessionAccessNotice.none,
          'the new turn asks',
        );
      });
    }

    test('Plan is refused when the thread cannot be restricted', () async {
      final handle = await _create(rig);
      await _send(handle, 'SCRIPT:text');
      await until(() => !handle.canStop, 'turn');
      fake
        ..failNext('thread/settings/update', FakeFailure.refused)
        ..failNext('thread/settings/update', FakeFailure.refused);
      await handle.selectAgent(agentId: 'plan', id: mintCommandId());
      expect(handle.selectionState.notice, SessionSelectionNotice.refused);
      expect(handle.selectionState.selection?.modeId, isNot('plan'));
    });

    test('nothing goes while the policy is not read', () async {
      final (lease, ref) = seeded();
      await external(lease, ref, _onAccess);
      final policy = PermissionModeStore(
        store: V2MetadataStore(backend: FakeMetadataBackend()),
      );
      addTearDown(policy.dispose);
      final directory = CodexLiveDirectory(
        servers: rig.servers,
        permissionModes: policy,
        payloads: rig.payloads,
        now: fake.now,
      );
      addTearDown(directory.close);
      final handle =
          await directory.open(
                profile: codexProfile,
                credential: codexCredential,
                session: ref,
              )
              as CodexLiveHandle;
      await until(() => handle.current.phase == SessionLivePhase.live, 'live');
      Future<String?> refusal() async => (await handle.outbox!.submit(
        session: ref,
        commandId: mintCommandId(),
        draft: PromptDraft(text: 'SCRIPT:text'),
        delivery: Delivery.immediate,
      )).refusal;
      expect(await refusal(), 'permissionsUnsettled');
      expect(writes(), hasLength(1));
      await policy.initialize();
      expect(await refusal(), isNull);
    });

    test('Allow all turned off while offline or closed is still due', () async {
      final handle = await _create(rig);
      await _send(handle, 'SCRIPT:text');
      await until(() => !handle.canStop, 'turn');
      fake.dropLastConnection();
      rig.mode.mode = PermissionMode.ask;
      await until(() => writes().length == 2, 'restricted once back');

      rig.mode.mode = PermissionMode.allowAll;
      await until(() => writes().length == 3, 'lifted again');
      handle.close();
      rig.mode.mode = PermissionMode.ask;
      await fake.pause(const Duration(milliseconds: 30));
      expect(writes(), hasLength(3));
      await open(handle.session);
      await until(() => writes().length == 4, 'restricted once reopened');
      expect((writes().last! as Map)['approvalPolicy'], 'on-request');
    });

    test('a turn not seen to start takes no steer under Ask', () async {
      final (lease, ref) = seeded();
      await external(lease, ref, _onAccess);
      await lease.server.link.call('turn/start', {
        'threadId': ref.nativeId,
        'input': [
          {'type': 'text', 'text': 'SCRIPT:slow'},
        ],
      });
      rig.mode.mode = PermissionMode.ask;
      final handle = await open(ref);
      await until(() => handle.canStop, 'running');
      Future<OutboxSubmission> say(Delivery delivery) => handle.outbox!.submit(
        session: ref,
        commandId: mintCommandId(),
        draft: PromptDraft(text: 'SCRIPT:text'),
        delivery: delivery,
      );
      expect((await say(Delivery.steer)).refusal, 'permissionsUnsettled');
      expect(handle.accessNotice, SessionAccessNotice.nextMessage);
      expect((await say(Delivery.queue)).entry?.state, SubmissionKind.admitted);
      expect(fake.receivedCount('turn/steer'), 0);
    });

    for (final (key, allowed) in [
      ('allowedApprovalPolicies', ['on-request']),
      ('allowedSandboxModes', ['workspace-write']),
    ]) {
      test('$key forbids it, and the app answers instead', () async {
        fake.configRequirements = {key: allowed};
        final handle = await _create(rig);
        await _send(handle, fake.escalated('echo one'));
        await until(
          () => _rows(handle).lastOrNull == 'end: succeeded',
          'approved and done',
        );
        expect(writes(), isEmpty);
        expect(handle.current.state!.interactions, isEmpty);
        expect(handle.accessNotice, SessionAccessNotice.answeredHere);
        expect(fake.receivedCount('configRequirements/read'), 1);
      });
    }

    test('a refused write is not repeated, and the message goes', () async {
      final handle = await _create(rig);
      fake.failNext('thread/settings/update', FakeFailure.refused);
      expect(
        (await _send(handle, 'SCRIPT:text')).state,
        SubmissionKind.admitted,
      );
      expect(handle.accessNotice, SessionAccessNotice.answeredHere);
      await until(() => !handle.canStop, 'turn');
      await _send(handle, 'SCRIPT:text again');
      expect(writes(), hasLength(1));
    });

    test('a server without requirements is asked for it', () async {
      fake.failNext('configRequirements/read', FakeFailure.unsupported);
      final handle = await _create(rig);
      await _send(handle, 'SCRIPT:text');
      expect(writes(), [_onAccess]);
    });

    test('a failed requirements read is not kept', () async {
      final lease = rig.servers.acquire(codexProfile, codexCredential);
      addTearDown(lease.release);
      await lease.server.link.ready();
      fake
        ..failNext('configRequirements/read', FakeFailure.refused)
        ..configRequirements = {
          'allowedApprovalPolicies': ['on-request'],
        };
      final slot = CodexSlot(lease, credential: codexCredential);
      addTearDown(slot.close);
      await until(() => slot.unrestricted.allowed == true, 'open on failure');
      await slot.unrestricted.readRequirements();
      expect(slot.unrestricted.allowed, isFalse);
      expect(fake.receivedCount('configRequirements/read'), 2);
    });

    for (final wasOn in [true, false]) {
      test('an Ask from before with Unrestricted ${wasOn ? 'on' : 'off'} '
          '${wasOn ? 'stays unrestricted' : 'stays Ask'}', () async {
        final (lease, ref) = seeded();
        if (wasOn) await external(lease, ref, _onAccess);
        final before = writes().length;
        final policy = PermissionModeStore(
          store: V2MetadataStore(
            backend: FakeMetadataBackend()
              ..values[PermissionModeStore.overridesKey] = jsonEncode({
                ref.storageKey: 'ask',
              }),
          ),
        );
        await policy.initialize();
        addTearDown(policy.dispose);
        expect(policy.askedBesideUnrestricted(ref), isTrue);
        final directory = CodexLiveDirectory(
          servers: rig.servers,
          permissionModes: policy,
          payloads: rig.payloads,
          now: fake.now,
        );
        addTearDown(directory.close);
        final handle =
            await directory.open(
                  profile: codexProfile,
                  credential: codexCredential,
                  session: ref,
                )
                as CodexLiveHandle;
        await until(() => !policy.askedBesideUnrestricted(ref), 'joined');
        expect(
          policy.effectiveFor(ref).mode,
          wasOn ? PermissionMode.allowAll : PermissionMode.ask,
        );
        await _send(handle, 'SCRIPT:text');
        expect(writes(), hasLength(before));
        await until(() => !handle.canStop, 'turn');
        // From here on Ask means what it says.
        await policy.setSessionMode(ref, PermissionMode.ask);
        if (wasOn) {
          await until(() => writes().length == before + 1, 'restricted');
        }
      });
    }

    for (final goal in [false, true]) {
      test('${goal ? 'a goal' : 'a message'} does not go after a reconnect '
          'on what was known before it', () async {
        final (lease, ref) = seeded();
        await external(lease, ref, _onAccess);
        rig.mode.mode = PermissionMode.ask;
        final handle = await open(ref);
        if (goal) await until(() => handle.goals!.canAct, 'goal known');
        // It never took effect, and the connection comes back at once.
        fake.failNext('thread/settings/update', FakeFailure.drop);
        if (goal) {
          expect(
            await handle.goals!.act(
              SessionGoalAction.start,
              objective: 'SCRIPT:text',
            ),
            SessionGoalOutcome.unavailable,
          );
        } else {
          final sent = await handle.outbox!.submit(
            session: ref,
            commandId: mintCommandId(),
            draft: PromptDraft(text: 'SCRIPT:text'),
            delivery: Delivery.immediate,
          );
          expect(sent.refusal, 'permissionsUnsettled');
          expect(await handle.outbox!.entries(ref), isEmpty);
        }
        expect(fake.turnAccess, isEmpty);
        await until(
          () => handle.current.phase == SessionLivePhase.live,
          'back',
        );
        expect((await _send(handle, 'SCRIPT:text')).state, isNotNull);
        expect(fake.turnAccess.single.$1, 'on-request');
      });
    }

    for (final goal in [false, true]) {
      test('${goal ? 'a goal' : 'a message'} does not go on a connection the '
          'thread was not read on', () async {
        final (lease, ref) = seeded();
        await external(lease, ref, _onAccess);
        rig.mode.mode = PermissionMode.ask;
        final handle = await open(ref);
        if (goal) await until(() => handle.goals!.canAct, 'goal known');
        fake.failNext('thread/settings/update', FakeFailure.drop);
        for (var i = 0; i < 6; i++) {
          fake.failNext('thread/resume', FakeFailure.refused);
        }
        if (goal) {
          final outcome = await handle.goals!.act(
            SessionGoalAction.start,
            objective: 'SCRIPT:text',
          );
          expect(outcome, SessionGoalOutcome.unavailable);
        } else {
          final sent = await handle.outbox!.submit(
            session: ref,
            commandId: mintCommandId(),
            draft: PromptDraft(text: 'SCRIPT:text'),
            delivery: Delivery.immediate,
          );
          expect(sent.refusal, 'permissionsUnsettled');
        }
        expect(lease.server.link.phase, CodexLinkPhase.live);
        expect(fake.turnAccess, isEmpty);
      });
    }

    for (final modes in [true, false]) {
      test('Allow all: new thread, reconnect, message, goal and steer '
          '${modes ? 'with' : 'without'} collaboration modes', () async {
        fake
          ..noModes = !modes
          ..goesOn = true;
        final handle = await _create(rig);
        fake.dropLastConnection();
        await fake.pause(const Duration(milliseconds: 30));
        await until(
          () => handle.current.phase == SessionLivePhase.live,
          'back',
        );
        expect(
          (await _send(handle, 'SCRIPT:text')).state,
          SubmissionKind.admitted,
        );
        expect(fake.turnAccess, [('never', 'default')]);
        expect(writes(), [_onAccess]);
        await until(() => !handle.canStop, 'first turn');
        await until(() => handle.goals!.canAct, 'goal known');
        expect(
          await handle.goals!.act(
            SessionGoalAction.start,
            objective: 'SCRIPT:slow',
          ),
          SessionGoalOutcome.done,
        );
        await until(() => handle.canStop, 'goal runs');
        final steer = await _send(
          handle,
          'SCRIPT:text',
          delivery: Delivery.steer,
        );
        expect(steer.state, SubmissionKind.admitted);
        expect(fake.receivedCount('turn/steer'), 1);
        expect(writes(), hasLength(1));
        expect(handle.accessNotice, SessionAccessNotice.none);
      });
    }

    test('a refused steer is not tried again against a new Ask', () async {
      final handle = await _create(rig);
      await _send(handle, 'SCRIPT:slow');
      await until(() => handle.canStop, 'running');
      fake.failNext('turn/steer', FakeFailure.refused);
      final sent = handle.outbox!.submit(
        session: handle.session,
        commandId: mintCommandId(),
        draft: PromptDraft(text: 'SCRIPT:text'),
        delivery: Delivery.steer,
      );
      await until(() => fake.receivedCount('turn/steer') == 1, 'first try');
      rig.mode.mode = PermissionMode.ask;
      expect((await sent).refusal, 'permissionsUnsettled');
      expect(fake.receivedCount('turn/steer'), 1);
      expect(fake.receivedCount('turn/start'), 1);
    });

    for (final restricts in [true, false]) {
      test('a queued message that may not join is '
          '${restricts ? 'queued again' : 'kept as not sent'}', () async {
        final handle = await _create(rig);
        await _send(handle, 'SCRIPT:slow');
        await until(() => handle.canStop, 'running');
        final queued = await _send(
          handle,
          'SCRIPT:text later',
          delivery: Delivery.queue,
        );
        fake.failNext('turn/steer', FakeFailure.refused);
        final moved = handle.outbox!.switchDelivery(
          handle.session,
          queued.id,
          Delivery.steer,
        );
        await until(() => fake.receivedCount('turn/steer') == 1, 'first try');
        if (!restricts) {
          for (var i = 0; i < 4; i++) {
            fake.failNext('thread/settings/update', FakeFailure.refused);
          }
        }
        rig.mode.mode = PermissionMode.ask;
        final result = await moved;
        expect(result.refusal, isNull);
        expect(result.entry?.reason, restricts ? null : 'permissionsUnsettled');
        expect(fake.receivedCount('turn/steer'), 1);
        expect(fake.receivedCount('thread/queue/add'), restricts ? 2 : 1);
        final entry = (await handle.outbox!.entries(
          handle.session,
        )).singleWhere((entry) => entry.commandId == queued.id);
        expect(entry.text, 'SCRIPT:text later');
        if (restricts) {
          expect(entry.state, SubmissionKind.admitted);
          expect(entry.delivery, Delivery.queue);
          await until(
            () => handle.current.state!.pending.length == 1,
            'in the queue once',
          );
        } else {
          expect(entry.state, SubmissionKind.rejected);
          expect(entry.takenBack, isFalse);
          expect(entry.reason, 'permissionsUnsettled');
        }
      });
    }

    for (final created in [false, true]) {
      test('a thread ${created ? 'created in' : 'moved to'} Plan is in it '
          'before any notification and after a reconnect', () async {
        fake.quietSettings = true;
        final CodexLiveHandle handle;
        if (created) {
          final made = await rig.actions.create(
            directory: fake.project,
            initialSelection: const Selection(
              modelId: 'gpt-6-luna',
              modeId: 'plan',
            ),
          );
          handle = await open(made.session!);
        } else {
          handle = await _create(rig);
          await handle.selectAgent(agentId: 'plan', id: mintCommandId());
        }
        expect(handle.selectionState.selection?.modeId, 'plan');
        fake.dropLastConnection();
        await fake.pause(const Duration(milliseconds: 30));
        await until(
          () => handle.current.phase == SessionLivePhase.live,
          'back',
        );
        expect(handle.selectionState.selection?.modeId, 'plan');
        await _send(handle, fake.escalated('echo one'));
        await until(
          () => handle.current.state!.interactions.isNotEmpty,
          'asked',
        );
        await fake.pause(const Duration(milliseconds: 50));
        expect(handle.current.state!.interactions, hasLength(1));
        expect(fake.turnAccess, [('on-request', 'plan')]);
      });
    }

    test('an accepted Plan counts before the server tells it', () async {
      final handle = await _create(rig);
      await _send(handle, 'SCRIPT:text');
      await until(() => !handle.canStop, 'turn');
      fake.quietSettings = true;
      await handle.selectAgent(agentId: 'plan', id: mintCommandId());
      await _send(handle, fake.escalated('echo one'));
      await until(() => handle.current.state!.interactions.isNotEmpty, 'asked');
      await fake.pause(const Duration(milliseconds: 50));
      expect(handle.current.state!.interactions, hasLength(1));
      expect(fake.turnAccess.last, ('on-request', 'plan'));
    });

    test('a Plan pick cut off on an unwritten thread counts as Plan', () async {
      rig.mode.mode = PermissionMode.allowAll;
      final handle = await _create(rig);
      fake.failNext('thread/settings/update', FakeFailure.drop);
      await handle.selectAgent(agentId: 'plan', id: mintCommandId());
      await until(() => handle.canChangeSelection, 'settled');
      expect((await _send(handle, 'SCRIPT:text')).state, isNotNull);
      expect(fake.turnAccess.single.$1, 'on-request');
    });

    /// Another client started it, and nobody wrote in it.
    Future<SessionRef> unwritten({String? model}) async {
      final lease = rig.servers.acquire(codexProfile, codexCredential);
      addTearDown(lease.release);
      final started = await lease.server.link.call('thread/start', {
        'cwd': fake.project,
        'model': ?model,
      });
      return lease.server.ref((started['thread']! as Map)['id']! as String);
    }

    test('Allow all goes restricted, and the user answers, until the mode is '
        'known', () async {
      final ref = await unwritten();
      // Else the answer to the restriction would tell it.
      fake.quietSettings = true;
      final handle = await open(ref);
      final sent = await _send(handle, fake.escalated('echo one'));
      expect(sent.state, SubmissionKind.admitted);
      expect(fake.turnAccess, [('on-request', 'default')]);
      await until(() => handle.current.state!.interactions.isNotEmpty, 'asked');
      await fake.pause(const Duration(milliseconds: 50));
      expect(handle.current.state!.interactions, hasLength(1));
      expect(handle.accessNotice, SessionAccessNotice.none);
      await handle.selectAgent(agentId: 'default', id: mintCommandId());
      await until(
        () => _rows(handle).lastOrNull == 'end: succeeded',
        'answered and done',
      );
    });

    test('nothing is promised at full access in an unknown mode', () async {
      final ref = await unwritten();
      final handle = await open(ref);
      final lease = rig.servers.acquire(codexProfile, codexCredential);
      addTearDown(lease.release);
      await until(() => lease.server.offersPlan ?? false, 'modes read');
      // From here on it tells the access, but not the mode.
      fake.noModes = true;
      await external(lease, ref, _onAccess);
      await until(
        () =>
            lease.server.sessions.accessSettings(ref)?['approvalPolicy'] ==
            'never',
        'told',
      );
      expect(handle.accessNotice, SessionAccessNotice.none);
    });

    test('a known default is answered without the list of modes', () async {
      for (var i = 0; i < 9; i++) {
        fake.failNext('collaborationMode/list', FakeFailure.refused);
      }
      fake.configRequirements = {
        'allowedApprovalPolicies': ['on-request'],
      };
      final handle = await _create(rig);
      await _send(handle, fake.escalated('echo one'));
      await until(
        () => _rows(handle).lastOrNull == 'end: succeeded',
        'answered and done',
      );
      expect(handle.accessNotice, SessionAccessNotice.answeredHere);
    });

    test('Plan picked in an unwritten thread of another client outlives a '
        'reconnect', () async {
      final handle = await open(await unwritten());
      await pick(handle, 'plan');
      fake.dropLastConnection();
      await fake.pause(const Duration(milliseconds: 30));
      await until(() => handle.current.phase == SessionLivePhase.live, 'back');
      expect(handle.selectionState.selection?.modeId, 'plan');
      await _send(handle, fake.escalated('echo one'));
      await until(() => handle.current.state!.interactions.isNotEmpty, 'asked');
      await fake.pause(const Duration(milliseconds: 50));
      expect(handle.current.state!.interactions, hasLength(1));
      expect(fake.turnAccess, [('on-request', 'plan')]);
    });

    for (final model in ['', ' ']) {
      for (final mode in ['plan', 'default', null]) {
        test(
          'without a model ("$model") a new thread '
          '${mode == 'plan' ? 'is not made in Plan' : 'starts in $mode'}',
          () async {
            fake.startsWithModel = model;
            final made = await rig.actions.create(
              directory: fake.project,
              initialSelection: Selection(modelId: model, modeId: mode),
            );
            if (mode == 'plan') {
              expect(made.outcome, SessionActionOutcome.rejected);
              expect(made.session, isNull);
            } else {
              expect(made.outcome, SessionActionOutcome.accepted);
              expect(made.session, isNotNull);
            }
            expect(writes(), isEmpty);
            expect(fake.turnAccess, isEmpty);
          },
        );
      }
    }

    for (final (what, rows) in <(String, Object?)>[
      ('no list', null),
      ('text', 'none'),
      ('a row that is no object', ['plan']),
      (
        'a row without a mode',
        [
          {'name': 'Plan'},
        ],
      ),
      (
        'a mode not known here',
        [
          {'name': 'Default', 'mode': 'default'},
          {'name': 'New', 'mode': 'new'},
        ],
      ),
    ]) {
      test('a list of modes with $what tells nothing of Plan', () async {
        final ref = await unwritten();
        fake
          ..modeRows = (rows,)
          ..quietSettings = true;
        final handle = await open(ref);
        await _send(handle, fake.escalated('echo one'));
        expect(fake.turnAccess, [('on-request', 'default')]);
        await until(
          () => handle.current.state!.interactions.isNotEmpty,
          'asked',
        );
        await fake.pause(const Duration(milliseconds: 50));
        expect(handle.current.state!.interactions, hasLength(1));
        final server = rig.servers.acquire(codexProfile, codexCredential);
        addTearDown(server.release);
        expect(server.server.offersPlan, isNull);
        // Read again, and right by then.
        fake.modeRows = null;
        await server.server.modes();
        expect(server.server.offersPlan, isTrue);
      });
    }

    for (final rows in [
      <Object?>[],
      [
        {'name': 'Default', 'mode': 'default'},
      ],
    ]) {
      test(
        'a list of ${rows.length} modes without Plan leaves the default',
        () async {
          final ref = await unwritten();
          fake
            ..modeRows = (rows,)
            ..quietSettings = true;
          final handle = await open(ref);
          await _send(handle, 'SCRIPT:text');
          expect(fake.turnAccess, [('never', 'default')]);
        },
      );
    }

    test('a mode that could not be sent is not picked', () async {
      final handle = await open(await unwritten(model: ''));
      await handle.selectAgent(agentId: 'plan', id: mintCommandId());
      expect(handle.selectionState.notice, SessionSelectionNotice.refused);
      expect(handle.selectionState.selection?.modeId, isNull);
      expect(writes(), isEmpty);
    });

    test(
      'a queued message that the queue refuses says its own reason',
      () async {
        final handle = await _create(rig);
        await _send(handle, 'SCRIPT:slow');
        await until(() => handle.canStop, 'running');
        final queued = await _send(
          handle,
          'SCRIPT:text later',
          delivery: Delivery.queue,
        );
        fake
          ..failNext('turn/steer', FakeFailure.refused)
          ..failNext('thread/queue/add', FakeFailure.refused);
        final moved = handle.outbox!.switchDelivery(
          handle.session,
          queued.id,
          Delivery.steer,
        );
        await until(() => fake.receivedCount('turn/steer') == 1, 'first try');
        rig.mode.mode = PermissionMode.ask;
        final result = await moved;
        expect(result.refusal, isNull);
        expect(result.entry?.state, SubmissionKind.rejected);
        expect(result.entry?.takenBack, isFalse);
        expect(result.entry?.reason, 'Refused');
        // Kept whole until the user discards it.
        final kept = await handle.outbox!.entries(handle.session);
        expect(
          kept.singleWhere((entry) => entry.commandId == queued.id).text,
          'SCRIPT:text later',
        );
      },
    );

    test('nothing is promised once Codex refused the restriction', () async {
      final handle = await _create(rig);
      await _send(handle, 'SCRIPT:text');
      await until(() => !handle.canStop, 'turn');
      fake
        ..failNext('thread/settings/update', FakeFailure.refused)
        ..failNext('thread/settings/update', FakeFailure.refused);
      rig.mode.mode = PermissionMode.ask;
      await until(() => writes().length == 3, 'refused');
      await fake.pause(const Duration(milliseconds: 30));
      expect(handle.accessNotice, SessionAccessNotice.none);
    });

    test('a lift cut off by a drop is made on the new connection', () async {
      final handle = await _create(rig);
      fake.failNext('thread/settings/update', FakeFailure.drop);
      final sent = await _send(handle, 'SCRIPT:text');
      expect(sent.state, SubmissionKind.admitted);
      expect(fake.turnAccess, [('never', 'default')]);
    });

    test('only a choice of the user reaches an open thread', () async {
      final (_, ref) = seeded();
      await open(ref);
      rig.mode
        ..changeQuietly(PermissionMode.ask)
        ..changeQuietly(PermissionMode.allowAll);
      await fake.pause(const Duration(milliseconds: 30));
      expect(writes(), isEmpty);
      rig.mode.mode = PermissionMode.allowAll;
      await until(() => writes().isNotEmpty, 'lifted');
    });

    test(
      'in Plan the user answers, and Auto-approve does again after',
      () async {
        final handle = await _create(rig);
        await pick(handle, 'plan');
        await _send(handle, fake.escalated('echo one'));
        await until(
          () => handle.current.state!.interactions.isNotEmpty,
          'asked',
        );
        await fake.pause(const Duration(milliseconds: 50));
        expect(handle.current.state!.interactions, hasLength(1));
        await pick(handle, 'default');
        await until(
          () => handle.current.state!.interactions.isEmpty,
          'answered',
        );
      },
    );

    test('starting a goal settles the access first', () async {
      final handle = await _create(rig);
      await until(() => handle.goals!.canAct, 'goal known');
      await handle.goals!.act(SessionGoalAction.start, objective: 'Do it');
      expect(writes(), [_onAccess]);
    });
  });
}
