import 'dart:async';
import 'dart:convert';

import 'package:codewalk/features/sessions/composer_attach_button.dart';
import 'package:codewalk/features/sessions/composer_attachments_controller.dart';
import 'package:codewalk/features/sessions/composer_extras_panel.dart';
import 'package:codewalk/features/sessions/session_composer.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/platform/sessions/model_preference_store.dart';
import 'package:codewalk/platform/sessions/quick_reply_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/quick_reply.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_selection.dart';
import 'package:codewalk/shared/sessions/session_terminal.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../storage/storage_fakes.dart';
import 'composer_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';

const _field = ValueKey('live-composer-input');
const _plus = ValueKey('composer-attach');
const _panel = ValueKey('composer-extras');
const _toggle = ValueKey('composer-quick-replies');
final _server = profile('a').id;
const _directory = '/work/alpha';

CatalogEntry _agent(String id) => CatalogEntry(
  id: id,
  kind: const OpenValue.known(CatalogKind.agent),
  label: id,
);

final class _Shell implements SessionShellRunPort {
  final commands = <String>[];
  @override
  bool get canRun => true;
  @override
  Future<SessionShellRunOutcome> run(String command) async {
    commands.add(command);
    return SessionShellRunOutcome.accepted;
  }
}

void main() {
  late FakeMetadataBackend backend;
  late QuickReplyStore store;
  late SessionLiveController live;
  late LiveHandle handle;
  late FakeOutbox outbox;

  Future<void> open(
    WidgetTester tester, {
    List<QuickReply> replies = const [],
    Size size = const Size(390, 844),
    Locale locale = const Locale('en'),
    double scale = 1,
    bool shown = false,
    String? parent,
    SessionSelectionState? selection,
    Map<String, Object?>? models,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    backend = FakeMetadataBackend();
    if (models != null) {
      backend.values[ModelPreferenceStore.key] = jsonEncode(models);
    }
    final metadata = V2MetadataStore(backend: backend);
    final preferences = ModelPreferenceStore(store: metadata);
    addTearDown(preferences.dispose);
    await preferences.initialize();
    store = QuickReplyStore(store: metadata);
    addTearDown(store.dispose);
    await store.initialize();
    for (final reply in replies) {
      expect(await store.save(reply), QuickReplySave.saved);
    }
    if (shown) await store.setListShown(true);

    final rig = CatalogRig();
    addTearDown(rig.dispose);
    await rig.save('a');
    await rig.sessions.initialize();
    final directory = LiveDirectory();
    outbox = FakeOutbox();
    live = SessionLiveController(
      hosts: rig.hosts,
      profile: profile('a'),
      summary: CatalogSource(
        profile('a'),
      ).row('quick', directory: _directory, parent: parent),
      directory: directory,
      modelPreferences: preferences,
    );
    addTearDown(live.dispose);
    final opening = live.start();
    handle = directory.grant(live.session, outbox: outbox);
    if (selection != null) {
      handle
        ..selectionAvailable = true
        ..selectionState = selection;
    }
    await opening;
    handle.emit(
      SessionLiveView(
        session: live.session,
        phase: SessionLivePhase.live,
        lastSyncedAt: DateTime.utc(2026, 12, 15),
        state: liveState(
          live.session,
          execution: const ExecutionState(
            kind: OpenValue.known(ExecutionKind.idle),
          ),
        ),
      ),
    );
    await tester.pumpWidget(
      ListenableProvider<QuickReplyStore?>.value(
        value: store,
        child: MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          locale: locale,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: SessionComposer(
                controller: live.composer,
                text: live.draft,
                maxHeight: size.height * 0.8,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> plus(WidgetTester tester) async {
    await tester.tap(find.byKey(_plus));
    await tester.pumpAndSettle();
  }

  Finder row(String id) => find.byKey(ValueKey('quick-reply-$id'));

  testWidgets('+ leaves an open keyboard open, and nothing moves (#620)', (
    tester,
  ) async {
    await open(
      tester,
      replies: [const QuickReply(id: 'a', text: 'Go on')],
    );
    await tester.showKeyboard(find.byKey(_field));
    await tester.pumpAndSettle();
    final focus = FocusManager.instance.primaryFocus;
    final at = tester.getRect(find.byKey(_plus));
    expect(tester.testTextInput.isVisible, isTrue);

    Future<void> same() async {
      expect(FocusManager.instance.primaryFocus, focus);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(tester.getRect(find.byKey(_plus)), at);
    }

    await plus(tester);
    expect(find.byKey(_panel), findsOneWidget);
    await same();
    await tester.tap(find.byKey(_toggle));
    await tester.pumpAndSettle();
    await same();
    await tester.tap(row('a'));
    await tester.pumpAndSettle();
    expect(find.byKey(_panel), findsNothing);
    expect(live.draft.text, 'Go on');
    await same();
    await plus(tester);
    await plus(tester);
    expect(find.byKey(_panel), findsNothing);
    await same();
  });

  testWidgets('+ leaves a closed keyboard closed', (tester) async {
    await open(
      tester,
      replies: [const QuickReply(id: 'a', text: 'Go on')],
    );
    final at = tester.getRect(find.byKey(_plus));
    await plus(tester);
    await tester.tap(find.byKey(_toggle));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(tester.getRect(find.byKey(_plus)), at);
    await tester.tap(row('a'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(live.draft.text, 'Go on');
  });

  testWidgets('a phone shows the attachments as icons beside the list, and '
      'the choice is kept', (tester) async {
    await open(
      tester,
      replies: [const QuickReply(id: 'a', text: 'Go on')],
    );
    await plus(tester);
    expect(find.text('Image'), findsOneWidget);
    expect(row('a'), findsNothing);
    final closed = tester.getSize(find.byKey(_panel));

    await tester.tap(find.byKey(_toggle));
    await tester.pumpAndSettle();
    expect(find.text('Image'), findsNothing);
    expect(find.byTooltip('Image'), findsOneWidget);
    expect(find.byTooltip('Quick replies'), findsOneWidget);
    expect(row('a'), findsOneWidget);
    expect(tester.getSize(find.byKey(_panel)).width, greaterThan(350));
    expect(store.listShown, isTrue);
    expect(backend.values[QuickReplyStore.shownKey], true);

    await plus(tester);
    await plus(tester);
    expect(row('a'), findsOneWidget);
    await tester.tap(find.byKey(_toggle));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(_panel)), closed);
    expect(store.listShown, isFalse);
  });

  testWidgets(
    'a wide window keeps the labels and a bounded width; keys choose and '
    'the mouse edits',
    (tester) async {
      await open(
        tester,
        size: const Size(1200, 800),
        shown: true,
        replies: [
          const QuickReply(id: 'a', text: 'First'),
          const QuickReply(id: 'b', text: 'Second'),
        ],
      );
      // With the focus elsewhere, the arrows still work on a desktop.
      await plus(tester);
      expect(find.text('Image'), findsOneWidget);
      expect(
        tester.getSize(find.byKey(_panel)).width,
        ComposerExtrasPanel.maxWidth,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(live.draft.text, 'Second');
      expect(find.byKey(_panel), findsNothing);

      // From the field too, where Enter alone never sends under the panel.
      await tester.showKeyboard(find.byKey(_field));
      await plus(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(outbox.calls, isEmpty);
      expect(find.byKey(_panel), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(_panel), findsNothing);

      await plus(tester);
      expect(find.byKey(const ValueKey('quick-reply-edit')), findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(row('a')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('quick-reply-edit')));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('quick-reply-text')))
            .controller!
            .text,
        'First',
      );
      expect(live.draft.text, 'Second');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'Enter under an open panel never presses Send, and the keys work in the '
    'search',
    (tester) async {
      await open(
        tester,
        size: const Size(1200, 800),
        shown: true,
        replies: [
          for (var i = 1; i <= 9; i++) QuickReply(id: '$i', text: 'Reply $i'),
        ],
      );
      await tester.enterText(find.byKey(_field), 'A draft');
      await tester.pump();
      final send = find.byKey(const ValueKey('live-composer-send'));
      Focus.of(
        tester.element(
          find.descendant(of: send, matching: find.byType(Icon)).first,
        ),
      ).requestFocus();
      await tester.pump();
      await plus(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(outbox.calls, isEmpty);
      expect(find.byKey(_panel), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('quick-replies-search')),
        'reply',
      );
      await tester.pump();
      // Past the nine replies and New reply, the attachments follow; up from
      // the first goes round to the switch of the list.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(live.draft.text, contains('Reply 2'));
      expect(outbox.calls, isEmpty);
      await plus(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(store.listShown, isFalse);
      expect(find.byKey(_panel), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('on a short screen with the keyboard open everything is still '
      'in reach', (tester) async {
    await open(
      tester,
      size: const Size(844, 390),
      shown: true,
      replies: [
        for (var i = 1; i <= 12; i++) QuickReply(id: '$i', text: 'Reply $i'),
      ],
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 220);
    await tester.showKeyboard(find.byKey(_field));
    await tester.pumpAndSettle();
    await plus(tester);
    expect(tester.takeException(), isNull);
    final panel = tester.getRect(find.byKey(_panel));
    expect(panel.height, greaterThan(120));
    expect(panel.bottom, lessThanOrEqualTo(390 - 220));
    // It covers the composer but not the +, which still closes it.
    expect(panel.overlaps(tester.getRect(find.byKey(_plus))), isFalse);
    await plus(tester);
    expect(find.byKey(_panel), findsNothing);
    await plus(tester);
    await tester.scrollUntilVisible(
      row('12'),
      40,
      // The attachments' list, then the replies'.
      scrollable: find
          .descendant(of: find.byKey(_panel), matching: find.byType(Scrollable))
          .at(1),
    );
    await tester.ensureVisible(row('12'));
    await tester.pumpAndSettle();
    await tester.tap(row('12'));
    await tester.pumpAndSettle();
    expect(live.draft.text, 'Reply 12');
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('the search keeps its text and keyboard as the room shrinks', (
    tester,
  ) async {
    await open(
      tester,
      size: const Size(360, 480),
      shown: true,
      replies: [
        for (var i = 1; i <= 12; i++) QuickReply(id: '$i', text: 'Reply $i'),
      ],
    );
    await plus(tester);
    final search = find.byKey(const ValueKey('quick-replies-search'));
    await tester.tap(search);
    await tester.pumpAndSettle();
    final tall = tester.getSize(find.byKey(_panel)).height;
    tester.view.viewInsets = const FakeViewPadding(bottom: 220);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(_panel)).height, lessThan(tall));
    expect(tester.testTextInput.isVisible, isTrue);
    tester.testTextInput.enterText('12');
    await tester.pumpAndSettle();
    expect(row('12'), findsOneWidget);
    expect(row('1'), findsNothing);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).controller!.text, '12');
    expect(tester.testTextInput.isVisible, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a button high on a short screen keeps its panel in view', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 300);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 90);
    addTearDown(tester.view.reset);
    final attachments = ComposerAttachmentsController();
    addTearDown(attachments.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        home: Scaffold(
          body: Align(
            alignment: const Alignment(-1, -0.5),
            child: ComposerAttachButton(attachments: attachments),
          ),
        ),
      ),
    );
    await plus(tester);
    final panel = tester.getRect(find.byKey(_panel));
    expect(panel.top, greaterThanOrEqualTo(0));
    expect(panel.bottom, lessThanOrEqualTo(300 - 90));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a phone composer stays open while its replies are searched', (
    tester,
  ) async {
    await open(
      tester,
      shown: true,
      replies: [
        for (var i = 1; i <= 9; i++) QuickReply(id: '$i', text: 'Reply $i'),
      ],
    );
    await tester.showKeyboard(find.byKey(_field));
    await tester.pumpAndSettle();
    final at = tester.getRect(find.byKey(_plus));
    await plus(tester);
    await tester.tap(find.byKey(const ValueKey('quick-replies-search')));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(_plus)), at);
    await tester.tap(row('2'));
    await tester.pumpAndSettle();
    expect(live.draft.text, 'Reply 2');
    expect(tester.testTextInput.isVisible, isTrue);
    expect(tester.getRect(find.byKey(_plus)), at);
  });

  testWidgets('a reply that is only ! is a text, not the shell', (
    tester,
  ) async {
    await open(
      tester,
      shown: true,
      replies: [const QuickReply(id: 'a', text: '!', sendsItself: true)],
    );
    final shell = _Shell();
    handle
      ..shellRun = shell
      ..emit(handle.current);
    await tester.pumpAndSettle();
    await plus(tester);
    await tester.tap(row('a'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('live-composer-shell')), findsNothing);
    expect(outbox.drafts.single.text, '!');

    // In the shell a reply is only added, and its mark says so.
    await tester.enterText(find.byKey(_field), '!');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('live-composer-shell')), findsOneWidget);
    await plus(tester);
    expect(find.byTooltip('Only inserts the text here'), findsOneWidget);
    await tester.tap(row('a'));
    await tester.pumpAndSettle();
    expect(live.draft.text, '!');
    expect(shell.commands, isEmpty);
    expect(outbox.drafts, hasLength(1));
  });

  testWidgets('a tap elsewhere and typing close the panel', (tester) async {
    await open(tester);
    await plus(tester);
    await tester.tapAt(const Offset(200, 40));
    await tester.pumpAndSettle();
    expect(find.byKey(_panel), findsNothing);
    await tester.showKeyboard(find.byKey(_field));
    await plus(tester);
    tester.testTextInput.enterText('h');
    await tester.pumpAndSettle();
    expect(find.byKey(_panel), findsNothing);
  });

  testWidgets('the search comes with the ninth reply', (tester) async {
    List<QuickReply> many(int count) => [
      for (var i = 1; i <= count; i++) QuickReply(id: '$i', text: 'Reply $i'),
    ];
    const search = ValueKey('quick-replies-search');
    await open(tester, shown: true, replies: many(8));
    await plus(tester);
    expect(find.byKey(search), findsNothing);
    await store.save(
      const QuickReply(id: '9', text: 'Ship it', name: 'Release'),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(search), findsOneWidget);
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.enterText(find.byKey(search), 'SHIP');
    await tester.pumpAndSettle();
    expect(row('9'), findsOneWidget);
    expect(row('1'), findsNothing);
    await tester.enterText(find.byKey(search), 'nothing');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('quick-replies-note')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-replies-new')), findsOneWidget);
    // Shown again, the list is whole, like its empty search.
    await tester.tap(find.byKey(_toggle));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_toggle));
    await tester.pumpAndSettle();
    expect(row('1'), findsOneWidget);
  });

  testWidgets('a reply is written, changed, deleted and brought back', (
    tester,
  ) async {
    await open(tester, shown: true);
    await plus(tester);
    expect(find.text('No quick replies yet'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('quick-replies-new')));
    await tester.pumpAndSettle();
    const save = ValueKey('quick-reply-save');
    expect(tester.widget<FilledButton>(find.byKey(save)).onPressed, isNull);
    expect(find.byKey(const ValueKey('quick-reply-delete')), findsNothing);
    // This harness cannot switch.
    expect(find.byKey(const ValueKey('quick-reply-advanced')), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('quick-reply-text')),
      'Run the tests',
    );
    await tester.pump();
    await tester.tap(find.byKey(save));
    await tester.pumpAndSettle();
    final made = store.visibleIn((server: _server, directory: _directory));
    expect(made.single.text, 'Run the tests');
    expect(made.single.project, (server: _server, directory: _directory));
    expect(made.single.sendsItself, isFalse);

    await plus(tester);
    await tester.longPress(row(made.single.id));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('quick-reply-name')),
      'Tests',
    );
    await tester.tap(find.text('Any project'));
    await tester.pump();
    backend.failWrite = QuickReplyStore.key;
    await tester.tap(find.byKey(save));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('quick-reply-error')), findsOneWidget);
    backend.failWrite = null;
    await tester.tap(find.byKey(save));
    await tester.pumpAndSettle();
    expect(store.visibleIn(null).single.label, 'Tests');

    await plus(tester);
    await tester.longPress(row(made.single.id));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('quick-reply-delete')));
    await tester.pumpAndSettle();
    expect(store.visibleIn(null), isEmpty);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(store.visibleIn(null).single.label, 'Tests');
  });

  testWidgets('a reply that sends itself goes through the composer', (
    tester,
  ) async {
    await open(
      tester,
      shown: true,
      replies: [const QuickReply(id: 'a', text: ' now', sendsItself: true)],
    );
    await tester.enterText(find.byKey(_field), 'Run the tests');
    await plus(tester);
    await tester.tap(row('a'));
    await tester.pumpAndSettle();
    expect(outbox.drafts.single.text, 'Run the tests now');
    expect(live.draft.text, isEmpty);
  });

  testWidgets('a reply in place of a dictated draft is not dictated (#659)', (
    tester,
  ) async {
    await open(
      tester,
      replies: [
        const QuickReply(
          id: 'a',
          text: 'Go on',
          insert: QuickReplyInsert.replace,
        ),
      ],
    );
    live.draft
      ..dictated = true
      ..text = 'A long draft';
    await plus(tester);
    await tester.tap(find.byKey(_toggle));
    await tester.pumpAndSettle();
    await tester.tap(row('a'));
    await tester.pumpAndSettle();
    expect(live.draft.text, 'Go on');
    expect(live.draft.dictated, isFalse);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(live.draft.text, 'A long draft');
    expect(live.draft.dictated, isTrue);
  });

  testWidgets('what a reply replaced can be brought back', (tester) async {
    await open(
      tester,
      shown: true,
      replies: [
        const QuickReply(
          id: 'a',
          text: 'Go on',
          insert: QuickReplyInsert.replace,
        ),
        const QuickReply(
          id: 'b',
          text: 'Send',
          insert: QuickReplyInsert.replace,
          sendsItself: true,
        ),
      ],
    );
    for (final id in ['a', 'b']) {
      await tester.enterText(find.byKey(_field), 'A long draft');
      await plus(tester);
      await tester.tap(row(id));
      await tester.pumpAndSettle();
      expect(live.draft.text, id == 'a' ? 'Go on' : isEmpty);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(live.draft.text, 'A long draft');
    }
    expect(outbox.drafts.single.text, 'Send');
  });

  final offered = SessionSelectionState(
    selection: const Selection(
      agentId: 'build',
      modelProviderId: 'p',
      modelId: 'one',
    ),
    agents: [_agent('build'), _agent('plan')],
    models: [
      for (final id in ['one', 'two', 'three'])
        ModelEntry(id: id, providerId: 'p', label: 'Model $id'),
    ],
  );
  SessionSelectionState after(String change, SessionSelectionState now) {
    final selection = now.selection!;
    return SessionSelectionState(
      agents: now.agents,
      models: now.models,
      selection: change.startsWith('agent:')
          ? Selection(
              agentId: change.substring(6),
              modelProviderId: selection.modelProviderId,
              modelId: selection.modelId,
            )
          : change.startsWith('model:')
          ? Selection(
              agentId: selection.agentId,
              modelProviderId: 'p',
              modelId: change.split('/').last,
            )
          : selection,
    );
  }

  // The agent last ran another model here, which a plain switch restores.
  final memory = <String, Object?>{
    'favorites': <String, Object?>{},
    'recents': <Object?>[],
    'history': <Object?>[],
    'agentModels': [
      [_server, _directory, 'plan', 'p/three', null],
    ],
  };

  testWidgets('the model a reply names wins over the one its agent last '
      'used, and stays', (tester) async {
    await open(
      tester,
      shown: true,
      selection: offered,
      models: memory,
      replies: [
        const QuickReply(
          id: 'named',
          text: 'Plan it',
          sendsItself: true,
          selection: QuickReplySelection(
            agentId: 'plan',
            providerId: 'p',
            modelId: 'two',
          ),
        ),
      ],
    );
    handle.selectionAction = (change) async =>
        after(change, handle.selectionState);
    await plus(tester);
    await tester.tap(row('named'));
    await tester.pumpAndSettle();
    expect(handle.selectionCalls, ['agent:plan', 'model:p/two']);
    expect(outbox.drafts.single.text, 'Plan it');
    expect(live.selectionState.selection!.modelId, 'two');
  });

  testWidgets('an agent alone brings its last model before the send', (
    tester,
  ) async {
    await open(
      tester,
      shown: true,
      selection: offered,
      models: memory,
      replies: [
        const QuickReply(
          id: 'agent',
          text: 'Plan it',
          sendsItself: true,
          selection: QuickReplySelection(agentId: 'plan'),
        ),
      ],
    );
    handle.selectionAction = (change) async {
      expect(outbox.drafts, isEmpty);
      return after(change, handle.selectionState);
    };
    await plus(tester);
    await tester.tap(row('agent'));
    await tester.pumpAndSettle();
    expect(handle.selectionCalls, ['agent:plan', 'model:p/three']);
    expect(outbox.drafts, hasLength(1));
  });

  testWidgets('a page opened and closed during the switch leaves the send to '
      'the user', (tester) async {
    await open(
      tester,
      shown: true,
      selection: offered,
      replies: [
        const QuickReply(
          id: 'a',
          text: 'Plan it',
          sendsItself: true,
          selection: QuickReplySelection(agentId: 'plan'),
        ),
      ],
    );
    final answer = Completer<void>();
    handle.selectionAction = (change) async {
      await answer.future;
      return after(change, handle.selectionState);
    };
    await plus(tester);
    await tester.tap(row('a'));
    await tester.pumpAndSettle();
    final context = tester.element(find.byKey(_field));
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(title: Text('Elsewhere')),
      ),
    );
    await tester.pumpAndSettle();
    Navigator.of(context, rootNavigator: true).pop();
    await tester.pumpAndSettle();
    answer.complete();
    await tester.pumpAndSettle();
    expect(outbox.drafts, isEmpty);
    expect(live.draft.text, 'Plan it');
    expect(find.textContaining('cannot be sent right now'), findsOneWidget);
  });

  testWidgets(
    'keys on another reply do not lose what the one in hand replaced',
    (tester) async {
      await open(
        tester,
        size: const Size(1200, 800),
        shown: true,
        selection: offered,
        replies: [
          const QuickReply(
            id: 'a',
            text: 'Plan it',
            insert: QuickReplyInsert.replace,
            selection: QuickReplySelection(agentId: 'plan'),
          ),
          const QuickReply(id: 'b', text: 'Other'),
        ],
      );
      final answer = Completer<void>();
      handle.selectionAction = (change) async {
        await answer.future;
        return after(change, handle.selectionState);
      };
      await tester.enterText(find.byKey(_field), 'A long draft');
      await plus(tester);
      await tester.tap(row('a'));
      await tester.pumpAndSettle();
      await plus(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(live.draft.text, 'Plan it');
      answer.complete();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(live.draft.text, 'A long draft');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('a refused switch keeps the text and says so', (tester) async {
    await open(
      tester,
      shown: true,
      selection: offered,
      replies: [
        const QuickReply(
          id: 'a',
          text: 'Plan it',
          sendsItself: true,
          selection: QuickReplySelection(agentId: 'plan'),
        ),
      ],
    );
    handle.selectionAction = (_) async => SessionSelectionState(
      agents: offered.agents,
      models: offered.models,
      selection: offered.selection,
      notice: SessionSelectionNotice.refused,
    );
    await plus(tester);
    await tester.tap(row('a'));
    await tester.pumpAndSettle();
    expect(outbox.drafts, isEmpty);
    expect(live.draft.text, 'Plan it');
    expect(find.textContaining('was not switched'), findsOneWidget);
  });

  testWidgets('a model this server lacks must be chosen, once', (tester) async {
    await open(
      tester,
      shown: true,
      selection: offered,
      replies: [
        const QuickReply(
          id: 'a',
          text: 'Go',
          selection: QuickReplySelection(providerId: 'q', modelId: 'gone'),
        ),
      ],
    );
    handle.selectionAction = (change) async =>
        after(change, handle.selectionState);
    await plus(tester);
    await tester.tap(row('a'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('quick-reply-chooser')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-reply-agent')), findsNothing);
    expect(live.draft.text, isEmpty);
    const use = ValueKey('quick-reply-use');
    expect(tester.widget<FilledButton>(find.byKey(use)).onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('quick-reply-model')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Model two · p'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(use));
    await tester.pumpAndSettle();
    expect(live.draft.text, 'Go');
    expect(handle.selectionCalls, contains('model:p/two'));
    expect(store.byId('a')!.selection!.modelId, 'gone');
    expect(store.byId('a')!.substitutes[_server]!.modelId, 'two');

    live.draft.clear();
    await plus(tester);
    await tester.tap(row('a'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('quick-reply-chooser')), findsNothing);
    expect(live.draft.text, 'Go');
  });

  testWidgets('a sub-conversation only inserts a reply that switches', (
    tester,
  ) async {
    await open(
      tester,
      shown: true,
      selection: offered,
      parent: 'top',
      replies: [
        const QuickReply(
          id: 'a',
          text: 'Plan it',
          sendsItself: true,
          selection: QuickReplySelection(agentId: 'plan'),
        ),
      ],
    );
    await plus(tester);
    // Both its marks are dimmed.
    expect(find.byTooltip('Only inserts the text here'), findsNWidgets(2));
    expect(find.byTooltip('Send automatically'), findsNothing);
    await tester.tap(row('a'));
    await tester.pumpAndSettle();
    expect(live.draft.text, 'Plan it');
    expect(outbox.drafts, isEmpty);
    expect(handle.selectionCalls, isNot(contains('agent:plan')));
  });

  testWidgets('the advanced choices are saved with the reply', (tester) async {
    await open(tester, shown: true, selection: offered);
    await plus(tester);
    await tester.tap(find.byKey(const ValueKey('quick-replies-new')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('quick-reply-text')),
      'Plan it',
    );
    await tester.tap(find.byKey(const ValueKey('quick-reply-advanced')));
    await tester.pumpAndSettle();
    expect(find.text('Keep current'), findsNWidgets(2));
    expect(find.byKey(const ValueKey('quick-reply-variant')), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('quick-reply-agent')));
    await tester.tap(find.byKey(const ValueKey('quick-reply-agent')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('plan').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('quick-reply-save')));
    await tester.pumpAndSettle();
    final saved = store.visibleIn((
      server: _server,
      directory: _directory,
    )).single;
    expect(saved.selection, const QuickReplySelection(agentId: 'plan'));
  });

  testWidgets('the editor reads the choices again, but gives up no change that '
      'the server took', (tester) async {
    for (final (phase, awaitingReport, calls) in [
      (SessionSelectionPhase.idle, false, ['refresh']),
      (SessionSelectionPhase.unconfirmed, false, ['refresh']),
      (SessionSelectionPhase.unconfirmed, true, isEmpty),
    ]) {
      await open(
        tester,
        shown: true,
        selection: SessionSelectionState(
          models: offered.models,
          agents: offered.agents,
          phase: phase,
          awaitingReport: awaitingReport,
        ),
      );
      await plus(tester);
      await tester.tap(find.byKey(const ValueKey('quick-replies-new')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('quick-reply-text')), findsOneWidget);
      expect(handle.selectionCalls, calls);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('on a phone the editor keeps its buttons at the bottom', (
    tester,
  ) async {
    await open(
      tester,
      shown: true,
      selection: offered,
      replies: [const QuickReply(id: 'a', text: 'Go on')],
    );
    await plus(tester);
    await tester.longPress(row('a'));
    await tester.pumpAndSettle();
    List<Rect> buttons() => [
      for (final name in ['delete', 'cancel', 'save'])
        tester.getRect(find.byKey(ValueKey('quick-reply-$name'))),
    ];
    final at = buttons();
    expect(at.last.bottom, greaterThan(844 - 40));
    await tester.tap(find.byKey(const ValueKey('quick-reply-advanced')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('quick-reply-agent')), findsOneWidget);
    expect(buttons(), at);
    // An open keyboard takes them up with it.
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(buttons().last.bottom, closeTo(at.last.bottom - 300, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a record that cannot be read says so and takes no reply', (
    tester,
  ) async {
    await open(tester, shown: true);
    backend.values[QuickReplyStore.key] = 'broken';
    await store.save(const QuickReply(id: 'a', text: 'a'));
    await plus(tester);
    expect(find.textContaining('could not be read'), findsOneWidget);
    expect(
      tester
          .widget<InkWell>(find.byKey(const ValueKey('quick-replies-new')))
          .onTap,
      isNull,
    );
  });

  for (final (locale, size, scale) in [
    for (final locale in V2Localizations.supportedLocales)
      (locale, const Size(320, 640), 1.0),
    (const Locale('de'), const Size(360, 640), 2.0),
    (const Locale('ar'), const Size(844, 390), 1.3),
    (const Locale('pt'), const Size(1200, 800), 2.0),
  ]) {
    testWidgets('panel and editor fit ${locale.languageCode} at '
        '${size.width} × ${size.height}, $scale×', (tester) async {
      await open(
        tester,
        size: size,
        locale: locale,
        scale: scale,
        selection: offered,
        replies: [
          const QuickReply(
            id: 'a',
            text: 'A reply long enough to never fit the width of a phone',
            sendsItself: true,
            selection: QuickReplySelection(providerId: 'p', modelId: 'two'),
          ),
        ],
      );
      await plus(tester);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(_toggle));
      await tester.pumpAndSettle();
      final panel = tester.getRect(find.byKey(_panel));
      expect((Offset.zero & size).expandToInclude(panel), Offset.zero & size);
      await tester.longPress(row('a'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('quick-reply-save')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
