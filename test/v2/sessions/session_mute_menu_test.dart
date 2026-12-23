import 'dart:async';

import 'package:codewalk/app/app_dependencies.dart';
import 'package:codewalk/app/attention_controller.dart';
import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/sessions/session_actions_menu.dart';
import 'package:codewalk/features/sessions/session_mute.dart';
import 'package:codewalk/features/sessions/session_row_menu.dart';
import 'package:codewalk/platform/sessions/session_mute_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/attention/attention.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_activity.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../attention/attention_fakes.dart';
import '../hosts/fakes.dart';
import '../storage/storage_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';

/// The mute entry and its mark (#701) in the app, on the session `ses_one` of
/// a project with one more, `ses_two`.
final class _App {
  _App(this.tester, this.graph, this.rig, this.actions, this.backend);

  final WidgetTester tester;
  final AppDependencies graph;
  final CatalogRig rig;
  final FakeActionSource actions;
  final FakeMetadataBackend backend;

  V2Localizations get l10n => graph.localizations.current;
  CatalogSource get source => rig.sources.single;
  SessionRef ref(String id) => source.row(id).info.ref;
  Finder entry(String id) =>
      find.byKey(ValueKey('session-mute-${ref(id).storageKey}'));
  Finder tab(String id) =>
      find.byKey(ValueKey('session-tab-${ref(id).storageKey}'));

  Finder markIn(Finder surface) => find.descendant(
    of: surface,
    matching: find.descendant(
      of: find.byType(SessionMutedIcon),
      matching: find.byType(Icon),
    ),
  );

  Future<void> settle() async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> openMenu(Finder on) async {
    await tester.tap(on, buttons: kSecondaryButton);
    await settle();
  }

  Future<void> choose(Finder entry) async {
    await tester.tap(entry);
    await settle();
  }
}

Future<_App> _open(
  WidgetTester tester, {
  FakeNoticePort? port,
  Size size = const Size(1280, 900),
  bool tabs = true,
  String shown = 'one',
  String? childOf,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final rig = CatalogRig();
  addTearDown(rig.dispose);
  await rig.save('a');
  final actions = FakeActionSource();
  final backend = FakeMetadataBackend();
  final graph = createAppDependencies(
    initialLink: Uri.parse('/s/profile_a/ses_$shown'),
    metadataStore: V2MetadataStore(backend: backend),
    profileRepository: rig.repository,
    endpointProber: FakeProber(),
    sessionClock: () => tester.binding.clock.now(),
    sessionCatalogFactory: rig.create,
    sessionLiveDirectory: LiveDirectory.new,
    sessionActionFactory: (_, _) => actions,
    attentionNotices: port ?? FakeNoticePort(),
  );
  await graph.preferences.initialize();
  graph.preferences.setShowSessionTabs(tabs);
  await graph.attention!.start();
  await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: graph));
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
  final app = _App(tester, graph, rig, actions, backend);
  await app.settle();
  if (childOf != null) {
    app.source.activityAnswer = SessionActivity(
      parents: {app.ref(shown): app.ref(childOf)},
    );
  }
  app.source.respond([
    app.source.row('one', title: 'One', directory: '/work/a'),
    app.source.row('two', title: 'Two', directory: '/work/a'),
  ]);
  await app.settle();
  for (final (ref, read) in app.source.reads.toList()) {
    if (read.completion.isCompleted) continue;
    read.completion.complete(
      app.source.row(
        ref.nativeId.substring(4),
        title: 'Lone',
        directory: '/work/a',
      ),
    );
  }
  await app.settle();
  return app;
}

void main() {
  testWidgets('a list row is muted and marked, and notifies again after', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final app = await _open(tester);
    final row = find.byKey(
      ValueKey('session-surface-${app.ref('two').storageKey}'),
    );
    expect(app.markIn(row), findsNothing);
    await app.openMenu(row);
    expect(find.text(app.l10n.sessionMuteNotifications), findsOneWidget);
    await app.choose(app.entry('two'));
    expect(app.graph.attention!.isMuted(app.ref('two')), isTrue);
    expect(app.graph.attention!.isMuted(app.ref('one')), isFalse);
    expect(app.markIn(row), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp(app.l10n.sessionMutedMark)),
      findsWidgets,
    );
    await app.openMenu(row);
    expect(find.text(app.l10n.sessionUnmuteNotifications), findsOneWidget);
    await app.choose(app.entry('two'));
    expect(app.graph.attention!.isMuted(app.ref('two')), isFalse);
    expect(app.markIn(row), findsNothing);
    semantics.dispose();
  });

  testWidgets('a tab is muted from its menu, listed or not', (tester) async {
    final app = await _open(tester, shown: 'lone');
    expect(app.graph.sessions!.findSession(app.ref('lone')), isNull);
    final mark = find.byKey(
      ValueKey('session-tab-muted-${app.ref('lone').storageKey}'),
    );
    expect(mark, findsNothing);
    await app.openMenu(app.tab('lone'));
    await app.choose(app.entry('lone'));
    expect(app.graph.attention!.isMuted(app.ref('lone')), isTrue);
    expect(mark, findsWidgets);
    expect(
      tester.getSemantics(app.tab('lone')).label,
      contains(app.l10n.sessionMutedMark),
    );

    app.graph.router.go('/s/profile_a/ses_one');
    await app.settle();
    await app.openMenu(app.tab('one'));
    await app.choose(app.entry('one'));
    expect(app.graph.attention!.isMuted(app.ref('one')), isTrue);
  });

  testWidgets('a sub-agent\'s own tab has no entry', (tester) async {
    // No row tells its parent; the server's activity does.
    final app = await _open(tester, shown: 'lone', childOf: 'one');
    await app.openMenu(app.tab('lone'));
    expect(find.text(app.l10n.sessionTabChangeIconAction), findsOneWidget);
    expect(app.entry('lone'), findsNothing);
  });

  testWidgets('the title has it too', (tester) async {
    final app = await _open(tester, tabs: false);
    final title = find.byType(SessionRowMenu);
    expect(title, findsWidgets);
    final text = find.byKey(const ValueKey('workspace-session-title'));
    await app.openMenu(text);
    await app.choose(app.entry('one'));
    expect(app.graph.attention!.isMuted(app.ref('one')), isTrue);
    expect(find.byType(SessionMutedIcon), findsWidgets);
    await app.openMenu(text);
    expect(find.text(app.l10n.sessionUnmuteNotifications), findsOneWidget);
  });

  testWidgets('a row without any other entry has a menu for it', (
    tester,
  ) async {
    final app = await _open(tester);
    final row = app.source.row('shut', directory: '/work/closed');
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        home: ListenableProvider<AttentionController?>.value(
          value: app.graph.attention,
          child: Scaffold(
            body: SessionRowMenu(
              catalog: app.graph.sessions!,
              contexts: app.graph.projectContexts!,
              row: row,
              commands: false,
              containerKey: const ValueKey('menu'),
              child: const Text('Shut'),
            ),
          ),
        ),
      ),
    );
    await app.openMenu(find.text('Shut'));
    expect(find.byType(PopupMenuItem<SessionRowAction>), findsOneWidget);
    await app.choose(app.entry('shut'));
    expect(find.byType(PopupMenuItem<SessionRowAction>), findsNothing);
  });

  testWidgets('it stays while a command runs and with notifications refused', (
    tester,
  ) async {
    final app = await _open(
      tester,
      port: FakeNoticePort(
        surface: AttentionSurface.browser,
        state: AttentionPermission.denied,
      ),
    );
    final row = find.byKey(
      ValueKey('session-surface-${app.ref('two').storageKey}'),
    );
    app.actions.answerGate = Completer<void>();
    unawaited(
      app.graph.sessions!.rename(
        app.graph.sessions!.findSession(app.ref('two'))!,
        'New',
      ),
    );
    await app.settle();
    expect(app.graph.sessions!.actionPending(app.ref('two')), isTrue);
    final menu = find.descendant(
      of: row,
      matching: find.byType(PopupMenuButton<SessionRowAction>),
    );
    await tester.tap(menu);
    await app.settle();
    await app.choose(app.entry('two'));
    expect(app.graph.attention!.isMuted(app.ref('two')), isTrue);
    app.actions.answerGate!.complete();
    await app.settle();
  });

  testWidgets('where nothing can notify there is no entry and no mark', (
    tester,
  ) async {
    final app = await _open(
      tester,
      port: FakeNoticePort(
        surface: AttentionSurface.phoneBrowser,
        state: AttentionPermission.unavailable,
      ),
    );
    await app.graph.attention!.setMuted(app.ref('two'), muted: true);
    await app.settle();
    final row = find.byKey(
      ValueKey('session-surface-${app.ref('two').storageKey}'),
    );
    expect(app.markIn(row), findsNothing);
    await app.openMenu(row);
    expect(app.entry('two'), findsNothing);
  });

  testWidgets('a choice that is not saved says so and changes nothing', (
    tester,
  ) async {
    final app = await _open(tester);
    app.backend.failWrite = SessionMuteStore.key;
    final row = find.byKey(
      ValueKey('session-surface-${app.ref('two').storageKey}'),
    );
    await app.openMenu(row);
    await app.choose(app.entry('two'));
    expect(find.text(app.l10n.sessionMuteNotSaved), findsOneWidget);
    expect(app.markIn(row), findsNothing);
  });

  testWidgets('a deleted conversation takes its choice along', (tester) async {
    final app = await _open(tester);
    await app.graph.attention!.setMuted(app.ref('two'), muted: true);
    await app.settle();
    final row = find.byKey(
      ValueKey('session-surface-${app.ref('two').storageKey}'),
    );
    await app.openMenu(row);
    await app.choose(find.text(app.l10n.sessionsActionDelete));
    await app.choose(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(app.l10n.sessionsActionDelete),
      ),
    );
    expect(app.actions.calls, contains('delete'));
    expect(app.graph.attention!.isMuted(app.ref('two')), isFalse);
  });
}
