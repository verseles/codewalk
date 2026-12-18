part of 'codex_fake_scenarios.dart';

const _onAccess = {
  'approvalPolicy': 'never',
  'sandboxPolicy': {'type': 'dangerFullAccess'},
};

void _fakeCodexUnrestricted() {
  group('Codex Unrestricted', () {
    late FakeCodex fake;
    late _Rig rig;

    setUp(() {
      fake = FakeCodex();
      rig = _Rig(fake);
      addTearDown(fake.stop);
      addTearDown(rig.close);
    });

    (CodexLease, SessionRef) seeded() {
      final id = fake.seedThread(fake.project);
      fake.seedTurns(id, 1);
      final lease = serversOf(fake).acquire(codexProfile, codexCredential);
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

    void expectWrite(SessionRef ref, Json settings) => expect(
      fake.framesOf('thread/settings/update').map((frame) => frame['params']),
      contains(equals({'threadId': ref.nativeId, ...settings})),
    );

    test(
      'new thread can turn on and restores its exact previous sandbox',
      () async {
        final handle = await _create(rig);
        await until(
          () => handle.canEnableUnrestricted,
          'thread/start settings',
        );
        expect(
          handle.unrestrictedControl,
          SessionUnrestrictedControl.separateWithoutSandbox,
        );
        await handle.enableUnrestricted(id: const CommandId('enable'));
        expectWrite(handle.session, _onAccess);
        await until(() => handle.unrestrictedState.inEffect, 'reported on');
        await handle.disableUnrestricted(id: const CommandId('disable'));
        expectWrite(handle.session, {
          'approvalPolicy': 'on-request',
          'sandboxPolicy': {
            'type': 'workspaceWrite',
            'writableRoots': <Object?>[],
            'networkAccess': false,
            'excludeTmpdirEnvVar': false,
            'excludeSlashTmp': false,
          },
        });
        await until(() => handle.canEnableUnrestricted, 'reported off');
        expect(fake.receivedCount('configRequirements/read'), 1);
        expect(fake.receivedCount('config/read'), 0);
      },
    );

    test('restores a named permission profile and granular approval', () async {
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
      await until(() => handle.canEnableUnrestricted, 'granular policy is off');
      await handle.enableUnrestricted(id: const CommandId('enable'));
      await until(() => handle.canDisableUnrestricted, 'reported on');
      handle.close();

      final reopened = await open(ref);
      await reopened.disableUnrestricted(id: const CommandId('disable'));
      expectWrite(ref, previous);
      await until(() => reopened.canEnableUnrestricted, 'reported off');
      expect(fake.receivedCount('config/read'), 0);
    });

    for (final unrestrictedConfig in [false, true]) {
      test(
        unrestrictedConfig
            ? 'fresh open falls back when config itself is unrestricted'
            : 'fresh open restores config for the thread directory',
        () async {
          final (lease, ref) = seeded();
          await external(lease, ref, _onAccess);
          fake.configsByDirectory[fake.project] = unrestrictedConfig
              ? {
                  'approval_policy': 'never',
                  'sandbox_mode': 'danger-full-access',
                }
              : {'approval_policy': 'on-failure', 'sandbox_mode': 'read-only'};
          final handle = await open(ref);
          expect(handle.unrestrictedState.phase, SessionUnrestrictedPhase.on);
          expect(handle.canDisableUnrestricted, isTrue);
          await handle.disableUnrestricted(id: const CommandId('disable'));
          expect(fake.framesOf('config/read').single['params'], {
            'cwd': fake.project,
          });
          expectWrite(ref, {
            'approvalPolicy': unrestrictedConfig ? 'on-request' : 'on-failure',
            'sandboxPolicy': {
              'type': unrestrictedConfig ? 'workspaceWrite' : 'readOnly',
            },
          });
          await until(() => !handle.unrestrictedState.inEffect, 'reported off');
        },
      );
    }

    test('a refused write leaves the state off with a notice', () async {
      final handle = await _create(rig);
      await until(() => handle.canEnableUnrestricted, 'supported');
      fake.failNext('thread/settings/update', FakeFailure.refused);
      await handle.enableUnrestricted(id: const CommandId('enable'));
      expect(handle.unrestrictedState.phase, SessionUnrestrictedPhase.off);
      expect(
        handle.unrestrictedState.notice,
        SessionUnrestrictedNotice.refused,
      );
      expect(handle.canEnableUnrestricted, isTrue);
    });

    test(
      'a lost answer shows unconfirmed, then reads what actually applied',
      () async {
        final (_, ref) = seeded();
        final handle = await open(ref);
        await until(() => handle.canEnableUnrestricted, 'supported');
        final notices = <SessionUnrestrictedNotice>[];
        final updates = handle.updates.listen(
          (_) => notices.add(handle.unrestrictedState.notice),
        );
        addTearDown(updates.cancel);
        final reads = fake.receivedCount('thread/resume');
        fake.loseNextSettingsAnswer = true;
        final enabling = handle.enableUnrestricted(
          id: const CommandId('enable'),
        );
        expect(handle.unrestrictedState.busy, isTrue);
        await enabling;
        await until(
          () =>
              handle.current.phase == SessionLivePhase.live &&
              handle.unrestrictedState.inEffect,
          'whole read sees the applied write',
        );
        expect(notices, contains(SessionUnrestrictedNotice.unconfirmed));
        expect(fake.receivedCount('thread/resume'), greaterThan(reads));
        expect(fake.receivedCount('thread/settings/update'), 1);
        expect(handle.unrestrictedState.busy, isFalse);
      },
    );

    for (final (key, allowed) in [
      ('allowedApprovalPolicies', ['on-request']),
      ('allowedSandboxModes', ['workspace-write']),
    ]) {
      test('$key excludes Unrestricted', () async {
        fake.configRequirements = {key: allowed};
        final handle = await _create(rig);
        final lease = rig.servers.acquire(codexProfile, codexCredential);
        addTearDown(lease.release);
        expect(await lease.server.unrestrictedAllowed(), isFalse);
        expect(handle.supportsUnrestricted, isFalse);
        expect(handle.canEnableUnrestricted, isFalse);
        expect(fake.receivedCount('configRequirements/read'), 1);
      });
    }

    test('missing requirements method does not hide the switch', () async {
      fake.failNext('configRequirements/read', FakeFailure.unsupported);
      final handle = await _create(rig);
      await until(
        () => handle.canEnableUnrestricted,
        'best-effort requirements',
      );
    });

    test(
      'a failed requirements read is not cached for the connection',
      () async {
        final servers = serversOf(fake);
        final lease = servers.acquire(codexProfile, codexCredential);
        addTearDown(lease.release);
        await lease.server.link.ready();
        fake
          ..failNext('configRequirements/read', FakeFailure.refused)
          ..configRequirements = {
            'allowedApprovalPolicies': ['on-request'],
          };
        final slot = CodexSlot(lease, credential: codexCredential);
        addTearDown(slot.close);
        await until(
          () => slot.unrestricted.supported,
          'failed read answers fail-open',
        );
        expect(fake.receivedCount('configRequirements/read'), 1);
        await slot.unrestricted.readRequirements();
        expect(slot.unrestricted.supported, isFalse);
        expect(fake.receivedCount('configRequirements/read'), 2);
      },
    );

    testWidgets(
      'a new Codex session in Allow all does not write Unrestricted before '
      'its first prompt',
      (tester) async {
        rig.mode.mode = PermissionMode.allowAll;
        late CatalogRig catalog;
        late WorkspaceDraftController workspace;
        late SessionLiveController live;
        await tester.runAsync(() async {
          final made = await rig.actions.create(
            directory: rig.fake.project,
            title: null,
          );
          final ref = made.session!;
          catalog = CatalogRig(withFeed: false);
          await catalog.repository.saveCredential(
            codexProfile,
            codexCredential,
          );
          await catalog.sessions.initialize();
          final metadata = V2MetadataStore(backend: FakeMetadataBackend());
          final store = WorkspaceDraftStore(
            payloads: PreferencesPayloadStore(metadata),
            index: metadata,
          );
          final summary = SessionSummary(
            info: SessionInfo(
              ref: ref,
              title: 'new',
              ownership: const OwnershipInfo.unknown(reason: 'test'),
            ),
          );
          final handoff = WorkspaceFirstPrompt(
            key: WorkspaceDraftKey(
              profileId: codexProfile.id,
              harnessId: ref.harness.value,
              canonicalDirectory: rig.fake.project,
            ),
            summary: summary,
            text: 'SCRIPT:text',
            commandId: const CommandId('cmd_1'),
            profile: codexProfile,
          );
          workspace = _HandoffWorkspace(
            catalog: catalog.sessions,
            store: store,
            handoff: handoff,
          );
          live = SessionLiveController(
            hosts: catalog.hosts,
            profile: codexProfile,
            summary: summary,
            directory: rig.directory,
            permissionModes: _AllowAllMode(),
          );
          await live.start();
          for (
            var i = 0;
            i < 400 &&
                (!live.composer.canSend ||
                    !live.supportsUnrestricted ||
                    !live.canEnableUnrestricted);
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
        });
        addTearDown(catalog.dispose);
        addTearDown(workspace.dispose);
        addTearDown(live.dispose);
        expect(live.composer.canSend, isTrue);
        expect(live.supportsUnrestricted, isTrue);
        expect(live.canEnableUnrestricted, isTrue);
        await tester.pumpWidget(
          WorkspaceFirstPromptDelivery(
            workspace: workspace,
            live: live,
            child: const SizedBox.shrink(),
          ),
        );
        await tester.pump();
        for (
          var i = 0;
          i < 50 &&
              (fake.receivedCount('turn/start') == 0 || live.composer.sending);
          i++
        ) {
          await tester.pump(const Duration(milliseconds: 10));
          if (live.composer.sending) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
          }
        }
        await tester.pump();
        expect(live.composer.sending, isFalse);
        expect(fake.receivedCount('turn/start'), 1);
        expect(fake.framesOf('thread/settings/update'), isEmpty);
        final sent =
            fake.framesOf('turn/start').single['params']
                as Map<String, Object?>;
        expect(sent['clientUserMessageId'], 'cmd_1');
        expect(sent['input'], [
          {'type': 'text', 'text': 'SCRIPT:text'},
        ]);
      },
    );

    test(
      'another client flips the state through the settings notification',
      () async {
        final (lease, ref) = seeded();
        final handle = await open(ref);
        expect(handle.unrestrictedState.phase, SessionUnrestrictedPhase.off);
        await external(lease, ref, _onAccess);
        await until(
          () => handle.canDisableUnrestricted,
          'other client turned on',
        );
        await external(lease, ref, {
          'approvalPolicy': 'never',
          'sandboxPolicy': {'type': 'workspaceWrite'},
        });
        await until(() => handle.canEnableUnrestricted, 'sandbox is on again');
      },
    );
  });
}

final class _HandoffWorkspace extends WorkspaceDraftController {
  _HandoffWorkspace({
    required super.catalog,
    required super.store,
    required this.handoff,
  });

  WorkspaceFirstPrompt? handoff;

  @override
  WorkspaceFirstPrompt? firstPromptFor(SessionRef ref) =>
      handoff?.session == ref ? handoff : null;

  @override
  bool owns(WorkspaceFirstPrompt value) => identical(handoff, value);

  @override
  Future<void> finishHandoff(
    WorkspaceFirstPrompt value, {
    required bool recorded,
  }) async {
    if (identical(handoff, value)) handoff = null;
  }
}

final class _AllowAllMode extends EditablePermissionModePolicy {
  @override
  bool get loaded => true;
  @override
  bool get hasPersistenceError => false;
  @override
  bool get overridesUnreadable => false;
  @override
  SessionPermissionModeState effectiveFor(SessionRef session) =>
      const SessionPermissionModeState(
        mode: PermissionMode.allowAll,
        source: PermissionModeSource.global,
      );
  @override
  Future<bool> setSessionMode(SessionRef session, PermissionMode mode) async =>
      false;
  @override
  Future<bool> clearSessionMode(SessionRef session) async => false;
  @override
  Future<void> clearPersistenceError() async {}
}
