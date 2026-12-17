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
