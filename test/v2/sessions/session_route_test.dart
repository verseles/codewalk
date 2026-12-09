import 'package:codewalk/app/app_dependencies.dart';
import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/sessions/project_picker_dialog.dart';
import 'package:codewalk/features/sessions/session_live_page.dart';
import 'package:codewalk/platform/sessions/session_tabs_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_catalog_changes.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../hosts/fakes.dart';
import '../storage/storage_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';
import 'workspace_support.dart';

typedef _Open = ({
  AppDependencies dependencies,
  V2Localizations l10n,
  CatalogRig rig,
  LiveDirectory directory,
});

/// Opens the app on [link] with one saved profile, `profile_a`.
Future<_Open> _open(
  WidgetTester tester,
  String link, {
  Size size = const Size(1280, 800),
  CatalogRig? rig,
  V2MetadataStore? store,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  if (rig == null) {
    rig = CatalogRig();
    addTearDown(rig.dispose);
  }
  await rig.save('a');
  final directory = LiveDirectory();
  final dependencies = createAppDependencies(
    initialLink: Uri.parse(link),
    profileRepository: rig.repository,
    endpointProber: FakeProber(),
    sessionCatalogFactory: rig.create,
    sessionLiveDirectory: () => directory,
    metadataStore: store,
  );
  await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
  await _settle(tester);
  return (
    dependencies: dependencies,
    l10n: dependencies.localizations.current,
    rig: rig,
    directory: directory,
  );
}

/// Lets the frames run out; a spinner never settles.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder get _notice => find.byKey(const ValueKey('session-notice'));

void main() {
  for (final width in [390.0, 1280.0]) {
    testWidgets('one toolbar while session loads and fails at $width', (
      tester,
    ) async {
      final app = await _open(
        tester,
        '/s/profile_a/ses_far',
        size: Size(width, 844),
      );
      expect(find.byType(AppBar), findsOneWidget);
      final source = app.rig.sources.single;
      source.respond(const []);
      await _settle(tester);
      expect(find.byKey(const ValueKey('session-opening')), findsOneWidget);
      expect(find.byType(AppBar), findsOneWidget);
      source.reads.single.$2.completion.completeError(
        const SessionCatalogException(SessionCatalogFailure.connection),
      );
      await _settle(tester);
      expect(find.text(app.l10n.sessionLinkUnreadable), findsOneWidget);
      expect(find.byType(AppBar), findsOneWidget);
      if (width < 600) {
        expect(find.byKey(const ValueKey('workspace-drawer')), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('compact live toolbar survives retained-view rebuilds', (
    tester,
  ) async {
    final platform = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = platform);
    final app = await _open(
      tester,
      '/s/profile_a/ses_one',
      size: const Size(390, 844),
    );
    try {
      final source = app.rig.sources.single;
      source.respond([source.row('one', title: 'One')]);
      await _settle(tester);
      app.directory.grant(source.row('one').info.ref);
      await tester.pump();
      final state = tester.state(find.byType(SessionLivePage));
      for (var round = 0; round < 2; round++) {
        expect(
          find.byKey(const ValueKey('workspace-project-title')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('workspace-pinned-newChat')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('workspace-actions')), findsOneWidget);
        if (round == 0) {
          app.dependencies.sessions!.refresh().ignore();
          await tester.pump();
          source.respond([source.row('one', title: 'Renamed')]);
          await _settle(tester);
          expect(tester.state(find.byType(SessionLivePage)), same(state));
        }
      }
      expect(app.directory.opens, hasLength(1));
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a link to a loaded session opens it beside the list', (
    tester,
  ) async {
    final app = await _open(tester, '/s/profile_a/ses_one');
    // The list follows the server of the link.
    expect(app.dependencies.sessions!.selectedProfile?.id, 'profile_a');
    final source = app.rig.sources.single;
    source.respond([source.row('one', title: 'One')]);
    await _settle(tester);
    expect(find.byType(SessionLivePage), findsOneWidget);
    expect(source.reads, isEmpty);
    expect(find.byKey(const ValueKey('workspace-sidebar')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a row opens the same route a link takes', (tester) async {
    final app = await _open(tester, '/sessions');
    app.dependencies.sessions!.selectProfile('profile_a').ignore();
    await tester.pump();
    final source = app.rig.sources.single;
    final row = source.row('one', title: 'One');
    source.respond([row]);
    await _settle(tester);
    await tester.tap(find.byKey(ValueKey(row.info.ref)));
    await _settle(tester);
    final button = find.byKey(ValueKey('live-open-${row.info.ref.storageKey}'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await _settle(tester);
    expect(app.dependencies.router.state.uri.path, '/s/profile_a/ses_one');
    expect(find.byType(SessionLivePage), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a link to a child opens it without a tab', (tester) async {
    final app = await _open(tester, '/s/profile_a/ses_kid');
    final source = app.rig.sources.single;
    source.respond([
      source.row('parent', title: 'Parent', directory: '/w'),
      source.row('kid', title: 'Kid', directory: '/w', parent: 'parent'),
    ]);
    await _settle(tester);
    expect(find.byType(SessionLivePage), findsOneWidget);
    expect(app.dependencies.sessionTabs!.tabs, isEmpty);
    expect(_notice, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a stale child tab is dropped while the child stays open', (
    tester,
  ) async {
    // A tab an older build saved for the child, selected on its server.
    final backend = FakeMetadataBackend();
    final store = V2MetadataStore(backend: backend);
    const ref = SessionRef(
      HostId('profile_a'),
      HarnessInstanceId('profile_a'),
      'ses_kid',
    );
    backend.values[SessionTabsStore.key] = SessionTabsStore.encode(
      SessionTabsState(
        tabs: const [
          SessionTab(
            ref: ref,
            project: ProjectRef(HostId('profile_a'), '/w'),
            title: 'Kid',
            lastOpenedAtMs: 1,
          ),
        ],
        selected: {const HostId('profile_a'): ref},
      ),
    );
    final app = await _open(tester, '/s/profile_a/ses_kid', store: store);
    final source = app.rig.sources.single;
    source.respond([
      source.row('parent', title: 'Parent', directory: '/w'),
      source.row('kid', title: 'Kid', directory: '/w', parent: 'parent'),
    ]);
    await _settle(tester);
    // The child's conversation stays on screen: only the saved tab leaves,
    // without a notice and without the view being closed.
    expect(find.byType(SessionLivePage), findsOneWidget);
    final page = tester.widget<SessionLivePage>(find.byType(SessionLivePage));
    expect(page.controller.summary.info.title, 'Kid');
    expect(
      app.dependencies.sessionTabs!.tabs.any((tab) => tab.ref == ref),
      isFalse,
    );
    expect(_notice, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a session outside the loaded rows is read from its server', (
    tester,
  ) async {
    final app = await _open(tester, '/s/profile_a/ses_far');
    final source = app.rig.sources.single;
    source.respond([source.row('one')]);
    await _settle(tester);
    expect(find.byType(SessionLivePage), findsNothing);
    final (ref, task) = source.reads.single;
    expect(ref.nativeId, 'ses_far');
    expect(find.byKey(const ValueKey('session-opening')), findsOneWidget);
    task.completion.complete(source.row('far', title: 'Far'));
    await _settle(tester);
    expect(find.byType(SessionLivePage), findsOneWidget);
    final page = tester.widget<SessionLivePage>(find.byType(SessionLivePage));
    expect(page.controller.summary.info.title, 'Far');
    expect(
      find.byKey(const ValueKey('workspace-project-title')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final width in [390.0, 1280.0]) {
    testWidgets('without tabs the toolbar names the session at $width', (
      tester,
    ) async {
      final app = await _open(
        tester,
        '/s/profile_a/ses_far',
        size: Size(width, 844),
      );
      final source = app.rig.sources.single;
      source.respond([source.row('one')]);
      await _settle(tester);
      source.reads.single.$2.completion.complete(
        source.row('far', title: 'Far away'),
      );
      await _settle(tester);
      // With tabs on, the toolbar keeps the project.
      expect(
        find.byKey(const ValueKey('workspace-project-title')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workspace-session-title')),
        findsNothing,
      );
      await tester.longPress(
        find.byKey(const ValueKey('workspace-project-title')),
      );
      await _settle(tester);
      expect(find.text(app.l10n.sessionsActionRename), findsNothing);

      // Without tabs, the session is the title and its project's icon leads
      // it; the icon switches projects (#535).
      app.dependencies.preferences.setShowSessionTabs(false);
      await _settle(tester);
      expect(
        find.byKey(const ValueKey('workspace-project-title')),
        findsNothing,
      );
      final title = find.byKey(const ValueKey('workspace-session-title'));
      expect(tester.widget<Text>(title).data, 'Far away');
      final icon = find.byKey(const ValueKey('workspace-project-icon'));
      expect(
        tester.getRect(icon).right,
        lessThanOrEqualTo(tester.getRect(title).left),
      );
      // A direct read names the title, but cannot invent row actions before
      // the catalog has the session.
      await tester.longPress(title);
      await _settle(tester);
      expect(find.text(app.l10n.sessionsActionRename), findsNothing);

      // A rename read by the list reaches the toolbar.
      app.directory.feeds.last.emit(const SessionCatalogChanged());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      source.respond([source.row('one'), source.row('far', title: 'Renamed')]);
      await _settle(tester);
      expect(tester.widget<Text>(title).data, 'Renamed');

      await tester.longPress(title);
      await _settle(tester);
      expect(find.text(app.l10n.sessionsActionRename), findsOneWidget);
      expect(find.text(app.l10n.sessionsActionDelete), findsOneWidget);
      expect(find.text(app.l10n.sessionTabChangeIconAction), findsNothing);
      await tester.tapAt(Offset.zero);
      await _settle(tester);

      await tester.tap(title, buttons: kSecondaryMouseButton);
      await _settle(tester);
      expect(find.text(app.l10n.sessionsActionRename), findsOneWidget);
      await tester.tap(find.text(app.l10n.sessionsActionRename));
      await _settle(tester);
      expect(find.byType(Dialog), findsOneWidget);
      await tester.tap(find.text(app.l10n.commonCancel));
      await _settle(tester);

      await tester.tap(icon);
      await _settle(tester);
      expect(find.byType(ProjectPickerDialog), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('an untitled session keeps the project title (#535)', (
    tester,
  ) async {
    final app = await _open(tester, '/s/profile_a/ses_far');
    app.dependencies.preferences.setShowSessionTabs(false);
    final source = app.rig.sources.single;
    source.respond([source.row('one')]);
    await _settle(tester);
    source.reads.single.$2.completion.complete(source.row('far', title: ' '));
    await _settle(tester);
    expect(find.byType(SessionLivePage), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace-session-title')), findsNothing);
    expect(
      find.byKey(const ValueKey('workspace-project-title')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a late direct read cannot open the previous endpoint binding', (
    tester,
  ) async {
    final app = await _open(tester, '/s/profile_a/ses_far');
    final oldSource = app.rig.sources.single;
    oldSource.respond(const []);
    await _settle(tester);
    final oldRead = oldSource.reads.single.$2;
    final hosts = app.dependencies.hosts;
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
    await _settle(tester);
    oldRead.completion.complete(
      oldSource.row('far', title: 'Old endpoint title'),
    );
    await _settle(tester);
    expect(find.byType(SessionLivePage), findsNothing);
    final refreshing = app.dependencies.sessions!.refresh();
    await _settle(tester);
    final currentSource = app.rig.sources.last;
    expect(currentSource, isNot(same(oldSource)));
    currentSource.respond(const []);
    await refreshing;
    await _settle(tester);
    currentSource.reads.single.$2.completion.complete(
      currentSource.row('far', title: 'Current endpoint title'),
    );
    await _settle(tester);
    final page = tester.widget<SessionLivePage>(find.byType(SessionLivePage));
    expect(page.controller.profile.bindingRevision, 1);
    expect(page.controller.summary.info.title, 'Current endpoint title');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a read answering another session is not opened', (tester) async {
    final app = await _open(tester, '/s/profile_a/ses_far');
    final source = app.rig.sources.single;
    source.respond(const []);
    await _settle(tester);
    source.reads.single.$2.completion.complete(source.row('other'));
    await _settle(tester);
    expect(find.byType(SessionLivePage), findsNothing);
    expect(find.text(app.l10n.sessionLinkUnreadable), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a missing session says so', (tester) async {
    final app = await _open(tester, '/s/profile_a/ses_gone');
    final source = app.rig.sources.single;
    source.respond(const []);
    await _settle(tester);
    source.reads.single.$2.completion.completeError(
      const SessionCatalogException(SessionCatalogFailure.notFound),
    );
    await _settle(tester);
    expect(find.text(app.l10n.sessionLinkNotFound), findsOneWidget);
    expect(find.byKey(const ValueKey('session-retry')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an unreadable session offers a retry', (tester) async {
    final app = await _open(tester, '/s/profile_a/ses_far');
    final source = app.rig.sources.single;
    source.respond(const []);
    await _settle(tester);
    source.reads.single.$2.completion.completeError(
      const SessionCatalogException(SessionCatalogFailure.connection),
    );
    await _settle(tester);
    expect(find.text(app.l10n.sessionLinkUnreadable), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('session-retry')));
    await _settle(tester);
    expect(source.reads, hasLength(2));
    source.reads.last.$2.completion.complete(source.row('far'));
    await _settle(tester);
    expect(find.byType(SessionLivePage), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a read that wants a login says so', (tester) async {
    final app = await _open(tester, '/s/profile_a/ses_far');
    final source = app.rig.sources.single;
    source.respond(const []);
    await _settle(tester);
    source.reads.single.$2.completion.completeError(
      const SessionCatalogException(
        SessionCatalogFailure.authenticationRequired,
      ),
    );
    await _settle(tester);
    expect(find.text(app.l10n.hostsAuthRequired), findsWidgets);
    // After the login is fixed, the retry reads the list, then the session.
    await tester.tap(find.byKey(const ValueKey('session-retry')));
    await _settle(tester);
    expect(source.reads, hasLength(1));
    source.respond(const []);
    await _settle(tester);
    expect(source.reads, hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the open session stays when the list no longer shows it', (
    tester,
  ) async {
    final app = await _open(tester, '/s/profile_a/ses_one');
    final source = app.rig.sources.single;
    source.respond([source.row('one', title: 'One')]);
    await _settle(tester);
    final ref = source.row('one').info.ref;
    app.directory.grant(ref);
    await tester.pump();
    final state = tester.state(find.byType(SessionLivePage));
    // A refresh, a filter or a page the row is not in.
    app.dependencies.sessions!.refresh().ignore();
    await tester.pump();
    source.respond([source.row('two')]);
    await _settle(tester);
    expect(tester.state(find.byType(SessionLivePage)), same(state));
    expect(app.directory.handles.single.closes, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a reload of the saved servers keeps the open session', (
    tester,
  ) async {
    final app = await _open(tester, '/s/profile_a/ses_one');
    final source = app.rig.sources.single;
    source.respond([source.row('one', title: 'One')]);
    await _settle(tester);
    app.directory.grant(source.row('one').info.ref);
    await tester.pump();
    final state = tester.state(find.byType(SessionLivePage));
    // Opening Servers reloads them, as often as the user opens it.
    for (var i = 0; i < 2; i++) {
      app.dependencies.sessions!.hosts.load().ignore();
      await tester.pump();
      expect(tester.state(find.byType(SessionLivePage)), same(state));
      await _settle(tester);
      expect(app.dependencies.sessions!.selectedProfile?.id, 'profile_a');
    }
    expect(tester.state(find.byType(SessionLivePage)), same(state));
    expect(app.directory.opens, hasLength(1));
    // The lease outlives the reload too.
    expect(app.directory.handles.single.closes, 0);
    expect(app.dependencies.router.state.uri.path, '/s/profile_a/ses_one');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('another server chosen in the list leaves the session', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    final rig = CatalogRig();
    addTearDown(rig.dispose);
    await rig.save('b');
    final app = await _open(tester, '/s/profile_a/ses_one', rig: rig);
    final source = app.rig.sources.last;
    source.respond([source.row('one', title: 'One')]);
    await _settle(tester);
    expect(find.byType(SessionLivePage), findsOneWidget);
    app.dependencies.sessions!.selectProfile('profile_b').ignore();
    await _settle(tester);
    expect(app.dependencies.router.state.uri.path, '/sessions');
    expect(find.byType(SessionLivePage), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a link to an unsaved server says so', (tester) async {
    final app = await _open(tester, '/s/elsewhere/ses_one');
    expect(find.text(app.l10n.sessionLinkUnknownServer), findsOneWidget);
    expect(app.rig.sources, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a server that wants a login says so', (tester) async {
    final app = await _open(tester, '/s/profile_a/ses_one');
    app.rig.sources.single.fail(SessionCatalogFailure.authenticationRequired);
    await _settle(tester);
    expect(_notice, findsOneWidget);
    expect(find.text(app.l10n.hostsAuthRequired), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a compact session keeps the list in a drawer', (tester) async {
    final app = await _open(
      tester,
      '/s/profile_a/ses_one',
      size: const Size(390, 844),
    );
    final source = app.rig.sources.single;
    source.respond([source.row('one', title: 'One')]);
    await _settle(tester);
    expect(find.byType(SessionLivePage), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace-sidebar')), findsNothing);

    // The system back at a root session opens the drawer, and once it is
    // open it sends the app to the background, as the legacy client did.
    final pops = recordSystemPops(tester);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await _settle(tester);
    expect(find.byType(Drawer), findsOneWidget);
    expect(pops, isEmpty);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await _settle(tester);
    expect(pops, ['SystemNavigator.pop']);
    expect(app.dependencies.router.state.uri.path, '/s/profile_a/ses_one');
    expect(find.byType(SessionLivePage), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a resize keeps the open session and its lease', (tester) async {
    final app = await _open(tester, '/s/profile_a/ses_one');
    final source = app.rig.sources.single;
    source.respond([source.row('one', title: 'One')]);
    await _settle(tester);
    final ref = source.row('one').info.ref;
    app.directory.grant(ref);
    await tester.pump();
    final state = tester.state(find.byType(SessionLivePage));

    tester.view.physicalSize = const Size(390, 844);
    await _settle(tester);
    expect(tester.state(find.byType(SessionLivePage)), same(state));
    expect(app.directory.opens, hasLength(1));
    expect(app.directory.handles.single.closes, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('switching tabs keeps each open session live', (tester) async {
    final platform = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = platform);
    final app = await _open(tester, '/s/profile_a/ses_one');
    final source = app.rig.sources.single;
    source.respond([source.row('one'), source.row('two')]);
    await _settle(tester);
    final one = source.row('one').info.ref;
    final two = source.row('two').info.ref;
    final first = app.directory.grant(one);
    await tester.pump();

    app.dependencies.router.go('/s/profile_a/ses_two');
    await _settle(tester);
    app.directory.grant(two);
    await tester.pump();
    app.dependencies.router.go('/s/profile_a/ses_one');
    await _settle(tester);
    // The first session kept its lease; nothing opened it again.
    expect(app.directory.opens, hasLength(2));
    expect(first.closes, 0);
    final tabs = app.dependencies.sessionTabs!;
    expect([for (final tab in tabs.tabs) tab.ref], [one, two]);
    expect(tabs.selectedFor(one.host), one);
    await tester.pumpWidget(const SizedBox.shrink());
    // Closing the app closes every lease.
    expect(first.closes, 1);
  });

  testWidgets('the shown session deleted on its server closes its view', (
    tester,
  ) async {
    final platform = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = platform);
    final app = await _open(tester, '/s/profile_a/ses_one');
    final source = app.rig.sources.single;
    source.respond([source.row('one', title: 'One')]);
    await _settle(tester);
    final handle = app.directory.grant(source.row('one').info.ref);
    await tester.pump();
    expect(find.byType(SessionLivePage), findsOneWidget);
    // A refresh no longer lists it, and the server says it is gone.
    app.dependencies.sessions!.refresh().ignore();
    await tester.pump();
    source.respond(const []);
    await _settle(tester);
    source.reads.single.$2.completion.completeError(
      const SessionCatalogException(SessionCatalogFailure.notFound),
    );
    await _settle(tester);
    expect(find.byType(SessionLivePage), findsNothing);
    expect(find.text(app.l10n.sessionLinkNotFound), findsOneWidget);
    // Its tab is gone too, and the workspace says why.
    expect(find.text(app.l10n.sessionTabsRemoved), findsOneWidget);
    expect(handle.closes, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a shown session whose tab closes here stays shown', (
    tester,
  ) async {
    final platform = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = platform);
    final app = await _open(tester, '/s/profile_a/ses_one');
    final source = app.rig.sources.single;
    source.respond([source.row('one', title: 'One')]);
    await _settle(tester);
    final ref = source.row('one').info.ref;
    app.directory.grant(ref);
    await _settle(tester);
    final tabs = app.dependencies.sessionTabs!;
    expect(tabs.tabs.map((tab) => tab.ref), [ref]);
    // Closed here, not lost on its server: the session stays on screen.
    final (:removed, next: _, unpinned: _) = await tabs.close(ref);
    expect(removed, isTrue);
    await _settle(tester);
    expect(tabs.tabs, isEmpty);
    expect(tabs.deleted(ref), isFalse);
    expect(find.byType(SessionLivePage), findsOneWidget);
    expect(find.text(app.l10n.sessionLinkNotFound), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'a late server deletion also closes an already removed tab view',
    (tester) async {
      final platform = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = platform);
      final app = await _open(tester, '/s/profile_a/ses_one');
      final source = app.rig.sources.single;
      source.respond([source.row('one', title: 'One')]);
      await _settle(tester);
      final ref = source.row('one').info.ref;
      app.directory.grant(ref);
      await _settle(tester);
      app.dependencies.sessions!.refresh().ignore();
      await tester.pump();
      source.respond(const []);
      await _settle(tester);
      final read = source.reads.single.$2;
      final tabs = app.dependencies.sessionTabs!;
      expect((await tabs.close(ref)).removed, isTrue);
      await _settle(tester);
      expect(find.byType(SessionLivePage), findsOneWidget);
      read.completion.completeError(
        const SessionCatalogException(SessionCatalogFailure.notFound),
      );
      await _settle(tester);
      expect(tabs.deleted(ref), isTrue);
      expect(find.text(app.l10n.sessionLinkNotFound), findsOneWidget);
      expect(find.byType(SessionLivePage), findsNothing);
      expect(tabs.isWarm(ref), isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('a kept session shows its new title', (tester) async {
    final app = await _open(tester, '/s/profile_a/ses_one');
    final source = app.rig.sources.single;
    source.respond([source.row('one', title: 'Old')]);
    await _settle(tester);
    app.directory.grant(source.row('one').info.ref);
    await tester.pump();
    app.dependencies.router.go('/sessions');
    await _settle(tester);
    app.dependencies.sessions!.refresh().ignore();
    await tester.pump();
    source.respond([source.row('one', title: 'Renamed')]);
    await _settle(tester);
    app.dependencies.router.go('/s/profile_a/ses_one');
    await _settle(tester);
    expect(app.directory.opens, hasLength(1));
    final page = tester.widget<SessionLivePage>(find.byType(SessionLivePage));
    expect(page.controller.summary.info.title, 'Renamed');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a rename reaches the session on screen', (tester) async {
    final app = await _open(tester, '/s/profile_a/ses_one');
    final source = app.rig.sources.single;
    source.respond([source.row('one', title: 'Old')]);
    await _settle(tester);
    app.directory.grant(source.row('one').info.ref);
    await tester.pump();
    app.dependencies.sessions!.refresh().ignore();
    await tester.pump();
    source.respond([source.row('one', title: 'Renamed')]);
    await _settle(tester);
    final page = tester.widget<SessionLivePage>(find.byType(SessionLivePage));
    expect(page.controller.summary.info.title, 'Renamed');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
