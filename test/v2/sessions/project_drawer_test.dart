import 'dart:async';

import 'package:codewalk/app/app_dependencies.dart';
import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/sessions/project_context_list.dart';
import 'package:codewalk/features/sessions/project_contexts_controller.dart';
import 'package:codewalk/features/sessions/project_picker_dialog.dart';
import 'package:codewalk/features/sessions/session_list_projection.dart';
import 'package:codewalk/features/sessions/sessions_page.dart';
import 'package:codewalk/platform/sessions/project_workspace_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/manage/server_manage.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_activity.dart';
import 'package:codewalk/shared/theme/app_surface_tokens.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../hosts/fakes.dart';
import '../manage/manage_support.dart';
import '../storage/storage_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';
import 'workspace_support.dart';

/// The workspace over one saved server whose project contexts can be read
/// and saved, answered with [rows]; a compact window opens its drawer.
Future<(AppDependencies, CatalogRig, V2Localizations)> _open(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  Locale? locale,
  double scale = 1,
  List<SessionSummary> Function(CatalogSource source)? rows,
  String? next,
  ServerManage? manage,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final rig = CatalogRig();
  addTearDown(rig.dispose);
  await rig.save('a');
  final actions = FakeActionSource(
    endpointSupport: const SessionActionSupport(SessionActionReason.none),
  );
  final dependencies = createAppDependencies(
    initialLink: Uri(path: '/sessions'),
    profileRepository: rig.repository,
    endpointProber: FakeProber(),
    sessionCatalogFactory: rig.create,
    sessionLiveDirectory: LiveDirectory.new,
    sessionActionFactory: (profile, credential) => actions,
    metadataStore: V2MetadataStore(backend: FakeMetadataBackend()),
    serverManage: manage,
  );
  if (locale != null) dependencies.preferences.setLocale(locale);
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
      child: CodeWalkV2Bootstrap(dependencies: dependencies),
    ),
  );
  for (var i = 0; i < 5; i++) {
    await tester.pump();
  }
  final source = rig.sources.single;
  source.respond(
    rows?.call(source) ??
        [
          source.row('one', directory: '/work/alpha', title: 'One'),
          source.row('two', directory: '/work/beta', title: 'Two'),
          source.row('three', directory: '/work/alpha', title: 'Three'),
        ],
    next: next,
  );
  await tester.pumpAndSettle();
  await showSessionList(tester);
  await tester.pumpAndSettle();
  return (dependencies, rig, dependencies.localizations.current);
}

ProjectContextsController _contexts(WidgetTester tester) =>
    tester.element(find.byType(SessionsPage)).read<ProjectContextsController>();

/// The row of session [id] in the shown project's list.
Finder _row(CatalogRig rig, String id) => find.byKey(
  ValueKey('live-open-${rig.sources.single.row(id).info.ref.storageKey}'),
);

Future<void> _closeApp(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('an automation opens its conversation (#697)', (tester) async {
    final manage = FakeManage(
      automations: FakeAutomations([
        automation(
          '1',
          conversation: const SessionRef(
            HostId('profile_a'),
            HarnessInstanceId('profile_a'),
            'ses_one',
          ),
        ),
      ]),
    );
    final (dependencies, _, _) = await _open(tester, manage: manage);
    final hosts = dependencies.hosts;
    hosts.observeAssessment(
      hosts.profiles.single,
      hosts.credentialFor(hosts.profiles.single)!,
      const EndpointAssessment(EndpointStatus.compatible, version: '2.6.7'),
    );
    await tester.pumpAndSettle();
    await tester.longPress(
      find.byKey(const ValueKey('project-context-/work/alpha')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('project-automations-/work/alpha')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Job 1'));
    await tester.pumpAndSettle();
    final open = find.byKey(const ValueKey('manage-automation-open-1'));
    await tester.ensureVisible(open);
    await tester.tap(open);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(dependencies.router.state.uri.path, '/s/profile_a/ses_one');
    expect(find.text('Job 1'), findsNothing);
    expect(sessionListDrawerOpen(tester), isFalse);
    expect(tester.takeException(), isNull);
    await _closeApp(tester);
  });

  testWidgets('the project menu opens what the server lets manage (#680)', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final manage = FakeManage(approvals: FakeApprovals([rule('1')]));
    final (dependencies, _, l10n) = await _open(tester, manage: manage);
    expect(await _contexts(tester).openContext('/work/beta'), isTrue);
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('project-context-/work/alpha'));
    final entry = find.byKey(const ValueKey('project-approvals-/work/alpha'));
    final close = find.byKey(const ValueKey('project-close-/work/alpha'));
    final hosts = dependencies.hosts;
    void answer(String? version) => hosts.observeAssessment(
      hosts.profiles.single,
      hosts.credentialFor(hosts.profiles.single)!,
      EndpointAssessment(EndpointStatus.compatible, version: version),
    );

    // Until the version is known, and without the capability, only Close.
    answer(null);
    await tester.pumpAndSettle();
    await tester.longPress(row);
    await tester.pumpAndSettle();
    expect(close, findsOneWidget);
    expect(entry, findsNothing);
    await tester.tapAt(const Offset(385, 840));
    await tester.pumpAndSettle();

    answer('2.6.7');
    await tester.pumpAndSettle();
    final actions = tester
        .getSemantics(row)
        .getSemanticsData()
        .customSemanticsActionIds!
        .map((id) => CustomSemanticsAction.getAction(id)!.label);
    expect(actions, [
      l10n.manageAutomationsTitle,
      l10n.manageMcpTitle,
      l10n.manageApprovalsTitle,
      l10n.chatCloseProject('alpha'),
    ]);
    await tester.longPress(row);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(entry).dy, lessThan(tester.getTopLeft(close).dy));
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(manage.approvals.reads, ['/work/alpha']);
    expect(find.text('Server a · alpha'), findsOneWidget);
    // Another project's list never shows that project.
    expect(_contexts(tester).active, '/work/beta');
    expect(tester.takeException(), isNull);
    semantics.dispose();
    await _closeApp(tester);
  });

  testWidgets('the shown project lists its rows', (tester) async {
    final (dependencies, _, l10n) = await _open(tester);
    final contexts = _contexts(tester);
    expect(contexts.active, '/work/alpha');
    expect(find.byKey(const ValueKey('sessions-projects')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('project-context-/work/alpha')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('project-count-/work/alpha')))
          .data,
      '2',
    );
    expect(find.text('One'), findsWidgets);
    expect(find.text('Three'), findsWidgets);
    // Another project's session is not a row of this list.
    expect(
      find.byKey(ValueKey(dependencies.sessions!.sessions.first.info.ref)),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('live-open-profile_a/profile_a/ses_two')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    await _closeApp(tester);
  });

  testWidgets('a conversation shows its sub-agents at work (#685)', (
    tester,
  ) async {
    final (dependencies, rig, _) = await _open(
      tester,
      rows: (source) {
        SessionSummary now(SessionSummary row) =>
            SessionSummary(info: row.info, updatedAt: DateTime.now().toUtc());
        final kid = source.row('kid', directory: '/work/alpha', parent: 'one');
        source.activityAnswer = SessionActivity(running: {kid.info.ref});
        return [
          now(source.row('one', directory: '/work/alpha', title: 'One')),
          now(kid),
        ];
      },
    );
    final key = rig.sources.single.row('one').info.ref.storageKey;
    expect(find.byKey(ValueKey('session-running-$key')), findsOneWidget);
    expect(find.byKey(ValueKey('recent-running-$key')), findsOneWidget);
    rig.sources.single.activityAnswer = SessionActivity(
      running: const {},
      waiting: {rig.sources.single.row('kid').info.ref},
    );
    await dependencies.sessions!.refresh();
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('session-needs-you-$key')), findsOneWidget);
    expect(find.byKey(ValueKey('recent-needs-you-$key')), findsOneWidget);
    await _closeApp(tester);
  });

  testWidgets('an archived conversation is in no list or count (#673)', (
    tester,
  ) async {
    final at = DateTime.utc(2026);
    final (dependencies, _, _) = await _open(
      tester,
      rows: (source) => [
        source.row('one', directory: '/work/alpha', title: 'One'),
        source.row(
          'two',
          directory: '/work/alpha',
          title: 'Two',
          archivedAt: at,
        ),
        source.row('three', directory: '/work/beta', title: 'Three'),
        source.row(
          'four',
          directory: '/work/beta',
          title: 'Four',
          archivedAt: at,
        ),
      ],
    );
    expect(await _contexts(tester).openContext('/work/beta'), isTrue);
    await tester.pumpAndSettle();
    expect(await _contexts(tester).activate('/work/alpha'), isTrue);
    await tester.pumpAndSettle();
    final sessions = dependencies.sessions!;
    expect(sessions.contextRows('/work/alpha'), hasLength(2));
    expect(sessions.contextRows('/work/beta'), hasLength(2));
    String count(String directory) => tester
        .widget<Text>(find.byKey(ValueKey('project-count-$directory')))
        .data!;
    expect(count('/work/alpha'), '1');
    expect(count('/work/beta'), '1');
    expect(find.text('One'), findsWidgets);
    expect(find.text('Three'), findsWidgets);
    expect(find.text('Two'), findsNothing);
    expect(find.text('Four'), findsNothing);
    await _closeApp(tester);
  });

  testWidgets('the open drawer says the user is browsing, not the query', (
    tester,
  ) async {
    await _open(tester);
    final contexts = _contexts(tester);
    expect(contexts.browsing.value, isTrue);
    contexts.setQuery('One');
    await tester.pumpAndSettle();
    tester.state<ScaffoldState>(find.byType(Scaffold).first).closeDrawer();
    await tester.pumpAndSettle();
    // The query is kept between runs, and is not on screen now.
    expect(contexts.query, 'One');
    expect(contexts.browsing.value, isFalse);

    // Beside the chat the list is always there: only its search counts.
    await showSessionList(tester);
    await tester.pumpAndSettle();
    expect(contexts.browsing.value, isTrue);
    tester.view.physicalSize = const Size(1200, 844);
    await tester.pumpAndSettle();
    expect(find.byType(SessionsPage), findsOneWidget);
    expect(contexts.browsing.value, isTrue);
    contexts.setQuery('');
    await tester.pumpAndSettle();
    expect(contexts.browsing.value, isFalse);
    expect(tester.takeException(), isNull);
    await _closeApp(tester);
  });

  testWidgets('Recent leads the list with the last hour; Display hides it', (
    tester,
  ) async {
    // #610: the section returns above the projects, on by default.
    SessionSummary fresh(SessionSummary row) =>
        SessionSummary(info: row.info, updatedAt: DateTime.now());
    final (dependencies, rig, l10n) = await _open(
      tester,
      rows: (source) => [
        fresh(source.row('one', directory: '/work/alpha', title: 'One')),
        source.row('three', directory: '/work/alpha', title: 'Three'),
      ],
    );
    Finder recent(String id) => find.byKey(
      ValueKey('recent-${rig.sources.single.row(id).info.ref.storageKey}'),
    );
    expect(find.text(l10n.chatRecentSessions), findsOneWidget);
    expect(recent('one'), findsOneWidget);
    expect(recent('three'), findsNothing);
    // The section sits above the projects.
    expect(
      tester.getTopLeft(recent('one')).dy,
      lessThan(
        tester
            .getTopLeft(
              find.byKey(const ValueKey('project-context-/work/alpha')),
            )
            .dy,
      ),
    );

    dependencies.preferences.setShowRecentSessions(false);
    await tester.pumpAndSettle();
    expect(recent('one'), findsNothing);
    expect(find.text(l10n.chatRecentSessions), findsNothing);
    expect(tester.takeException(), isNull);
    await _closeApp(tester);
  });

  testWidgets('a tap on the shown project folds and unfolds its rows', (
    tester,
  ) async {
    final (dependencies, _, _) = await _open(tester);
    final row = find.byKey(const ValueKey('project-context-/work/alpha'));
    final chevron = find.byKey(const ValueKey('project-chevron-/work/alpha'));
    final session = find.byKey(
      ValueKey(dependencies.sessions!.sessions.first.info.ref),
    );
    expect(session, findsOneWidget);
    expect(tester.widget<Icon>(chevron).icon, Symbols.expand_less);
    // The chevron sits on the row's middle, not on the path line (beta.21).
    expect(tester.getCenter(chevron).dy, closeTo(tester.getCenter(row).dy, 1));
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(session, findsNothing);
    expect(tester.widget<Icon>(chevron).icon, Symbols.expand_more);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(session, findsOneWidget);
    // A search always shows the rows it filters, even on a folded project.
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(session, findsNothing);
    _contexts(tester).setQuery('One');
    await tester.pumpAndSettle();
    expect(find.text('One'), findsWidgets);
    expect(tester.widget<Icon>(chevron).icon, Symbols.expand_less);
    // During a search the tap arms nothing.
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(tester.widget<Icon>(chevron).icon, Symbols.expand_less);
    _contexts(tester).setQuery('');
    await tester.pumpAndSettle();
    expect(tester.widget<Icon>(chevron).icon, Symbols.expand_more);
    // Showing another project by any route drops the fold.
    final contexts = _contexts(tester);
    expect(await contexts.openContext('/work/beta'), isTrue);
    await tester.pumpAndSettle();
    expect(await contexts.activate('/work/alpha'), isTrue);
    await tester.pumpAndSettle();
    expect(tester.widget<Icon>(chevron).icon, Symbols.expand_less);
    expect(session, findsOneWidget);
    expect(tester.takeException(), isNull);
    await _closeApp(tester);
  });

  testWidgets(
    'switching projects keeps the left one as a preview and closing it '
    'keeps the last one open',
    (tester) async {
      final (dependencies, _, l10n) = await _open(tester);
      final contexts = _contexts(tester);
      expect(await contexts.openContext('/work/beta'), isTrue);
      await tester.pumpAndSettle();
      expect(dependencies.sessions!.directory, '/work/beta');
      // The project left previews its last rows.
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith(
                'project-preview-',
              ),
        ),
        findsNWidgets(2),
      );
      // A tap on a project row shows it.
      await tester.tap(
        find.byKey(const ValueKey('project-context-/work/alpha')),
      );
      await tester.pumpAndSettle();
      expect(contexts.active, '/work/alpha');

      // The trailing menu closes a project; the last one stays open.
      final menu = find.descendant(
        of: find.byKey(const ValueKey('project-row-/work/beta')),
        matching: find.byIcon(Symbols.more_vert),
      );
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(find.text(l10n.chatCloseProject('beta')), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('project-close-/work/beta')));
      await tester.pumpAndSettle();
      expect(contexts.open, ['/work/alpha']);
      expect(contexts.closed, ['/work/beta']);

      // A long press opens the same menu and never switches.
      await tester.longPress(
        find.byKey(const ValueKey('project-context-/work/alpha')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('project-close-/work/alpha')));
      await tester.pumpAndSettle();
      expect(contexts.open, ['/work/alpha']);
      expect(
        find.text(l10n.projectProviderErrorAtLeastOneContext),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await _closeApp(tester);
    },
  );

  testWidgets('each project shows again what it last showed', (tester) async {
    final (dependencies, rig, _) = await _open(
      tester,
      size: const Size(1280, 800),
    );
    final router = dependencies.router;
    String path() => router.routeInformationProvider.value.uri.path;
    final one = rig.sources.single.row('one').info.ref;
    // A session of alpha is shown, then beta from the list.
    router.go('/s/profile_a/${one.nativeId}');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final contexts = _contexts(tester);
    expect(contexts.viewOf('/work/alpha'), one);
    expect(await contexts.openContext('/work/beta'), isTrue);
    expect(await contexts.activate('/work/alpha'), isTrue);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('project-context-/work/beta')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    // Beta never showed a session: its list (or draft) shows.
    expect(path(), '/sessions');
    expect(contexts.active, '/work/beta');
    await tester.tap(find.byKey(const ValueKey('project-context-/work/alpha')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(path(), '/s/profile_a/${one.nativeId}');
    expect(contexts.active, '/work/alpha');
    await _closeApp(tester);
  });

  testWidgets('closing the shown project shows the one that remains', (
    tester,
  ) async {
    final (dependencies, rig, _) = await _open(
      tester,
      size: const Size(1280, 800),
    );
    final router = dependencies.router;
    String path() => router.routeInformationProvider.value.uri.path;
    final contexts = _contexts(tester);
    final two = rig.sources.single.row('two').info.ref;
    expect(await contexts.openContext('/work/beta'), isTrue);
    router.go('/s/profile_a/${two.nativeId}');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(contexts.viewOf('/work/beta'), two);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('project-row-/work/beta')),
        matching: find.byIcon(Symbols.more_vert),
      ),
    );
    // The open session's live view keeps frames running: pump, not settle.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byKey(const ValueKey('project-close-/work/beta')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(contexts.active, '/work/alpha');
    expect(path(), '/sessions');
    await _closeApp(tester);
  });

  testWidgets('the keyboard highlight stays in view', (tester) async {
    final (_, rig, _) = await _open(tester);
    await tester.tap(find.byKey(const ValueKey('sessions-projects')));
    await tester.pumpAndSettle();
    rig.sources.single.projectReads.single.completion.complete([
      for (var i = 0; i < 40; i++)
        ProjectInfo(ProjectRef(const HostId('profile_a'), '/srv/p$i')),
    ]);
    await tester.pumpAndSettle();
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    // The highlight moved past the open project to the 30th server project.
    final row = find.byKey(const ValueKey('project-picker-/srv/p29'));
    final list = find.descendant(
      of: find.byType(ProjectPickerDialog),
      matching: find.byType(Scrollable),
    );
    final viewport = tester.getRect(list.last);
    final rect = tester.getRect(row);
    expect(rect.top, greaterThanOrEqualTo(viewport.top - 1));
    expect(rect.bottom, lessThanOrEqualTo(viewport.bottom + 1));
    // A new query highlights its first result and shows the top.
    await tester.enterText(
      find.byKey(const ValueKey('project-picker-field')),
      '/srv/p',
    );
    // An absolute path is not searched on the server.
    await tester.pumpAndSettle();
    final top = tester.getRect(
      find.byKey(const ValueKey('project-picker-/srv/p0')),
    );
    expect(top.top, greaterThanOrEqualTo(viewport.top - 1));
    await tester.enterText(
      find.byKey(const ValueKey('project-picker-field')),
      '',
    );
    await tester.pumpAndSettle();
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    // Wrapping from the last result back to the first keeps it in view.
    for (var i = 0; i < 11; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    final first = tester.getRect(
      find.byKey(const ValueKey('project-picker-/work/alpha')),
    );
    expect(first.top, greaterThanOrEqualTo(viewport.top - 1));
    expect(first.bottom, lessThanOrEqualTo(viewport.bottom + 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await _closeApp(tester);
  });

  testWidgets('search and pins shape the list without a filter menu', (
    tester,
  ) async {
    final (dependencies, rig, l10n) = await _open(
      tester,
      rows: (source) => [
        source.row('a', directory: '/work/alpha', title: 'Bravo task'),
        source.row('b', directory: '/work/alpha', title: 'alpha notes'),
        source.row('c', directory: '/work/alpha', title: 'Charlie task'),
      ],
    );
    double top(String text) => tester.getTopLeft(find.text(text).last).dy;
    expect(top('Bravo task'), lessThan(top('Charlie task')));
    expect(find.byKey(const ValueKey('sessions-filter')), findsNothing);
    expect(find.byKey(const ValueKey('sessions-filter-badge')), findsNothing);

    // The search is an icon until used; typing filters at once.
    expect(find.byKey(const ValueKey('sessions-search-field')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('sessions-search')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('sessions-search-field')),
      'TASK',
    );
    await tester.pumpAndSettle();
    // The project's rows follow the query.
    expect(_row(rig, 'b'), findsNothing);
    expect(_row(rig, 'a'), findsOneWidget);
    // Escape clears the query and collapses the field.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sessions-search-field')), findsNothing);
    expect(_row(rig, 'b'), findsOneWidget);

    // A pinned session leads its project.
    final charlie = rig.sources.single.row('c').info.ref.storageKey;
    await tester.tap(
      find.descendant(
        of: find.byKey(ValueKey('session-actions-$charlie')),
        matching: find.byIcon(Symbols.more_vert),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('session-pin-$charlie')));
    await tester.pumpAndSettle();
    expect(top('Charlie task'), lessThan(top('Bravo task')));
    expect(find.byKey(ValueKey('session-pinned-$charlie')), findsOneWidget);
    expect(
      tester
          .widget<Icon>(find.byKey(ValueKey('session-pinned-$charlie')))
          .semanticLabel,
      l10n.sessionsPinnedMark,
    );
    expect(dependencies.sessions!.directory, '/work/alpha');
    expect(tester.takeException(), isNull);
    await _closeApp(tester);
  });

  testWidgets('a kept query reopens the search expanded', (tester) async {
    final (_, rig, _) = await _open(tester);
    await _contexts(
      tester,
    ).setPreferences(const SessionListPreferences(query: 'thr'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sessions-search-field')), findsOneWidget);
    expect(_row(rig, 'one'), findsNothing);
    expect(_row(rig, 'three'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _closeApp(tester);
  });

  testWidgets('an unread reply emphasizes its root, never a child', (
    tester,
  ) async {
    final idle = DateTime.now().toUtc().subtract(const Duration(minutes: 5));
    final (_, rig, l10n) = await _open(
      tester,
      rows: (source) => [
        SessionSummary(
          info: source
              .row('done', directory: '/work/alpha', title: 'Done')
              .info,
          updatedAt: DateTime.utc(2026, 10, 12, 9),
          view: SessionViewMarker(idleAt: idle),
          outcome: SessionOutcome.succeeded,
        ),
        source.row(
          'kid',
          directory: '/work/alpha',
          title: 'Kid',
          parent: 'done',
        ),
      ],
    );
    final done = rig.sources.single.row('done').info.ref.storageKey;
    final kid = rig.sources.single.row('kid').info.ref.storageKey;
    // Recent sessions is gone (#534).
    expect(find.byKey(ValueKey('recent-$done')), findsNothing);
    expect(find.text(l10n.chatProjectShowMoreSessions), findsNothing);
    final scheme = Theme.of(
      tester.element(find.byType(SessionsPage)),
    ).colorScheme;
    final doneSurface = find.byKey(ValueKey('session-surface-$done'));
    expect(doneSurface, findsOneWidget);
    expect(
      tester.widget<Material>(doneSurface).color,
      scheme.primary.withValues(alpha: 0.08),
    );
    expect(find.byKey(ValueKey('session-surface-$kid')), findsNothing);
    expect(tester.takeException(), isNull);
    await _closeApp(tester);
  });

  testWidgets('the other projects follow the shown one by recency (#534)', (
    tester,
  ) async {
    final reply = DateTime.now().toUtc().add(const Duration(days: 1));
    final (_, _, _) = await _open(
      tester,
      rows: (source) => [
        source.row('a', directory: '/work/alpha', title: 'A'),
        source.row('b', directory: '/work/beta', title: 'B'),
        source.row('c', directory: '/work/gamma', title: 'C'),
      ],
    );
    final contexts = _contexts(tester);
    expect(await contexts.openContext('/work/beta'), isTrue);
    expect(await contexts.openContext('/work/gamma'), isTrue);
    expect(await contexts.activate('/work/alpha'), isTrue);
    await tester.pumpAndSettle();
    double top(String directory) =>
        tester.getTopLeft(find.byKey(ValueKey('project-row-$directory'))).dy;
    // The shown project leads; the one left last comes next; the opening
    // order is kept.
    expect(contexts.open, ['/work/alpha', '/work/beta', '/work/gamma']);
    expect(contexts.ordered, ['/work/alpha', '/work/gamma', '/work/beta']);
    expect(top('/work/alpha'), lessThan(top('/work/gamma')));
    expect(top('/work/gamma'), lessThan(top('/work/beta')));

    // A project that moves keeps its row: focus and state go with it.
    final gamma = find.byKey(const ValueKey('project-row-/work/gamma'));
    final before = tester.element(gamma);
    expect(await contexts.activate('/work/beta'), isTrue);
    await tester.pumpAndSettle();
    expect(contexts.ordered, ['/work/beta', '/work/alpha', '/work/gamma']);
    expect(identical(tester.element(gamma), before), isTrue);

    // A reply read for a project moves it up.
    final source = contexts.catalog.contextRows('/work/beta');
    expect(source, isNotNull);
    expect(
      contexts.workspace.shown.keys,
      containsAll(['/work/alpha', '/work/beta', '/work/gamma']),
    );
    expect(
      projectDrawerOrder(
        contexts.open,
        active: '/work/alpha',
        activity: (directory) => directory == '/work/beta' ? reply : null,
      ),
      ['/work/alpha', '/work/beta', '/work/gamma'],
    );
    expect(tester.takeException(), isNull);
    await _closeApp(tester);
  });

  testWidgets('the shown project lists five, then Show more (#534)', (
    tester,
  ) async {
    final (dependencies, rig, l10n) = await _open(
      tester,
      rows: (source) => [
        for (var i = 0; i < 8; i++)
          SessionSummary(
            info: source
                .row('s$i', directory: '/work/alpha', title: 'S$i')
                .info,
            updatedAt: DateTime.utc(2026, 10, 12, 20 - i),
          ),
      ],
    );
    Finder rows() => find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith('live-open-'),
    );
    final reveal = find.byKey(const ValueKey('sessions-reveal'));
    expect(rows(), findsNWidgets(5));
    expect(_row(rig, 's5'), findsNothing);
    expect(find.text(l10n.chatProjectShowMoreSessions), findsOneWidget);
    // Load more waits behind Show more, so two "more" never stack.
    expect(find.byKey(const ValueKey('sessions-more')), findsNothing);

    await tester.tap(reveal);
    await tester.pumpAndSettle();
    expect(rows(), findsNWidgets(8));
    expect(find.text(l10n.chatProjectShowFewerSessions), findsOneWidget);
    expect(find.byKey(const ValueKey('sessions-more')), findsOneWidget);
    await tester.tap(reveal);
    await tester.pumpAndSettle();
    expect(rows(), findsNWidgets(5));

    // Showing another project and coming back starts at five again.
    await tester.tap(reveal);
    await tester.pumpAndSettle();
    expect(rows(), findsNWidgets(8));
    final contexts = _contexts(tester);
    expect(await contexts.openContext('/work/beta'), isTrue);
    await tester.pumpAndSettle();
    expect(await contexts.activate('/work/alpha'), isTrue);
    await tester.pumpAndSettle();
    expect(rows(), findsNWidgets(5));
    expect(find.text(l10n.chatProjectShowMoreSessions), findsOneWidget);

    // The conversation on screen takes the fifth place instead of hiding.
    final far = rig.sources.single.row('s7').info.ref;
    dependencies.router.go('/s/profile_a/${far.nativeId}');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await showSessionList(tester);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(rows(), findsNWidgets(5));
    expect(_row(rig, 's7'), findsOneWidget);
    expect(_row(rig, 's4'), findsNothing);

    // A search lists every match, with no Show more.
    await tester.tap(find.byKey(const ValueKey('sessions-search')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(
      find.byKey(const ValueKey('sessions-search-field')),
      's',
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(rows(), findsNWidgets(8));
    expect(reveal, findsNothing);
    expect(tester.takeException(), isNull);
    await _closeApp(tester);
  });

  testWidgets('a reply read for a project ranks it above one shown later', (
    tester,
  ) async {
    final reply = DateTime.now().toUtc().add(const Duration(days: 1));
    await _open(
      tester,
      rows: (source) => [
        source.row('a', directory: '/work/alpha', title: 'A'),
        SessionSummary(
          info: source.row('b', directory: '/work/beta', title: 'B').info,
          updatedAt: reply,
        ),
        source.row('c', directory: '/work/gamma', title: 'C'),
      ],
    );
    final contexts = _contexts(tester);
    expect(await contexts.openContext('/work/beta'), isTrue);
    expect(await contexts.openContext('/work/gamma'), isTrue);
    expect(await contexts.activate('/work/alpha'), isTrue);
    await tester.pumpAndSettle();
    // Gamma was left last, but beta's reply is later still.
    expect(contexts.ordered, ['/work/alpha', '/work/beta', '/work/gamma']);
    double top(String directory) =>
        tester.getTopLeft(find.byKey(ValueKey('project-row-$directory'))).dy;
    expect(top('/work/beta'), lessThan(top('/work/gamma')));
    expect(tester.takeException(), isNull);
    await _closeApp(tester);
  });

  testWidgets('Load more opens the list so its page shows (#534)', (
    tester,
  ) async {
    final (dependencies, rig, l10n) = await _open(
      tester,
      rows: (source) => [
        for (var i = 0; i < 3; i++)
          source.row('p$i', directory: '/work/alpha', title: 'P$i'),
      ],
    );
    // The shown project's list is read by hand, with a next page.
    final source = rig.sources.single..autoContexts = false;
    unawaited(dependencies.sessions!.refresh());
    await tester.pump();
    source.respond([
      for (var i = 0; i < 3; i++)
        source.row('p$i', directory: '/work/alpha', title: 'P$i'),
    ], next: 'page-2');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sessions-reveal')), findsNothing);
    // Asked for during a search, the page stays in sight once it is cleared.
    await tester.tap(find.byKey(const ValueKey('sessions-search')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('sessions-search-field')),
      'p',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sessions-more')));
    await tester.pump();
    source.respond([
      for (var i = 3; i < 8; i++)
        source.row('p$i', directory: '/work/alpha', title: 'P$i'),
    ]);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sessions-search-clear')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sessions-search-field')), findsNothing);
    // The page shows at once: the list opened when it was asked for.
    expect(_row(rig, 'p7'), findsOneWidget);
    expect(find.text(l10n.chatProjectShowFewerSessions), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _closeApp(tester);
  });

  for (final width in [390.0, 1280.0]) {
    testWidgets('a one-line row is denser than before at $width (#534)', (
      tester,
    ) async {
      final (_, rig, _) = await _open(tester, size: Size(width, 844));
      final height = tester.getSize(_row(rig, 'one')).height;
      // Today's rows were 72 dp on a phone and 60 beside the chat: the menu
      // button set the height. A one-line title now fits 56 and 40.
      expect(height, lessThanOrEqualTo(width < 600 ? 56 : 40));
      expect(height, greaterThanOrEqualTo(width < 600 ? 48 : 32));
      expect(tester.takeException(), isNull);
      await _closeApp(tester);
    });
  }

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      'only the selected project keeps the left accent bar; selected session uses subtle background (${mode.name}) (#523)',
      (tester) async {
        final (dependencies, rig, _) = await _open(
          tester,
          size: const Size(1280, 800),
        );
        dependencies.preferences.setThemeMode(mode);
        await tester.pump();
        final one = rig.sources.single.row('one').info.ref;
        final three = rig.sources.single.row('three').info.ref;
        final oneInkBefore = tester.element(
          find.byKey(ValueKey('live-open-${one.storageKey}')),
        );
        dependencies.router.go('/s/profile_a/${one.nativeId}');
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();

        final theme = Theme.of(tester.element(find.byType(SessionsPage)));
        final expectedBg = theme.surfaceTokens.selectedSurface;
        expect(expectedBg, isNot(Colors.transparent));
        expect(expectedBg, isNot(theme.colorScheme.surface));

        // Selected project header keeps the AccentedRow left bar.
        final projectAccent = find.descendant(
          of: find.byKey(const ValueKey('project-row-/work/alpha')),
          matching: find.byType(AccentedRow),
        );
        expect(projectAccent, findsOneWidget);
        expect(tester.widget<AccentedRow>(projectAccent).selected, isTrue);

        // Selected session row in project list has no AccentedRow, keeps its
        // InkWell mounted across selection transitions, and uses the subtle
        // contrasted background fill.
        final selectedRow = find.byKey(ValueKey<SessionRef>(one));
        expect(selectedRow, findsOneWidget);
        expect(
          find.descendant(of: selectedRow, matching: find.byType(AccentedRow)),
          findsNothing,
        );
        expect(
          find.ancestor(of: selectedRow, matching: find.byType(AccentedRow)),
          findsNothing,
        );
        expect(
          identical(
            tester.element(find.byKey(ValueKey('live-open-${one.storageKey}'))),
            oneInkBefore,
          ),
          isTrue,
        );
        final oneSurface = find.byKey(
          ValueKey('session-surface-${one.storageKey}'),
        );
        final threeSurface = find.byKey(
          ValueKey('session-surface-${three.storageKey}'),
        );
        expect(oneSurface, findsOneWidget);
        expect(tester.widget<Material>(oneSurface).color, expectedBg);
        expect(tester.widget<Material>(threeSurface).color, Colors.transparent);

        // Switching sessions inside the same project updates the highlight,
        // and returning to /sessions clears it.
        dependencies.router.go('/s/profile_a/${three.nativeId}');
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        expect(tester.widget<Material>(oneSurface).color, Colors.transparent);
        expect(tester.widget<Material>(threeSurface).color, expectedBg);
        dependencies.router.go('/sessions');
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(tester.widget<Material>(threeSurface).color, Colors.transparent);
        expect(tester.takeException(), isNull);
        await _closeApp(tester);
      },
    );
  }

  testWidgets('diff-stat pseudo summaries are never rendered', (tester) async {
    await _open(
      tester,
      rows: (source) => [
        SessionSummary(
          info: SessionInfo(
            ref: source.row('one').info.ref,
            title: 'One',
            ownership: const OwnershipInfo.unknown(reason: 'test'),
            lineage: const SessionLineage(),
            project: const ProjectRef(HostId('profile_a'), '/work/alpha'),
            metadata: CanonicalValue({
              'summary': {'additions': 12, 'deletions': 3},
            }),
          ),
          updatedAt: DateTime.utc(2026, 10, 12),
        ),
      ],
    );
    expect(find.text('One'), findsWidgets);
    expect(find.textContaining('additions'), findsNothing);
    expect(find.textContaining('deletions'), findsNothing);
    await _closeApp(tester);
  });

  testWidgets('the project title opens the picker; a result opens at once', (
    tester,
  ) async {
    final (_, rig, l10n) = await _open(tester);
    final contexts = _contexts(tester);
    await tester.tap(find.byKey(const ValueKey('sessions-projects')));
    await tester.pumpAndSettle();
    // A compact window gives the picker the whole screen.
    expect(find.byType(Dialog), findsOneWidget);
    expect(tester.getSize(find.byType(ProjectPickerDialog)).width, 390);
    rig.sources.single.projectReads.single.completion.complete([
      const ProjectInfo(ProjectRef(HostId('profile_a'), '/work/beta')),
      const ProjectInfo(ProjectRef(HostId('profile_a'), '/srv/tools')),
    ]);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('project-picker-field')),
      'too',
    );
    await tester.pump(const Duration(milliseconds: 300));
    rig.sources.single.findReads.single.$3.completion.complete([]);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('project-picker-/work/beta')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('project-picker-/srv/tools')));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(contexts.active, '/srv/tools');
    expect(contexts.open, ['/work/alpha', '/srv/tools']);
    expect(find.text(l10n.chatChooseDirectory), findsNothing);
    await _closeApp(tester);
  });

  testWidgets('a typed path waits for its IME; Escape dismisses', (
    tester,
  ) async {
    final (_, rig, _) = await _open(tester, size: const Size(1280, 800));
    final contexts = _contexts(tester);
    await tester.tap(find.byKey(const ValueKey('sessions-projects')));
    await tester.pumpAndSettle();
    // A desktop window centers a bounded dialog.
    expect(
      tester.getSize(find.byType(ProjectPickerDialog)).width,
      lessThanOrEqualTo(560),
    );
    await tester.showKeyboard(
      find.byKey(const ValueKey('project-picker-field')),
    );
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '/opt/x',
        selection: TextSelection.collapsed(offset: 6),
        composing: TextRange(start: 4, end: 6),
      ),
    );
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pump();
    expect(rig.sources.single.locationReads, isEmpty);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '/opt/x',
        selection: TextSelection.collapsed(offset: 6),
      ),
    );
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pump();
    final (asked, location) = rig.sources.single.locationReads.single;
    expect(asked, '/opt/x');
    location.completion.complete(
      const ProjectRef(HostId('profile_a'), '/opt/x'),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(contexts.active, '/opt/x');

    await tester.tap(find.byKey(const ValueKey('sessions-projects')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    await _closeApp(tester);
  });

  testWidgets('the browser walks folders in the same dialog', (tester) async {
    final (_, rig, _) = await _open(tester);
    final contexts = _contexts(tester);
    await tester.tap(find.byKey(const ValueKey('sessions-projects')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('project-picker-browse')));
    // The listing shows a running indicator until it is answered.
    await tester.pump();
    await tester.pump();
    final source = rig.sources.single;
    expect(source.listReads.single.$2, '/work/alpha');
    source.listReads.single.$3.completion.complete([
      FileEntry(
        ref: FileRef(
          project: const ProjectRef(HostId('profile_a'), '/work/alpha'),
          path: 'lib',
        ),
        kind: const OpenValue.known(FileKind.directory),
      ),
    ]);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('project-picker-folder-/work/alpha/lib')),
    );
    await tester.pump();
    await tester.pump();
    expect(source.listReads.last.$2, '/work/alpha/lib');
    source.listReads.last.$3.completion.complete([]);
    await tester.pumpAndSettle();
    // One button, for the folder in sight (#785).
    await tester.tap(find.text('Open folder'));
    await tester.pump();
    await tester.pump();
    expect(source.locationReads.last.$1, '/work/alpha/lib');
    source.locationReads.last.$2.completion.complete(
      const ProjectRef(HostId('profile_a'), '/work/alpha/lib'),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(contexts.active, '/work/alpha/lib');
    await _closeApp(tester);
  });

  testWidgets('what is hidden while browsing is never opened', (tester) async {
    final (_, rig, _) = await _open(tester);
    final contexts = _contexts(tester);
    await tester.tap(find.byKey(const ValueKey('sessions-projects')));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('project-picker-field'));
    final button = find.byKey(const ValueKey('project-picker-open-folder'));
    await tester.enterText(field, '/opt/typed');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('project-picker-browse')));
    await tester.pump();
    await tester.pump();
    final source = rig.sources.single;
    source.listReads.single.$3.completion.complete([]);
    await tester.pumpAndSettle();
    expect(button, findsOneWidget);
    // Neither the typed path nor a result: the folder shown.
    await tester.showKeyboard(field);
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pump();
    expect(source.locationReads.single.$1, '/work/alpha');
    source.locationReads.single.$2.completion.completeError(StateError('no'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    // Typing goes back to the search, and the button to the typed path.
    await tester.enterText(field, '/opt/other');
    await tester.pump();
    expect(find.byKey(const ValueKey('project-picker-browse')), findsOneWidget);
    await tester.tap(button);
    await tester.pump();
    expect(source.locationReads.last.$1, '/opt/other');
    source.locationReads.last.$2.completion.complete(
      const ProjectRef(HostId('profile_a'), '/opt/other'),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(contexts.active, '/opt/other');
    await _closeApp(tester);
  });

  for (final width in const [360.0, 412.0, 600.0, 839.0, 840.0, 1280.0]) {
    for (final locale in const [Locale('en'), Locale('ar'), Locale('ur')]) {
      for (final scale in const [1.0, 2.0]) {
        testWidgets('the drawer fits $width ${locale.languageCode} ${scale}x', (
          tester,
        ) async {
          final (_, rig, _) = await _open(
            tester,
            size: Size(width, 800),
            locale: locale,
            scale: scale,
            rows: (source) => [
              source.row(
                'one',
                directory:
                    '/home/user/a/very/long/workspace/path/to/project-alpha',
                title: 'One ${'long title '.padRight(120, 'x')}',
              ),
              source.row('two', directory: '/srv/beta', title: 'Two'),
            ],
          );
          final contexts = _contexts(tester);
          final source = rig.sources.single;
          source.activityAnswer = SessionActivity(
            waiting: {source.row('one').info.ref},
          );
          expect(await contexts.openContext('/srv/beta'), isTrue);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('sessions-projects')),
            findsOneWidget,
          );
          expect(contexts.open, hasLength(2));
          await tester.scrollUntilVisible(
            find.byKey(const ValueKey('project-context-/srv/beta')),
            200,
            scrollable: find
                .descendant(
                  of: find.byType(SessionsPage),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tester.scrollUntilVisible(
            find.byKey(
              const ValueKey(
                'project-needs-you-/home/user/a/very/long/workspace/path/to/project-alpha',
              ),
            ),
            200,
            scrollable: find
                .descendant(
                  of: find.byType(SessionsPage),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          expect(tester.takeException(), isNull);
          await _closeApp(tester);
        });
      }
    }
  }
}
