import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk/features/hosts/endpoint_health_controller.dart';
import 'package:codewalk/features/hosts/hosts_controller.dart';
import 'package:codewalk/features/sessions/sessions_controller.dart';
import 'package:codewalk/features/sessions/workspace_draft_controller.dart';
import 'package:codewalk/platform/sessions/claude/claude_catalog_source.dart';
import 'package:codewalk/platform/sessions/workspace_draft_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../hosts/fakes.dart';
import '../storage/storage_fakes.dart';
import 'claude/claude_sources_support.dart';
import 'fakes.dart';

Future<void> flush() => Future<void>.delayed(Duration.zero);

final class _Rig {
  _Rig() {
    actions = FakeActionSource(
      endpointSupport: const SessionActionSupport(SessionActionReason.none),
    );
    catalogRig = CatalogRig(actions: actions, withFeed: false);
    health = EndpointHealthController(hosts: catalogRig.hosts);
    backend = FakeMetadataBackend();
    metadata = V2MetadataStore(backend: backend);
    draftStore = WorkspaceDraftStore(
      payloads: PreferencesPayloadStore(metadata),
      index: metadata,
      delay: const Duration(milliseconds: 10),
    );
    controller = WorkspaceDraftController(
      catalog: catalogRig.sessions,
      health: health,
      store: draftStore,
    );
  }

  late final FakeActionSource actions;
  late final CatalogRig catalogRig;
  late final EndpointHealthController health;
  late final FakeMetadataBackend backend;
  late final V2MetadataStore metadata;
  late final WorkspaceDraftStore draftStore;
  late final WorkspaceDraftController controller;

  Future<void> setupServerAndProjects() async {
    await catalogRig.save('srv1');
    await catalogRig.sessions.initialize();
    final select = catalogRig.sessions.selectProfile('profile_srv1');
    catalogRig.sources.single.respond([
      catalogRig.sources.single.row('s1', directory: '/work/project-a'),
      catalogRig.sources.single.row('s2', directory: '/work/project-b'),
    ]);
    await select;
    await flush();
  }

  Future<void> completeCreatedRead({
    bool fail = false,
    bool mismatch = false,
  }) async {
    final source = catalogRig.sources.single;
    for (var i = 0; i < 100 && source.reads.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(source.reads, isNotEmpty);
    if (fail) {
      source.reads.last.$2.completion.completeError(StateError('read failed'));
    } else {
      source.reads.last.$2.completion.complete(
        source.row(
          mismatch ? 'other' : 'created',
          directory: '/work/project-a',
        ),
      );
    }
  }

  void dispose() {
    controller.dispose();
    health.dispose();
    catalogRig.dispose();
  }
}

void main() {
  late _Rig rig;
  setUp(() => rig = _Rig());
  tearDown(() => rig.dispose());

  test('a draft without agents starts in the mode and model picked', () async {
    rig.catalogRig.holdDefaults = true;
    await rig.setupServerAndProjects();
    await rig.controller.openDraft(directory: '/work/project-a');
    final source = rig.catalogRig.sources.single;
    CatalogEntry mode(String id) => CatalogEntry(
      id: id,
      kind: const OpenValue.known(CatalogKind.mode),
      label: id,
    );
    source.heldDefaults.last.answer.complete(
      DraftDefaults(
        selection: const Selection(
          modelId: 'luna',
          modelProviderId: 'openai',
          modelVariant: 'low',
          modeId: 'default',
        ),
        models: [ModelEntry(id: 'luna', providerId: 'openai', label: 'Luna')],
        modes: [mode('default'), mode('plan')],
        supportsAgents: false,
      ),
    );
    await flush();
    final picks = rig.controller.selection;
    expect(picks.canChangeSelection, isTrue);
    expect(picks.selectionState.agentUnavailable, isNull);
    await picks.selectAgent(mode('plan'));
    final picked = picks.selectionState.selection!;
    expect(
      (picked.modeId, picked.modelId, picked.modelVariant, picked.agentId),
      ('plan', 'luna', 'low', null),
    );
  });

  test(
    'first send waits for defaults and passes their identities to create',
    () async {
      rig.catalogRig.holdDefaults = true;
      await rig.setupServerAndProjects();
      await rig.controller.openDraft(directory: '/work/project-a');
      final source = rig.catalogRig.sources.single;
      rig.controller.draft.text = 'Hello';
      rig.actions.createdSessionRef = source
          .row('created', directory: '/work/project-a')
          .info
          .ref;
      final pending = rig.controller.sendFirstPrompt(onBound: (_, _, _) {});
      await flush();
      expect(rig.actions.created, isEmpty);
      source.heldDefaults.last.answer.complete(
        const DraftDefaults(
          agent: 'Build',
          model: 'Preferred',
          selection: Selection(
            agentId: 'build',
            modelProviderId: 'provider',
            modelId: 'preferred',
          ),
        ),
      );
      await rig.completeCreatedRead();
      expect(await pending, isTrue);
      expect(rig.actions.createdSelections.single?.agentId, 'build');
      expect(rig.actions.createdSelections.single?.modelId, 'preferred');
    },
  );

  test('newer lists replace the last known ones and keep the pick', () async {
    rig.catalogRig.holdDefaults = true;
    await rig.setupServerAndProjects();
    await rig.controller.openDraft(directory: '/work/project-a');
    ModelEntry model(String id) =>
        ModelEntry(id: id, providerId: 'agy', label: id);
    DraftDefaults lists(
      String selected,
      List<String> models, [
      Future<DraftDefaults>? newer,
    ]) => DraftDefaults(
      selection: Selection(modelId: selected, modelProviderId: 'agy'),
      models: [for (final id in models) model(id)],
      supportsAgents: false,
      newer: newer,
    );
    final picks = rig.controller.selection;
    expect(picks.selectionState.loading, isTrue);
    expect(picks.supportsSelection, isTrue);

    final newer = Completer<DraftDefaults>();
    rig.catalogRig.sources.single.heldDefaults.last.answer.complete(
      lists('neon', ['neon', 'carbon'], newer.future),
    );
    await flush();
    expect(picks.selectionState.loading, isFalse);
    expect(picks.canChangeSelection, isTrue);
    await picks.selectModel(model('carbon'));
    newer.complete(lists('sonnet', ['neon', 'carbon', 'sonnet']));
    await flush();
    expect(picks.selectionState.models, hasLength(3));
    expect(picks.selectionState.selection?.modelId, 'carbon');
  });

  test(
    'a defaults answer from an earlier visit never replaces the current draft',
    () async {
      // Held from the start, so the first visit's read is held too.
      rig.catalogRig.holdDefaults = true;
      await rig.setupServerAndProjects();
      final source = rig.catalogRig.sources.single;
      await rig.controller.openDraft(directory: '/work/project-a');
      await rig.controller.openDraft(directory: '/work/project-b');
      await rig.controller.openDraft(directory: '/work/project-a');
      expect(source.heldDefaults.map((read) => read.directory), [
        '/work/project-a',
        '/work/project-a',
        '/work/project-b',
        '/work/project-a',
      ]);
      // The newest read for project A answers first; the first visit's answer
      // for the same location arrives last and must not win.
      source.heldDefaults[3].answer.complete(
        const DraftDefaults(agent: 'Build', model: 'model_1'),
      );
      await flush();
      expect(rig.controller.defaults.agent, 'Build');
      source.heldDefaults[0].answer.complete(
        const DraftDefaults(agent: 'Stale', model: 'old_model'),
      );
      source.heldDefaults[1].answer.complete(const DraftDefaults(agent: 'A'));
      source.heldDefaults[2].answer.complete(const DraftDefaults(agent: 'B'));
      await flush();
      expect(rig.controller.defaults.agent, 'Build');
      expect(rig.controller.defaults.model, 'model_1');
    },
  );

  test(
    'a server change asks the new server for the open draft defaults',
    () async {
      rig.catalogRig.holdDefaults = true;
      await rig.setupServerAndProjects();
      await rig.controller.openDraft(directory: '/work/project-a');
      final previous = rig.catalogRig.sources.last;
      final asked = previous.heldDefaults.length;
      final hosts = rig.catalogRig.hosts;
      final original = hosts.profiles.single;
      expect(
        await hosts.updateProfile(
          original,
          label: original.label,
          endpoint: original.endpoint.resolve('/other/'),
          expectedRevision: hosts.catalogRevision,
        ),
        isTrue,
      );
      await flush();
      // Only reads made after the change count: the server now answering the
      // draft must be asked for the open draft's defaults.
      final current = rig.catalogRig.sources.last;
      final since = identical(current, previous)
          ? current.heldDefaults.skip(asked)
          : current.heldDefaults;
      expect(since.map((read) => read.directory), contains('/work/project-a'));
    },
  );

  test(
    'URL ABA during a created-session read preserves the draft without handoff',
    () async {
      await rig.setupServerAndProjects();
      await rig.controller.openDraft(directory: '/work/project-a');
      rig.controller.draft.text = 'Preserve across binding changes';
      final key = rig.controller.currentKey!;
      final source = rig.catalogRig.sources.single;
      rig.actions.createdSessionRef = source
          .row('created', directory: '/work/project-a')
          .info
          .ref;
      final sending = rig.controller.sendFirstPrompt(
        onBound: (_, _, _) => fail('old binding cannot hand off'),
      );
      for (var i = 0; i < 100 && source.reads.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(source.reads, isNotEmpty);
      final hosts = rig.catalogRig.hosts;
      final original = hosts.profiles.single;
      expect(
        await hosts.updateProfile(
          original,
          label: original.label,
          endpoint: original.endpoint.resolve('/other/'),
          expectedRevision: hosts.catalogRevision,
        ),
        isTrue,
      );
      expect(
        await hosts.updateProfile(
          hosts.profiles.single,
          label: original.label,
          endpoint: original.endpoint,
          expectedRevision: hosts.catalogRevision,
        ),
        isTrue,
      );
      source.reads.single.$2.completion.complete(
        source.row('created', directory: '/work/project-a'),
      );
      expect(await sending, isFalse);
      final saved = await rig.draftStore.read(key);
      expect(saved!.text, 'Preserve across binding changes');
      expect(saved.status, WorkspaceDraftStatus.uncertain);
      expect(
        rig.controller.firstPromptFor(rig.actions.createdSessionRef!),
        isNull,
      );
      expect(rig.actions.calls.where((call) => call == 'create'), hasLength(1));
    },
  );

  test('a bound first-prompt intent never revives after URL ABA', () async {
    await rig.setupServerAndProjects();
    await rig.controller.openDraft(directory: '/work/project-a');
    rig.controller.draft.text = 'Preserved first prompt';
    final ref = rig.catalogRig.sources.single
        .row('created', directory: '/work/project-a')
        .info
        .ref;
    rig.actions.createdSessionRef = ref;
    final sending = rig.controller.sendFirstPrompt(
      onBound: (session, _, _) => rig.controller.locationChanged(
        Uri(pathSegments: ['', 's', session.host.value, session.nativeId]).path,
      ),
    );
    await rig.completeCreatedRead();
    expect(await sending, isTrue);
    final handoff = rig.controller.firstPromptFor(ref)!;
    expect(rig.controller.owns(handoff), isTrue);
    final hosts = rig.catalogRig.hosts;
    final original = hosts.profiles.single;
    expect(
      await hosts.updateProfile(
        original,
        label: original.label,
        endpoint: original.endpoint.resolve('/other/'),
        expectedRevision: hosts.catalogRevision,
      ),
      isTrue,
    );
    expect(
      await hosts.updateProfile(
        hosts.profiles.single,
        label: original.label,
        endpoint: original.endpoint,
        expectedRevision: hosts.catalogRevision,
      ),
      isTrue,
    );
    expect(rig.controller.owns(handoff), isFalse);
    expect(rig.controller.firstPromptFor(ref), isNull);
    expect(
      (await rig.draftStore.read(handoff.key))!.text,
      'Preserved first prompt',
    );
    expect(rig.actions.calls.where((call) => call == 'create'), hasLength(1));
  });

  test('offline keeps a local draft available but prevents creation', () async {
    await rig.setupServerAndProjects();
    rig.health.start(foreground: true);
    await flush();
    final profile = rig.catalogRig.sessions.selectedProfile!;
    rig.catalogRig.hosts.observeAssessment(
      profile,
      rig.catalogRig.hosts.credentialFor(profile)!,
      const EndpointAssessment(EndpointStatus.unreachable),
    );
    await rig.controller.openDraft(directory: '/work/project-a');
    rig.controller.draft.text = 'keep my local draft';
    expect(rig.controller.isDraftActive, isTrue);
    expect(rig.controller.endpointOffline, isTrue);
    expect(rig.controller.canSend, isFalse);
    expect(
      await rig.controller.sendFirstPrompt(onBound: (_, _, _) => fail('bind')),
      isFalse,
    );
    expect(rig.actions.calls.where((call) => call == 'create'), isEmpty);
    expect(rig.controller.draft.text, 'keep my local draft');
  });

  test('offline during the created session read prevents binding', () async {
    await rig.setupServerAndProjects();
    rig.health.start(foreground: true);
    await flush();
    await rig.controller.openDraft(directory: '/work/project-a');
    rig.controller.draft.text = 'keep while offline';
    rig.actions.createdSessionRef = rig.catalogRig.sources.single
        .row('created', directory: '/work/project-a')
        .info
        .ref;
    final sending = rig.controller.sendFirstPrompt(
      onBound: (_, _, _) => fail('offline draft must not bind'),
    );
    final source = rig.catalogRig.sources.single;
    for (var i = 0; i < 100 && source.reads.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(source.reads, isNotEmpty);
    final profile = rig.catalogRig.sessions.selectedProfile!;
    rig.catalogRig.hosts.observeAssessment(
      profile,
      rig.catalogRig.hosts.credentialFor(profile)!,
      const EndpointAssessment(EndpointStatus.unreachable),
    );
    await rig.completeCreatedRead();
    expect(await sending, isFalse);
    expect(rig.controller.draft.text, 'keep while offline');
    expect(rig.controller.status, WorkspaceDraftStatus.uncertain);
    expect(rig.actions.calls.where((call) => call == 'create'), hasLength(1));
  });

  test('discard invalidates the pending first-prompt handoff', () async {
    await rig.setupServerAndProjects();
    await rig.controller.openDraft(directory: '/work/project-a');
    rig.controller.draft.text = 'Keep after discard';
    final ref = rig.catalogRig.sources.single
        .row('created', directory: '/work/project-a')
        .info
        .ref;
    rig.actions.createdSessionRef = ref;
    final sending = rig.controller.sendFirstPrompt(
      onBound: (ref, _, _) => rig.controller.locationChanged(
        Uri(pathSegments: ['', 's', ref.host.value, ref.nativeId]).path,
      ),
    );
    await rig.completeCreatedRead();
    expect(await sending, isTrue);
    final handoff = rig.controller.firstPromptFor(ref)!;
    expect(rig.controller.owns(handoff), isTrue);
    await rig.controller.discardAttempt();
    expect(rig.controller.firstPromptFor(ref), isNull);
    expect(rig.controller.owns(handoff), isFalse);
    expect(rig.controller.draft.text, 'Keep after discard');
    expect(rig.controller.status, WorkspaceDraftStatus.ready);
    expect(rig.actions.calls.where((call) => call == 'create'), hasLength(1));
  });

  test('no create on open: entering draft does not invoke create', () async {
    await rig.setupServerAndProjects();
    await rig.controller.openDraft(directory: '/work/project-a');

    expect(rig.controller.isDraftActive, isTrue);
    expect(rig.controller.currentKey?.canonicalDirectory, '/work/project-a');
    expect(rig.actions.calls, isNot(contains('create')));
  });

  test(
    'double Send: second tap while sending is ignored (single-flight)',
    () async {
      await rig.setupServerAndProjects();
      await rig.controller.openDraft(directory: '/work/project-a');
      rig.controller.draft.text = 'Hello';
      rig.actions.createdSessionRef = const SessionRef(
        HostId('profile_srv1'),
        HarnessInstanceId('profile_srv1'),
        'ses_created',
      );

      rig.actions.createDelay = const Duration(milliseconds: 50);
      final completer = Completer<SessionRef>();

      final first = rig.controller.sendFirstPrompt(
        onBound: (ref, prompt, id) => completer.complete(ref),
      );
      expect(rig.controller.sending, isTrue);

      // Second send attempt while first is in flight
      final second = await rig.controller.sendFirstPrompt(
        onBound: (ref, prompt, id) {},
      );
      expect(second, isFalse);

      await rig.completeCreatedRead();
      final ok = await first;
      expect(ok, isTrue);
      expect(rig.actions.calls.where((c) => c == 'create'), hasLength(1));
    },
  );

  test('exact bind: hands off exact SessionRef returned by create', () async {
    await rig.setupServerAndProjects();
    await rig.controller.openDraft(directory: '/work/project-a');
    rig.controller.draft.text = 'Bootstrap message';

    const expectedRef = SessionRef(
      HostId('profile_srv1'),
      HarnessInstanceId('profile_srv1'),
      'ses_created',
    );
    rig.actions.createdSessionRef = expectedRef;

    SessionRef? boundRef;
    String? boundPrompt;
    CommandId? boundId;

    final pending = rig.controller.sendFirstPrompt(
      onBound: (ref, prompt, id) {
        boundRef = ref;
        boundPrompt = prompt;
        boundId = id;
      },
    );

    await rig.completeCreatedRead();
    final sent = await pending;
    expect(sent, isTrue);
    expect(boundRef, equals(expectedRef));
    expect(boundPrompt, 'Bootstrap message');
    expect(boundId, isNotNull);
    expect(rig.controller.isDraftActive, isFalse);
    expect(rig.controller.draft.text, 'Bootstrap message');
    expect(rig.controller.status, WorkspaceDraftStatus.bound);
  });

  test('a dictated draft hands its first prompt off as one (#659)', () async {
    await rig.setupServerAndProjects();
    final c = rig.controller;
    await c.openDraft(directory: '/work/project-a');
    c.draft
      ..dictated = true
      ..text = 'spoken';
    await c.openDraft(directory: '/work/project-b');
    expect(c.draft.dictated, isFalse);
    await c.openDraft(directory: '/work/project-a');
    expect(c.draft.text, 'spoken');
    expect(c.draft.dictated, isTrue);

    rig.actions.createdSessionRef = const SessionRef(
      HostId('profile_srv1'),
      HarnessInstanceId('profile_srv1'),
      'ses_created',
    );
    final pending = c.sendFirstPrompt(onBound: (_, _, _) {});
    await rig.completeCreatedRead();
    expect(await pending, isTrue);
    expect(c.entry?.dictated, isTrue);
    expect(c.entry?.text, 'spoken');
    c.locationChanged('/s/profile_srv1/ses_created');
    final handoff = c.firstPromptFor(c.entry!.createdSession!);
    expect(handoff?.text, 'spoken');
    expect(handoff?.dictated, isTrue);
  });

  test('a spoken send of typed text is fenced as dictated (#669)', () async {
    await rig.setupServerAndProjects();
    final c = rig.controller;
    await c.openDraft(directory: '/work/project-a');
    c.draft.text = 'typed';
    rig.actions.createdSessionRef = const SessionRef(
      HostId('profile_srv1'),
      HarnessInstanceId('profile_srv1'),
      'ses_created',
    );
    final pending = c.sendFirstPrompt(onBound: (_, _, _) {}, dictated: true);
    await rig.completeCreatedRead();
    expect(await pending, isTrue);
    expect(c.entry?.dictated, isTrue);
    expect(c.draft.dictated, isFalse);
    c.locationChanged('/s/profile_srv1/ses_created');
    expect(c.firstPromptFor(c.entry!.createdSession!)?.dictated, isTrue);
  });

  test(
    'refresh during draft: background catalog reload does not exit draft',
    () async {
      await rig.setupServerAndProjects();
      await rig.controller.openDraft(directory: '/work/project-a');
      rig.controller.draft.text = 'Draft during refresh';
      await flush();

      // Trigger catalog refresh
      final refresh = rig.catalogRig.sessions.refresh();
      rig.catalogRig.sources.last.respond([
        rig.catalogRig.sources.last.row('s1', directory: '/work/project-a'),
      ]);
      await refresh;

      expect(rig.controller.isDraftActive, isTrue);
      expect(rig.controller.draft.text, 'Draft during refresh');
    },
  );

  test(
    'A->B->A isolation: draft in A is isolated from B and restored on return',
    () async {
      await rig.setupServerAndProjects();

      // Open draft in project A and type text
      await rig.controller.openDraft(directory: '/work/project-a');
      rig.controller.draft.text = 'Draft for A';
      await rig.draftStore.flush();

      // Switch project to B
      rig.catalogRig.sessions.selectProject(
        const ProjectRef(HostId('profile_srv1'), '/work/project-b'),
      );
      await flush();

      // Project B should not inherit draft mode or text from A
      expect(rig.controller.isDraftActive, isFalse);
      expect(rig.controller.draft.text, isEmpty);
      expect(rig.controller.status, WorkspaceDraftStatus.ready);

      // Switch back to project A
      rig.catalogRig.sessions.selectProject(
        const ProjectRef(HostId('profile_srv1'), '/work/project-a'),
      );
      await flush();

      // Project A draft mode and text are restored
      expect(rig.controller.isDraftActive, isTrue);
      expect(rig.controller.draft.text, 'Draft for A');
    },
  );

  test(
    'switch during create: prompt is not sent to newly selected project',
    () async {
      await rig.setupServerAndProjects();
      await rig.controller.openDraft(directory: '/work/project-a');
      rig.controller.draft.text = 'In flight prompt';

      rig.actions.createDelay = const Duration(milliseconds: 60);

      var boundCalled = false;
      final sendFuture = rig.controller.sendFirstPrompt(
        onBound: (ref, prompt, id) => boundCalled = true,
      );

      // While create is in flight, user switches to project B
      rig.catalogRig.sessions.selectProject(
        const ProjectRef(HostId('profile_srv1'), '/work/project-b'),
      );

      final result = await sendFuture;
      expect(result, isFalse);
      expect(boundCalled, isFalse);

      // Returning to project A keeps the text in its draft
      rig.catalogRig.sessions.selectProject(
        const ProjectRef(HostId('profile_srv1'), '/work/project-a'),
      );
      await flush();
      expect(rig.controller.draft.text, 'In flight prompt');
    },
  );

  test(
    'lost answer (uncertain, no replay): status becomes uncertain and text kept',
    () async {
      await rig.setupServerAndProjects();
      await rig.controller.openDraft(directory: '/work/project-a');
      rig.controller.draft.text = 'Uncertain prompt';

      rig.actions.outcomes['create'] = SessionActionOutcome.uncertain;

      final pending = rig.controller.sendFirstPrompt(
        onBound: (ref, prompt, id) {},
      );

      expect(await pending, isFalse);
      expect(rig.controller.status, WorkspaceDraftStatus.uncertain);
      expect(rig.controller.notice, WorkspaceDraftNotice.uncertain);
      expect(rig.controller.draft.text, 'Uncertain prompt');
    },
  );

  test(
    'uncertain create with a ref keeps the ref and never creates twice',
    () async {
      await rig.setupServerAndProjects();
      await rig.controller.openDraft(directory: '/work/project-a');
      rig.controller.draft.text = 'Uncertain but created';
      final ref = rig.catalogRig.sources.single.row('created').info.ref;
      rig.actions.createdSessionRef = ref;
      rig.actions.outcomes['create'] = SessionActionOutcome.uncertain;

      expect(
        await rig.controller.sendFirstPrompt(onBound: (_, _, _) {}),
        isFalse,
      );
      expect(rig.controller.status, WorkspaceDraftStatus.uncertain);
      expect(rig.controller.notice, WorkspaceDraftNotice.uncertain);
      expect(rig.controller.entry?.createdSession, ref);
      expect(
        await rig.controller.sendFirstPrompt(onBound: (_, _, _) {}),
        isFalse,
      );
      expect(rig.actions.calls.where((call) => call == 'create'), hasLength(1));
    },
  );

  test(
    'refusal: status becomes failed and prompt kept without auto-retry',
    () async {
      await rig.setupServerAndProjects();
      await rig.controller.openDraft(directory: '/work/project-a');
      rig.controller.draft.text = 'Refused prompt';

      rig.actions.outcomes['create'] = SessionActionOutcome.rejected;

      final pending = rig.controller.sendFirstPrompt(
        onBound: (ref, prompt, id) {},
      );

      expect(await pending, isFalse);
      expect(rig.controller.status, WorkspaceDraftStatus.failed);
      expect(rig.controller.notice, WorkspaceDraftNotice.rejected);
      expect(rig.controller.draft.text, 'Refused prompt');
    },
  );

  test('fence write failure: blocks create call', () async {
    await rig.setupServerAndProjects();
    await rig.controller.openDraft(directory: '/work/project-a');
    rig.controller.draft.text = 'Will fail fence';

    // Cause fence write to fail
    final key = rig.controller.currentKey!;
    rig.backend.failWrite = WorkspaceDraftStore.keyFor(key);

    final pending = rig.controller.sendFirstPrompt(
      onBound: (ref, prompt, id) {},
    );

    expect(await pending, isFalse);
    expect(rig.controller.notice, WorkspaceDraftNotice.fenceFailed);
    expect(rig.actions.calls, isNot(contains('create')));
  });

  test('discardAttempt resets uncertain/failed draft back to ready', () async {
    await rig.setupServerAndProjects();
    await rig.controller.openDraft(directory: '/work/project-a');
    rig.controller.draft.text = 'Prompt to retry';

    rig.actions.outcomes['create'] = SessionActionOutcome.uncertain;
    await rig.controller.sendFirstPrompt(onBound: (_, _, _) {});
    expect(rig.controller.status, WorkspaceDraftStatus.uncertain);

    await rig.controller.discardAttempt();
    expect(rig.controller.status, WorkspaceDraftStatus.ready);
    expect(rig.controller.notice, WorkspaceDraftNotice.none);
    expect(rig.controller.draft.text, 'Prompt to retry');
  });
  for (final mismatch in [false, true]) {
    test(
      'an exact direct read must succeed before binding: mismatch $mismatch',
      () async {
        await rig.setupServerAndProjects();
        await rig.controller.openDraft();
        rig.controller.draft.text = 'kept until verified';
        rig.actions.createdSessionRef = rig.catalogRig.sources.single
            .row('created')
            .info
            .ref;
        var bound = false;
        final pending = rig.controller.sendFirstPrompt(
          onBound: (_, _, _) => bound = true,
        );
        await rig.completeCreatedRead(fail: !mismatch, mismatch: mismatch);
        expect(await pending, isFalse);
        expect(bound, isFalse);
        expect(rig.controller.draft.text, 'kept until verified');
        expect(rig.controller.status, WorkspaceDraftStatus.uncertain);
        expect(
          await rig.controller.sendFirstPrompt(onBound: (_, _, _) {}),
          isFalse,
        );
        expect(
          rig.actions.calls.where((call) => call == 'create'),
          hasLength(1),
        );
      },
    );
  }

  test('A-B-A during create cannot revive the original send intent', () async {
    await rig.setupServerAndProjects();
    await rig.controller.openDraft();
    rig.controller.draft.text = 'original intent';
    rig.actions.createdSessionRef = rig.catalogRig.sources.single
        .row('created')
        .info
        .ref;
    rig.actions.createDelay = const Duration(milliseconds: 60);
    var bound = false;
    final pending = rig.controller.sendFirstPrompt(
      onBound: (_, _, _) => bound = true,
    );
    for (var i = 0; i < 100 && !rig.actions.calls.contains('create'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(rig.actions.calls, contains('create'));
    rig.catalogRig.sessions.selectProject(
      const ProjectRef(HostId('profile_srv1'), '/work/project-b'),
    );
    rig.catalogRig.sessions.selectProject(
      const ProjectRef(HostId('profile_srv1'), '/work/project-a'),
    );
    expect(await pending, isFalse);
    expect(bound, isFalse);
    expect(rig.controller.status, WorkspaceDraftStatus.uncertain);
    expect(rig.controller.draft.text, 'original intent');
  });

  test(
    'leaving and returning to the same route invalidates create handoff',
    () async {
      await rig.setupServerAndProjects();
      rig.controller.locationChanged('/sessions');
      await rig.controller.openDraft();
      rig.controller.draft.text = 'do not send elsewhere';
      rig.actions.createdSessionRef = rig.catalogRig.sources.single
          .row('created')
          .info
          .ref;
      rig.actions.createDelay = const Duration(milliseconds: 50);
      var bound = false;
      final pending = rig.controller.sendFirstPrompt(
        onBound: (_, _, _) => bound = true,
      );
      for (var i = 0; i < 100 && !rig.actions.calls.contains('create'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      rig.controller.locationChanged('/settings');
      rig.controller.locationChanged('/sessions');
      expect(await pending, isFalse);
      expect(bound, isFalse);
      expect(rig.actions.calls.where((call) => call == 'create'), hasLength(1));
    },
  );

  test(
    'uncertain create with an unregistered ref: Reset then send creates a new '
    'conversation through the real Claude catalog',
    () async {
      final harness = makeClaudeHarness();
      addTearDown(harness.dispose);
      final connection = connectionFor(harness);
      final servers = serversFor(connection);
      final actions = FakeActionSource(
        endpointSupport: const SessionActionSupport(SessionActionReason.none),
      );
      final repository = GatedProfiles();
      final hosts = HostsController(
        repository: repository,
        prober: FakeProber(),
      );
      final sessions = SessionsController(
        hosts: hosts,
        sourceFactory: (profile, credential) => ClaudeCatalogSource(
          profile,
          credential,
          servers: servers,
          refreshInterval: Duration.zero,
        ),
        actionFactory: (_, _) => actions,
        liveDebounce: Duration.zero,
        liveMinInterval: Duration.zero,
      );
      final health = EndpointHealthController(hosts: hosts);
      final backend = FakeMetadataBackend();
      final metadata = V2MetadataStore(backend: backend);
      final draftStore = WorkspaceDraftStore(
        payloads: PreferencesPayloadStore(metadata),
        index: metadata,
        delay: const Duration(milliseconds: 10),
      );
      final controller = WorkspaceDraftController(
        catalog: sessions,
        health: health,
        store: draftStore,
      );
      addTearDown(() async {
        controller.dispose();
        health.dispose();
        sessions.dispose();
        hosts.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });

      await repository.saveCredential(claudeTestProfile, claudeTestCredential);
      await sessions.initialize();
      await sessions.selectProfile(claudeTestProfile.id);
      await controller.openDraft(directory: harness.project.path);
      controller.draft.text = 'Create again after reset';

      final unregistered = claudeTestRef(
        '00000000-0000-4000-8000-000000000777',
      );
      actions.createdSessionRef = unregistered;
      actions.outcomes['create'] = SessionActionOutcome.uncertain;
      expect(await controller.sendFirstPrompt(onBound: (_, _, _) {}), isFalse);
      expect(controller.status, WorkspaceDraftStatus.uncertain);
      expect(controller.notice, WorkspaceDraftNotice.uncertain);
      expect(controller.entry?.createdSession, unregistered);
      expect(controller.canSend, isFalse);

      await controller.discardAttempt();
      expect(controller.status, WorkspaceDraftStatus.ready);
      expect(controller.entry?.createdSession, isNull);
      for (var i = 0; i < 400 && !controller.canSend; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(controller.canSend, isTrue);

      const newId = '00000000-0000-4000-8000-000000000778';
      final transcript = File(
        '${harness.config.path}/projects/-recording-project/$newId.jsonl',
      )..parent.createSync(recursive: true);
      transcript.writeAsStringSync(
        '${jsonEncode({
          'parentUuid': null,
          'isSidechain': false,
          'type': 'user',
          'message': {'role': 'user', 'content': 'new prompt'},
          'uuid': '00000000-0000-4000-8000-000000000779',
          'timestamp': '2026-12-18T00:00:00.000Z',
          'sessionId': newId,
          'version': '2.1.350',
          'cwd': harness.project.path,
          'gitBranch': 'HEAD',
        })}\n',
      );
      transcript.setLastModifiedSync(DateTime.utc(2026, 12, 18));
      final newRef = claudeTestRef(newId);
      actions.createdSessionRef = newRef;
      actions.outcomes['create'] = SessionActionOutcome.accepted;

      SessionRef? bound;
      expect(
        await controller.sendFirstPrompt(
          onBound: (session, _, _) => bound = session,
        ),
        isTrue,
      );
      expect(bound, newRef);
      expect(controller.status, WorkspaceDraftStatus.bound);
      expect(actions.calls.where((call) => call == 'create'), hasLength(2));
    },
  );
}
