import 'package:codewalk/features/sessions/session_state_icon.dart';
import 'package:codewalk/features/sessions/session_tab_chip.dart';
import 'package:codewalk/features/sessions/session_tabs_controller.dart';
import 'package:codewalk/features/sessions/sessions_controller.dart';
import 'package:codewalk/platform/sessions/session_draft_store.dart';
import 'package:codewalk/platform/sessions/session_tabs_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_activity.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../storage/storage_fakes.dart';
import 'fakes.dart';

/// The mark of an unsent draft (#684) on one row and its tab.
void main() {
  late CatalogRig rig;
  late FakeActionSource actions;
  late SessionTabsController tabs;
  late SessionDraftStore drafts;
  late SessionSummary row;

  /// Lists `one`, in [execution] and with [activity], and keeps [draft] for
  /// the session of [draftOf].
  Future<void> open(
    WidgetTester tester, {
    bool unread = false,
    ExecutionState? execution,
    SessionActivity Function(SessionRef ref)? activity,
    SessionRef Function(SessionRef ref)? draftOf,
  }) async {
    actions = FakeActionSource();
    rig = CatalogRig(withFeed: false, actions: actions);
    addTearDown(rig.dispose);
    await rig.save('a');
    await rig.sessions.initialize();
    final read = rig.sessions.selectProfile('profile_a');
    final source = rig.sources.single;
    row = SessionSummary(
      info: source.row('one', directory: '/work/a').info,
      execution: execution,
    );
    final ref = row.info.ref;
    if (unread) actions.viewStates[ref.storageKey] = SessionViewState.unread;
    source.activityAnswer =
        activity?.call(ref) ?? const SessionActivity(running: {}, waiting: {});
    source.respond([row]);
    await read;
    final metadata = V2MetadataStore(backend: FakeMetadataBackend());
    tabs = SessionTabsController(
      store: SessionTabsStore(store: metadata),
      catalog: rig.sessions,
    );
    addTearDown(tabs.dispose);
    drafts = SessionDraftStore(
      payloads: PreferencesPayloadStore(metadata),
      index: metadata,
    );
    final drafted = draftOf?.call(ref) ?? ref;
    await drafts.read(drafted);
    drafts.save(drafted, 'half a thought');
    await drafts.flush();
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> show(
    WidgetTester tester, {
    bool onScreen = false,
    TextDirection direction = TextDirection.ltr,
  }) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SessionsController?>.value(
            value: rig.sessions,
          ),
          ListenableProvider<SessionDraftStore?>.value(value: drafts),
        ],
        child: MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Directionality(
            textDirection: direction,
            child: Scaffold(
              body: Builder(
                builder: (context) {
                  final marks = sessionRowMarks(
                    context,
                    rig.sessions,
                    row,
                    onScreen: onScreen,
                  );
                  return Row(
                    children: [
                      if (marks.isNotEmpty)
                        SessionStateIcon(row: row, marks: marks),
                      SessionTabGlyph(
                        tab: SessionTab(
                          ref: row.info.ref,
                          project: row.info.project,
                          title: 'one',
                          lastOpenedAtMs: 1,
                        ),
                        tabs: tabs,
                        onScreen: onScreen,
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Finder mark(String id) =>
      find.byKey(ValueKey('session-$id-${row.info.ref.storageKey}'));
  Finder pencil() =>
      find.byKey(ValueKey('session-tab-draft-${row.info.ref.storageKey}'));

  for (final direction in TextDirection.values) {
    testWidgets('alone, it is the mark of the row and the tab, $direction', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await open(tester);
      await show(tester, direction: direction);
      expect(mark('draft'), findsOneWidget);
      expect(pencil(), findsOneWidget);
      final tab = tester.getRect(find.byType(SessionTabGlyph));
      expect(
        tester.getCenter(pencil()).dx > tab.center.dx,
        direction == TextDirection.ltr,
      );
      final l10n = V2Localizations.of(tester.element(mark('draft')));
      expect(find.bySemanticsLabel(l10n.sessionsDraftMark), findsNWidgets(2));

      // Emptied: both leave by themselves.
      drafts.save(row.info.ref, '');
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();
      expect(mark('draft'), findsNothing);
      expect(pencil(), findsNothing);
      semantics.dispose();
    });
  }

  testWidgets('the conversation on screen shows none', (tester) async {
    await open(tester);
    await show(tester, onScreen: true);
    expect(mark('draft'), findsNothing);
    expect(pencil(), findsNothing);
  });

  testWidgets('the same id on another server marks nothing here', (
    tester,
  ) async {
    await open(
      tester,
      draftOf: (ref) => SessionRef(
        const HostId('profile_b'),
        const HarnessInstanceId('profile_b'),
        ref.nativeId,
      ),
    );
    await show(tester);
    expect(mark('draft'), findsNothing);
    expect(pencil(), findsNothing);
  });

  for (final (id, unread, activity) in [
    (
      'needs-you',
      false,
      (SessionRef ref) => SessionActivity(running: const {}, waiting: {ref}),
    ),
    (
      'running',
      false,
      (SessionRef ref) => SessionActivity(running: {ref}, waiting: const {}),
    ),
    (
      'unread',
      true,
      (SessionRef ref) => const SessionActivity(running: {}, waiting: {}),
    ),
  ]) {
    testWidgets('$id shows before it; a screen reader hears both', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await open(tester, unread: unread, activity: activity);
      await show(tester);
      expect(mark(id), findsOneWidget);
      expect(mark('draft'), findsNothing);
      expect(pencil(), findsNothing);
      final l10n = V2Localizations.of(tester.element(mark(id)));
      final label = switch (id) {
        'needs-you' => l10n.liveNeedsYou,
        'running' => l10n.liveRunning,
        _ => l10n.sessionsActionUnread,
      };
      expect(
        find.bySemanticsLabel('$label, ${l10n.sessionsDraftMark}'),
        findsNWidgets(2),
      );
      semantics.dispose();
    });
  }

  testWidgets('a failed tab shows its failure, not the pencil', (tester) async {
    await open(
      tester,
      execution: const ExecutionState(
        kind: OpenValue.known(ExecutionKind.idle),
        lastOutcome: ExecutionOutcome(
          OpenValue.known(ExecutionOutcomeKind.failed),
        ),
      ),
    );
    await show(tester);
    expect(mark('draft'), findsOneWidget);
    expect(pencil(), findsNothing);
  });
}
