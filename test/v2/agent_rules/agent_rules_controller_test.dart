import 'dart:async';
import 'dart:convert';

import 'package:codewalk/app/app_dependencies.dart';
import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/agent_rules/agent_rules_card.dart';
import 'package:codewalk/features/agent_rules/agent_rules_controller.dart';
import 'package:codewalk/features/agent_rules/agent_rules_run.dart';
import 'package:codewalk/platform/agent/agent_rules_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/agent/agent_instructions.dart';
import 'package:codewalk/shared/releases/release_source.dart';
import 'package:codewalk/shared/sessions/prompt_outbox.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_activity.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../hosts/fakes.dart';
import '../sessions/composer_fakes.dart';
import '../sessions/fakes.dart';
import '../sessions/live_fakes.dart';
import '../storage/storage_fakes.dart';

const _host = HostId('profile_a');
const _made = SessionRef(_host, HarnessInstanceId('profile_a'), 'ses_rules');

final class _NoReleases implements ReleaseSource, ReleaseSourceTask {
  @override
  ReleaseSourceTask start({String? until}) => this;
  @override
  Future<ReleaseSourceResult> get result async =>
      const ReleaseSourceResult.success('[]');
  @override
  void cancel() {}
  @override
  void close() {}
}

/// Opens every lease at once, live and idle.
final class _Directory extends LiveDirectory {
  _Directory(this.outbox);
  final PromptOutbox outbox;
  final watched = <bool>[];
  SessionLiveFailure? refusal;

  /// What the run's conversation does when it opens.
  ExecutionKind opening = ExecutionKind.idle;

  @override
  Future<SessionLiveHandle> open({
    required EndpointProfile profile,
    required EndpointCredential credential,
    required SessionRef session,
    bool watching = true,
  }) async {
    if (session != _made) {
      return super.open(
        profile: profile,
        credential: credential,
        session: session,
        watching: watching,
      );
    }
    if (refusal case final failure?) throw SessionLiveException(failure);
    watched.add(watching);
    final handle = LiveHandle(session, outbox: outbox);
    handles.add(handle);
    _tell(handle, execution: opening);
    return handle;
  }

  /// What the run's conversation shows from now on.
  void say(
    ExecutionKind execution, {
    String? answer,
    List<InteractionRequest> interactions = const [],
    SessionLivePhase phase = SessionLivePhase.live,
  }) {
    for (final handle in handles.where((handle) => handle.closes == 0)) {
      _tell(
        handle,
        execution: execution,
        answer: answer,
        interactions: interactions,
        phase: phase,
      );
    }
  }

  void _tell(
    LiveHandle handle, {
    required ExecutionKind execution,
    String? answer,
    List<InteractionRequest> interactions = const [],
    SessionLivePhase phase = SessionLivePhase.live,
  }) => handle.emit(
    SessionLiveView(
      session: handle.session,
      phase: phase,
      state: liveState(
        handle.session,
        execution: ExecutionState(kind: OpenValue.known(execution)),
        interactions: interactions,
        items: [
          if (answer != null)
            AssistantText(
              meta: liveMeta(handle.session, 'answer'),
              text: answer,
              complete: true,
            ),
        ],
      ),
    ),
  );
}

void main() {
  late CatalogRig rig;
  late FakeMetadataBackend backend;
  late FakeActionSource actions;
  late FakeOutbox outbox;
  late _Directory directory;
  late AppDependencies app;
  late DraftDefaults defaults;
  late String title;
  late FakeProber prober;
  late SessionActivity activity;

  const light = LightModel(
    selection: Selection(
      modelId: 'deepseek-flash',
      modelProviderId: 'opencode',
      modelVariant: 'high',
    ),
    label: 'DeepSeek Flash · high',
  );
  final models = [
    ModelEntry(id: 'deepseek-flash', providerId: 'opencode', label: 'DeepSeek'),
    ModelEntry(id: 'big', providerId: 'openai', label: 'Big Model'),
  ];

  Finder key(String name) => find.byKey(ValueKey(name));
  final card = key('agent_rules_card');

  Map<String, Object?>? record() {
    final raw = backend.values[AgentRulesStore.key];
    if (raw == null) return null;
    final servers = (jsonDecode(raw as String) as Map)['servers'] as Map;
    return (servers['profile_a'] as Map?)?.cast<String, Object?>();
  }

  void remember(AgentRulesEntry entry) {
    unawaited(
      AgentRulesStore(
        V2MetadataStore(backend: backend),
      ).change(profile('a'), (_) => entry),
    );
  }

  setUp(() {
    backend = FakeMetadataBackend();
    actions = FakeActionSource()..createdSessionRef = _made;
    outbox = FakeOutbox();
    directory = _Directory(outbox);
    title = 'Old';
    prober = FakeProber();
    activity = const SessionActivity(running: {}, waiting: {});
    defaults = DraftDefaults(
      agent: 'build',
      model: 'Big Model',
      selection: const Selection(
        agentId: 'build',
        modelId: 'big',
        modelProviderId: 'openai',
      ),
      models: models,
      lightModel: light,
    );
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    Locale locale = const Locale('en'),
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    rig = CatalogRig(withFeed: false)
      ..draftDefaults = defaults
      ..kept = (source) {
        source.activityAnswer = activity;
        source.serve([
          source.row('old', title: title, directory: '/work/alpha'),
        ]);
        return const {};
      };
    addTearDown(rig.dispose);
    await rig.save('a');
    app = createAppDependencies(
      initialLink: Uri(path: '/sessions'),
      metadataStore: V2MetadataStore(backend: backend),
      profileRepository: rig.repository,
      endpointProber: prober,
      releaseSource: _NoReleases(),
      updateSource: _NoReleases(),
      installedVersion: () async => '2.110.0',
      sessionCatalogFactory: rig.create,
      sessionActionFactory: (_, _) => actions,
      sessionLiveDirectory: () => directory,
    );
    app.preferences.setLocale(locale);
    await tester.pumpWidget(
      CodeWalkV2Bootstrap(
        dependencies: app,
        dynamicColors: (builder) => builder(null, null),
      ),
    );
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    await tester.pump(const Duration(milliseconds: 300));
    final source = rig.sources.last;
    if (source.tasks.isNotEmpty) {
      source.respond([
        source.row('old', title: title, directory: '/work/alpha'),
      ]);
    }
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> wait(WidgetTester tester, [int seconds = 3]) async {
    for (var i = 0; i < seconds * 4; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
  }

  /// The app hears of an idle conversation with the next look at the servers'
  /// health, every 10 seconds, and then waits for the quiet moment.
  Future<void> noticed(WidgetTester tester) => wait(tester, 13);

  /// A second controller beside the app's own, for a later revision.
  AgentRulesController later(
    WidgetTester tester, {
    int revision = agentRulesRevision + 1,
    bool Function()? blocked,
  }) {
    final host = Object();
    final controller = AgentRulesController(
      catalog: app.sessions!,
      health: app.endpointHealth!,
      drafts: app.workspaceDrafts!,
      chrome: app.workspaceChrome!,
      directory: directory,
      store: AgentRulesStore(V2MetadataStore(backend: backend)),
      localizations: app.localizations,
      revision: revision,
      blocked: blocked,
    );
    addTearDown(controller.dispose);
    controller
      ..start()
      ..report(host, free: true);
    return controller;
  }

  const confirmed = AgentRulesEntry(
    asked: agentRulesRevision,
    confirmed: agentRulesRevision,
  );

  testWidgets('invites after a quiet moment, and a tap sends by itself', (
    tester,
  ) async {
    await open(tester);
    await tester.pump(const Duration(milliseconds: 500));
    expect(card, findsNothing);
    await noticed(tester);
    expect(card, findsOneWidget);
    expect(
      find.text('CodeWalk works much better when your agent knows it.'),
      findsOneWidget,
    );
    expect(find.textContaining('DeepSeek Flash · high'), findsOneWidget);
    expect(key('agent_rules_always'), findsNothing);
    expect(actions.calls, isNot(contains('create')));

    await tester.tap(key('agent_rules_accept'));
    await wait(tester, 1);
    expect(actions.created, ['/work/alpha']);
    expect(actions.createdTitles, ['CodeWalk rules r$agentRulesRevision']);
    final picked = actions.createdSelections.single!;
    expect(
      (
        picked.agentId,
        picked.modelProviderId,
        picked.modelId,
        picked.modelVariant,
      ),
      ('build', 'opencode', 'deepseek-flash', 'high'),
    );
    expect(outbox.drafts, hasLength(1));
    expect(
      outbox.drafts.single.text,
      agentInstructionsRequest(app.localizations.current, report: true),
    );
    expect(outbox.drafts.single.forwarded, isFalse);
    // Followed by a lease that answers for the user's own Allow all.
    expect(directory.watched, [true, false]);
    // The user stays where they were, with their own model and draft.
    expect(app.router.state.uri.path, '/sessions');
    expect(
      app.workspaceDrafts!.selection.selection?.modelId ?? 'big',
      isNot('deepseek-flash'),
    );
    expect(
      app.modelPreferences!.lastVariant('profile_a', 'opencode/deepseek-flash'),
      isNull,
    );
    expect(app.agentRules!.card!.progress, AgentRulesProgress.running);
    expect(find.textContaining('DeepSeek Flash · high'), findsOneWidget);
    expect(key('agent_rules_view'), findsOneWidget);
    expect((record()!['attempt'] as Map)['session'], 'ses_rules');

    directory.say(ExecutionKind.running);
    await wait(tester, 1);
    directory.say(ExecutionKind.idle, answer: 'Done.\n\n$agentRulesOk\n');
    await wait(tester, 4);
    expect(find.text('Your agent says it now knows CodeWalk.'), findsOneWidget);
    expect(record()!['confirmed'], agentRulesRevision);
    await wait(tester, 7);
    expect(card, findsNothing);
    expect(directory.handles.every((handle) => handle.closes == 1), isTrue);
    await wait(tester, 5);
    expect(card, findsNothing);
    expect(outbox.drafts, hasLength(1));
  });

  testWidgets('waits while anything else has the user', (tester) async {
    prober.assessment = const EndpointAssessment(EndpointStatus.unreachable);
    await open(tester);
    await noticed(tester);
    expect(card, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());

    // No conversation ended a turn yet.
    prober.assessment = FakeProber().assessment;
    activity = SessionActivity(
      running: {
        const SessionRef(_host, HarnessInstanceId('profile_a'), 'ses_old'),
      },
      waiting: const {},
    );
    directory = _Directory(outbox);
    await open(tester);
    await noticed(tester);
    expect(card, findsNothing);
  });

  testWidgets('hides while the user writes, and comes back', (tester) async {
    await open(tester);
    await noticed(tester);
    expect(card, findsOneWidget);
    app.workspaceDrafts!.focusComposer();
    unawaited(app.workspaceDrafts!.openDraft());
    await wait(tester, 1);
    final field = find.byType(EditableText).first;
    await tester.showKeyboard(field);
    await wait(tester, 1);
    expect(card, findsNothing);
    FocusManager.instance.primaryFocus!.unfocus();
    await wait(tester, 1);
    expect(card, findsOneWidget);
    // Another page over the chat is no place for it either.
    unawaited(app.router.push('/settings'));
    await wait(tester, 1);
    expect(card, findsNothing);
  });

  testWidgets('a written draft or another notice holds the invite', (
    tester,
  ) async {
    remember(confirmed);
    await open(tester);
    var busy = true;
    final controller = later(tester, blocked: () => busy);
    await wait(tester);
    expect(controller.card, isNull);
    busy = false;
    unawaited(app.workspaceDrafts!.openDraft());
    await wait(tester, 1);
    app.workspaceDrafts!.draft.text = 'mine';
    await wait(tester);
    expect(controller.card, isNull);
    app.workspaceDrafts!.draft.text = '';
    await wait(tester);
    expect(controller.card!.update, isTrue);
  });

  testWidgets('closing Install is for good, and one invite is enough', (
    tester,
  ) async {
    await open(tester);
    await noticed(tester);
    await tester.tap(key('agent_rules_close'));
    await wait(tester, 4);
    expect(card, findsNothing);
    expect(record()!['closedInstall'], isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    directory = _Directory(outbox);
    await open(tester);
    await noticed(tester);
    expect(card, findsNothing);
    // Another revision is no reason to ask again.
    final controller = later(tester);
    await wait(tester, 4);
    expect(controller.card, isNull);
  });

  testWidgets('closing Update lasts until the next revision', (tester) async {
    remember(confirmed);
    await open(tester);
    final controller = later(tester);
    await wait(tester);
    expect(controller.card!.update, isTrue);
    expect(controller.card!.canAlways, isTrue);
    unawaited(controller.close());
    await wait(tester, 4);
    expect(controller.card, isNull);
    final again = later(tester);
    await wait(tester);
    expect(again.card, isNull);
    final next = later(tester, revision: agentRulesRevision + 2);
    await wait(tester);
    expect(next.card!.update, isTrue);
  });

  testWidgets('without a recommended model the card names the default', (
    tester,
  ) async {
    remember(confirmed);
    defaults = DraftDefaults(
      model: 'Big Model',
      selection: const Selection(modelId: 'big', modelProviderId: 'openai'),
      models: models,
    );
    await open(tester);
    final controller = later(tester);
    await wait(tester);
    expect(controller.card!.light, isNull);
    expect(controller.card!.fallback, 'Big Model');
    expect(controller.card!.canAlways, isFalse);
    unawaited(controller.accept());
    await wait(tester, 1);
    expect(actions.createdSelections.single!.modelId, 'big');
  });

  testWidgets('no line at the end is a doubt, never sent again by itself', (
    tester,
  ) async {
    await open(tester);
    await noticed(tester);
    await tester.tap(key('agent_rules_accept'));
    await wait(tester, 1);
    directory.say(ExecutionKind.running);
    await wait(tester, 1);
    directory.say(
      ExecutionKind.idle,
      answer: 'I would write $agentRulesOk but the download failed.',
    );
    await wait(tester, 5);
    expect(find.textContaining("didn't confirm"), findsOneWidget);
    expect(key('agent_rules_retry'), findsOneWidget);
    expect(record()!['confirmed'], 0);
    await wait(tester, 10);
    expect(outbox.drafts, hasLength(1));

    // The next start reads what became of it, and sends nothing.
    await tester.pumpWidget(const SizedBox.shrink());
    directory = _Directory(outbox)..opening = ExecutionKind.running;
    await open(tester);
    await noticed(tester);
    expect(app.agentRules!.card!.session, _made);
    directory.say(ExecutionKind.idle, answer: 'Fixed.\n$agentRulesOk');
    await wait(tester, 4);
    expect(record()!['confirmed'], agentRulesRevision);
    expect(outbox.drafts, hasLength(1));
    expect(actions.calls.where((call) => call == 'create'), hasLength(1));
  });

  testWidgets('a refusal is a failure that can be tried again or copied', (
    tester,
  ) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    actions.outcomes['create'] = SessionActionOutcome.rejected;
    await open(tester);
    await noticed(tester);
    await tester.tap(key('agent_rules_accept'));
    await wait(tester, 1);
    expect(app.agentRules!.card!.progress, AgentRulesProgress.failed);
    expect(outbox.drafts, isEmpty);
    await tester.tap(key('agent_rules_copy'));
    await wait(tester, 1);
    expect(copied, [agentInstructionsRequest(app.localizations.current)]);
    expect(record()!['asked'], agentRulesRevision);

    actions.outcomes.clear();
    await tester.tap(key('agent_rules_retry'));
    await wait(tester, 1);
    expect(outbox.drafts, hasLength(1));
  });

  testWidgets('a create without an answer is a doubt, and sends nothing', (
    tester,
  ) async {
    actions.outcomes['create'] = SessionActionOutcome.uncertain;
    await open(tester);
    await noticed(tester);
    await tester.tap(key('agent_rules_accept'));
    await wait(tester, 1);
    expect(app.agentRules!.card!.progress, AgentRulesProgress.unknown);
    expect(outbox.drafts, isEmpty);
  });

  for (final kind in [
    ExecutionKind.idle,
    ExecutionKind.interruptedPendingResume,
    ExecutionKind.unknown,
  ]) {
    testWidgets('a turn that never shows ends in doubt: ${kind.name}', (
      tester,
    ) async {
      remember(confirmed);
      await open(tester);
      final controller = later(tester);
      await wait(tester);
      unawaited(controller.accept());
      await wait(tester, 1);
      directory.say(kind);
      await wait(tester, 20);
      expect(controller.card!.progress, AgentRulesProgress.running);
      await wait(tester, 12);
      expect(controller.card!.progress, AgentRulesProgress.unknown);
      expect(directory.handles.every((handle) => handle.closes == 1), isTrue);
    });
  }

  testWidgets('a lost connection ends in doubt, one that returns does not', (
    tester,
  ) async {
    remember(confirmed);
    await open(tester);
    final controller = later(tester);
    await wait(tester);
    unawaited(controller.accept());
    await wait(tester, 1);
    const running = ExecutionKind.running;
    directory.say(running, phase: SessionLivePhase.reconnecting);
    await wait(tester, 200);
    directory.say(running);
    await wait(tester, 200);
    expect(controller.card!.progress, AgentRulesProgress.running);
    directory.say(running, phase: SessionLivePhase.reconnecting);
    await wait(tester, 301);
    expect(controller.card!.progress, AgentRulesProgress.unknown);
  });

  testWidgets('a connection given up ends at once, and is resumable', (
    tester,
  ) async {
    remember(confirmed);
    await open(tester);
    final controller = later(tester);
    await wait(tester);
    unawaited(controller.accept());
    await wait(tester, 1);
    directory.say(ExecutionKind.running, phase: SessionLivePhase.degraded);
    await wait(tester, 1);
    expect(controller.card!.progress, AgentRulesProgress.unknown);
    final attempt = record()!['attempt']! as Map;
    expect((attempt['open'], attempt['session']), (true, _made.nativeId));
  });

  testWidgets('updates that write nothing do not hold a silent turn', (
    tester,
  ) async {
    remember(confirmed);
    await open(tester);
    final controller = later(tester);
    await wait(tester);
    unawaited(controller.accept());
    await wait(tester, 1);
    for (var i = 0; i < 4; i++) {
      directory.say(ExecutionKind.unknown);
      await wait(tester, 10);
    }
    expect(controller.card!.progress, AgentRulesProgress.unknown);
  });

  testWidgets('a turn at work or waiting for the user is never cut', (
    tester,
  ) async {
    remember(confirmed);
    await open(tester);
    final controller = later(tester);
    await wait(tester);
    unawaited(controller.accept());
    await wait(tester, 20);
    directory.say(ExecutionKind.running);
    await wait(tester, 60);
    expect(controller.card!.progress, AgentRulesProgress.running);
    directory.say(ExecutionKind.waitingForInput);
    await wait(tester, 60);
    expect(controller.card!.progress, AgentRulesProgress.needsAnswer);
  });

  testWidgets('an invite gives way to a notice, and a run does not', (
    tester,
  ) async {
    remember(confirmed);
    await open(tester);
    var busy = false;
    final controller = later(tester, blocked: () => busy);
    await wait(tester);
    expect(controller.card, isNotNull);
    busy = true;
    app.workspaceDrafts!.focusComposer();
    expect(controller.card, isNull);
    busy = false;
    app.workspaceDrafts!.focusComposer();
    expect(controller.card!.progress, isNull);
    unawaited(controller.accept());
    await wait(tester, 1);
    busy = true;
    app.workspaceDrafts!.focusComposer();
    expect(controller.card!.progress, AgentRulesProgress.running);
  });

  testWidgets('a default is named by its id, and without one waits', (
    tester,
  ) async {
    remember(confirmed);
    defaults = DraftDefaults(
      selection: const Selection(modelId: 'unlisted'),
      models: models,
    );
    await open(tester);
    final named = later(tester);
    await wait(tester);
    expect(named.card!.fallback, 'unlisted');
    rig.sources.last.defaults = DraftDefaults(models: models);
    final unnamed = later(tester);
    await wait(tester, 5);
    expect(unnamed.card, isNull);
  });

  for (final (offered, sent) in [
    (['default', 'plan'], 'plan'),
    (['default'], 'default'),
  ]) {
    testWidgets("the user's Plan becomes $sent among $offered", (tester) async {
      remember(confirmed);
      defaults = DraftDefaults(
        model: 'Big Model',
        selection: const Selection(modeId: 'plan', permissionMode: 'plan'),
        models: models,
        lightModel: light,
        modelModes: (_) => (
          modes: [
            for (final id in offered)
              CatalogEntry(
                id: id,
                kind: const OpenValue.known(CatalogKind.mode),
                label: id,
              ),
          ],
          defaultId: 'default',
        ),
      );
      await open(tester);
      final controller = later(tester);
      await wait(tester);
      unawaited(controller.accept());
      await wait(tester, 1);
      final picked = actions.createdSelections.last!;
      expect((picked.modeId, picked.permissionMode), (sent, sent));
      expect(picked.modelId, 'deepseek-flash');
    });
  }

  testWidgets('a run that failed does not hold another server', (tester) async {
    actions.outcomes['create'] = SessionActionOutcome.rejected;
    await open(tester);
    final controller = later(tester);
    await wait(tester);
    unawaited(controller.accept());
    await wait(tester, 1);
    expect(controller.card!.progress, AgentRulesProgress.failed);
    await rig.save('b');
    unawaited(app.hosts.load());
    await wait(tester, 1);
    unawaited(app.sessions!.selectProfile('profile_b'));
    await wait(tester, 1);
    final source = rig.sources.last;
    expect(source.harness.host.value, 'profile_b');
    if (source.tasks.isNotEmpty && !source.tasks.last.completion.isCompleted) {
      source.respond([source.row('old', directory: '/work/alpha')]);
    }
    await noticed(tester);
    expect(controller.card!.progress, isNull);
  });

  testWidgets('closed right after the tap, it stays closed', (tester) async {
    remember(confirmed);
    await open(tester);
    final controller = later(tester);
    await wait(tester);
    unawaited(controller.accept());
    unawaited(controller.close());
    await wait(tester, 2);
    expect(outbox.drafts, hasLength(1));
    expect(controller.card, isNull);
  });

  testWidgets('a pending request asks for the user', (tester) async {
    await open(tester);
    await noticed(tester);
    await tester.tap(key('agent_rules_accept'));
    await wait(tester, 1);
    final request = InteractionRequest(
      id: const InteractionId('p'),
      owner: const SessionOwner(_made),
      kind: const OpenValue.known(InteractionKind.permission),
      title: 'curl',
    );
    directory.say(ExecutionKind.running, interactions: [request]);
    await tester.pump(const Duration(seconds: 1));
    // Allow all may answer it in the next moment.
    expect(app.agentRules!.card!.progress, AgentRulesProgress.running);
    await wait(tester, 2);
    expect(app.agentRules!.card!.progress, AgentRulesProgress.needsAnswer);
    directory.say(ExecutionKind.running);
    await wait(tester, 1);
    expect(app.agentRules!.card!.progress, AgentRulesProgress.running);
    // Closed meanwhile, it goes on and ends in silence.
    await tester.tap(key('agent_rules_close'));
    await wait(tester, 1);
    expect(card, findsNothing);
    directory.say(ExecutionKind.idle, answer: agentRulesOk);
    await wait(tester, 5);
    expect(card, findsNothing);
    expect(record()!['confirmed'], agentRulesRevision);
    expect(record()!['closedInstall'], isFalse);
  });

  testWidgets('a record that cannot be read shows and writes nothing', (
    tester,
  ) async {
    backend.values[AgentRulesStore.key] = 'nonsense';
    await open(tester);
    await noticed(tester);
    expect(card, findsNothing);
    expect(backend.values[AgentRulesStore.key], 'nonsense');
  });

  group('Always update', () {
    const agreed = AgentRulesEntry(
      asked: agentRulesRevision,
      confirmed: agentRulesRevision,
      always: true,
    );

    testWidgets('a tap keeps the choice and runs', (tester) async {
      remember(confirmed);
      await open(tester);
      final controller = later(tester);
      await wait(tester);
      unawaited(controller.accept(always: true));
      await wait(tester, 1);
      expect(record()!['always'], isTrue);
      expect(actions.createdTitles, [
        'CodeWalk rules r${agentRulesRevision + 1}',
      ]);
      expect(outbox.drafts, hasLength(1));
    });

    testWidgets('runs a new revision once, without a tap', (tester) async {
      remember(agreed);
      await open(tester);
      final controller = later(tester);
      await wait(tester, 4);
      expect(actions.createdTitles, [
        'CodeWalk rules r${agentRulesRevision + 1}',
      ]);
      expect(outbox.drafts, hasLength(1));
      directory.say(ExecutionKind.running);
      await wait(tester, 1);
      directory.say(ExecutionKind.idle, answer: 'no');
      await wait(tester, 5);
      expect(controller.card!.progress, AgentRulesProgress.unknown);
      controller.dispose();

      // Tried already: a later start only reads it, and then asks.
      await tester.pumpWidget(const SizedBox.shrink());
      directory = _Directory(outbox);
      await open(tester);
      final again = later(tester);
      await wait(tester, 20);
      expect(outbox.drafts, hasLength(1));
      unawaited(again.accept());
      await wait(tester);
      expect(again.card!.progress, isNull);
      expect(again.card!.update, isTrue);
      expect(outbox.drafts, hasLength(1));
    });

    testWidgets('never without a confirmed install', (tester) async {
      remember(const AgentRulesEntry(asked: agentRulesRevision, always: true));
      await open(tester);
      final controller = later(tester);
      await wait(tester, 5);
      expect(actions.calls, isNot(contains('create')));
      expect(controller.card!.update, isTrue);
      expect(controller.card!.canAlways, isFalse);
    });

    testWidgets('never without a recommended model', (tester) async {
      remember(agreed);
      defaults = DraftDefaults(model: 'Big Model', models: models);
      await open(tester);
      final controller = later(tester);
      await wait(tester, 5);
      expect(actions.calls, isNot(contains('create')));
      expect(controller.card!.update, isTrue);
    });

    testWidgets('skips what another device already did', (tester) async {
      remember(agreed);
      title = 'CodeWalk rules r${agentRulesRevision + 1}';
      await open(tester);
      final controller = later(tester);
      await wait(tester, 6);
      expect(actions.calls, isNot(contains('create')));
      expect(controller.card, isNull);
      expect(record()!['asked'], agentRulesRevision + 1);
      expect(record()!['confirmed'], agentRulesRevision);
    });

    testWidgets('asks for the quiet moment again after the refresh', (
      tester,
    ) async {
      remember(agreed);
      await open(tester);
      final reads = app.sessions!.headReads;
      later(tester, blocked: () => app.sessions!.headReads > reads);
      await wait(tester, 6);
      expect(app.sessions!.headReads, greaterThan(reads));
      expect(actions.calls, isNot(contains('create')));
      expect((record()!['attempt']), isNull);
    });

    testWidgets('runs nothing it could not record first', (tester) async {
      remember(agreed);
      await open(tester);
      backend.failWrite = AgentRulesStore.key;
      later(tester);
      await wait(tester, 6);
      expect(actions.calls, isNot(contains('create')));
      expect(outbox.drafts, isEmpty);
    });

    testWidgets('is turned off in About', (tester) async {
      remember(agreed);
      await open(tester);
      app.router.go('/settings?section=about');
      await tester.pumpAndSettle();
      final toggle = key('about_agent_rules_always');
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(record()!['always'], isFalse);
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    });
  });

  for (final (name, size, locale, scale) in [
    ('a desktop window', const Size(1300, 800), const Locale('en'), 1.0),
    ('Arabic on a phone', const Size(390, 844), const Locale('ar'), 1.0),
    ('Urdu with large text', const Size(360, 640), const Locale('ur'), 2.0),
    ('German with large text', const Size(320, 568), const Locale('de'), 2.5),
  ]) {
    testWidgets('fits $name', (tester) async {
      await open(tester, size: size, locale: locale, scale: scale);
      await noticed(tester);
      expect(tester.takeException(), isNull);
      final box = tester.getRect(card);
      expect(box.width, lessThanOrEqualTo(720));
      expect(box.right, lessThanOrEqualTo(size.width));
      if (size.width > 1000) {
        // In the chat's column, never over the conversations.
        expect(
          box.left,
          greaterThanOrEqualTo(
            tester.getRect(find.byType(AgentRulesHost)).left,
          ),
        );
      }
      final close = tester.widget<IconButton>(key('agent_rules_close'));
      expect(close.tooltip, app.localizations.current.chatClose);
    });
  }
}
