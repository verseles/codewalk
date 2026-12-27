@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/sessions/antigravity/antigravity_catalog_source.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_live_data.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_live_directory.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_models.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_servers.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/sessions/command_ids.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_selection.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

import '../../storage/storage_fakes.dart';
import 'antigravity_rig.dart';

void main() {
  late AgyHarness harness;
  late GatedAgyShell shell;
  late AntigravityServers servers;
  late AntigravityTestConnection connection;
  late AntigravityLiveDirectory directory;
  late AgyFixedMode mode;

  setUp(() {
    harness = AgyHarness();
    addTearDown(harness.dispose);
    shell = GatedAgyShell(harness.shell);
    connection = harness.connect();
    servers = serversFor(
      harness,
      shell: shell,
      connect: (_, _) async => connection,
    );
    directory = directoryOf(
      servers: servers,
      mode: mode = AgyFixedMode(PermissionMode.ask),
      payloads: AgyMemoryStore(),
    );
    addTearDown(directory.close);
  });

  Future<SessionRef> create() async =>
      (await directory
              .creationFor(antigravityProfile, antigravityCredential)
              .create(directory: harness.project))
          .session!;

  Future<SessionLiveHandle> open(SessionRef ref) async {
    final handle = await directory.open(
      profile: antigravityProfile,
      credential: antigravityCredential,
      session: ref,
    );
    addTearDown(handle.close);
    return handle;
  }

  Future<SessionLiveHandle> live() async {
    final handle = await open(await create());
    await until(() => handle.current.phase == SessionLivePhase.live, 'live');
    return handle;
  }

  Future<void> pick(SessionLiveHandle handle, String model, String? variant) =>
      handle.selectModel(
        modelId: model,
        providerId: antigravityProvider,
        variant: variant,
        id: mintCommandId(),
      );

  (String?, String?, String?) shown(SessionLiveHandle handle) {
    final selection = handle.selectionState.selection;
    return (selection?.modelId, selection?.modelVariant, selection?.modeId);
  }

  bool isExchange(String script, [List<String>? _]) =>
      script == antigravityExchangeScript;
  bool isHistory(String script, List<String> args) =>
      script == antigravityOneshotScript && args.contains('load');

  test('a pick shows while it is applied, in one bounded mutation', () async {
    final handle = await live();
    expect(shown(handle), ('gemini-4-neon', 'high', 'default'));
    expect(handle.canChangeSelection, isTrue);

    shell.holds = isExchange;
    final trips = shell.scripts.length;
    final picking = pick(handle, 'claude-sonnet-5-5', 'high');
    expect(shown(handle), ('claude-sonnet-5-5', 'high', 'default'));
    expect(handle.selectionState.phase, SessionSelectionPhase.pending);
    expect(handle.selectionState.holdsSend, isTrue);
    expect(handle.canChangeSelection, isFalse);
    await until(() => shell.held == 1, 'held pick');
    shell.release();
    await picking;
    expect(handle.selectionState.phase, SessionSelectionPhase.idle);
    expect(handle.selectionState.notice, SessionSelectionNotice.none);
    // The new model came with its own level, so the same one was sent again.
    expect(shown(handle), ('claude-sonnet-5-5', 'high', 'default'));
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final used = shell.scripts.skip(trips);
    expect(used.where(isExchange), hasLength(1));
    // The periodic ownership check may add one.
    expect(used.length, lessThanOrEqualTo(4));

    final mode = handle.selectAgent(agentId: 'plan', id: mintCommandId());
    expect(shown(handle), ('claude-sonnet-5-5', 'high', 'plan'));
    await mode;
    expect(shown(handle), ('claude-sonnet-5-5', 'high', 'plan'));
  });

  test('a refused pick goes back to the real selection', () async {
    final handle = await live();
    File('${harness.fakeState}/refuse').writeAsStringSync('claude-sonnet-5-5');
    final picking = pick(handle, 'claude-sonnet-5-5', 'high');
    expect(shown(handle).$1, 'claude-sonnet-5-5');
    await picking;
    expect(shown(handle), ('gemini-4-neon', 'high', 'default'));
    expect(handle.selectionState.phase, SessionSelectionPhase.idle);
    expect(handle.selectionState.notice, SessionSelectionNotice.refused);
  });

  test('an unconfirmed pick stays so until the journal is read', () async {
    final handle = await live();
    shell.fails = (script) => isExchange(script) ? 1 : null;
    await pick(handle, 'claude-sonnet-5-5', 'high');
    expect(handle.selectionState.phase, SessionSelectionPhase.unconfirmed);
    // Another writer keeps the lock: the read times out on it.
    shell.fails = (script) => script == antigravityJournalScript ? 6 : null;
    await handle.refreshSelection();
    expect(handle.selectionState.phase, SessionSelectionPhase.unconfirmed);
    expect(handle.selectionState.holdsSend, isTrue);
    shell.fails = null;
    // It is read again by itself, and a check then settles the pick.
    await until(() => handle.current.phase == SessionLivePhase.live, 'live');
    expect(handle.selectionState.phase, SessionSelectionPhase.unconfirmed);
    await handle.refreshSelection();
    expect(handle.selectionState.phase, SessionSelectionPhase.idle);
    expect(shown(handle), ('gemini-4-neon', 'high', 'default'));
  });

  Object? savedModel(SessionRef ref) {
    final file = File('${harness.stateRoot}/${ref.nativeId}/selection');
    return file.existsSync()
        ? (jsonDecode(file.readAsStringSync()) as Map)['model']
        : null;
  }

  test(
    'a pick whose trip was lost after the reply settles by itself',
    () async {
      final handle = await live();
      shell.loses = isExchange;
      final picking = pick(handle, 'claude-sonnet-5-5', 'high');
      await picking;
      shell.loses = null;
      expect(handle.selectionState.phase, SessionSelectionPhase.unconfirmed);
      await until(
        () => handle.selectionState.phase == SessionSelectionPhase.idle,
        'settled pick',
      );
      expect(handle.canChangeSelection, isTrue);
      expect(shown(handle), ('claude-sonnet-5-5', 'high', 'default'));
      await until(
        () => savedModel(handle.session) == 'claude-sonnet-5-5',
        'saved selection',
      );
    },
  );

  test('a pick lost without a run waits for a read of its own', () async {
    final handle = await live();
    final ref = handle.session;
    final runs = AntigravityRuns(shell: harness.shell);
    Process.killPid((await runs.listRuns(ref.nativeId)).single.pid);
    final sessions = servers
        .acquire(antigravityProfile, antigravityCredential)
        .server
        .data
        .liveSessions!;
    await until(() => sessions.liveRun(ref) == null, 'end of the run');
    await until(() => handle.current.phase == SessionLivePhase.live, 'live');
    shell.before = (script) async {
      if (script == antigravitySelectionScript) throw TimeoutException('lost');
    };
    await pick(handle, 'claude-sonnet-5-5', 'high');
    shell.before = null;
    expect(handle.selectionState.phase, SessionSelectionPhase.unconfirmed);
    // The list gives it another title, which tells nothing of the pick.
    sessions.observeListed(ref, title: 'Renamed');
    await until(
      () => handle.current.state?.info?.title == 'Renamed',
      'new title',
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(handle.selectionState.phase, SessionSelectionPhase.unconfirmed);
    await sessions.refresh(ref);
    await until(
      () => handle.selectionState.phase == SessionSelectionPhase.idle,
      'settled pick',
    );
    expect(shown(handle), ('gemini-4-neon', 'high', 'default'));
  });

  group('a pick that agy does not answer', () {
    late SessionLiveHandle handle;
    late SessionRef ref;
    late AntigravityRuns runs;

    /// Picks another model and lets the exchange give up without a reply.
    Future<void> unanswered({SessionLiveHandle? on, bool lost = false}) async {
      handle = on ?? await live();
      ref = handle.session;
      runs = AntigravityRuns(shell: harness.shell);
      if (lost) shell.loses = isExchange;
      File('${harness.fakeState}/hold').writeAsStringSync('claude-sonnet-5-5');
      final picking = pick(handle, 'claude-sonnet-5-5', 'high');
      await until(
        () => File('${harness.fakeState}/holding').existsSync(),
        'held reply',
      );
      final run = (await runs.listRuns(ref.nativeId)).single;
      await (await runs.open(
        sessionId: ref.nativeId,
        runId: run.runId,
      )).yieldExchange();
      await picking;
    }

    void answer() => File('${harness.fakeState}/hold').deleteSync();

    Future<void> expectHeld(SessionLiveHandle handle) async {
      final state = handle.selectionState;
      expect(state.phase, SessionSelectionPhase.unconfirmed);
      expect(state.holdsSend, isTrue);
      expect(state.awaitingReport, isTrue);
      expect(shown(handle), ('gemini-4-neon', 'high', 'default'));
      expect(handle.canChangeSelection, isFalse);
      final sent = await handle.outbox!.submit(
        session: ref,
        commandId: mintCommandId(),
        draft: PromptDraft(text: 'hello'),
        delivery: Delivery.steer,
      );
      expect(sent.entry, isNull);
    }

    Future<void> expectSettled(SessionLiveHandle handle, String model) async {
      await until(
        () => handle.selectionState.phase == SessionSelectionPhase.idle,
        'settled pick',
      );
      expect(handle.canChangeSelection, isTrue);
      expect(shown(handle).$1, model);
      await until(() => savedModel(ref) == model, 'saved selection');
    }

    Future<bool> running() async =>
        (await runs.listRuns(ref.nativeId)).any((run) => run.alive);

    test('holds the automatic answers while it may still be Plan', () async {
      handle = await live();
      ref = handle.session;
      await handle.outbox!.submit(
        session: ref,
        commandId: mintCommandId(),
        draft: PromptDraft(text: 'approval'),
        delivery: Delivery.steer,
      );
      await until(
        () => handle.current.state!.interactions.isNotEmpty,
        'request',
      );
      runs = AntigravityRuns(shell: harness.shell);
      shell.loses = isExchange;
      File('${harness.fakeState}/hold').writeAsStringSync('plan');
      final picking = handle.selectAgent(agentId: 'plan', id: mintCommandId());
      await until(
        () => File('${harness.fakeState}/holding').existsSync(),
        'held reply',
      );
      final run = (await runs.listRuns(ref.nativeId)).single;
      await (await runs.open(
        sessionId: ref.nativeId,
        runId: run.runId,
      )).yieldExchange();
      await picking;
      shell.loses = null;
      await handle.refreshSelection();
      expect(handle.selectionState.phase, SessionSelectionPhase.unconfirmed);
      mode.mode = PermissionMode.allowAll;
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(handle.current.state!.interactions, hasLength(1));
      // CodeWalk does not answer now, so it does not say so.
      expect(handle.accessNotice.name, isNot('answeredHere'));
      answer();
      await until(() => shown(handle).$3 == 'plan', 'Plan');
      expect(handle.current.state!.interactions, hasLength(1));
    });

    test('of another client may be Plan, whatever was picked here', () async {
      handle = await live();
      ref = handle.session;
      await handle.selectAgent(agentId: 'accept-edits', id: mintCommandId());
      expect(shown(handle).$3, 'accept-edits');
      await handle.outbox!.submit(
        session: ref,
        commandId: mintCommandId(),
        draft: PromptDraft(text: 'approval'),
        delivery: Delivery.steer,
      );
      await until(
        () => handle.current.state!.interactions.isNotEmpty,
        'request',
      );
      runs = AntigravityRuns(shell: harness.shell);
      final live0 = (await runs.listRuns(ref.nativeId)).single;
      final run = await runs.open(sessionId: ref.nativeId, runId: live0.runId);
      // Mine is not answered yet when theirs comes, so one read brings the
      // answer to mine together with the open request of theirs.
      File('${harness.fakeState}/hold').writeAsStringSync('default');
      final picking = handle.selectAgent(
        agentId: 'default',
        id: mintCommandId(),
      );
      await until(
        () => File('${harness.fakeState}/holding').existsSync(),
        'held reply of mine',
      );
      await run.yieldExchange();
      await picking;
      File('${harness.fakeState}/holding').deleteSync();
      final theirs = AcpRequest('theirs', AcpMethod.setConfigOption, {
        'sessionId': ref.nativeId,
        'configId': 'mode',
        'value': 'plan',
      });
      File('${harness.fakeState}/hold').writeAsStringSync('plan');
      // The run takes no second change before mine is answered.
      var outcome = AntigravitySendOutcome.unanswered;
      for (var i = 0; i < 200; i++) {
        outcome = await run.sendLine(theirs.encode());
        if (outcome != AntigravitySendOutcome.unanswered) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(outcome, AntigravitySendOutcome.written);
      await until(
        () => File('${harness.fakeState}/holding').existsSync(),
        'held reply',
      );
      await until(
        () => handle.selectionState.phase == SessionSelectionPhase.unconfirmed,
        'seen here',
      );
      mode.mode = PermissionMode.allowAll;
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(handle.current.state!.interactions, hasLength(1));
      answer();
    });

    test('stays unconfirmed until the late reply', () async {
      await unanswered();
      await expectHeld(handle);
      answer();
      await expectSettled(handle, 'claude-sonnet-5-5');
      // The rest of the pick was never sent: the new model's own level holds.
      expect(shown(handle), ('claude-sonnet-5-5', 'medium', 'default'));
    });

    test('is given up when the user checks it again', () async {
      await unanswered();
      await expectHeld(handle);
      await handle.refreshSelection();
      expect(handle.current.phase, SessionLivePhase.live);
      expect(await running(), isFalse);
      await expectSettled(handle, 'gemini-4-neon');
      answer();
      final sent = await handle.outbox!.submit(
        session: ref,
        commandId: mintCommandId(),
        draft: PromptDraft(text: 'hello'),
        delivery: Delivery.steer,
      );
      expect(sent.entry?.state, isNot(SubmissionKind.rejected));
      await until(
        () =>
            handle.current.state!.timeline
                .whereType<AssistantText>()
                .lastOrNull
                ?.text ==
            'hello',
        'reply',
      );
    });

    test('is not given up by a check during a turn', () async {
      handle = await live();
      final sent = await handle.outbox!.submit(
        session: handle.session,
        commandId: mintCommandId(),
        draft: PromptDraft(text: 'slow'),
        delivery: Delivery.steer,
      );
      expect(sent.entry, isNotNull);
      await unanswered(on: handle);
      await expectHeld(handle);
      await handle.refreshSelection();
      expect(await running(), isTrue);
      await expectHeld(handle);
      answer();
      await expectSettled(handle, 'claude-sonnet-5-5');
    });

    test('is not given up by opening the picker', () async {
      await unanswered(lost: true);
      // Not known to be unanswered yet, so the picker still opens.
      expect(handle.canChangeSelection, isTrue);
      await handle.refreshSelection();
      expect(await running(), isTrue);
      await expectHeld(handle);
      answer();
      await expectSettled(handle, 'claude-sonnet-5-5');
    });

    test('stays unconfirmed after a reconnect and on reopening', () async {
      await unanswered();
      connection.drop();
      await until(
        () => handle.current.phase == SessionLivePhase.reconnecting,
        'offline',
      );
      connection = harness.connect();
      // Reading it again takes a while, and does not settle it either.
      final phases = <SessionSelectionPhase>{};
      var offered = false;
      final views = handle.updates.listen((view) {
        phases.add(handle.selectionState.phase);
        offered |=
            view.phase != SessionLivePhase.live &&
            handle.selectionState.awaitingReport;
      });
      servers.wake();
      await until(() => handle.current.phase == SessionLivePhase.live, 'live');
      await views.cancel();
      expect(phases, {SessionSelectionPhase.unconfirmed});
      expect(offered, isFalse, reason: 'nothing can be checked meanwhile');
      await expectHeld(handle);
      handle.close();
      final again = await open(ref);
      await until(() => again.current.phase == SessionLivePhase.live, 'live');
      await expectHeld(again);
      answer();
      await expectSettled(again, 'claude-sonnet-5-5');
    });

    test('settles by itself when the run ends', () async {
      await unanswered();
      Process.killPid((await runs.listRuns(ref.nativeId)).single.pid);
      await expectSettled(handle, 'gemini-4-neon');
      expect(handle.selectionState.notice, SessionSelectionNotice.none);
    });

    test('settles by itself also when its own trip was lost', () async {
      await unanswered(lost: true);
      expect(handle.selectionState.phase, SessionSelectionPhase.unconfirmed);
      // The next look at the run tells what became of it.
      await until(() => !handle.canChangeSelection, 'known to be unanswered');
      await expectHeld(handle);
      answer();
      await expectSettled(handle, 'claude-sonnet-5-5');
    });
  });

  test('opening the picker of a live run reads nothing again', () async {
    final handle = await live();
    final trips = shell.scripts.length;
    final refresh = handle.refreshSelection();
    expect(handle.canChangeSelection, isTrue);
    await refresh;
    expect(handle.canChangeSelection, isTrue);
    // The periodic ownership check may add one.
    expect(shell.scripts.length - trips, lessThanOrEqualTo(1));
  });

  test('the picker reports loading only while a conversation opens', () async {
    // The first conversation leaves a catalog for the next ones.
    await live();
    harness.writeSession(id: 'saved', cwd: harness.project);
    await servers
        .acquire(antigravityProfile, antigravityCredential)
        .server
        .runs
        .own('saved', harness.project);
    shell.holds = isHistory;
    final handle = await open(antigravityTestRef('saved'));
    await until(() => shell.held == 1, 'held history');
    final opening = handle.selectionState;
    expect(handle.supportsSelection, isTrue);
    expect(handle.canChangeSelection, isFalse);
    expect(opening.models, isNotEmpty);
    expect(opening.loading, isTrue);
    shell.release();
    await until(() => handle.current.phase == SessionLivePhase.live, 'live');
    expect(handle.selectionState.loading, isFalse);
    expect(handle.canChangeSelection, isTrue);

    // Offline: the next try is an hour away.
    connection.drop();
    await until(
      () => handle.current.phase == SessionLivePhase.reconnecting,
      'offline',
    );
    expect(handle.selectionState.loading, isFalse);
  });

  test('a failed or held conversation never reports loading', () async {
    await live();
    final failed = await open(antigravityTestRef('gone'));
    await until(
      () => failed.current.phase == SessionLivePhase.degraded,
      'failed',
    );
    expect(failed.selectionState.loading, isFalse);

    harness.writeSession(id: 'elsewhere', cwd: harness.project);
    await servers
        .acquire(antigravityProfile, antigravityCredential)
        .server
        .runs
        .own('elsewhere', harness.project);
    final presence = Directory(
      '${harness.home}/.gemini/antigravity-cli/presence',
    )..createSync(recursive: true);
    final lock = File('${presence.path}/elsewhere.lock')..writeAsStringSync('');
    final holder = await Process.start('flock', [
      '-x',
      lock.path,
      'sh',
      '-c',
      'echo ready; read _',
    ]);
    addTearDown(holder.kill);
    await holder.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first;
    // Known to be held before its history arrives.
    shell.holds = isHistory;
    final held = await open(antigravityTestRef('elsewhere'));
    await until(() => shell.held > 0, 'first history');
    expect(held.supportsSelection, isFalse);
    expect(held.selectionState.loading, isFalse);
    shell.release();
    await until(() => held.current.phase == SessionLivePhase.live, 'held');
    expect(held.supportsSelection, isFalse);
    expect(held.selectionState.loading, isFalse);
    // Reading it again changes nothing: it is already known to be held.
    shell.holds = isHistory;
    connection.drop();
    await until(
      () => held.current.phase == SessionLivePhase.reconnecting,
      'dropped',
    );
    connection = harness.connect();
    servers.wake();
    await until(() => shell.held > 0, 'reading again');
    expect(held.supportsSelection, isFalse);
    expect(held.selectionState.loading, isFalse);
    shell.release();
  });

  group('a draft', () {
    late V2MetadataStore store;
    late Completer<SshConnection> dial;
    late AntigravityCatalogSource source;

    /// A later app start, with the [version] catalog kept by an earlier one.
    Future<void> restart(String version) async {
      store = V2MetadataStore(backend: FakeMetadataBackend());
      final models = AntigravityModels.fromResult({
        'configOptions': [
          {
            'type': 'select',
            'id': 'model',
            'currentValue': 'gemini-3-argon',
            'options': [
              {'value': 'gemini-3-argon', 'name': 'Gemini 3 Argon'},
            ],
          },
        ],
      });
      await AntigravityLiveData(
        catalogStore: store,
        catalogKey: 'cw2.antigravity.catalog.${antigravityProfile.id}',
      ).saveCatalog(
        version,
        AntigravityCatalog.fromLive(version, models, const []),
      );
      dial = Completer<SshConnection>();
      source = AntigravityCatalogSource(
        antigravityProfile,
        antigravityCredential,
        servers: serversFor(
          harness,
          connect: (_, _) => dial.future,
          catalogStore: store,
        ),
      );
      addTearDown(source.close);
    }

    test('shows the kept catalog before the server answers', () async {
      await restart('1.6.0');
      final shown = await source
          .draftDefaults(directory: harness.project)
          .timeout(const Duration(seconds: 2));
      expect(shown.models.map((model) => model.id), ['gemini-3-argon']);
      expect(shown.selection?.modelId, 'gemini-3-argon');
      dial.complete(harness.connect());
      // The server runs another version, so its own list replaces this one.
      final now = await shown.newer!;
      expect(now.newer, isNull);
      expect(now.models.map((model) => model.id), [
        'gemini-4-neon',
        'claude-sonnet-5-5',
      ]);
    });

    test('keeps it when the server cannot be reached', () async {
      await restart('1.6.1');
      final shown = await source.draftDefaults(directory: harness.project);
      dial.completeError(const SshException(SshFailure.disconnected));
      final now = await shown.newer!;
      expect(now.models.map((model) => model.id), ['gemini-3-argon']);
    });
  });
}
