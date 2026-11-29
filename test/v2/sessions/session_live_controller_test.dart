import 'dart:async';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/platform/sessions/permission_mode_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_stop.dart';
import 'package:codewalk/shared/sessions/session_unrestricted.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';
import '../storage/storage_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';

void main() {
  late CatalogRig rig;
  late LiveDirectory directory;
  late SessionLiveController controller;
  late SessionRef ref;
  setUp(() async {
    rig = CatalogRig();
    await rig.save('a');
    await rig.sessions.initialize();
    directory = LiveDirectory();
    final summary = CatalogSource(profile('a')).row('one');
    ref = summary.info.ref;
    controller = SessionLiveController(
      hosts: rig.hosts,
      profile: profile('a'),
      summary: summary,
      directory: directory,
    );
  });
  tearDown(() {
    controller.dispose();
    rig.dispose();
  });

  test(
    'rename updates the display label while keeping the existing lease',
    () async {
      final opening = controller.start();
      final handle = directory.grant(ref);
      await opening;
      final original = controller.profile;
      expect(
        await rig.hosts.updateProfile(
          original,
          label: 'Renamed server',
          endpoint: original.endpoint,
          expectedRevision: rig.hosts.catalogRevision,
        ),
        isTrue,
      );
      expect(controller.profileLabel, 'Renamed server');
      expect(controller.profile, same(original));
      expect(handle.closes, 0);
      expect(directory.opens, hasLength(1));
    },
  );

  test('an old pending acquisition stays invalid after URL ABA', () async {
    final opening = controller.start();
    final original = controller.profile;
    expect(
      await rig.hosts.updateProfile(
        original,
        label: original.label,
        endpoint: original.endpoint.resolve('/other/'),
        expectedRevision: rig.hosts.catalogRevision,
      ),
      isTrue,
    );
    final moved = rig.hosts.profiles.single;
    expect(
      await rig.hosts.updateProfile(
        moved,
        label: original.label,
        endpoint: original.endpoint,
        expectedRevision: rig.hosts.catalogRevision,
      ),
      isTrue,
    );
    final late = directory.grant(ref);
    await opening;
    expect(late.closes, 1);
    expect(controller.view, isNull);
    expect(controller.failure, SessionLiveFailure.sourceChanged);
    expect(controller.composer.canSend, isFalse);
  });

  test(
    'Stop requires live current running or retrying, never resumes shutdown',
    () async {
      final opening = controller.start();
      final handle = directory.grant(ref)..stopAvailable = true;
      await opening;
      for (final kind in ExecutionKind.values) {
        handle.emit(
          SessionLiveView(
            session: ref,
            phase: SessionLivePhase.live,
            state: liveState(
              ref,
              execution: ExecutionState(kind: OpenValue.known(kind)),
            ),
          ),
        );
        await pumpEventQueue();
        expect(
          controller.canStop,
          kind == ExecutionKind.running || kind == ExecutionKind.retrying,
          reason: kind.name,
        );
      }
      for (final phase in SessionLivePhase.values) {
        handle.emit(
          SessionLiveView(
            session: ref,
            phase: phase,
            state: liveState(
              ref,
              execution: const ExecutionState(
                kind: OpenValue.known(ExecutionKind.running),
              ),
            ),
          ),
        );
        await pumpEventQueue();
        expect(
          controller.canStop,
          phase == SessionLivePhase.live,
          reason: phase.name,
        );
      }
      handle.emit(
        SessionLiveView(
          session: ref,
          phase: SessionLivePhase.live,
          stale: true,
          state: liveState(
            ref,
            execution: const ExecutionState(
              kind: OpenValue.known(ExecutionKind.running),
            ),
          ),
        ),
      );
      await pumpEventQueue();
      await controller.stopCurrentTurn();
      expect(handle.stops, isEmpty);
    },
  );

  test(
    'one command per deliberate Stop; uncertainty never auto-replays',
    () async {
      final opening = controller.start();
      final handle = directory.grant(ref)..stopAvailable = true;
      final pending = Completer<SessionStopState>();
      handle.stopAction = (_) => pending.future;
      await opening;
      handle.emit(
        SessionLiveView(
          session: ref,
          phase: SessionLivePhase.live,
          state: liveState(
            ref,
            execution: const ExecutionState(
              kind: OpenValue.known(ExecutionKind.running),
            ),
          ),
        ),
      );
      await pumpEventQueue();
      final first = controller.stopCurrentTurn();
      await controller.stopCurrentTurn();
      expect(handle.stops, hasLength(1));
      expect(controller.stopping, isTrue);
      pending.complete(
        const SessionStopState(phase: SessionStopPhase.unconfirmed),
      );
      await first;
      await pumpEventQueue();
      expect(controller.state?.execution?.kind.known, ExecutionKind.running);
      expect(handle.stops, hasLength(1));
      handle.stopAction = (_) async =>
          const SessionStopState(phase: SessionStopPhase.idle);
      await controller.stopCurrentTurn();
      expect(handle.stops, hasLength(2));
      expect(handle.stops[0], isNot(handle.stops[1]));
    },
  );

  test(
    'credential removal drops a late Stop result and prevents new commands',
    () async {
      final opening = controller.start();
      final handle = directory.grant(ref)..stopAvailable = true;
      final pending = Completer<SessionStopState>();
      handle.stopAction = (_) => pending.future;
      await opening;
      handle.emit(
        SessionLiveView(
          session: ref,
          phase: SessionLivePhase.live,
          state: liveState(
            ref,
            execution: const ExecutionState(
              kind: OpenValue.known(ExecutionKind.running),
            ),
          ),
        ),
      );
      await pumpEventQueue();
      final stop = controller.stopCurrentTurn();
      await rig.hosts.remove(rig.hosts.profiles.single);
      pending.complete(
        const SessionStopState(phase: SessionStopPhase.requested),
      );
      await stop;
      expect(controller.stopState.phase, SessionStopPhase.ready);
      expect(controller.canStop, isFalse);
      expect(controller.view, isNull);
      await controller.stopCurrentTurn();
      expect(handle.stops, hasLength(1));
    },
  );

  test(
    'opens one lease with the saved credential and follows its views',
    () async {
      final opening = controller.start();
      expect(controller.loading, isTrue);
      expect(directory.credentials.single.secret, 'fake-a');
      final handle = directory.grant(ref);
      await opening;
      await pumpEventQueue();
      expect(controller.phase, SessionLivePhase.connecting);
      handle.emit(
        SessionLiveView(
          session: ref,
          phase: SessionLivePhase.live,
          state: liveState(ref),
        ),
      );
      await pumpEventQueue();
      expect(controller.phase, SessionLivePhase.live);
      expect(controller.loading, isFalse);
      expect(controller.canRetry, isFalse);
      expect(controller.state, isNotNull);
      controller.dispose();
      expect(handle.closes, 1);
    },
  );

  test('a start made while the servers load opens once they are read '
      '(#564)', () async {
    final reload = rig.hosts.load();
    await controller.start();
    expect(controller.failure, SessionLiveFailure.unavailable);
    expect(directory.credentials, isEmpty);
    await reload;
    await pumpEventQueue();
    expect(directory.credentials.single.secret, 'fake-a');
    directory.grant(ref);
    await pumpEventQueue();
    expect(controller.failure, isNull);
  });

  test('a server that is down is not probed again on each hosts notice '
      '(#564)', () async {
    final opening = controller.start();
    directory.fail(SessionLiveFailure.unavailable);
    await opening;
    await rig.hosts.load();
    await pumpEventQueue();
    expect(directory.credentials, hasLength(1));
    expect(controller.failure, SessionLiveFailure.unavailable);
  });

  test(
    'an open that a reload interrupted opens again after it (#564)',
    () async {
      final opening = controller.start();
      expect(directory.credentials, hasLength(1));
      final reload = rig.hosts.load();
      directory.fail(SessionLiveFailure.sourceChanged);
      await opening;
      expect(controller.failure, SessionLiveFailure.sourceChanged);
      await reload;
      await pumpEventQueue();
      expect(directory.credentials, hasLength(2));
      directory.grant(ref);
      await pumpEventQueue();
      expect(controller.failure, isNull);
    },
  );

  test('a start during a failed reload opens once the servers read '
      '(#564)', () async {
    rig.repository.failLoad = true;
    final reload = rig.hosts.load();
    await controller.start();
    await reload;
    expect(rig.hosts.storageError, isTrue);
    expect(directory.credentials, isEmpty);
    rig.repository.failLoad = false;
    await rig.hosts.load();
    await pumpEventQueue();
    expect(directory.credentials.single.secret, 'fake-a');
  });

  test('an open failing after a finished reload opens again (#564)', () async {
    final opening = controller.start();
    await rig.hosts.load();
    directory.fail(SessionLiveFailure.sourceChanged);
    await opening;
    await pumpEventQueue();
    expect(directory.credentials, hasLength(2));
  });

  test('a refused credential is not retried after a reload (#564)', () async {
    final opening = controller.start();
    await rig.hosts.load();
    directory.fail(SessionLiveFailure.authenticationRequired);
    await opening;
    await pumpEventQueue();
    expect(directory.credentials, hasLength(1));
    expect(controller.failure, SessionLiveFailure.authenticationRequired);
  });

  test('an interrupted open never reopens with a replaced credential '
      '(#564)', () async {
    final opening = controller.start();
    rig.repository.secrets[profile('a').id] = 'replaced';
    final reload = rig.hosts.load();
    directory.fail(SessionLiveFailure.sourceChanged);
    await opening;
    await reload;
    await pumpEventQueue();
    expect(directory.credentials, hasLength(1));
  });

  test('an open a failed reload cut keeps its credential (#564)', () async {
    final opening = controller.start();
    rig.repository.failLoad = true;
    await rig.hosts.load();
    expect(rig.hosts.storageError, isTrue);
    directory.fail(SessionLiveFailure.sourceChanged);
    await opening;
    rig.repository
      ..failLoad = false
      ..secrets[profile('a').id] = 'replaced';
    await rig.hosts.load();
    await pumpEventQueue();
    expect(directory.credentials, hasLength(1));
  });

  test(
    'a refused session stays refused after a failed reload (#564)',
    () async {
      final opening = controller.start();
      directory.fail(SessionLiveFailure.authenticationRequired);
      await opening;
      rig.repository.failLoad = true;
      await rig.hosts.load();
      rig.repository.failLoad = false;
      await rig.hosts.load();
      await pumpEventQueue();
      expect(directory.credentials, hasLength(1));
    },
  );

  test(
    'a live session cut by a failed reload reconnects after it (#564)',
    () async {
      final opening = controller.start();
      directory.grant(ref);
      await opening;
      rig.repository.failLoad = true;
      await rig.hosts.load();
      rig.repository.failLoad = false;
      await rig.hosts.load();
      await pumpEventQueue();
      expect(directory.credentials, hasLength(2));
    },
  );

  test(
    'a stream that needs sign-in stays so after a failed reload (#564)',
    () async {
      final opening = controller.start();
      final handle = directory.grant(ref);
      await opening;
      handle.emit(
        SessionLiveView(session: ref, phase: SessionLivePhase.authRequired),
      );
      await pumpEventQueue();
      rig.repository.failLoad = true;
      await rig.hosts.load();
      rig.repository.failLoad = false;
      await rig.hosts.load();
      await pumpEventQueue();
      expect(directory.credentials, hasLength(1));
    },
  );

  test('a retry during a storage outage keeps the awaited credential '
      '(#564)', () async {
    final opening = controller.start();
    directory.grant(ref);
    await opening;
    rig.repository.failLoad = true;
    await rig.hosts.load();
    await controller.start();
    rig.repository
      ..failLoad = false
      ..secrets[profile('a').id] = 'replaced';
    await rig.hosts.load();
    await pumpEventQueue();
    expect(directory.credentials, hasLength(1));
  });

  test('a shown session asks its lease to catch up first (#562)', () async {
    controller.prioritize();
    final opening = controller.start();
    final handle = directory.grant(ref);
    await opening;
    expect(handle.prioritized, 1);
    controller.prioritize();
    expect(handle.prioritized, 2);
    controller.leave();
    expect(handle.deprioritized, 1);
    final reopening = controller.start();
    final next = directory.grant(ref);
    await reopening;
    expect(next.prioritized, 0);
  });

  test('terminal failures can retry; a live view cannot', () async {
    final opening = controller.start();
    directory.fail(SessionLiveFailure.capacity);
    await opening;
    expect(controller.failure, SessionLiveFailure.capacity);
    expect(controller.canRetry, isTrue);
    final retry = controller.retry();
    expect(directory.opens, hasLength(2));
    final handle = directory.grant(ref);
    await retry;
    handle.emit(SessionLiveView(session: ref, phase: SessionLivePhase.live));
    await pumpEventQueue();
    expect(controller.failure, isNull);
    expect(controller.canRetry, isFalse);
    await controller.retry();
    expect(directory.opens, hasLength(2));
    handle.emit(
      SessionLiveView(session: ref, phase: SessionLivePhase.degraded),
    );
    await pumpEventQueue();
    expect(controller.canRetry, isTrue);
  });

  test(
    'a lease granted after dispose or restart is closed, not adopted',
    () async {
      final first = controller.start();
      final second = controller.start();
      directory.opens.first.complete(LiveHandle(ref));
      await first;
      final late = directory.opens.first.future;
      expect((await late as LiveHandle).closes, 1);
      final handle = directory.grant(ref);
      await second;
      expect(handle.closes, 0);
      controller.dispose();
      expect(handle.closes, 1);
    },
  );

  test('a lease for another session is rejected', () async {
    final opening = controller.start();
    final foreign = directory.grant(
      SessionRef(ref.host, ref.harness, 'ses_other'),
    );
    await opening;
    expect(foreign.closes, 1);
    expect(controller.failure, SessionLiveFailure.incompatibleResponse);
  });

  test('removing the credential detaches the lease', () async {
    final opening = controller.start();
    final handle = directory.grant(ref);
    await opening;
    await rig.hosts.remove(rig.hosts.profiles.single);
    await pumpEventQueue();
    expect(handle.closes, 1);
    expect(controller.view, isNull);
    expect(controller.failure, SessionLiveFailure.authenticationRequired);
  });

  test('no credential fails before opening anything', () async {
    await rig.hosts.remove(rig.hosts.profiles.single);
    await controller.start();
    expect(directory.opens, isEmpty);
    expect(controller.failure, SessionLiveFailure.authenticationRequired);
  });

  group('permission mode', () {
    test('reports unavailable and ignores edits without a policy', () async {
      expect(controller.permissionModes, isNull);
      expect(controller.permissionModeState.mode, isNull);
      expect(controller.canChangePermissionMode, isFalse);
      expect(await controller.setPermissionMode(PermissionMode.ask), isFalse);
      expect(await controller.useDefaultPermissionMode(), isFalse);
    });

    test('delegates the owning session and survives dispose', () async {
      final policy = PermissionModeStore(
        store: V2MetadataStore(backend: FakeMetadataBackend()),
      );
      await policy.initialize();
      addTearDown(policy.dispose);
      final summary = CatalogSource(profile('a')).row('one');
      final live = SessionLiveController(
        hosts: rig.hosts,
        profile: profile('a'),
        summary: summary,
        directory: directory,
        permissionModes: policy,
      );
      expect(live.permissionModeState.source, PermissionModeSource.defaultOn);
      expect(await live.setPermissionMode(PermissionMode.ask), isTrue);
      expect(live.permissionModeState.mode, PermissionMode.ask);
      expect(live.permissionModeState.source, PermissionModeSource.session);
      expect(await live.useDefaultPermissionMode(), isTrue);
      expect(live.permissionModeState.source, PermissionModeSource.defaultOn);
      // Picking Allow all while the default applies it never pins an override.
      expect(await live.setPermissionMode(PermissionMode.allowAll), isTrue);
      expect(live.permissionModeState.source, PermissionModeSource.defaultOn);
      // An explicit Ask under an Ask default is still stored for the session.
      expect(await policy.setDefaultMode(PermissionMode.ask), isTrue);
      expect(await live.setPermissionMode(PermissionMode.ask), isTrue);
      expect(live.permissionModeState.source, PermissionModeSource.session);
      expect(await policy.setDefaultMode(PermissionMode.allowAll), isTrue);
      expect(live.permissionModeState.mode, PermissionMode.ask);
      expect(await live.useDefaultPermissionMode(), isTrue);
      live.dispose();
      expect(await live.setPermissionMode(PermissionMode.allowAll), isFalse);
      // The disposed controller no longer listens; the store keeps working.
      expect(await policy.setSessionMode(ref, PermissionMode.ask), isTrue);
    });
  });

  test('a selection change needs a live current lease', () async {
    final opening = controller.start();
    final handle = directory.grant(ref)..selectionAvailable = true;
    await opening;
    final model = ModelEntry(
      id: 'alpha',
      providerId: 'prov',
      label: 'Alpha',
      variants: ['high'],
    );
    final agent = CatalogEntry(
      id: 'plan',
      kind: const OpenValue.known(CatalogKind.agent),
      label: 'Plan',
    );
    expect(controller.supportsSelection, isTrue);
    expect(controller.canChangeSelection, isFalse, reason: 'not live yet');
    await controller.selectModel(model, variant: 'high');
    expect(handle.selectionCalls, isEmpty);
    handle.emit(
      SessionLiveView(
        session: ref,
        phase: SessionLivePhase.live,
        state: liveState(ref),
      ),
    );
    await pumpEventQueue();
    expect(controller.canChangeSelection, isTrue);
    await controller.selectModel(model, variant: 'high');
    await controller.selectAgent(agent);
    expect(handle.selectionCalls, ['model:prov/alpha:high', 'agent:plan']);
    // Each gesture takes its own command id.
    expect(handle.selectionIds.toSet(), hasLength(2));
    handle.emit(
      SessionLiveView(
        session: ref,
        phase: SessionLivePhase.live,
        stale: true,
        state: liveState(ref),
      ),
    );
    await pumpEventQueue();
    expect(controller.canChangeSelection, isFalse);
    await controller.refreshSelection();
    await controller.selectAgent(agent);
    expect(handle.selectionCalls, hasLength(2));
  });

  test('Unrestricted needs a live current lease and forwards once', () async {
    final opening = controller.start();
    final handle = directory.grant(ref)
      ..unrestrictedAvailable = true
      ..unrestrictedState = const SessionUnrestrictedState(
        phase: SessionUnrestrictedPhase.off,
      );
    await opening;
    expect(controller.supportsUnrestricted, isTrue);
    expect(controller.canEnableUnrestricted, isFalse, reason: 'not live yet');
    await controller.enableUnrestricted();
    expect(handle.unrestrictedCalls, isEmpty);
    handle.emit(
      SessionLiveView(
        session: ref,
        phase: SessionLivePhase.live,
        state: liveState(ref),
      ),
    );
    await pumpEventQueue();
    expect(controller.canEnableUnrestricted, isTrue);
    expect(controller.canDisableUnrestricted, isFalse);
    await controller.enableUnrestricted();
    expect(handle.unrestrictedCalls, ['enable']);
    handle.emit(
      SessionLiveView(
        session: ref,
        phase: SessionLivePhase.live,
        stale: true,
        state: liveState(ref),
      ),
    );
    await pumpEventQueue();
    expect(controller.canRefreshUnrestricted, isFalse);
    await controller.refreshUnrestricted();
    expect(handle.unrestrictedCalls, ['enable']);
  });
}
