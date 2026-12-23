import 'package:codewalk/features/sessions/session_composer.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/dictation_mark.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_terminal.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'composer_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';

// #676: the prompts sent before, in the + panel.

final _field = find.byKey(const ValueKey('live-composer-input'));
final _plus = find.byKey(const ValueKey('composer-attach'));
final _tile = find.byKey(const ValueKey('composer-earlier-prompts'));
final _search = find.byKey(const ValueKey('searchable_picker_search'));
final _confirm = find.byKey(const ValueKey('turn-replace-draft-confirm'));
final _cancel = find.byKey(const ValueKey('turn-replace-draft-cancel'));
Finder _option(int index) =>
    find.byKey(ValueKey(('searchable_picker_option', index)));

const _long =
    'Read this log and tell me what happened to the build:\n'
    'a line that says nothing of any use to anyone who reads it\n'
    'first line\nsecond line\nthird line\nfourth line\nfifth line\n'
    'sixth line\nseventh line\neighth line\nthe linker needle failed here';

final class _Shell implements SessionShellRunPort {
  @override
  bool get canRun => true;
  @override
  Future<SessionShellRunOutcome> run(String command) async =>
      SessionShellRunOutcome.accepted;
}

void main() {
  late SessionLiveController live;
  late LiveHandle handle;
  late FakeOutbox outbox;

  List<TimelineItem> items(SessionRef ref) => [
    for (final (i, text) in [
      'fix the login',
      'run the tests',
      _long,
      markDictated('run the tests').text,
      '   ',
    ].indexed)
      UserInput(
        meta: liveMeta(ref, 'u$i'),
        text: text,
        delivery: const OpenValue.known(DeliveryState.delivered),
      ),
    UserInput(
      meta: liveMeta(ref, 'goal'),
      text: 'keep going until done',
      delivery: const OpenValue.known(DeliveryState.delivered),
      automatic: true,
    ),
    AssistantText(meta: liveMeta(ref, 'a'), text: 'done', complete: true),
  ];

  Future<void> open(
    WidgetTester tester, {
    List<TimelineItem> Function(SessionRef ref)? from,
    bool hasMore = false,
    Size size = const Size(390, 844),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final rig = CatalogRig();
    addTearDown(rig.dispose);
    await rig.save('a');
    await rig.sessions.initialize();
    final directory = LiveDirectory();
    outbox = FakeOutbox();
    live = SessionLiveController(
      hosts: rig.hosts,
      profile: profile('a'),
      summary: CatalogSource(profile('a')).row('earlier'),
      directory: directory,
    );
    addTearDown(live.dispose);
    final opening = live.start();
    handle = directory.grant(live.session, outbox: outbox);
    await opening;
    handle.emit(
      SessionLiveView(
        session: live.session,
        phase: SessionLivePhase.live,
        lastSyncedAt: DateTime.utc(2026, 12, 15),
        state: liveState(
          live.session,
          items: (from ?? items)(live.session),
          hasMore: hasMore,
          cursor: hasMore ? 'next' : null,
          execution: const ExecutionState(
            kind: OpenValue.known(ExecutionKind.idle),
          ),
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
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
    );
    await tester.pumpAndSettle();
  }

  Future<void> list(WidgetTester tester) async {
    await tester.tap(_plus);
    await tester.pumpAndSettle();
    await tester.tap(_tile);
    await tester.pumpAndSettle();
  }

  Future<void> pick(WidgetTester tester, int index) async {
    await list(tester);
    await tester.tap(_option(index));
    await tester.pumpAndSettle();
  }

  for (final (platform, size) in [
    (TargetPlatform.android, const Size(390, 844)),
    (TargetPlatform.linux, const Size(1200, 800)),
  ]) {
    testWidgets(
      'the list has each prompt once, newest first: ${platform.name}',
      (tester) async {
        await open(tester, size: size);
        await list(tester);
        expect(find.byKey(const ValueKey('composer-extras')), findsNothing);
        expect(find.text('Earlier prompts'), findsOneWidget);
        // Not twice, not the automatic one nor the blank one.
        expect(find.byType(ListTile), findsNWidgets(3));
        expect(
          find.descendant(of: _option(0), matching: find.text('run the tests')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: _option(2), matching: find.text('fix the login')),
          findsOneWidget,
        );
        // A phone keeps its keyboard for who wants to search.
        expect(
          tester.widget<TextField>(_search).autofocus,
          platform == TargetPlatform.linux,
        );
        // It searches the whole text and shows where it matched.
        expect(find.textContaining('needle'), findsNothing);
        await tester.enterText(_search, 'LINKER needle');
        await tester.pumpAndSettle();
        expect(find.byType(ListTile), findsOneWidget);
        expect(find.textContaining('the linker needle failed'), findsOneWidget);
        await tester.tap(find.byType(ListTile));
        await tester.pumpAndSettle();
        expect(live.draft.text, _long);
        expect(live.draft.selection.baseOffset, _long.length);
        expect(outbox.calls, isEmpty);
        expect(find.byType(SnackBar), findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets('a dictated prompt comes back dictated', (tester) async {
    await open(tester);
    await pick(tester, 0);
    expect(live.draft.text, 'run the tests');
    expect(live.draft.dictated, isTrue);
    await tester.enterText(_field, '');
    await pick(tester, 2);
    expect(live.draft.dictated, isFalse);
  });

  testWidgets('a draft is replaced only once confirmed, and comes back', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(_field, 'my draft');
    await pick(tester, 2);
    expect(find.text('Replace draft?'), findsOneWidget);
    await tester.tap(_cancel);
    await tester.pumpAndSettle();
    expect(live.draft.text, 'my draft');
    await pick(tester, 2);
    await tester.tap(_confirm);
    await tester.pumpAndSettle();
    expect(live.draft.text, 'fix the login');
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(live.draft.text, 'my draft');
    // Once edited, the field is the user's again.
    await pick(tester, 2);
    await tester.tap(_confirm);
    await tester.pumpAndSettle();
    await tester.enterText(_field, 'fix the login now');
    await tester.pump();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(live.draft.text, 'fix the login now');
    // The very same text has nothing to replace.
    await tester.enterText(_field, 'fix the login');
    await pick(tester, 2);
    expect(find.text('Replace draft?'), findsNothing);
  });

  testWidgets('a pick over a recalled prompt asks about the draft under it', (
    tester,
  ) async {
    await open(tester, size: const Size(1200, 800));
    await tester.enterText(_field, 'my draft');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(live.draft.text, 'run the tests');
    await pick(tester, 2);
    expect(live.draft.text, 'my draft');
    expect(live.recall.browsing, isFalse);
    await tester.tap(_confirm);
    await tester.pumpAndSettle();
    expect(live.draft.text, 'fix the login');
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(live.draft.text, 'my draft');
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('says when the conversation has more than is loaded', (
    tester,
  ) async {
    const note = 'Only the messages loaded in this conversation are listed.';
    await open(tester);
    await list(tester);
    expect(find.text(note), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await open(tester, hasMore: true);
    await list(tester);
    await tester.enterText(_search, 'nothing like it');
    await tester.pumpAndSettle();
    expect(find.text('No matches found'), findsOneWidget);
    expect(find.text(note), findsOneWidget);
  });

  testWidgets('is absent with no prompt and in shell mode', (tester) async {
    await open(tester, from: (_) => const []);
    await tester.tap(_plus);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('composer-extras')), findsOneWidget);
    expect(_tile, findsNothing);
    await tester.tap(_plus);
    await tester.pumpAndSettle();
    await open(tester);
    await tester.tap(_plus);
    await tester.pumpAndSettle();
    expect(_tile, findsOneWidget);
    await tester.tap(_plus);
    await tester.pumpAndSettle();
    handle
      ..shellRun = _Shell()
      ..emit(handle.current);
    await tester.pumpAndSettle();
    await tester.enterText(_field, '!');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('live-composer-shell')), findsOneWidget);
    await tester.tap(_plus);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('composer-extras')), findsOneWidget);
    expect(_tile, findsNothing);
  });
}
