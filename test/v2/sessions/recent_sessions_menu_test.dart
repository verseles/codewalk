import 'package:codewalk/app/app_dependencies.dart';
import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/sessions/project_icon_view.dart';
import 'package:codewalk/features/sessions/session_actions_menu.dart';
import 'package:codewalk/features/sessions/sessions_page.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_activity.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk/shared/theme/app_surface_tokens.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' hide Page;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../hosts/fakes.dart';
import '../storage/storage_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';
import 'workspace_support.dart';

/// The rows of the Recent section and their menu (#666), over one server with
/// two open projects: `/work/alpha`, the shown one, and `/work/beta`.
final class _App {
  _App(this.tester, this.dependencies, this.source, this.actions);

  final WidgetTester tester;
  final AppDependencies dependencies;
  final CatalogSource source;
  final FakeActionSource actions;

  V2Localizations get l10n => dependencies.localizations.current;
  String get path =>
      dependencies.router.routeInformationProvider.value.uri.path;

  SessionRef ref(String id) => source.row(id).info.ref;

  /// The session [id] of [directory], last updated [minutesAgo].
  SessionSummary row(
    String id,
    String directory,
    int minutesAgo, {
    String? title,
  }) => SessionSummary(
    info: source
        .row(id, directory: directory, title: title ?? id.toUpperCase())
        .info,
    updatedAt: tester.binding.clock.now().subtract(
      Duration(minutes: minutesAgo),
    ),
  );

  Finder recent(String id) =>
      find.byKey(ValueKey('recent-${ref(id).storageKey}'));
  Finder recentSurface(String id) =>
      find.byKey(ValueKey('recent-surface-${ref(id).storageKey}'));
  Finder surface(String id) =>
      find.byKey(ValueKey('session-surface-${ref(id).storageKey}'));

  /// A live view keeps frames running, so the frames are counted.
  Future<void> settle() async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  int reads(String directory) => source.queries
      .where((query) => query.project?.canonicalDirectory == directory)
      .length;

  /// Answers the last read of [directory].
  Future<void> answer(String directory, List<SessionSummary> rows) async {
    final last = source.queries.lastIndexWhere(
      (query) => query.project?.canonicalDirectory == directory,
    );
    source.tasks[last].completion.complete(Page(items: rows));
    await settle();
  }

  Future<void> go(String location) async {
    dependencies.router.go(location);
    await settle();
  }

  Future<void> choose(String label) async {
    await tester.tap(find.text(label));
    await settle();
  }

  /// Whether the open menu's entry [label] can be chosen.
  bool enabled(String label) => tester
      .widget<PopupMenuItem<SessionRowAction>>(
        find.ancestor(
          of: find.text(label),
          matching: find.byType(PopupMenuItem<SessionRowAction>),
        ),
      )
      .enabled;

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }
}

/// ONE and THREE of alpha and TWO of beta were updated in the last hour, OLD
/// of alpha was not. The list shows alpha, and both projects were read.
Future<_App> _open(
  WidgetTester tester, {
  Size size = const Size(1280, 900),
  FakeActionSource? actions,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final rig = CatalogRig();
  addTearDown(rig.dispose);
  await rig.save('a');
  final commands = actions ?? FakeActionSource();
  final dependencies = createAppDependencies(
    initialLink: Uri(path: '/sessions'),
    profileRepository: rig.repository,
    endpointProber: FakeProber(),
    sessionClock: () => tester.binding.clock.now(),
    sessionCatalogFactory: rig.create,
    sessionLiveDirectory: LiveDirectory.new,
    sessionActionFactory: (_, _) => commands,
    metadataStore: V2MetadataStore(backend: FakeMetadataBackend()),
  );
  await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
  await showSessionList(tester);
  final app = _App(tester, dependencies, rig.sources.single, commands);
  app.source.respond([
    app.row('one', '/work/alpha', 5),
    app.row('two', '/work/beta', 10),
    app.row('three', '/work/alpha', 20),
    app.row('old', '/work/alpha', 600),
  ]);
  await app.settle();
  final contexts = dependencies.projectContexts!;
  expect(await contexts.openContext('/work/beta'), isTrue);
  expect(await contexts.activate('/work/alpha'), isTrue);
  // The feed's catch-up read and the other project's pass end here.
  await tester.pump(const Duration(seconds: 12));
  await app.settle();
  return app;
}

void main() {
  for (final (size, height) in const [
    (Size(390, 900), 48.0),
    (Size(1280, 900), 40.0),
  ]) {
    testWidgets('a Recent row fills the list at $height dp, ${size.width}', (
      tester,
    ) async {
      final app = await _open(tester, size: size);
      final row = tester.getRect(app.recentSurface('two'));
      expect(row.height, height);
      final listed = tester.getRect(app.surface('one'));
      expect((row.left, row.right), (listed.left, listed.right));
      expect(
        tester
            .getCenter(
              find.descendant(
                of: app.recent('two'),
                matching: find.text('TWO'),
              ),
            )
            .dy,
        closeTo(row.center.dy, 0.5),
      );
      expect(tester.takeException(), isNull);
      await app.close();
    });
  }

  testWidgets('the open session is filled in Recent and in its project', (
    tester,
  ) async {
    final app = await _open(tester);
    expect(app.recent('old'), findsNothing, reason: 'its hour ended');
    await app.go('/s/profile_a/ses_old');
    final filled = Theme.of(
      tester.element(find.byType(SessionsPage)),
    ).surfaceTokens.selectedSurface;
    Color? color(Finder surface) => tester.widget<Material>(surface).color;
    // Listed whatever its age, and highlighted in both places.
    expect(color(app.recentSurface('old')), filled);
    expect(color(app.surface('old')), filled);
    expect(color(app.recentSurface('one')), Colors.transparent);
    expect(tester.takeException(), isNull);

    await app.go('/s/profile_a/ses_one');
    expect(color(app.recentSurface('one')), filled);
    expect(color(app.surface('one')), filled);
    expect(app.recent('old'), findsNothing);

    // With the list on screen no row is filled, and the session last shown
    // stays by its own rule (#610).
    await app.go('/sessions');
    expect(color(app.recentSurface('one')), Colors.transparent);
    expect(color(app.surface('one')), Colors.transparent);
    await app.close();
  });

  testWidgets('every opener shows the full menu of another project\'s session', (
    tester,
  ) async {
    final app = await _open(tester);
    // The project's icon takes a long press of its own elsewhere.
    app.source.projectReads.last.completion.complete([
      ProjectInfo(
        ProjectRef(app.source.harness.host, '/work/beta'),
        icon: Uri.parse(
          'data:image/svg+xml,%3Csvg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1"/%3E',
        ),
      ),
    ]);
    await app.settle();
    app.actions.viewStates[app.ref('two').storageKey] = SessionViewState.unread;
    final l10n = app.l10n;
    final row = app.recent('two');
    final title = find.descendant(of: row, matching: find.text('TWO'));

    Future<void> expectMenu() async {
      await app.settle();
      for (final label in [
        l10n.historyOpen,
        l10n.sessionPin,
        l10n.sessionsActionMarkViewed,
        l10n.sessionsActionRename,
        l10n.sessionsActionFork,
        l10n.sessionsActionDelete,
      ]) {
        expect(find.text(label), findsOneWidget);
        expect(app.enabled(label), isTrue, reason: label);
      }
      expect(app.path, '/sessions');
      expect(app.dependencies.sessions!.directory, '/work/alpha');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      expect(find.text(l10n.sessionsActionRename), findsNothing);
    }

    await tester.longPress(title);
    await expectMenu();
    final icon = find.descendant(
      of: row,
      matching: find.byType(ProjectIconView),
    );
    await tester.longPress(icon);
    await expectMenu();

    final at = tester.getTopLeft(row) + const Offset(40, 20);
    await tester.tapAt(at, buttons: kSecondaryButton);
    await app.settle();
    final menu = tester.getRect(
      find.ancestor(
        of: find.text(l10n.historyOpen),
        matching: find.byType(PopupMenuItem<SessionRowAction>),
      ),
    );
    expect(menu.left, closeTo(at.dx, 8), reason: 'at the pointer');
    await expectMenu();

    Focus.of(tester.element(title)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await expectMenu();
    // The focus comes back to the row.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await expectMenu();
    expect(tester.takeException(), isNull);
    await app.close();
  });

  testWidgets('one semantics node says it is open and offers the actions', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final app = await _open(tester);
    await app.go('/s/profile_a/ses_one');
    final node = tester.getSemantics(app.recent('one'));
    expect(node, isSemantics(isSelected: true, hasTapAction: true));
    final action = CustomSemanticsAction(label: app.l10n.sessionsActionsMenu);
    final id = CustomSemanticsAction.getIdentifier(action);
    expect(node.getSemanticsData().customSemanticsActionIds, contains(id));
    node.owner!.performAction(node.id, SemanticsAction.customAction, id);
    await app.settle();
    expect(find.text(app.l10n.sessionsActionRename), findsOneWidget);
    semantics.dispose();
    await app.close();
  });

  testWidgets('a Recent row is one stop of the keyboard', (tester) async {
    final app = await _open(tester);
    FocusNode node(String id) => Focus.of(
      tester.element(
        find.descendant(
          of: app.recent(id),
          matching: find.text(id.toUpperCase()),
        ),
      ),
    );
    node('one').requestFocus();
    await tester.pump();
    for (final id in ['two', 'three']) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, node(id));
    }
    // The menu's anchor would come later, after the other rows.
    final row = tester.element(
      find.byKey(ValueKey('drawer-recent-${app.ref('one').storageKey}')),
    );
    final stops = node('one').enclosingScope!.traversalDescendants.where((
      stop,
    ) {
      var inside = false;
      stop.context!.visitAncestorElements((parent) {
        inside = parent == row;
        return !inside;
      });
      return inside;
    });
    expect(stops, [node('one')]);
    await app.close();
  });

  testWidgets('what the harness lacks is left out', (tester) async {
    final app = await _open(
      tester,
      actions: FakeActionSource(offers: const []),
    );
    await tester.longPress(app.recent('two'));
    await app.settle();
    expect(find.text(app.l10n.sessionsActionRename), findsNothing);
    expect(find.text(app.l10n.sessionsActionDelete), findsNothing);
    expect(app.enabled(app.l10n.sessionsActionFork), isTrue);
    expect(app.enabled(app.l10n.sessionPin), isTrue);
    await app.close();
  });

  testWidgets('a rename shows in Recent and in the project after its re-read', (
    tester,
  ) async {
    final app = await _open(tester);
    app.source.autoContexts = false;
    await tester.longPress(app.recent('two'));
    await app.settle();
    await app.choose(app.l10n.sessionsActionRename);
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Renamed',
    );
    await app.choose(app.l10n.sessionsActionRenameSave);
    expect(app.actions.targets, [app.ref('two')]);
    expect(app.actions.titles, ['Renamed']);
    expect(find.text('Renamed'), findsNothing, reason: 'no row is patched');
    expect(app.reads('/work/beta'), 1);
    await app.answer('/work/beta', [
      app.row('two', '/work/beta', 10, title: 'Renamed'),
    ]);
    for (final key in ['recent', 'project-preview']) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey('$key-${app.ref('two').storageKey}')),
          matching: find.text('Renamed'),
        ),
        findsOneWidget,
      );
    }
    expect(app.path, '/sessions');
    await app.close();
  });

  testWidgets('a refused delete says so and drops a session that is gone', (
    tester,
  ) async {
    final app = await _open(tester);
    app.source.autoContexts = false;
    app.actions.outcomes['delete'] = SessionActionOutcome.rejected;
    await tester.longPress(app.recent('two'));
    await app.settle();
    await app.choose(app.l10n.sessionsActionDelete);
    await app.choose(app.l10n.commonDelete);
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text(app.l10n.sessionsActionFailed),
      ),
      findsOneWidget,
    );
    expect(app.recent('two'), findsOneWidget);
    expect(app.reads('/work/beta'), 1);
    await app.answer('/work/beta', const []);
    expect(app.recent('two'), findsNothing);
    await app.close();
  });

  testWidgets('a project does not come back to its deleted session', (
    tester,
  ) async {
    final app = await _open(tester);
    final contexts = app.dependencies.projectContexts!;
    final beta = find.byKey(const ValueKey('project-context-/work/beta'));
    await app.go('/s/profile_a/ses_two');
    expect(contexts.viewOf('/work/beta'), app.ref('two'));
    await tester.tap(find.byKey(const ValueKey('project-context-/work/alpha')));
    await app.settle();
    expect(app.path, '/sessions');
    await tester.longPress(app.recent('two'));
    await app.settle();
    await app.choose(app.l10n.sessionsActionDelete);
    await app.choose(app.l10n.commonDelete);
    expect(app.actions.targets, [app.ref('two')]);
    expect(contexts.viewOf('/work/beta'), isNull);
    await tester.tap(beta);
    await app.settle();
    expect(contexts.active, '/work/beta');
    expect(app.path, isNot(contains('ses_two')));
    await app.close();
  });

  testWidgets('a rename from Recent reaches the session\'s open tab', (
    tester,
  ) async {
    final app = await _open(tester);
    final tabs = app.dependencies.sessionTabs!;
    await app.go('/s/profile_a/ses_two');
    await app.go('/s/profile_a/ses_one');
    String? title() =>
        tabs.tabs.where((tab) => tab.ref == app.ref('two')).firstOrNull?.title;
    expect(title(), 'TWO');
    app.source.autoContexts = false;
    app.dependencies.sessions!.refresh().ignore();
    await app.settle();
    await app.answer('/work/beta', [
      app.row('two', '/work/beta', 10, title: 'Renamed'),
    ]);
    expect(app.dependencies.sessions!.directory, '/work/alpha');
    expect(title(), 'Renamed');
    await app.close();
  });

  testWidgets('a session deleted from Recent leaves its tab', (tester) async {
    final app = await _open(tester);
    final tabs = app.dependencies.sessionTabs!;
    bool tabbed() => tabs.tabs.any((tab) => tab.ref == app.ref('two'));
    int asked() =>
        app.source.reads.where((read) => read.$1 == app.ref('two')).length;
    Future<void> reread(List<SessionSummary> rows) async {
      app.dependencies.sessions!.refresh().ignore();
      await app.settle();
      await app.answer('/work/alpha', [app.row('one', '/work/alpha', 5)]);
      await app.answer('/work/beta', rows);
    }

    await app.go('/s/profile_a/ses_two');
    await app.go('/s/profile_a/ses_one');
    expect(tabbed(), isTrue);
    app.source.autoContexts = false;
    // Its row left once and the server said the session exists; it is back.
    await reread(const []);
    expect(asked(), 1);
    app.source.reads.last.$2.completion.complete(
      app.row('two', '/work/beta', 10),
    );
    await app.settle();
    await reread([app.row('two', '/work/beta', 10)]);
    expect(tabbed(), isTrue);

    await tester.longPress(app.recent('two'));
    await app.settle();
    await app.choose(app.l10n.sessionsActionDelete);
    await app.choose(app.l10n.commonDelete);
    expect(app.actions.targets, [app.ref('two')]);
    await app.answer('/work/beta', const []);
    expect(asked(), 2);
    app.source.reads.last.$2.completion.completeError(
      const SessionCatalogException(SessionCatalogFailure.notFound),
    );
    await app.settle();
    expect(tabbed(), isFalse);
    await app.close();
  });

  testWidgets('the session on screen does not jump while it is unread', (
    tester,
  ) async {
    final app = await _open(tester);
    double top(String id) => tester.getTopLeft(app.recent(id)).dy;
    for (final id in ['two', 'three']) {
      app.actions.viewStates[app.ref(id).storageKey] = SessionViewState.unread;
    }
    await app.go('/s/profile_a/ses_three');
    // Another unread reply leads; the open one stays by its update.
    expect(top('two'), lessThan(top('one')));
    expect(top('one'), lessThan(top('three')));
    await app.close();
  });

  testWidgets('rows of an earlier run keep the commands off', (tester) async {
    final app = await _open(tester);
    final contexts = app.dependencies.projectContexts!;
    // Beta is opened anew and left before its first read answers.
    expect(await contexts.close('/work/beta'), isTrue);
    app.source
      ..autoContexts = false
      ..kept = {
        '/work/beta': [app.row('two', '/work/beta', 10)],
      };
    expect(await contexts.openContext('/work/beta'), isTrue);
    await app.settle();
    expect(await contexts.activate('/work/alpha'), isTrue);
    await app.settle();
    await app.answer('/work/alpha', [app.row('one', '/work/alpha', 5)]);

    await tester.longPress(app.recent('two'));
    await app.settle();
    final l10n = app.l10n;
    for (final label in [
      l10n.sessionsActionRename,
      l10n.sessionsActionFork,
      l10n.sessionsActionDelete,
    ]) {
      expect(app.enabled(label), isFalse, reason: label);
    }
    expect(find.text(l10n.sessionsActionUnavailableList), findsNWidgets(3));
    expect(app.enabled(l10n.sessionPin), isTrue);
    expect(app.enabled(l10n.historyOpen), isTrue);
    await app.close();
  });

  testWidgets('an open menu stays with its session when Recent reorders', (
    tester,
  ) async {
    final app = await _open(tester);
    app.source.autoContexts = false;
    double top(String id) => tester.getTopLeft(app.recent(id)).dy;
    expect(top('one'), lessThan(top('two')));
    expect(top('two'), lessThan(top('three')));
    await tester.longPress(app.recent('two'));
    await app.settle();
    app.dependencies.sessions!.refresh().ignore();
    await app.settle();
    await app.answer('/work/alpha', [
      app.row('three', '/work/alpha', 1),
      app.row('one', '/work/alpha', 5),
    ]);
    expect(top('three'), lessThan(top('one')));
    expect(top('one'), lessThan(top('two')));
    await app.choose(app.l10n.sessionsActionFork);
    expect(app.actions.targets, [app.ref('two')]);
    expect(app.path, '/sessions');
    await app.close();
  });

  testWidgets('a choice made after its session left Recent is dropped', (
    tester,
  ) async {
    final app = await _open(tester);
    app.source.autoContexts = false;
    await tester.longPress(app.recent('two'));
    await app.settle();
    app.dependencies.sessions!.refresh().ignore();
    await app.settle();
    await app.answer('/work/beta', const []);
    expect(app.recent('two'), findsNothing);
    await app.choose(app.l10n.sessionsActionFork);
    expect(app.actions.calls, isEmpty);
    expect(tester.takeException(), isNull);
    await app.close();
  });

  testWidgets('a session waiting in another project leads Recent (#668)', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final app = await _open(tester);
    final sessions = app.dependencies.sessions!;
    final late = app.row('late', '/work/beta', 6000, title: 'LATE');
    final mark = find.byKey(
      ValueKey('recent-needs-you-${late.info.ref.storageKey}'),
    );
    app.source.autoContexts = false;

    /// Reads both projects again, with [activity].
    Future<void> reread(SessionActivity activity) async {
      app.source.activityAnswer = activity;
      sessions.refresh().ignore();
      await app.settle();
      await app.answer('/work/alpha', [
        app.row('one', '/work/alpha', 5),
        app.row('three', '/work/alpha', 20),
      ]);
      await app.answer('/work/beta', [app.row('two', '/work/beta', 10), late]);
    }

    await reread(const SessionActivity(running: {}, waiting: {}));
    expect(app.recent('late'), findsNothing, reason: 'days old');

    await reread(SessionActivity(running: const {}, waiting: {late.info.ref}));
    expect(app.recent('late'), findsOneWidget);
    expect(mark, findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp(RegExp.escape(app.l10n.liveNeedsYou))),
      findsWidgets,
    );
    expect(
      tester.getTopLeft(app.recent('late')).dy,
      lessThan(tester.getTopLeft(app.recent('one')).dy),
    );
    // It stays while the list reads again.
    sessions.refresh().ignore();
    await app.settle();
    expect(sessions.loading, isTrue);
    expect(mark, findsOneWidget);
    await app.answer('/work/alpha', [app.row('one', '/work/alpha', 5)]);

    // Answered, it leaves.
    await reread(const SessionActivity(running: {}, waiting: {}));
    expect(app.recent('late'), findsNothing);
    semantics.dispose();
    await app.close();
  });

  testWidgets('a waiting session shows one state in Recent and in its project '
      '(#668)', (tester) async {
    final app = await _open(tester);
    final sessions = app.dependencies.sessions!;
    final key = app.ref('one').storageKey;
    app.source.activityAnswer = SessionActivity(
      running: const {},
      waiting: {app.ref('one')},
    );
    await sessions.refresh();
    await app.settle();
    void expectBoth() {
      expect(find.byKey(ValueKey('recent-needs-you-$key')), findsOneWidget);
      expect(find.byKey(ValueKey('session-needs-you-$key')), findsOneWidget);
    }

    expectBoth();
    // Also while the list reads again.
    app.source.autoContexts = false;
    sessions.refresh().ignore();
    await app.settle();
    expect(sessions.loading, isTrue);
    expectBoth();
    await app.answer('/work/alpha', [app.row('one', '/work/alpha', 5)]);
    await app.close();
  });

  testWidgets('a waiting session no list holds shows in Recent and opens '
      '(#668)', (tester) async {
    final app = await _open(tester);
    final deep = app.row('deep', '/work/beta', 6000);
    app.source.activityAnswer = SessionActivity(
      running: const {},
      waiting: {deep.info.ref},
    );
    await app.dependencies.sessions!.refresh();
    await app.settle();
    expect(app.recent('deep'), findsNothing);
    app.source.reads.single.$2.completion.complete(deep);
    await app.settle();
    expect(app.recent('deep'), findsOneWidget);
    // Its menu runs the server's commands too.
    await tester.longPress(app.recent('deep'));
    await app.settle();
    expect(app.enabled(app.l10n.sessionsActionRename), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    await tester.tap(app.recent('deep'));
    await app.settle();
    expect(app.path, '/s/profile_a/${deep.info.ref.nativeId}');
    await app.close();
  });

  group('a project tells that a conversation of it waits (#687)', () {
    Finder project(String directory) =>
        find.byKey(ValueKey('project-needs-you-$directory'));
    Finder preview(_App app, String id) =>
        find.byKey(ValueKey('preview-needs-you-${app.ref(id).storageKey}'));

    /// Reads both projects again, with [beta] and what waits.
    Future<void> reread(
      _App app,
      Set<String> waiting, {
      Set<String> running = const {},
      List<SessionSummary>? beta,
    }) async {
      app.source
        ..autoContexts = false
        ..activityAnswer = SessionActivity(
          running: {for (final id in running) app.ref(id)},
          waiting: {for (final id in waiting) app.ref(id)},
        );
      app.dependencies.sessions!.refresh().ignore();
      await app.settle();
      await app.answer('/work/alpha', [
        app.row('one', '/work/alpha', 5),
        app.row('three', '/work/alpha', 20),
      ]);
      await app.answer(
        '/work/beta',
        beta ?? [app.row('two', '/work/beta', 10)],
      );
    }

    testWidgets('on its row and on the preview, until it is answered', (
      tester,
    ) async {
      final app = await _open(tester);
      expect(project('/work/beta'), findsNothing);
      await reread(app, {'two'});
      expect(project('/work/beta'), findsOneWidget);
      expect(preview(app, 'two'), findsOneWidget);
      expect(project('/work/alpha'), findsNothing);
      // They stay while the list reads again.
      app.dependencies.sessions!.refresh().ignore();
      await app.settle();
      expect(app.dependencies.sessions!.loading, isTrue);
      expect(project('/work/beta'), findsOneWidget);
      expect(preview(app, 'two'), findsOneWidget);
      await app.answer('/work/alpha', [app.row('one', '/work/alpha', 5)]);

      // At work or unread is no reason.
      app.actions.viewStates[app.ref('two').storageKey] =
          SessionViewState.unread;
      await reread(app, {}, running: {'two'});
      expect(project('/work/beta'), findsNothing);
      expect(preview(app, 'two'), findsNothing);
      await app.close();
    });

    testWidgets('on its row alone when no preview shows it', (tester) async {
      final app = await _open(tester);
      List<String> previews() => [
        for (final element in find.byType(InkWell).evaluate())
          if (element.widget.key case ValueKey(
            :final String value,
          ) when value.startsWith('project-preview-'))
            value,
      ];
      final beta = [
        for (final (minutes, id) in ['two', 'four', 'five', 'six'].indexed)
          app.row(id, '/work/beta', 10 + minutes),
      ];
      await reread(app, {}, beta: beta);
      final before = previews();
      expect(before, hasLength(3));
      await reread(app, {'six'}, beta: beta);
      expect(project('/work/beta'), findsOneWidget);
      expect(previews(), before);
      for (final id in ['two', 'four', 'five', 'six']) {
        expect(preview(app, id), findsNothing);
      }
      await app.close();
    });

    testWidgets('on the shown one only where no row says so', (tester) async {
      final app = await _open(tester);
      await reread(app, {'one'});
      expect(project('/work/alpha'), findsNothing, reason: 'its row does');
      final header = find.byKey(const ValueKey('project-context-/work/alpha'));
      await tester.tap(header);
      await app.settle();
      expect(project('/work/alpha'), findsOneWidget);

      // The conversation on screen shows its own request.
      await app.go('/s/profile_a/ses_one');
      final list = find.byType(SessionsPage);
      expect(list, findsOneWidget);
      if (app.surface('one').evaluate().isNotEmpty) {
        await tester.tap(header);
        await app.settle();
      }
      expect(app.surface('one'), findsNothing, reason: 'folded');
      expect(project('/work/alpha'), findsNothing);
      await app.close();
    });

    testWidgets('on the shown one for a row past its first five', (
      tester,
    ) async {
      final app = await _open(tester);
      app.source
        ..autoContexts = false
        ..activityAnswer = SessionActivity(
          running: const {},
          waiting: {app.ref('r6')},
        );
      app.dependencies.sessions!.refresh().ignore();
      await app.settle();
      await app.answer('/work/alpha', [
        for (var i = 1; i <= 6; i++) app.row('r$i', '/work/alpha', i),
      ]);
      await app.answer('/work/beta', const []);
      expect(app.surface('r6'), findsNothing);
      expect(project('/work/alpha'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sessions-reveal')));
      await app.settle();
      expect(app.surface('r6'), findsOneWidget);
      expect(project('/work/alpha'), findsNothing);
      await app.close();
    });
  });
}
