import 'dart:async';
import 'dart:convert';

import 'package:codewalk/app/app_dependencies.dart';
import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/sessions/composer_input.dart';
import 'package:codewalk/features/sessions/session_agent_color.dart';
import 'package:codewalk/features/sessions/session_live_page.dart';
import 'package:codewalk/platform/sessions/permission_mode_store.dart';
import 'package:codewalk/platform/sessions/session_draft_store.dart';
import 'package:codewalk/platform/sessions/workspace_draft_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/l10n/l10n_context.dart';
import 'package:codewalk/shared/sessions/quick_reply.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_unrestricted.dart';
import 'package:codewalk/shared/voice/speech_dictation.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../hosts/fakes.dart';
import '../storage/storage_fakes.dart';
import 'composer_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';

final class _PayloadReadGate implements PayloadStore {
  _PayloadReadGate(this.base, this.prefix);
  final PayloadStore base;
  final String prefix;
  final entered = Completer<void>();
  final release = Completer<void>();
  bool held = false;
  @override
  Future<bool> contains(String key) async {
    if (!held && key.startsWith(prefix)) {
      held = true;
      entered.complete();
      await release.future;
    }
    return base.contains(key);
  }

  @override
  Future<String?> read(String key) => base.read(key);
  @override
  Future<PayloadWriteResult> write(String key, String value) =>
      base.write(key, value);
  @override
  Future<void> remove(String key) => base.remove(key);
}

final class _ConfirmingWriteFailure implements PayloadStore {
  _ConfirmingWriteFailure(this.base);
  final PayloadStore base;
  bool failing = true;
  int failures = 0;

  @override
  Future<PayloadWriteResult> write(String key, String value) async {
    if (failing &&
        (jsonDecode(value) as Map<String, Object?>)['status'] == 'confirming') {
      failures++;
      throw StateError('controlled post-create write failure');
    }
    return base.write(key, value);
  }

  @override
  Future<bool> contains(String key) => base.contains(key);
  @override
  Future<String?> read(String key) => base.read(key);
  @override
  Future<void> remove(String key) => base.remove(key);
}

void main() {
  late CatalogRig rig;
  late CatalogSource source;
  late FakeActionSource actions;
  late LiveDirectory directory;
  late AppDependencies app;
  late WorkspaceDraftStore store;

  Future<void> open(
    WidgetTester tester, {
    bool empty = false,
    Size size = const Size(390, 844),
    Locale locale = const Locale('en'),
    double scale = 1,
    PayloadStore Function(PayloadStore)? workspacePayloads,
    PayloadStore Function(PayloadStore)? sessionPayloads,
    DraftDefaults defaults = const DraftDefaults(),
    SpeechDictation? dictation,
    FakeMetadataBackend? shared,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    rig = CatalogRig(withFeed: false)..draftDefaults = defaults;
    addTearDown(rig.dispose);
    await rig.save('a');
    actions = FakeActionSource(
      endpointSupport: const SessionActionSupport(SessionActionReason.none),
    );
    directory = LiveDirectory();
    final metadata = V2MetadataStore(backend: shared ?? FakeMetadataBackend());
    final payloads = PreferencesPayloadStore(metadata);
    store = WorkspaceDraftStore(
      payloads: workspacePayloads?.call(payloads) ?? payloads,
      index: metadata,
    );
    app = createAppDependencies(
      initialLink: Uri(path: '/sessions'),
      metadataStore: metadata,
      profileRepository: rig.repository,
      endpointProber: FakeProber(),
      sessionCatalogFactory: rig.create,
      sessionActionFactory: (_, _) => actions,
      sessionLiveDirectory: () => directory,
      draftStore: SessionDraftStore(
        payloads: sessionPayloads?.call(payloads) ?? payloads,
        index: metadata,
      ),
      workspaceDraftStore: store,
      speechDictation: dictation,
      permissionModeStore: shared == null
          ? null
          : PermissionModeStore(store: metadata, shared: true),
    );
    app.preferences.setLocale(locale);
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
        child: CodeWalkV2Bootstrap(dependencies: app),
      ),
    );
    for (var i = 0; i < 10 && rig.sources.isEmpty; i++) {
      await tester.pump();
    }
    source = rig.sources.single;
    source.respond(empty ? [] : [source.row('old', directory: '/work/alpha')]);
    await tester.pumpAndSettle();
    // The project context opened on the rows above; later reads are driven
    // by hand.
    source.autoContexts = false;
    await tester.tap(find.byKey(const ValueKey('workspace-new-chat')));
    await tester.pumpAndSettle();
  }

  Future<void> waitFor(WidgetTester tester, bool Function() ready) async {
    for (var i = 0; i < 50 && !ready(); i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(ready(), isTrue);
  }

  Future<void> startSend(WidgetTester tester, {bool waitForRead = true}) async {
    await tester.pump(const Duration(milliseconds: 300));
    if (!source.tasks.last.completion.isCompleted) {
      source.respond([source.row('old', directory: '/work/alpha')]);
      await tester.pumpAndSettle();
    }
    actions.createdSessionRef = source
        .row('created', directory: '/work/alpha')
        .info
        .ref;
    // A phone composer opens on the frame after the field takes focus, and
    // only the open field keeps line breaks (#484), as a real keyboard
    // types after that frame.
    await tester.showKeyboard(
      find.byKey(const ValueKey('workspace-draft-text')),
    );
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('workspace-draft-text')),
      '  first prompt\n',
    );
    await tester.pump();
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('workspace-draft-send')),
          )
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.byKey(const ValueKey('workspace-draft-send')));
    if (waitForRead) await waitFor(tester, () => source.reads.isNotEmpty);
  }

  testWidgets('post-create write failure permits explicit recovery in place', (
    tester,
  ) async {
    late _ConfirmingWriteFailure storage;
    await open(
      tester,
      workspacePayloads: (base) => storage = _ConfirmingWriteFailure(base),
    );
    await startSend(tester, waitForRead: false);
    await waitFor(
      tester,
      () => actions.created.isNotEmpty && !app.workspaceDrafts!.sending,
    );
    expect(storage.failures, 1);
    expect(actions.created, ['/work/alpha']);
    expect(source.reads, isEmpty);
    final key = app.workspaceDrafts!.currentKey!;
    final fenced = (await store.read(key))!;
    expect(fenced.status, WorkspaceDraftStatus.creating);
    expect(fenced.fenceCommandId, isNotEmpty);
    expect(fenced.text, '  first prompt\n');
    expect(app.workspaceDrafts!.canSend, isFalse);
    final l10n = tester
        .element(find.byKey(const ValueKey('workspace-draft')))
        .v2L10n;
    expect(find.text(l10n.workspaceDraftUncertain), findsOneWidget);
    expect(find.text(l10n.composerNoticeNotSaved), findsNothing);
    final reset = find.byKey(const ValueKey('workspace-draft-reset'));
    expect(tester.widget<TextButton>(reset).onPressed, isNotNull);
    storage.failing = false;
    await tester.tap(reset);
    await waitFor(
      tester,
      () => app.workspaceDrafts!.status == WorkspaceDraftStatus.ready,
    );
    expect(app.workspaceDrafts!.draft.text, '  first prompt\n');
    expect((await store.read(key))?.fenceCommandId, isNull);
    expect(actions.calls.where((call) => call == 'create'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('New Chat shows a draft immediately without a session or tab', (
    tester,
  ) async {
    await open(tester);
    expect(find.byKey(const ValueKey('workspace-draft')), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace-empty')), findsNothing);
    // Neither the opened project nor New Chat adds a tab (#668).
    expect(app.sessionTabs!.tabs, isEmpty);
    expect(actions.calls.where((call) => call == 'create'), isEmpty);
    await tester.enterText(
      find.byKey(const ValueKey('workspace-draft-text')),
      'keep me',
    );
    final refresh = app.sessions!.refresh();
    await tester.pump();
    source.respond([source.row('different', directory: '/other')]);
    await refresh;
    await tester.pumpAndSettle();
    expect(app.workspaceDrafts!.draft.text, 'keep me');
    expect(app.workspaceDrafts!.currentKey!.canonicalDirectory, '/work/alpha');
    expect(find.byKey(const ValueKey('workspace-draft')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  DraftDefaults pickable() {
    final build = CatalogEntry(
      id: 'build',
      kind: const OpenValue.known(CatalogKind.agent),
      label: 'Build',
    );
    final plan = CatalogEntry(
      id: 'plan',
      kind: const OpenValue.known(CatalogKind.agent),
      label: 'Plan',
    );
    return DraftDefaults(
      agent: 'Build',
      model: 'Model 1',
      selection: const Selection(
        agentId: 'build',
        modelId: 'model_1',
        modelProviderId: 'p',
        modelVariant: 'high',
      ),
      agents: [build, plan],
      models: [
        ModelEntry(
          id: 'model_1',
          providerId: 'p',
          label: 'Model 1',
          variants: const ['low', 'high'],
        ),
        ModelEntry(
          id: 'model_2',
          providerId: 'p',
          label: 'Model 2',
          variants: const ['max'],
        ),
      ],
      agentModels: const {
        'build': Selection(
          agentId: 'build',
          modelId: 'model_1',
          modelProviderId: 'p',
          modelVariant: 'high',
        ),
        'plan': Selection(
          agentId: 'plan',
          modelId: 'model_2',
          modelProviderId: 'p',
        ),
      },
    );
  }

  Finder chipText(String key, String text) =>
      find.descendant(of: find.byKey(ValueKey(key)), matching: find.text(text));

  /// On a phone the composer shows its chip while the field has focus.
  Future<void> focusComposer(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('workspace-draft-text')));
    await tester.pumpAndSettle();
  }

  Color chipColor(WidgetTester tester) => tester
      .widget<Material>(find.byKey(const ValueKey('live-model-chip')))
      .color!;

  /// The chip shows a wash of the agent's color over the surface.
  Color washed(WidgetTester tester, Color agent) => sessionAgentWash(
    agent,
    Theme.of(
      tester.element(find.byKey(const ValueKey('live-model-chip'))),
    ).colorScheme.surface,
  );

  testWidgets('a dictation opens the draft composer, keyboard closed (#546)', (
    tester,
  ) async {
    final dictation = FakeDictation();
    await open(tester, dictation: dictation);
    final field = find.byKey(const ValueKey('workspace-draft-text'));
    int maxLines() => tester.widget<TextField>(field).maxLines!;
    expect(maxLines(), 1);
    await tester.pump(ComposerFrame.voiceTakeDelay);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('composer-voice-button')));
    // The listening mic breathes, so the frames never settle.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(dictation.starts, 1);
    // Open with three lines for the words, and no keyboard.
    expect(maxLines(), 3);
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isFalse);
    await tester.tap(find.byKey(const ValueKey('composer-voice-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  });

  /// Sends the draft's first prompt with [send] and returns what reached the
  /// new session's outbox.
  Future<FakeOutbox> firstPrompt(
    WidgetTester tester,
    Future<void> Function() send,
  ) async {
    await tester.pump(const Duration(milliseconds: 300));
    if (!source.tasks.last.completion.isCompleted) {
      source.respond([source.row('old', directory: '/work/alpha')]);
      await tester.pump(const Duration(milliseconds: 300));
    }
    final summary = source.row('created', directory: '/work/alpha');
    actions.createdSessionRef = summary.info.ref;
    await send();
    await waitFor(tester, () => source.reads.isNotEmpty);
    source.reads.last.$2.completion.complete(summary);
    await waitFor(tester, () => directory.opens.isNotEmpty);
    final outbox = FakeOutbox();
    directory
        .grant(summary.info.ref, outbox: outbox)
        .emit(
          SessionLiveView(
            session: summary.info.ref,
            phase: SessionLivePhase.live,
            state: liveState(summary.info.ref),
            lastSyncedAt: DateTime.utc(2026, 12, 23),
          ),
        );
    await waitFor(tester, () => outbox.drafts.isNotEmpty);
    await tester.pump(const Duration(milliseconds: 300));
    return outbox;
  }

  testWidgets('a dictated first prompt is sent with the mark (#659)', (
    tester,
  ) async {
    final dictation = FakeDictation();
    await open(tester, dictation: dictation);
    await tester.pump(ComposerFrame.voiceTakeDelay);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('composer-voice-button')));
    await tester.pump();
    dictation.words!('start here', true);
    dictation.end!(SpeechDictationEnd.finished);
    await tester.pumpAndSettle();
    final outbox = await firstPrompt(
      tester,
      () => tester.tap(find.byKey(const ValueKey('workspace-draft-send'))),
    );
    expect(outbox.drafts.single.text, '🎙️ start here');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the voice mode is told with the first prompt (#667)', (
    tester,
  ) async {
    await open(tester);
    final button = find.byKey(const ValueKey('voice-mode-button'));
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(app.voiceMode!.active, isTrue);
    await tester.enterText(
      find.byKey(const ValueKey('workspace-draft-text')),
      'start here',
    );
    await tester.pumpAndSettle();
    // A phone's keyboard takes the button's place.
    expect(button, findsNothing);
    final outbox = await firstPrompt(
      tester,
      () => tester.tap(find.byKey(const ValueKey('workspace-draft-send'))),
    );
    expect(
      outbox.drafts.single.text,
      'start here\n\n${app.localizations.current.voiceModeInstructionOn}',
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the large mic speaks and sends the first prompt (#667)', (
    tester,
  ) async {
    final dictation = FakeDictation();
    await open(tester, dictation: dictation);
    app.voiceMode!.setActive(true);
    await tester.pumpAndSettle();
    final mic = find.byKey(const ValueKey('composer-voice-button'));
    final cancel = find.byKey(const ValueKey('composer-large-cancel'));
    final send = find.byKey(const ValueKey('workspace-draft-send'));
    expect(
      tester.getSize(find.byKey(const ValueKey('composer-voice'))),
      const Size.square(composerLargeActionSize),
    );
    expect(send, findsNothing);
    await tester.tap(mic);
    await tester.pump();
    await tester.tap(mic);
    await tester.pump();
    dictation.words!('start here', true);
    dictation.end!(SpeechDictationEnd.finished);
    await tester.pump();
    await tester.tap(cancel);
    await tester.pump();
    expect(app.workspaceDrafts!.draft.text, 'start here');
    await tester.tap(send);
    await tester.pump();
    expect(cancel, findsOneWidget);
    final outbox = await firstPrompt(tester, () async {
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    });
    expect(
      outbox.drafts.single.text,
      '🎙️ start here\n\n${app.localizations.current.voiceModeInstructionOn}',
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a send word sends the first prompt, typed or not (#669)', (
    tester,
  ) async {
    final dictation = FakeDictation();
    await open(tester, dictation: dictation);
    await app.voiceSendWords!.add('câmbio');
    await tester.pump(ComposerFrame.voiceTakeDelay);
    await tester.pumpAndSettle();
    final mic = find.byKey(const ValueKey('composer-voice-button'));
    final bar = find.byKey(const ValueKey('composer-send-countdown'));
    Future<void> say(String words) async {
      await tester.tap(mic);
      await tester.pump();
      dictation.words!(words, true);
      dictation.end!(SpeechDictationEnd.finished);
      await tester.pump();
    }

    // Alone it has nothing to send.
    await say('câmbio');
    expect(bar, findsNothing);
    app.workspaceDrafts!.draft.clear();
    await tester.pump();

    // Final words only, as an online service writes, into an empty field.
    await say('start here câmbio');
    expect(app.workspaceDrafts!.draft.text, 'start here');
    expect(bar, findsOneWidget);
    app.workspaceDrafts!.draft.text = 'start there';
    await tester.pump();
    expect(bar, findsNothing);

    // The + panel over the composer ends it.
    final plus = find.byKey(const ValueKey('composer-attach'));
    await say('câmbio');
    expect(bar, findsOneWidget);
    await tester.tap(plus);
    await tester.pumpAndSettle();
    expect(bar, findsNothing);
    await tester.tap(plus);
    await tester.pumpAndSettle();
    // And so does Escape, wherever the focus is.
    await say('câmbio');
    expect(bar, findsOneWidget);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(bar, findsNothing);
    expect(app.workspaceDrafts!.draft.text, 'start there');

    await say('câmbio');
    expect(bar, findsOneWidget);
    final outbox = await firstPrompt(tester, () async {
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    });
    expect(outbox.drafts.single.text, '🎙️ start there');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('draft text opens the composer without the keyboard (#637)', (
    tester,
  ) async {
    await open(tester, dictation: FakeDictation(supported: false));
    final field = find.byKey(const ValueKey('workspace-draft-text'));
    TextField input() => tester.widget<TextField>(field);
    expect(input().maxLines, 1);

    app.workspaceDrafts!.draft.text = 'restored draft';
    await tester.pump();
    expect(input().maxLines, 6);
    expect(input().focusNode!.hasFocus, isFalse);

    input().focusNode!.requestFocus();
    await tester.pump();
    input().focusNode!.unfocus();
    await tester.pump();
    expect(input().maxLines, 6);

    app.workspaceDrafts!.draft.clear();
    await tester.pump();
    expect(input().maxLines, 1);
  });

  testWidgets('the draft shows the defaults with the composer chips', (
    tester,
  ) async {
    await open(tester, defaults: pickable());
    await tester.pumpAndSettle();
    await focusComposer(tester);
    // One chip names the model and variant on the agent's color (#484, #583).
    expect(chipText('live-model-picker-trigger', 'Model 1'), findsOneWidget);
    expect(chipText('live-model-effort-trigger', 'high'), findsOneWidget);
    expect(find.byKey(const ValueKey('live-agent-chip')), findsNothing);
    expect(chipColor(tester), washed(tester, sessionDefaultAgentColor));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an agent picked in the draft brings its model; send applies '
      'the pick', (tester) async {
    await open(tester, defaults: pickable());
    await tester.pumpAndSettle();
    await focusComposer(tester);
    // The chip opens the pick of agent, model and variant.
    await tester.tap(find.byKey(const ValueKey('live-model-picker-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('live-selection-agent-plan')));
    await tester.pumpAndSettle();
    expect(chipText('live-model-chip', 'Model 2'), findsOneWidget);
    expect(chipColor(tester), washed(tester, sessionPlanAgentColor));
    await tester.tap(find.byKey(const ValueKey('live-model-picker-trigger')));
    await tester.pumpAndSettle();
    // Each model's variants sit in a menu on its row (#485).
    await tester.tap(
      find.byKey(const ValueKey('live-selection-variant-menu-model-p/model_2')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('live-selection-variant-p/model_2#max')),
    );
    await tester.pumpAndSettle();
    expect(chipText('live-model-picker-trigger', 'Model 2'), findsOneWidget);
    expect(chipText('live-model-effort-trigger', 'max'), findsOneWidget);
    // Picking selects nothing on the server and sends nothing.
    expect(actions.calls.where((call) => call == 'create'), isEmpty);
    await startSend(tester, waitForRead: false);
    await waitFor(tester, () => actions.created.isNotEmpty);
    final applied = actions.createdSelections.single!;
    expect(applied.agentId, 'plan');
    expect(applied.modelId, 'model_2');
    expect(applied.modelVariant, 'max');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a quick reply takes its agent and model to the session the '
      'first send creates (#620)', (tester) async {
    await open(tester, defaults: pickable());
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    if (!source.tasks.last.completion.isCompleted) {
      source.respond([source.row('old', directory: '/work/alpha')]);
      await tester.pumpAndSettle();
    }
    actions.createdSessionRef = source
        .row('created', directory: '/work/alpha')
        .info
        .ref;
    await app.quickReplies!.initialize();
    await app.quickReplies!.save(
      QuickReply(
        id: 'a',
        text: 'Plan the release',
        sendsItself: true,
        project: (
          server: app.workspaceDrafts!.currentKey!.profileId,
          directory: '/work/alpha',
        ),
        selection: const QuickReplySelection(
          agentId: 'plan',
          providerId: 'p',
          modelId: 'model_1',
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('composer-attach')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('composer-quick-replies')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('quick-reply-a')));
    await waitFor(tester, () => actions.created.isNotEmpty);
    final applied = actions.createdSelections.single!;
    expect(applied.agentId, 'plan');
    // The model named wins over the agent's own.
    expect(applied.modelId, 'model_1');
    expect(applied.modelVariant, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'draft effort tap switches effort locally without opening picker or creating session (#583)',
    (tester) async {
      await open(tester, defaults: pickable());
      await tester.pumpAndSettle();
      await focusComposer(tester);
      expect(chipText('live-model-effort-trigger', 'high'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('live-model-effort-trigger')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('live-selection-search')), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('live-selection-variant-p/model_1#low')),
      );
      await tester.pumpAndSettle();
      expect(chipText('live-model-effort-trigger', 'low'), findsOneWidget);
      expect(actions.calls.where((call) => call == 'create'), isEmpty);
      expect(app.workspaceDrafts!.selection.selection?.modelVariant, 'low');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a menu re-read keeps the selection the chips show', (
    tester,
  ) async {
    await open(tester, defaults: pickable());
    await tester.pumpAndSettle();
    await focusComposer(tester);
    final changed = pickable();
    source.defaults = DraftDefaults(
      agent: 'Plan',
      model: 'Model 2',
      selection: changed.agentModels['plan'],
      agents: changed.agents,
      models: changed.models,
      agentModels: changed.agentModels,
    );
    await app.workspaceDrafts!.selection.refreshSelection();
    await tester.pumpAndSettle();
    expect(chipText('live-model-picker-trigger', 'Model 1'), findsOneWidget);
    expect(chipText('live-model-effort-trigger', 'high'), findsOneWidget);
    expect(chipColor(tester), washed(tester, sessionDefaultAgentColor));
    expect(app.workspaceDrafts!.selection.selection?.agentId, 'build');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('/agent in the draft opens the one pick (#485)', (tester) async {
    await open(tester, defaults: pickable());
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('workspace-draft-text')),
      '/agent',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('workspace-draft-send')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('live-selection-agent-plan')),
      findsOneWidget,
    );
    expect(actions.calls.where((call) => call == 'create'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a draft without server defaults picks nothing', (tester) async {
    await open(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('live-variant-chip')), findsNothing);
    expect(app.workspaceDrafts!.selection.canChangeSelection, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'the draft greets like an empty conversation until the field has focus',
    (tester) async {
      await open(tester);
      expect(find.text('Hello! I am your AI assistant'), findsOneWidget);
      expect(find.text('How can I help you today?'), findsOneWidget);
      app.workspaceDrafts!.focusComposer();
      await tester.pumpAndSettle();
      expect(find.text('Hello! I am your AI assistant'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('the draft tab is the selected tab with the folder glyph', (
    tester,
  ) async {
    await open(tester);
    final tab = find.byKey(const ValueKey('session-tab-draft'));
    expect(tab, findsOneWidget);
    expect(
      find.descendant(of: tab, matching: find.byIcon(Symbols.folder_open)),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Settings during a local draft read does not strand loading', (
    tester,
  ) async {
    late _PayloadReadGate gate;
    await open(
      tester,
      workspacePayloads: (base) =>
          gate = _PayloadReadGate(base, 'cw2.ws_drafts.'),
    );
    expect(gate.entered.isCompleted, isTrue);
    expect(app.workspaceDrafts!.loading, isTrue);
    app.workspaceDrafts!.draft.text = 'Edited while restoring';
    unawaited(app.router.push<void>('/settings'));
    await tester.pumpAndSettle();
    gate.release.complete();
    await tester.pumpAndSettle();
    app.router.pop();
    await tester.pumpAndSettle();
    expect(app.workspaceDrafts!.loading, isFalse);
    expect(app.workspaceDrafts!.draft.text, 'Edited while restoring');
    expect(find.byKey(const ValueKey('workspace-draft')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'first prompt resumes when the empty session draft read settles last',
    (tester) async {
      late _PayloadReadGate gate;
      await open(
        tester,
        sessionPayloads: (base) =>
            gate = _PayloadReadGate(base, 'cw2.drafts.v1.'),
      );
      await startSend(tester);
      final summary = source.row('created', directory: '/work/alpha');
      source.reads.single.$2.completion.complete(summary);
      await waitFor(tester, () => directory.opens.isNotEmpty);
      final outbox = FakeOutbox();
      final handle = directory.grant(summary.info.ref, outbox: outbox);
      handle.emit(
        SessionLiveView(
          session: summary.info.ref,
          phase: SessionLivePhase.live,
          state: liveState(summary.info.ref),
          lastSyncedAt: DateTime.utc(2026, 10, 25),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(gate.entered.isCompleted, isTrue);
      expect(outbox.list, isEmpty);
      gate.release.complete();
      await waitFor(tester, () => outbox.list.isNotEmpty);
      expect(outbox.list.single.text, '  first prompt\n');
      expect(
        outbox.calls.where((call) => call.startsWith('submit ')),
        hasLength(1),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a new session gets its allow-everything rule before the first prompt',
    (tester) async {
      await open(tester);
      // The app loads the policy at startup; this rig does it by hand.
      await app.permissionModes!.initialize();
      await startSend(tester);
      final summary = source.row('created', directory: '/work/alpha');
      source.reads.single.$2.completion.complete(summary);
      await waitFor(tester, () => directory.opens.isNotEmpty);
      final outbox = FakeOutbox();
      final handle = directory.grant(summary.info.ref, outbox: outbox);
      bool? beforePrompt;
      handle
        ..unrestrictedAvailable = true
        ..unrestrictedState = const SessionUnrestrictedState(
          phase: SessionUnrestrictedPhase.off,
        )
        ..unrestrictedAction = (change) {
          if (change != 'enable') return handle.unrestrictedState;
          beforePrompt = outbox.calls.every((c) => !c.startsWith('submit '));
          return const SessionUnrestrictedState(
            phase: SessionUnrestrictedPhase.on,
            inEffect: true,
          );
        };
      handle.emit(
        SessionLiveView(
          session: summary.info.ref,
          phase: SessionLivePhase.live,
          state: liveState(summary.info.ref),
          lastSyncedAt: DateTime.utc(2026, 10, 25),
        ),
      );
      await waitFor(tester, () => outbox.list.isNotEmpty);
      expect(handle.unrestrictedCalls, ['enable']);
      expect(beforePrompt, isTrue);
      expect(outbox.list.single.text, '  first prompt\n');
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final unread in [false, true]) {
    testWidgets('a new session gets no such rule once another tab '
        '${unread ? 'may have changed' : 'set'} the default to Ask (#788)', (
      tester,
    ) async {
      final backend = FakeMetadataBackend();
      await open(tester, shared: backend);
      await app.permissionModes!.initialize();
      await startSend(tester);
      final summary = source.row('created', directory: '/work/alpha');
      source.reads.single.$2.completion.complete(summary);
      await waitFor(tester, () => directory.opens.isNotEmpty);
      if (unread) {
        backend.failReadOf = PermissionModeStore.globalKey;
      } else {
        backend.values[PermissionModeStore.globalKey] = 'ask';
      }
      final outbox = FakeOutbox();
      final handle = directory.grant(summary.info.ref, outbox: outbox)
        ..unrestrictedAvailable = true
        ..unrestrictedState = const SessionUnrestrictedState(
          phase: SessionUnrestrictedPhase.off,
        );
      handle.emit(
        SessionLiveView(
          session: summary.info.ref,
          phase: SessionLivePhase.live,
          state: liveState(summary.info.ref),
          lastSyncedAt: DateTime.utc(2026, 10, 25),
        ),
      );
      await waitFor(tester, () => outbox.list.isNotEmpty);
      expect(handle.unrestrictedCalls, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a failed first rules read still writes the rule once read', (
    tester,
  ) async {
    await open(tester);
    await app.permissionModes!.initialize();
    await startSend(tester);
    final summary = source.row('created', directory: '/work/alpha');
    source.reads.single.$2.completion.complete(summary);
    await waitFor(tester, () => directory.opens.isNotEmpty);
    final outbox = FakeOutbox();
    final handle = directory.grant(summary.info.ref, outbox: outbox)
      ..unrestrictedAvailable = true
      ..unrestrictedState = const SessionUnrestrictedState(
        phase: SessionUnrestrictedPhase.unavailable,
      );
    handle.unrestrictedAction = (change) => change == 'enable'
        ? const SessionUnrestrictedState(
            phase: SessionUnrestrictedPhase.on,
            inEffect: true,
          )
        : handle.unrestrictedState;
    handle.emit(
      SessionLiveView(
        session: summary.info.ref,
        phase: SessionLivePhase.live,
        state: liveState(summary.info.ref),
        lastSyncedAt: DateTime.utc(2026, 10, 25),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(outbox.list, isEmpty);
    // The read is tried again and says OFF: the rule goes first.
    handle.unrestrictedState = const SessionUnrestrictedState(
      phase: SessionUnrestrictedPhase.off,
    );
    handle.emit(handle.current);
    await waitFor(tester, () => outbox.list.isNotEmpty);
    expect(handle.unrestrictedCalls, ['enable']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('unread rules hold the first prompt for a few seconds only', (
    tester,
  ) async {
    await open(tester);
    await startSend(tester);
    final summary = source.row('created', directory: '/work/alpha');
    source.reads.single.$2.completion.complete(summary);
    await waitFor(tester, () => directory.opens.isNotEmpty);
    final outbox = FakeOutbox();
    final handle = directory.grant(summary.info.ref, outbox: outbox)
      ..unrestrictedAvailable = true;
    handle.emit(
      SessionLiveView(
        session: summary.info.ref,
        phase: SessionLivePhase.live,
        state: liveState(summary.info.ref),
        lastSyncedAt: DateTime.utc(2026, 10, 25),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(outbox.list, isEmpty);
    await tester.pump(const Duration(seconds: 3));
    await waitFor(tester, () => outbox.list.isNotEmpty);
    // Nothing was known, so nothing was written.
    expect(handle.unrestrictedCalls, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'navigation while the first outbox write waits cancels delivery',
    (tester) async {
      await open(tester);
      await startSend(tester);
      final summary = source.row('created', directory: '/work/alpha');
      source.reads.single.$2.completion.complete(summary);
      await waitFor(tester, () => directory.opens.isNotEmpty);
      final outbox = FakeOutbox()..holdSubmit = Completer<void>();
      final handle = directory.grant(summary.info.ref, outbox: outbox);
      handle.emit(
        SessionLiveView(
          session: summary.info.ref,
          phase: SessionLivePhase.live,
          state: liveState(summary.info.ref),
          lastSyncedAt: DateTime.utc(2026, 10, 25),
        ),
      );
      await waitFor(
        tester,
        () => outbox.calls.any((call) => call.startsWith('submit ')),
      );
      unawaited(app.router.push<void>('/settings'));
      await tester.pump(const Duration(milliseconds: 400));
      outbox.holdSubmit!.complete();
      await tester.pumpAndSettle();
      expect(app.router.state.uri.path, '/settings');
      expect(outbox.list, isEmpty);
      expect(actions.calls.where((call) => call == 'create'), hasLength(1));
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final edited in [false, true]) {
    testWidgets(
      'recorded first prompt consumes a reopened draft; later edit $edited',
      (tester) async {
        await open(tester);
        await startSend(tester);
        final summary = source.row('created', directory: '/work/alpha');
        source.reads.single.$2.completion.complete(summary);
        await waitFor(tester, () => directory.opens.isNotEmpty);
        final outbox = FakeOutbox()..holdAfterRecord = Completer<void>();
        final handle = directory.grant(summary.info.ref, outbox: outbox);
        handle.emit(
          SessionLiveView(
            session: summary.info.ref,
            phase: SessionLivePhase.live,
            state: liveState(summary.info.ref),
            lastSyncedAt: DateTime.utc(2026, 10, 25),
          ),
        );
        await waitFor(tester, () => outbox.list.isNotEmpty);
        await tester.pump(const Duration(milliseconds: 300));
        if (!source.tasks.last.completion.isCompleted) {
          source.respond([
            source.row('old', directory: '/work/alpha'),
            summary,
          ]);
        }
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('workspace-drawer')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          tester
              .widget<IconButton>(find.byKey(const ValueKey('sessions-create')))
              .onPressed,
          isNotNull,
        );
        await tester.tap(find.byKey(const ValueKey('sessions-create')));
        await tester.pumpAndSettle();
        expect(app.router.state.uri.path, '/sessions');
        expect(find.byKey(const ValueKey('workspace-draft')), findsOneWidget);
        expect(app.workspaceDrafts!.draft.text, '  first prompt\n');
        if (edited) app.workspaceDrafts!.draft.text = 'Later new message';
        outbox.holdAfterRecord!.complete();
        await tester.pumpAndSettle();
        expect(
          app.workspaceDrafts!.draft.text,
          edited ? 'Later new message' : '',
        );
        expect(actions.calls.where((call) => call == 'create'), hasLength(1));
        expect(
          outbox.calls.where((call) => call.startsWith('submit ')),
          hasLength(1),
        );
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('New Chat from a live session settles its local draft', (
    tester,
  ) async {
    await open(tester);
    final summary = source.row('old', directory: '/work/alpha');
    app.router.go('/s/profile_a/ses_old');
    await waitFor(tester, () => directory.opens.isNotEmpty);
    final handle = directory.grant(summary.info.ref, outbox: FakeOutbox());
    handle.emit(
      SessionLiveView(
        session: summary.info.ref,
        phase: SessionLivePhase.live,
        state: liveState(summary.info.ref),
        lastSyncedAt: DateTime.utc(2026, 10, 25),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace-drawer')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sessions-create')));
    await tester.pumpAndSettle();
    expect(app.router.state.uri.path, '/sessions');
    expect(find.byKey(const ValueKey('workspace-draft')), findsOneWidget);
    expect(app.workspaceDrafts!.loading, isFalse);
    expect(app.workspaceDrafts!.currentKey!.canonicalDirectory, '/work/alpha');
    expect(actions.calls.where((call) => call == 'create'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Settings and Back preserve the active draft and text', (
    tester,
  ) async {
    await open(tester);
    await tester.pump(const Duration(milliseconds: 300));
    if (!source.tasks.last.completion.isCompleted) {
      source.respond([source.row('old', directory: '/work/alpha')]);
      await tester.pumpAndSettle();
    }
    await tester.enterText(
      find.byKey(const ValueKey('workspace-draft-text')),
      'Keep this draft',
    );
    await tester.pump();
    expect(app.workspaceDrafts!.canSend, isTrue);
    unawaited(app.router.push<void>('/settings'));
    await tester.pumpAndSettle();
    expect(app.workspaceDrafts!.canSend, isFalse);
    expect(
      await app.workspaceDrafts!.sendFirstPrompt(
        onBound: (_, _, _) => fail('Hidden draft must not send'),
      ),
      isFalse,
    );
    app.router.pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('workspace-draft')), findsOneWidget);
    expect(app.workspaceDrafts!.draft.text, 'Keep this draft');
    expect(actions.calls.where((call) => call == 'create'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reopening projects keeps edits before their debounce', (
    tester,
  ) async {
    await open(tester);
    final drafts = app.workspaceDrafts!;
    drafts.draft.text = 'Latest alpha text';
    await drafts.openDraft(directory: '/work/beta');
    expect(drafts.draft.text, isEmpty);
    drafts.draft.text = 'Latest beta text';
    await drafts.openDraft(directory: '/work/alpha');
    expect(drafts.draft.text, 'Latest alpha text');
    await drafts.openDraft(directory: '/work/alpha');
    expect(drafts.draft.text, 'Latest alpha text');
    await drafts.openDraft(directory: '/work/beta');
    expect(drafts.draft.text, 'Latest beta text');
    expect(actions.calls.where((call) => call == 'create'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  for (final submission in [
    SubmissionKind.admitted,
    SubmissionKind.uncertain,
  ]) {
    testWidgets(
      'first send reads exact identity then submits once: $submission',
      (tester) async {
        await open(tester);
        await startSend(tester);
        expect(directory.opens, isEmpty);
        final id = app.workspaceDrafts!.entry!.fenceCommandId;
        final summary = source.row('created', directory: '/work/alpha');
        expect(source.reads.single.$1, summary.info.ref);
        source.reads.single.$2.completion.complete(summary);
        await waitFor(tester, () => directory.opens.isNotEmpty);
        final outbox = FakeOutbox()..submitState = submission;
        final handle = directory.grant(summary.info.ref, outbox: outbox);
        handle.emit(
          SessionLiveView(
            session: summary.info.ref,
            phase: SessionLivePhase.live,
            state: liveState(summary.info.ref),
            lastSyncedAt: DateTime.utc(2026, 10, 25),
          ),
        );
        await waitFor(tester, () => outbox.list.isNotEmpty);
        await tester.pump(const Duration(milliseconds: 200));
        expect(actions.calls.where((call) => call == 'create'), hasLength(1));
        expect(
          outbox.calls.where((call) => call.startsWith('submit ')),
          hasLength(1),
        );
        expect(outbox.list.single.commandId.value, id);
        expect(outbox.list.single.text, '  first prompt\n');
        expect(app.router.state.uri.path, '/s/profile_a/ses_created');
        expect(find.byKey(const ValueKey('session-tabs')), findsOneWidget);
        // The created session has the only tab, the selected one.
        expect(app.sessionTabs!.tabs.map((tab) => tab.ref), [summary.info.ref]);
        expect(
          app.sessionTabs!.selectedFor(summary.info.ref.host),
          summary.info.ref,
        );
        expect(
          tester
              .widget<SessionLivePage>(find.byType(SessionLivePage))
              .controller
              .draft
              .text,
          isEmpty,
        );
        await store.flush();
        expect(
          await store.read(
            const WorkspaceDraftKey(
              profileId: 'profile_a',
              harnessId: 'profile_a',
              canonicalDirectory: '/work/alpha',
            ),
          ),
          isNull,
        );
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'navigation during exact read keeps text and never takes over Settings',
    (tester) async {
      await open(tester);
      await startSend(tester);
      unawaited(app.router.push<void>('/settings'));
      await tester.pumpAndSettle();
      source.reads.single.$2.completion.complete(
        source.row('created', directory: '/work/alpha'),
      );
      await tester.pumpAndSettle();
      expect(app.router.state.uri.path, '/settings');
      expect(directory.opens, isEmpty);
      app.router.go('/sessions');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace-draft')), findsOneWidget);
      expect(app.workspaceDrafts!.status, WorkspaceDraftStatus.uncertain);
      expect(app.workspaceDrafts!.draft.text, '  first prompt\n');
      expect(
        find.byKey(const ValueKey('workspace-draft-reset')),
        findsOneWidget,
      );
      final send = tester.widget<IconButton>(
        find.byKey(const ValueKey('workspace-draft-send')),
      );
      expect(send.onPressed, isNull);
      expect(actions.calls.where((call) => call == 'create'), hasLength(1));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'an uncertain draft with a created ref still shows the uncertain copy',
    (tester) async {
      await open(tester);
      actions.outcomes['create'] = SessionActionOutcome.uncertain;
      await startSend(tester, waitForRead: false);
      await waitFor(
        tester,
        () => app.workspaceDrafts!.status == WorkspaceDraftStatus.uncertain,
      );
      expect(app.workspaceDrafts!.entry?.createdSession, isNotNull);
      final l10n = tester
          .element(find.byKey(const ValueKey('workspace-draft')))
          .v2L10n;
      expect(find.text(l10n.workspaceDraftUncertain), findsOneWidget);
      expect(find.text(l10n.composerNotConfirmed), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'empty server requires an explicit absolute directory before send',
    (tester) async {
      await open(tester, empty: true);
      await tester.enterText(
        find.byKey(const ValueKey('workspace-draft-text')),
        'unspecified text',
      );
      await tester.enterText(
        find.byKey(const ValueKey('workspace-draft-directory')),
        'relative',
      );
      await tester.tap(
        find.byKey(const ValueKey('workspace-draft-project-confirm')),
      );
      await tester.pumpAndSettle();
      expect(actions.calls.where((call) => call == 'create'), isEmpty);
      expect(app.workspaceDrafts!.needsDirectory, isTrue);
      await tester.enterText(
        find.byKey(const ValueKey('workspace-draft-directory')),
        '/work/new',
      );
      await tester.tap(
        find.byKey(const ValueKey('workspace-draft-project-confirm')),
      );
      await tester.pumpAndSettle();
      expect(app.workspaceDrafts!.currentKey?.canonicalDirectory, '/work/new');
      expect(app.workspaceDrafts!.draft.text, 'unspecified text');
      expect(actions.calls.where((call) => call == 'create'), isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('the draft composer takes the focus only when asked', (
    tester,
  ) async {
    await open(tester);
    final field = find.byKey(const ValueKey('workspace-draft-text'));
    bool focused() =>
        tester.widget<TextField>(field).focusNode?.hasFocus ?? false;
    // Showing a draft never raises the keyboard by itself.
    expect(focused(), isFalse);
    app.workspaceDrafts!.focusComposer();
    await tester.pumpAndSettle();
    expect(focused(), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  for (final width in [360.0, 840.0]) {
    for (final language in ['ar', 'ur']) {
      testWidgets('draft fits width$width / $language / 2x', (tester) async {
        await open(
          tester,
          size: Size(width, 800),
          locale: Locale(language),
          scale: 2,
        );
        await tester.enterText(
          find.byKey(const ValueKey('workspace-draft-text')),
          'draft',
        );
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('workspace-draft-send')),
          findsOneWidget,
        );
        expect(actions.calls.where((call) => call == 'create'), isEmpty);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets(
    'a physical Enter sends the first prompt (#174)',
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
    (tester) async {
      await open(tester);
      await tester.pump(const Duration(milliseconds: 300));
      if (!source.tasks.last.completion.isCompleted) {
        source.respond([source.row('old', directory: '/work/alpha')]);
        await tester.pumpAndSettle();
      }
      actions.createdSessionRef = source
          .row('created', directory: '/work/alpha')
          .info
          .ref;
      final field = find.byKey(const ValueKey('workspace-draft-text'));
      await tester.tap(field);
      await tester.enterText(field, 'first prompt');
      await tester.pump();
      // Shift+Enter breaks the line instead.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(actions.calls.where((call) => call == 'create'), isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await waitFor(tester, () => actions.calls.contains('create'));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('the draft composer stays whole above the keyboard (#278)', (
    tester,
  ) async {
    const size = Size(360, 640);
    await open(tester, size: size);
    app.workspaceDrafts!.focusComposer();
    await tester.pumpAndSettle();
    // The keyboard opens: the harness's own media query carries it.
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: size,
          viewInsets: EdgeInsets.only(bottom: 300),
        ),
        child: CodeWalkV2Bootstrap(dependencies: app),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final visible = Rect.fromLTRB(0, 0, size.width, size.height - 300);
    for (final key in ['workspace-draft-text', 'workspace-draft-send']) {
      final box = tester.getRect(find.byKey(ValueKey(key)));
      expect(visible.contains(box.topLeft), isTrue, reason: key);
      expect(
        visible.contains(box.bottomRight - const Offset(1, 1)),
        isTrue,
        reason: key,
      );
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a / command on the draft runs locally, never as the first '
      'prompt (#137)', (tester) async {
    await open(tester);
    final text = find.byKey(const ValueKey('workspace-draft-text'));
    final send = find.byKey(const ValueKey('workspace-draft-send'));
    await tester.enterText(text, '/mo');
    await tester.pump();
    expect(find.byKey(const ValueKey('live-command-model')), findsOneWidget);
    await tester.enterText(text, '/model');
    await tester.pump();
    await tester.tap(send);
    await tester.pumpAndSettle();
    // Without a catalog the draft has nothing to pick yet.
    expect(
      find.text(
        tester
            .element(find.byKey(const ValueKey('workspace-draft')))
            .v2L10n
            .commandUnavailableHere,
      ),
      findsOneWidget,
    );
    expect(app.workspaceDrafts!.draft.text, isEmpty);
    await tester.tap(find.byKey(const ValueKey('app-snack-bar-dismiss')));
    await tester.pumpAndSettle();

    await tester.enterText(text, '/thinking');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('live-command-thinking')));
    await tester.pumpAndSettle();
    expect(app.preferences.showReasoning, isFalse);
    expect(actions.calls.where((c) => c.startsWith('create')), isEmpty);
    expect(find.byKey(const ValueKey('workspace-draft')), findsOneWidget);
  });

  testWidgets('the draft picker keeps the field above the keyboard (#278)', (
    tester,
  ) async {
    const size = Size(360, 640);
    await open(tester, size: size);
    // The first-use tab hint floats over the chat's top, where the open
    // composer's taller picker reaches on this short screen (#484).
    app.preferences.setTabsGestureHintDismissed(true);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: size,
          viewInsets: EdgeInsets.only(bottom: 300),
        ),
        child: CodeWalkV2Bootstrap(dependencies: app),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('workspace-draft-text')),
      '/',
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('live-command-picker')), findsOneWidget);
    // Hit tests honour the page's clip: the field and the highlighted
    // command are really shown.
    for (final key in ['workspace-draft-text', 'live-command-new']) {
      expect(
        find.byKey(ValueKey(key)).hitTestable(),
        findsOneWidget,
        reason: key,
      );
    }
    await tester.pumpWidget(const SizedBox());
  });
}
