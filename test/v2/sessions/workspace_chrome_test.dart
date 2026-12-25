import 'dart:async';

import 'package:codewalk/app/live_wake.dart';
import 'package:codewalk/app/workspace_chrome.dart';
import 'package:codewalk/app/workspace_chrome_controller.dart';
import 'package:codewalk/features/hosts/endpoint_health_controller.dart';
import 'package:codewalk/features/sessions/session_activity_reader.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/features/sessions/session_tabs_controller.dart';
import 'package:codewalk/features/settings/apk_update_controller.dart';
import 'package:codewalk/features/settings/update_check_controller.dart';
import 'package:codewalk/platform/sessions/session_tabs_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
import 'package:codewalk/shared/releases/apk_integrity.dart';
import 'package:codewalk/shared/releases/apk_update.dart';
import 'package:codewalk/shared/releases/app_version.dart';
import 'package:codewalk/shared/releases/release_source.dart';
import 'package:codewalk/shared/releases/update_selector.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_activity.dart';
import 'package:codewalk/shared/sessions/session_catalog_changes.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/theme/app_surface_tokens.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../hosts/fakes.dart';
import '../storage/storage_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';

final class _Rig {
  _Rig(WidgetTester tester, {bool feed = false, Duration? liveMinInterval}) {
    catalog = CatalogRig(
      actions: actions,
      withFeed: feed,
      liveMinInterval: liveMinInterval ?? Duration.zero,
    );
    health = EndpointHealthController(
      hosts: catalog.hosts,
      now: () => tester.binding.clock.now().toUtc(),
    );
    tabs = SessionTabsController(
      catalog: catalog.sessions,
      store: SessionTabsStore(
        store: V2MetadataStore(backend: FakeMetadataBackend()),
      ),
    );
    chrome = WorkspaceChromeController(
      health: health,
      catalog: catalog.sessions,
      tabs: tabs,
    );
  }
  final actions = FakeActionSource();
  late final CatalogRig catalog;
  late final EndpointHealthController health;
  late final SessionTabsController tabs;
  late final WorkspaceChromeController chrome;
  late SessionSummary current;

  Future<void> start(WidgetTester tester, {bool attention = false}) async {
    await catalog.save('a');
    await catalog.save('b');
    await catalog.sessions.initialize();
    await tabs.initialize();
    final selecting = catalog.sessions.selectProfile('profile_a');
    final source = catalog.sources.single;
    current = source.row('current', directory: '/work/a');
    final reply = source.row('reply', directory: '/work/a');
    final other = source.row('elsewhere', directory: '/work/b');
    final error = source.row('error', directory: '/work/a');
    SessionSummary failed(SessionSummary row) => SessionSummary(
      info: row.info,
      execution: const ExecutionState(
        kind: OpenValue.known(ExecutionKind.idle),
        lastOutcome: ExecutionOutcome(
          OpenValue.known(ExecutionOutcomeKind.failed),
        ),
      ),
    );
    source.respond([
      current,
      if (attention) ...[reply, failed(error), failed(other)],
    ]);
    await selecting;
    catalog.sessions.selectProject(current.info.project!);
    if (attention) {
      actions.viewStates[reply.info.ref.storageKey] = SessionViewState.unread;
    }
    chrome.locationChanged('/s/profile_a/ses_current');
    health.start(foreground: true);
    await tester.pump();
    // Later automatic reads stay pending; the test owns all observations.
    (catalog.hosts.prober as FakeProber).pendingResult =
        Completer<EndpointAssessment>().future;
  }

  void observe(EndpointStatus status) {
    final profile = catalog.sessions.selectedProfile!;
    catalog.hosts.observeAssessment(
      profile,
      catalog.hosts.credentialFor(profile)!,
      EndpointAssessment(status),
    );
  }

  void dispose() {
    chrome.dispose();
    tabs.dispose();
    health.dispose();
    catalog.dispose();
  }
}

void main() {
  testWidgets('a conversation in a worktree alerts with its project', (
    tester,
  ) async {
    final rig = _Rig(tester);
    addTearDown(rig.dispose);
    await rig.start(tester, attention: true);
    rig.chrome.locationChanged('/s/profile_a/ses_error');
    expect(rig.chrome.badge.kind, isNot(WorkspaceBadgeKind.error));
    rig.catalog.sessions.families.replace({
      '/work/a': SessionFamily(projectId: 'p1', checkouts: const ['/work/b']),
    });
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.error);
    expect(rig.chrome.badge.session?.nativeId, 'ses_elsewhere');
    await tester.pump(const Duration(seconds: 1));
  });

  test('a conversation without a title is named as untitled', () {
    final l = V2LocalizationsEn();
    for (final kind in [
      WorkspaceBadgeKind.error,
      WorkspaceBadgeKind.needsInput,
      WorkspaceBadgeKind.unread,
    ]) {
      expect(
        workspaceBadgeText(l, WorkspaceBadge(kind)),
        contains(l.sessionExportUntitled),
      );
      expect(
        workspaceBadgeText(l, WorkspaceBadge(kind, title: 'Login')),
        contains('Login'),
      );
    }
  });

  testWidgets('a list catching up shows nothing and a server back retries it', (
    tester,
  ) async {
    final rig = _Rig(
      tester,
      feed: true,
      liveMinInterval: const Duration(minutes: 1),
    );
    await rig.start(tester);
    final recovery = LiveRecovery(
      health: rig.health,
      catalog: rig.catalog.sessions,
      tabs: rig.tabs,
    );
    final source = rig.catalog.sources.single;
    // A zero debounce still needs the fake clock to move.
    Future<void> tick() => tester.pump(const Duration(milliseconds: 10));
    // The catch-up read that follows the feed opening.
    await tick();
    expect(source.tasks, hasLength(2));
    source.respond([rig.current]);
    await tick();
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);

    // The feed reconnects (a re-read waits out its minute) and drops.
    rig.catalog.feed.emit(const SessionCatalogConnection(true));
    await tick();
    rig.catalog.feed.emit(const SessionCatalogConnection(false));
    await tick();
    expect(rig.catalog.sessions.behind, isTrue);
    // The list recovers by itself: a normal catch-up shows nothing (#562).
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
    final reads = source.tasks.length;

    // The server stops answering, then answers again: the list retries
    // now instead of waiting out its minute.
    rig.observe(EndpointStatus.unreachable);
    await tick();
    expect(source.tasks, hasLength(reads));
    rig.observe(EndpointStatus.compatible);
    await tick();
    expect(source.tasks, hasLength(reads + 1));
    source.respond([rig.current]);
    await tick();
    // The list read, but its feed is still down: still nothing so soon.
    expect(rig.catalog.sessions.behind, isTrue);
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
    // The feed reconnects and a wake re-reads: the list is current again.
    rig.catalog.feed.emit(const SessionCatalogConnection(true));
    await tick();
    recovery.retry();
    await tick();
    source.respond([rig.current]);
    await tick();
    expect(rig.catalog.sessions.behind, isFalse);
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
    recovery.dispose();
    rig.dispose();
  });

  testWidgets('a head read waiting to retry shows only after 30 s', (
    tester,
  ) async {
    final rig = _Rig(tester, liveMinInterval: const Duration(minutes: 1));
    await rig.start(tester);
    final source = rig.catalog.sources.single;
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
    // The head read fails for a passing cause: the list retries by itself
    // after a wait, and the hamburger shows it (#467).
    final read = rig.catalog.sessions.refresh();
    source.fail(SessionCatalogFailure.connection);
    await read;
    await tester.pump();
    expect(rig.catalog.sessions.behind, isFalse);
    expect(rig.catalog.sessions.retrying, isTrue);
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
    await tester.pump(syncAlertAfter);
    // Still failing after 30 s: a neutral notice, never red (#562).
    expect(rig.catalog.sessions.retrying, isTrue);
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.syncAlert);
    rig.dispose();
  });

  testWidgets('warning waits seven seconds of grace then five of debounce', (
    tester,
  ) async {
    final rig = _Rig(tester);
    try {
      await rig.start(tester);
      rig.observe(EndpointStatus.unreachable);
      // The resume grace is 7 s (#503).
      await tester.pump(const Duration(seconds: 6));
      expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
      await tester.pump(const Duration(seconds: 1));
      expect(rig.chrome.badge.kind, WorkspaceBadgeKind.serverAlert);
      await tester.pump(const Duration(seconds: 4));
      expect(rig.chrome.warningRevision, 0);
      await tester.pump(const Duration(seconds: 1));
      expect(rig.chrome.warningRevision, 1);
      expect(rig.chrome.takeWarning()?.id, 'profile_a');
      expect(rig.chrome.takeWarning(), isNull);
      await tester.pump(const Duration(seconds: 30));
      expect(rig.chrome.warningRevision, 1);
    } finally {
      rig.dispose();
    }
  });

  testWidgets('recovery cancels a warning during its debounce', (tester) async {
    final rig = _Rig(tester);
    try {
      await rig.start(tester);
      rig.observe(EndpointStatus.unreachable);
      await tester.pump(const Duration(seconds: 9));
      rig.observe(EndpointStatus.compatible);
      await tester.pump(const Duration(seconds: 20));
      expect(rig.chrome.warningRevision, 0);
      expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
    } finally {
      rig.dispose();
    }
  });

  testWidgets('background cancels warnings and resume starts a new grace', (
    tester,
  ) async {
    final rig = _Rig(tester);
    try {
      await rig.start(tester);
      rig.observe(EndpointStatus.unreachable);
      await tester.pump(const Duration(seconds: 8));
      rig.health.setForeground(false);
      await tester.pump(const Duration(seconds: 30));
      expect(rig.chrome.warningRevision, 0);
      expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
      rig.health.setForeground(true);
      expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
      await tester.pump(const Duration(seconds: 11));
      expect(rig.chrome.warningRevision, 0);
      await tester.pump(const Duration(seconds: 1));
      expect(rig.chrome.warningRevision, 1);
    } finally {
      rig.dispose();
    }
  });

  testWidgets('switching servers cancels the old endpoint warning', (
    tester,
  ) async {
    final rig = _Rig(tester);
    try {
      await rig.start(tester);
      rig.observe(EndpointStatus.unreachable);
      await tester.pump(const Duration(seconds: 9));
      final selecting = rig.catalog.sessions.selectProfile('profile_b');
      rig.catalog.sources.last.respond([]);
      await selecting;
      await tester.pump(const Duration(seconds: 20));
      expect(rig.chrome.warningRevision, 0);
      expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
    } finally {
      rig.dispose();
    }
  });

  testWidgets(
    'one badge prioritizes server alert, current-project error, then unread',
    (tester) async {
      final rig = _Rig(tester);
      try {
        await rig.start(tester, attention: true);
        expect(rig.chrome.badge.kind, WorkspaceBadgeKind.error);
        expect(rig.chrome.badge.session?.nativeId, 'ses_error');
        rig.chrome.locationChanged('/s/profile_a/ses_error');
        expect(rig.chrome.badge.kind, WorkspaceBadgeKind.unread);
        expect(rig.chrome.badge.session?.nativeId, 'ses_reply');
        rig.observe(EndpointStatus.unreachable);
        await tester.pump(liveResumeGrace);
        expect(rig.chrome.badge.kind, WorkspaceBadgeKind.serverAlert);
        await tester.pumpWidget(
          ListenableProvider<WorkspaceChromeController?>.value(
            value: rig.chrome,
            child: MaterialApp(
              home: Scaffold(
                body: Column(
                  children: [
                    WorkspaceMenuButton(openDrawer: () {}),
                    const WorkspaceDrawerNotice(),
                  ],
                ),
              ),
            ),
          ),
        );
        expect(
          find.byKey(const ValueKey('workspace-badge-serverAlert')),
          findsOneWidget,
        );
        expect(find.text('Server connection needs attention.'), findsOneWidget);
        expect(find.byIcon(Symbols.close), findsNothing);
        rig.observe(EndpointStatus.compatible);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('workspace-badge-unread')),
          findsOneWidget,
        );
        expect(find.text('"reply" has a new reply.'), findsOneWidget);
      } finally {
        rig.dispose();
      }
    },
  );

  testWidgets(
    'resume sync has its own badge while server health stays online',
    (tester) async {
      final rig = _Rig(tester);
      try {
        await rig.start(tester);
        final directory = LiveDirectory();
        final live = rig.tabs.live(
          rig.current.info.ref,
          () => SessionLiveController(
            hosts: rig.catalog.hosts,
            health: rig.health,
            profile: profile('a'),
            summary: rig.current,
            directory: directory,
          ),
        );
        final opening = live.start();
        final handle = directory.grant(live.session);
        await opening;
        void emit(SessionLivePhase phase) => handle.emit(
          SessionLiveView(
            session: live.session,
            phase: phase,
            state: liveState(live.session),
          ),
        );
        emit(SessionLivePhase.live);
        await tester.pump();
        rig.health.setForeground(false);
        rig.health.setForeground(true);
        emit(SessionLivePhase.reconnecting);
        await tester.pump();
        expect(
          rig.health.view(profile('a')).status,
          EndpointHealthStatus.online,
        );
        // Catching up after a resume shows nothing at first (#562).
        expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
        await tester.pump(const Duration(seconds: 29));
        expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
        await tester.pump(const Duration(seconds: 1));
        expect(rig.chrome.badge.kind, WorkspaceBadgeKind.syncAlert);
        await tester.pumpWidget(
          ListenableProvider<WorkspaceChromeController?>.value(
            value: rig.chrome,
            child: MaterialApp(
              home: Scaffold(body: WorkspaceMenuButton(openDrawer: () {})),
            ),
          ),
        );
        // A slow sync is a neutral dot, never the red alert.
        final dot = tester.widget<Icon>(
          find.byKey(const ValueKey('workspace-badge-syncAlert')),
        );
        expect(
          dot.color,
          Theme.of(
            tester.element(find.byType(WorkspaceMenuButton)),
          ).colorScheme.onSurfaceVariant,
        );
        expect(
          workspaceBadgeText(V2LocalizationsEn(), rig.chrome.badge),
          V2LocalizationsEn().chatBadgeSyncing,
        );
        expect(
          rig.health.view(profile('a')).status,
          EndpointHealthStatus.online,
        );
        expect(
          rig.chrome.badge.session,
          live.session,
          reason: 'an escalated sync notice leads to its conversation',
        );
        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => const Scaffold(body: WorkspaceDrawerNotice()),
            ),
            GoRoute(
              path: '/s/:host/:session',
              builder: (_, state) => Scaffold(
                body: Text('Conversation ${state.pathParameters['session']}'),
              ),
            ),
            GoRoute(
              path: '/hosts',
              builder: (_, _) => const Scaffold(body: Text('Servers')),
            ),
          ],
        );
        try {
          await tester.pumpWidget(
            ListenableProvider<WorkspaceChromeController?>.value(
              value: rig.chrome,
              child: MaterialApp.router(routerConfig: router),
            ),
          );
          await tester.tap(
            find.byKey(const ValueKey('workspace-drawer-notice')),
          );
          await tester.pumpAndSettle();
          expect(
            find.text('Conversation ${live.session.nativeId}'),
            findsOneWidget,
          );
          expect(find.text('Servers'), findsNothing);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          router.dispose();
        }
        emit(SessionLivePhase.live);
        await tester.pump();
        expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
      } finally {
        rig.dispose();
      }
    },
  );

  testWidgets(
    'excludes child and stale >1h unread sessions, fills dots, and surfaces cached APK quick-install badge and drawer tile',
    (tester) async {
      final rig = _Rig(tester);
      try {
        await rig.start(tester);
        final source = rig.catalog.sources.single;
        final now = tester.binding.clock.now().toUtc();
        final childUnread = source.row(
          'child',
          directory: '/work/a',
          parent: 'current',
          view: SessionViewMarker(
            idleAt: now.subtract(const Duration(minutes: 5)),
          ),
        );
        final staleUnread = source.row(
          'old',
          directory: '/work/a',
          view: SessionViewMarker(
            idleAt: now.subtract(const Duration(hours: 2)),
          ),
        );
        final freshUnread = source.row(
          'fresh',
          directory: '/work/a',
          view: SessionViewMarker(
            idleAt: now.subtract(const Duration(minutes: 10)),
          ),
        );
        rig.actions.viewStates[childUnread.info.ref.storageKey] =
            SessionViewState.unread;
        rig.actions.viewStates[staleUnread.info.ref.storageKey] =
            SessionViewState.unread;

        final refresh = rig.catalog.sessions.refresh();
        source.respond([rig.current, childUnread, staleUnread]);
        await refresh;
        await tester.pump();
        // Child and >1h stale unread sessions do not badge the idle hamburger.
        expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);

        // A fresh (<1h) root unread session badges until its 1h window expires.
        rig.actions.viewStates[freshUnread.info.ref.storageKey] =
            SessionViewState.unread;
        final refresh2 = rig.catalog.sessions.refresh();
        source.respond([rig.current, childUnread, staleUnread, freshUnread]);
        await refresh2;
        await tester.pump();
        expect(rig.chrome.badge.kind, WorkspaceBadgeKind.unread);
        await tester.pump(const Duration(minutes: 51));
        expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);

        // Cached APK update outranks unread/idle and exposes one-tap install in drawer.
        final store = _MiniApkStore();
        final installer = _MiniApkInstaller();
        final checks = UpdateCheckController(
          source: _EmptyReleaseSource(),
          store: V2MetadataStore(backend: FakeMetadataBackend()),
          installedVersion: () async => '2.1.0',
          target: UpdateTarget.androidArm64,
        );
        final apkUpdates = ApkUpdateController(
          fetcher: _MiniApkFetcher(store),
          installer: installer,
          fileStore: store,
          checks: checks,
          installedBuildNumber: () async => '1',
          packageName: () async => codewalkAndroidApplicationId,
          isForeground: () => true,
        );
        final updateChrome = WorkspaceChromeController(
          health: rig.health,
          catalog: rig.catalog.sessions,
          tabs: rig.tabs,
          apkUpdates: apkUpdates,
          updates: checks,
        )..locationChanged('/s/profile_a/ses_current');
        addTearDown(() {
          updateChrome.dispose();
          apkUpdates.dispose();
          checks.dispose();
          unawaited(installer.close());
        });

        await apkUpdates.start(
          UpdateCandidate(
            tag: 'v2.2.0',
            version: AppVersion.tryParse('2.2.0')!,
            assetUrl: Uri.parse(
              'https://github.com/verseles/codewalk/releases/download/v2.2.0/codewalk-android-arm64.apk',
            ),
          ),
        );
        // Simulate user cancelling confirmation so APK remains ready in cache.
        installer.signalsController.add(ApkInstallSignal.aborted);
        await tester.pump();
        expect(apkUpdates.hasPendingCachedUpdate, isTrue);
        expect(updateChrome.badge.kind, WorkspaceBadgeKind.updateReady);

        await tester.pumpWidget(
          ListenableProvider<WorkspaceChromeController?>.value(
            value: updateChrome,
            child: MaterialApp(
              home: Scaffold(
                body: Column(
                  children: [
                    WorkspaceMenuButton(openDrawer: () {}),
                    const WorkspaceUpdateButton(),
                    const WorkspaceDrawerNotice(),
                  ],
                ),
              ),
            ),
          ),
        );
        expect(
          find.byKey(const ValueKey('workspace-badge-updateReady')),
          findsOneWidget,
        );
        expect(find.text('Update downloaded. Tap to install.'), findsOneWidget);
        // The sidebar's green icon offers it too (#631).
        final icon = find.byKey(const ValueKey('sidebar_update_icon_button'));
        expect(icon, findsOneWidget);
        expect(
          tester
              .widget<Icon>(
                find.descendant(of: icon, matching: find.byType(Icon)),
              )
              .color,
          Theme.of(tester.element(icon)).surfaceTokens.statusOnline,
        );
        // Its tooltip names the version it installs.
        expect(tester.widget<IconButton>(icon).tooltip, contains('2.2.0'));
        final opensBefore = installer.opens;
        await tester.tap(find.byKey(const ValueKey('workspace-drawer-notice')));
        await tester.pump();
        expect(installer.opens, opensBefore + 1);
        // The icon installs it the same way.
        installer.signalsController.add(ApkInstallSignal.aborted);
        await tester.pump();
        await tester.tap(icon);
        await tester.pump();
        expect(installer.opens, opensBefore + 2);
      } finally {
        rig.dispose();
      }
    },
  );

  testWidgets('a conversation waiting in another open project badges the menu '
      '(#668)', (tester) async {
    final rig = _Rig(tester);
    await rig.start(tester);
    final sessions = rig.catalog.sessions;
    final source = rig.catalog.sources.single;
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    final child = source.row('kid', directory: '/work/b', parent: 'elsewhere');
    final waiting = source.row('elsewhere', directory: '/work/b');
    final own = source.row('own', directory: '/work/a');
    final failed = SessionSummary(
      info: source.row('failed', directory: '/work/a').info,
      execution: const ExecutionState(
        kind: OpenValue.known(ExecutionKind.idle),
        lastOutcome: ExecutionOutcome(
          OpenValue.known(ExecutionOutcomeKind.failed),
        ),
      ),
    );

    /// Reads the server's [rows] and shows /work/a, with /work/b open too.
    Future<void> show(List<SessionSummary> rows) async {
      sessions.setDirectory(null);
      final read = sessions.refresh();
      source.respond(rows);
      await read;
      sessions
        ..setOpenDirectories(['/work/a', '/work/b'])
        ..setDirectory('/work/a');
      await settle();
    }

    // A sub-agent's request badges its main conversation (#685).
    source.activityAnswer = SessionActivity(waiting: {child.info.ref});
    await show([rig.current, own, child, waiting]);
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.needsInput);
    expect(rig.chrome.badge.session, waiting.info.ref);
    expect(rig.chrome.badge.title, waiting.info.title);
    source.activityAnswer = const SessionActivity(waiting: {});
    await show([rig.current, own, child, waiting]);
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);

    source.activityAnswer = SessionActivity(waiting: {waiting.info.ref});
    await show([rig.current, own, child, waiting]);
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.needsInput);
    expect(rig.chrome.badge.session, waiting.info.ref);
    // Not while it is the one on screen.
    rig.chrome.locationChanged('/s/profile_a/ses_elsewhere');
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
    rig.chrome.locationChanged('/s/profile_a/ses_current');

    // The shown project comes first: its own waiting one, then its failure.
    source.activityAnswer = SessionActivity(
      waiting: {waiting.info.ref, own.info.ref},
    );
    await sessions.refresh();
    await settle();
    expect(rig.chrome.badge.session, own.info.ref);
    await show([rig.current, own, waiting, failed]);
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.error);
    expect(rig.chrome.badge.session, failed.info.ref);

    // One no list holds is read on its own and badges too.
    final deep = source.row('deep', directory: '/work/b');
    source.activityAnswer = SessionActivity(waiting: {deep.info.ref});
    await show([rig.current, own, waiting]);
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
    source.reads
        .singleWhere((read) => read.$1 == deep.info.ref)
        .$2
        .completion
        .complete(deep);
    await settle();
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.needsInput);
    expect(rig.chrome.badge.session, deep.info.ref);
    rig.dispose();
  });

  testWidgets('a sub-agent badges its main conversation, not on screen '
      '(#685)', (tester) async {
    final rig = _Rig(tester);
    await rig.start(tester);
    final source = rig.catalog.sources.single;
    final main = source.row('main', directory: '/work/a');
    final [kid, sibling, grandkid] = [
      for (final (id, parent) in [
        ('kid', 'main'),
        ('sibling', 'main'),
        ('grandkid', 'kid'),
      ])
        source.row(id, directory: '/work/a', parent: parent),
    ];
    final failed = SessionSummary(
      info: source.row('failed', directory: '/work/a', parent: 'main').info,
      execution: const ExecutionState(
        kind: OpenValue.known(ExecutionKind.idle),
        lastOutcome: ExecutionOutcome(
          OpenValue.known(ExecutionOutcomeKind.failed),
        ),
      ),
    );
    Future<void> waits(Set<SessionSummary> rows) async {
      source.activityAnswer = SessionActivity(
        waiting: {for (final row in rows) row.info.ref},
      );
      final read = rig.catalog.sessions.refresh();
      source.respond([rig.current, main, kid, sibling, grandkid, failed]);
      await read;
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    // Neither its failure nor its unread mark rises.
    rig.actions.viewStates[kid.info.ref.storageKey] = SessionViewState.unread;
    await waits({});
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);

    await waits({grandkid});
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.needsInput);
    expect(rig.chrome.badge.session, main.info.ref);
    // Its request is on screen, there or in its main conversation.
    rig.chrome.locationChanged('/s/profile_a/ses_grandkid');
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
    rig.chrome.locationChanged('/s/profile_a/ses_main');
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
    // So is it in the conversation between them (#679).
    rig.chrome.locationChanged('/s/profile_a/ses_kid');
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);

    // A sibling's request is not.
    await waits({kid, sibling});
    rig.chrome.locationChanged('/s/profile_a/ses_kid');
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.needsInput);
    expect(rig.chrome.badge.session, main.info.ref);
    await waits({kid});
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
    rig.dispose();
  });

  testWidgets('an archived conversation never badges the menu (#673)', (
    tester,
  ) async {
    final rig = _Rig(tester);
    await rig.start(tester);
    final sessions = rig.catalog.sessions;
    final source = rig.catalog.sources.single;
    final at = DateTime.utc(2026);
    final waiting = source.row('waits', directory: '/work/a', archivedAt: at);
    final other = source.row('other', directory: '/work/b', archivedAt: at);
    final unread = source.row(
      'unread',
      directory: '/work/a',
      view: SessionViewMarker(idleAt: rig.health.now),
      archivedAt: at,
    );
    final failed = SessionSummary(
      info: source.row('failed', directory: '/work/a').info,
      archivedAt: at,
      execution: const ExecutionState(
        kind: OpenValue.known(ExecutionKind.idle),
        lastOutcome: ExecutionOutcome(
          OpenValue.known(ExecutionOutcomeKind.failed),
        ),
      ),
    );
    rig.actions.viewStates[unread.info.ref.storageKey] =
        SessionViewState.unread;
    source.activityAnswer = SessionActivity(
      waiting: {waiting.info.ref, other.info.ref},
    );
    final read = sessions.refresh();
    source.respond([rig.current, waiting, unread, failed, other]);
    await read;
    sessions
      ..setOpenDirectories(['/work/a', '/work/b'])
      ..setDirectory('/work/a');
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(sessions.loadedSessions, hasLength(4));
    expect(sessions.waitsForUser(waiting), isTrue);
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
    rig.dispose();
  });

  testWidgets('an open view badges a waiting session only while it is not '
      'stale (#668)', (tester) async {
    final rig = _Rig(tester);
    await rig.start(tester);
    final source = rig.catalog.sources.single;
    final own = source.row('own', directory: '/work/a');
    source.activityAnswer = const SessionActivity(running: {}, waiting: {});
    final read = rig.catalog.sessions.refresh();
    source.respond([rig.current, own]);
    await read;
    final directory = LiveDirectory();
    final live = rig.tabs.live(
      own.info.ref,
      () => SessionLiveController(
        hosts: rig.catalog.hosts,
        health: rig.health,
        profile: profile('a'),
        summary: own,
        directory: directory,
      ),
    );
    final opening = live.start();
    final handle = directory.grant(live.session);
    await opening;
    Future<void> emit({
      required bool stale,
      ExecutionState execution = const ExecutionState(
        kind: OpenValue.known(ExecutionKind.waitingForInput),
      ),
    }) async {
      handle.emit(
        SessionLiveView(
          session: live.session,
          phase: SessionLivePhase.live,
          stale: stale,
          state: liveState(live.session, execution: execution),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    await emit(stale: false);
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.needsInput);
    expect(rig.chrome.badge.session, own.info.ref);
    await emit(stale: true);
    expect(rig.tabs.liveExecution(own.info.ref), isNull);
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);

    // A failure is an outcome: it stays while the view syncs again.
    const failed = ExecutionState(
      kind: OpenValue.known(ExecutionKind.idle),
      lastOutcome: ExecutionOutcome(
        OpenValue.known(ExecutionOutcomeKind.failed),
      ),
    );
    for (final stale in [false, true]) {
      await emit(stale: stale, execution: failed);
      expect(rig.chrome.badge.kind, WorkspaceBadgeKind.error);
    }
    rig.dispose();
  });

  testWidgets('a project whose waiting is unknown is asked for once more '
      '(#668)', (tester) async {
    final rig = _Rig(tester);
    await rig.start(tester);
    final sessions = rig.catalog.sessions;
    final source = rig.catalog.sources.single;
    final waiting = source.row('elsewhere', directory: '/work/b');
    final read = sessions.refresh();
    source.respond([rig.current, waiting]);
    await read;
    // /work/b misses its deadline.
    source.activityAnswer = SessionActivity(
      directories: const {'/work/a'},
      waiting: {waiting.info.ref},
    );
    sessions
      ..setOpenDirectories(['/work/a', '/work/b'])
      ..setDirectory('/work/a');
    await tester.pump(const Duration(seconds: 1));
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.none);
    final asked = source.activityRequests.length;
    await tester.pump(SessionActivityReader.missingRetry);
    await tester.pump();
    expect(source.activityRequests, hasLength(asked + 1));
    // It still misses: nothing more until an event.
    await tester.pump(const Duration(minutes: 5));
    expect(source.activityRequests, hasLength(asked + 1));

    source.activityAnswer = SessionActivity(
      directories: const {'/work/a'},
      waiting: {waiting.info.ref},
    );
    await sessions.refresh();
    await tester.pump(const Duration(seconds: 1));
    source.activityAnswer = SessionActivity(waiting: {waiting.info.ref});
    await tester.pump(SessionActivityReader.missingRetry);
    await tester.pump();
    expect(rig.chrome.badge.kind, WorkspaceBadgeKind.needsInput);
    expect(rig.chrome.badge.session, waiting.info.ref);
    rig.dispose();
  });
}

class _EmptyReleaseSource implements ReleaseSource {
  @override
  ReleaseSourceTask start({String? until}) => _EmptyReleaseTask();
  @override
  void close() {}
}

class _EmptyReleaseTask implements ReleaseSourceTask {
  @override
  Future<ReleaseSourceResult> get result async =>
      const ReleaseSourceResult.success('[]');
  @override
  void cancel() {}
}

class _MiniApkStore implements ApkFileStore {
  final Map<String, String> files = {};
  @override
  Future<String> partPath(String tag) async => '/tmp/$tag.part';
  @override
  Future<String> finalPath(String tag) async => '/tmp/$tag.apk';
  @override
  Future<void> rename(String from, String to) async {
    files[to] = files[from] ?? '';
    files.remove(from);
  }

  @override
  Future<void> delete(String path) async => files.remove(path);
  @override
  Future<bool> exists(String path) async => files.containsKey(path);
  @override
  Future<String?> sha256(String path) async => files[path];
  @override
  Future<void> writeSidecar(ApkCachedRecord record) async {}
  @override
  Future<ApkCachedRecord?> restoreCached({
    required int installedBuildNumber,
  }) async => null;
  @override
  Future<void> cleanupStale({int? installedBuildNumber}) async {}
}

class _MiniApkFetcher implements ApkAssetFetcher {
  _MiniApkFetcher(this.store);
  final _MiniApkStore store;
  static const _sha =
      '64d338107e0175b26d25343ed00af2a01ac009c9286c16c9f1aed32ac7c58f5b';
  @override
  Future<String> fetchText(Uri uri, {int maxBytes = 256 * 1024}) async {
    if (uri.path.endsWith('SHA256SUMS')) {
      return '$_sha  codewalk-android-arm64.apk\n';
    }
    return '{"schema":1,"tag":"v2.2.0","version":"2.2.0","assets":{"codewalk-android-arm64.apk":{"abi":"arm64-v8a","application_id":"com.verseles.codewalk","sha256":"$_sha","signer_sha256":"$codewalkAndroidSignerSha256","size":10,"version_code":2,"version_name":"2.2.0"}}}';
  }

  @override
  Future<ApkDownloadResult> download(
    Uri uri,
    String partPath, {
    required void Function(int received, int? total) onProgress,
    required bool Function() isCancelled,
    int? expectedBytes,
    String? expectedSha256,
  }) async {
    store.files[partPath] = _sha;
    return const ApkDownloadResult(bytes: 10, sha256: _sha);
  }

  @override
  void close() {}
  @override
  void cancelActive() {}
}

class _MiniApkInstaller implements ApkInstaller {
  int opens = 0;
  // ignore: close_sinks
  final StreamController<ApkInstallSignal> signalsController =
      StreamController<ApkInstallSignal>.broadcast();
  Future<void> close() => signalsController.close();
  @override
  Stream<ApkInstallSignal> get signals => signalsController.stream;
  @override
  Future<ApkInstallOutcome> open(
    String path, {
    int? versionCode,
    String? tag,
    String? notificationTitle,
    String? notificationBody,
    String? notificationChannel,
  }) async {
    opens++;
    return ApkInstallOutcome.committed;
  }

  @override
  Future<void> clearPendingMarker() async {}
}
