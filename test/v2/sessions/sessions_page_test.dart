import 'dart:async';

import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/app/workspace_chrome_controller.dart';
import 'package:codewalk/features/sessions/project_context_list.dart';
import 'package:codewalk/features/sessions/session_ownership.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_catalog_changes.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../hosts/fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';
import 'workspace_support.dart';

/// Opens the toolbar's overflow menu, closing the list drawer first.
Future<void> _openToolbarMenu(WidgetTester tester) async {
  final scaffold = tester.firstState<ScaffoldState>(find.byType(Scaffold));
  if (scaffold.isDrawerOpen) scaffold.closeDrawer();
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('workspace-actions')));
  await tester.pumpAndSettle();
}

void main() {
  for (final size in [const Size(390, 844), const Size(1280, 800)]) {
    for (final locale in V2Localizations.supportedLocales) {
      testWidgets(
        'catalog selection, paging and metadata at $size/${locale.languageCode}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final rig = CatalogRig();
          await rig.save('a');
          final dependencies = createAppDependencies(
            initialLink: Uri(path: '/sessions'),
            profileRepository: rig.repository,
            endpointProber: FakeProber(),
            sessionCatalogFactory: rig.create,
            sessionLiveDirectory: LiveDirectory.new,
          );
          dependencies.preferences.setLocale(locale);
          await tester.pumpWidget(
            CodeWalkV2Bootstrap(dependencies: dependencies),
          );
          await showSessionList(tester);
          final controller = dependencies.sessions!;
          final l10n = dependencies.localizations.current;
          // The single saved server opens without being chosen.
          expect(controller.selectedProfile?.id, 'profile_a');
          final source = rig.sources.single;
          source.respond([
            source.row(
              'first',
              title: '',
              directory:
                  '/a/very/long/workspace/path/that/should/ellipsize/in/the/compact/layout',
            ),
          ], next: 'A');
          await tester.pumpAndSettle();
          expect(find.text(l10n.sessionExportUntitled), findsOneWidget);
          // Unknown ownership omits the subtitle in every locale and size (#508).
          expect(find.text(l10n.sessionsOwnershipUnknown), findsNothing);
          expect(
            find.byKey(
              ValueKey(
                'session-ownership-${source.row('first').info.ref.storageKey}',
              ),
            ),
            findsNothing,
          );
          final more = find.byKey(const ValueKey('sessions-more'));
          // The list is built lazily, so it scrolls until the control is
          // built and shown.
          await tester.scrollUntilVisible(
            more,
            200,
            scrollable: find
                .ancestor(
                  of: find.byKey(const ValueKey('sessions-profile')),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tester.pumpAndSettle();
          await tester.tap(more);
          await tester.pump();
          source.respond([source.row('second')]);
          await tester.pumpAndSettle();
          expect(controller.sessions, hasLength(2));
          expect(
            Directionality.of(tester.element(find.byType(Scaffold))),
            {'ar', 'ur'}.contains(locale.languageCode)
                ? TextDirection.rtl
                : TextDirection.ltr,
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          expect(source.closes, 1);
          rig.dispose();
        },
      );
    }
  }

  testWidgets(
    'empty hosts, auth recovery and source failures remain actionable',
    (tester) async {
      final rig = CatalogRig();
      final dependencies = createAppDependencies(
        profileRepository: rig.repository,
        endpointProber: FakeProber(),
        sessionCatalogFactory: rig.create,
      );
      await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
      await tester.pumpAndSettle();
      expect(
        find.text(dependencies.localizations.current.serversNoServersFound),
        findsOneWidget,
      );
      await _openToolbarMenu(tester);
      await tester.tap(find.widgetWithText(MenuItemButton, 'Servers'));
      await tester.pumpAndSettle();
      expect(dependencies.router.state.uri.path, '/hosts');
      await rig.save('a');
      await dependencies.hosts.load();
      dependencies.router.go('/sessions');
      await showSessionList(tester);
      final read = dependencies.sessions!.selectProfile('profile_a');
      rig.sources.single.fail(SessionCatalogFailure.authenticationRequired);
      await read;
      await tester.pumpAndSettle();
      // The list says why, and the chat beside it keeps the ways out.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace-sidebar')),
          matching: find.text(
            dependencies.localizations.current.hostsAuthRequired,
          ),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('workspace-retry')), findsOneWidget);
      // Servers stays a way out in the toolbar, as the list's link was.
      await _openToolbarMenu(tester);
      expect(find.widgetWithText(MenuItemButton, 'Servers'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        find.text(dependencies.localizations.current.sessionsEmpty),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      rig.dispose();
    },
  );

  testWidgets('long plaintext title and 2x text scale fit compact RTL layout', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final rig = CatalogRig();
    await rig.save('a');
    final dependencies = createAppDependencies(
      profileRepository: rig.repository,
      endpointProber: FakeProber(),
      sessionCatalogFactory: rig.create,
      sessionLiveDirectory: LiveDirectory.new,
    );
    dependencies.preferences.setLocale(const Locale('ar'));
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: CodeWalkV2Bootstrap(dependencies: dependencies),
      ),
    );
    await showSessionList(tester);
    final read = dependencies.sessions!.selectProfile('profile_a');
    final source = rig.sources.single;
    final title = '**not markdown** ${'long '.padRight(400, 'x')}';
    const directory =
        '/a/very/long/workspace/path/that/should/ellipsize/in/the/compact/layout';
    source.respond([source.row('one', title: title, directory: directory)]);
    await read;
    await tester.pumpAndSettle();
    // At 2x the header takes most of the compact viewport, so the row is
    // scrolled into view before it is tapped.
    await tester.scrollUntilVisible(
      find.byKey(ValueKey(source.row('one').info.ref)),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text(title), findsOneWidget);
    // The group header is laid out at 2x, and its path is always read
    // left-to-right, so the separators do not reorder in a right-to-left
    // locale. A path too long for the row keeps its trailing folders.
    final path = tester.widget<Text>(
      find.descendant(
        of: find.byWidgetPredicate(
          (widget) => widget is StartEllipsisPath && widget.path == directory,
        ),
        matching: find.byType(Text),
      ),
    );
    expect(path.textDirection, TextDirection.ltr);
    expect(path.data, startsWith('…'));
    expect(path.data, endsWith('/layout'));
    expect(path.semanticsLabel, directory);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    rig.dispose();
  });

  testWidgets('a session created elsewhere appears without a manual refresh', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final rig = CatalogRig();
    final directory = LiveDirectory();
    await rig.save('a');
    final dependencies = createAppDependencies(
      initialLink: Uri(path: '/sessions'),
      profileRepository: rig.repository,
      endpointProber: FakeProber(),
      sessionCatalogFactory: rig.create,
      sessionLiveDirectory: () => directory,
    );
    await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
    await showSessionList(tester);
    final controller = dependencies.sessions!;
    final l10n = dependencies.localizations.current;
    final source = rig.sources.single;
    source.respond([source.row('first')]);
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey(source.row('first').info.ref)), findsOneWidget);

    // A session starts elsewhere: the endpoint's stream reports it and the
    // list re-reads itself, without a manual refresh.
    directory.feeds.last.emit(const SessionCatalogChanged());
    // The catalog debounces the re-read; the clock has to pass it.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    source.respond([
      source.row('first'),
      source.row(
        'second',
        ownership: OwnershipInfo.known(
          OwnershipKind.hostOwned,
          proof: OwnershipProof(
            source: 'adapterObservation',
            observedAt: DateTime.now(),
          ),
        ),
      ),
    ]);
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey(source.row('second').info.ref)), findsOneWidget);
    expect(controller.sessions, hasLength(2));
    // The label follows the rows the server just returned; unknown is omitted.
    expect(find.text(l10n.sessionsOwnershipHostOwned), findsOneWidget);
    expect(find.text(l10n.sessionsOwnershipUnknown), findsNothing);
    expect(
      find.byKey(
        ValueKey(
          'session-ownership-${source.row('first').info.ref.storageKey}',
        ),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    rig.dispose();
  });

  testWidgets(
    'a failed re-read keeps the rows and only the workspace notice says it '
    'is syncing',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final rig = CatalogRig();
      final directory = LiveDirectory();
      await rig.save('a');
      // The notice waits on the app clock, which the test moves.
      var now = DateTime.utc(2026, 11, 29, 12);
      final dependencies = createAppDependencies(
        initialLink: Uri(path: '/sessions'),
        profileRepository: rig.repository,
        endpointProber: FakeProber(),
        sessionCatalogFactory: rig.create,
        sessionLiveDirectory: () => directory,
        sessionClock: () => now,
      );
      await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
      await showSessionList(tester);
      final l10n = dependencies.localizations.current;
      final source = rig.sources.single;
      source.respond([source.row('first')]);
      await tester.pumpAndSettle();
      expect(find.text(l10n.chatBadgeSyncing), findsNothing);

      directory.feeds.last.emit(const SessionCatalogChanged());
      // The catalog debounces the re-read; the clock has to pass it.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      // A re-read in flight is routine: the create waits for it, and the
      // sidebar does not explain why (#532).
      expect(
        dependencies.sessions!.createReason,
        SessionActionReason.listNotCurrent,
      );
      expect(find.text(l10n.sessionsActionUnavailableList), findsNothing);
      source.fail(SessionCatalogFailure.connection);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // A failure the list recovers from by itself shows nothing at first
      // (#562).
      expect(find.text(l10n.chatBadgeSyncing), findsNothing);
      now = now.add(syncAlertAfter);
      await tester.pump(syncAlertAfter);
      // Once it lasts, the workspace notice says it in plain words; the
      // sidebar repeats no stale or endpoint wording below it (#532).
      expect(find.text(l10n.chatBadgeSyncing), findsOneWidget);
      expect(find.text(l10n.liveStale), findsNothing);
      expect(find.text(l10n.sessionsActionUnavailableList), findsNothing);
      // The server row keeps the top of the sidebar and the notice comes
      // below it, instead of pushing it down (#533).
      final settings = tester.getRect(
        find.byKey(const ValueKey('sidebar_settings_icon_button')),
      );
      final notice = tester.getRect(
        find.byKey(const ValueKey('workspace-drawer-notice')),
      );
      expect(settings.top, 8);
      expect(settings.bottom, lessThanOrEqualTo(notice.top));
      expect(
        find.byKey(ValueKey(source.row('first').info.ref)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      rig.dispose();
    },
  );

  testWidgets('the row shows only the ownership its adapter proved', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final rig = CatalogRig();
    await rig.save('a');
    final dependencies = createAppDependencies(
      initialLink: Uri(path: '/sessions'),
      profileRepository: rig.repository,
      endpointProber: FakeProber(),
      sessionCatalogFactory: rig.create,
      sessionLiveDirectory: LiveDirectory.new,
    );
    await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
    await showSessionList(tester);
    final l10n = dependencies.localizations.current;
    final source = rig.sources.single;
    final observedAt = DateTime.now();
    OwnershipInfo proven(OwnershipKind kind) => OwnershipInfo.known(
      kind,
      proof: OwnershipProof(
        source: 'adapterObservation',
        observedAt: observedAt,
      ),
    );
    source.respond([
      source.row(
        'live',
        title: 'Live',
        ownership: proven(OwnershipKind.liveShared),
      ),
      source.row(
        'host',
        title: 'Host',
        ownership: proven(OwnershipKind.hostOwned),
      ),
      source.row(
        'saved',
        title: 'Saved',
        ownership: proven(OwnershipKind.savedHistory),
      ),
      source.row(
        'elsewhere',
        title: 'Elsewhere',
        ownership: proven(OwnershipKind.runningElsewhere),
      ),
      source.row('plain', title: 'Plain'),
    ]);
    await tester.pumpAndSettle();
    // Shared is the usual case, so it says nothing.
    expect(find.text(l10n.sessionsOwnershipLiveShared), findsNothing);
    expect(find.text(l10n.sessionsOwnershipHostOwned), findsOneWidget);
    expect(find.text(l10n.sessionsOwnershipSavedHistory), findsOneWidget);
    expect(find.text(l10n.sessionsOwnershipRunningElsewhere), findsOneWidget);
    // The session the adapter did not prove omits the ownership subtitle (#508).
    expect(find.text(l10n.sessionsOwnershipUnknown), findsNothing);
    expect(
      find.byKey(
        ValueKey(
          'session-ownership-${source.row('plain').info.ref.storageKey}',
        ),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    rig.dispose();
  });

  testWidgets(
    'a list that is not the current answer omits the ownership subtitle',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      // The automatic re-read keeps a cooldown on the session clock.
      var clock = DateTime.now().toUtc();
      final rig = CatalogRig();
      final directory = LiveDirectory();
      await rig.save('a');
      final dependencies = createAppDependencies(
        initialLink: Uri(path: '/sessions'),
        profileRepository: rig.repository,
        endpointProber: FakeProber(),
        sessionCatalogFactory: rig.create,
        sessionLiveDirectory: () => directory,
        sessionClock: () => clock,
      );
      await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
      await showSessionList(tester);
      final l10n = dependencies.localizations.current;
      final source = rig.sources.single;
      SessionSummary fresh() => source.row(
        'fresh',
        title: 'Fresh',
        ownership: OwnershipInfo.known(
          OwnershipKind.hostOwned,
          proof: OwnershipProof(
            source: 'adapterObservation',
            observedAt: clock,
          ),
        ),
      );
      source.respond([fresh()]);
      await tester.pumpAndSettle();
      // The stream connected while the first read was open, so the list reads
      // once more to cover that gap. pumpAndSettle does not drain a debounce
      // that has no frame scheduled.
      await tester.pump(const Duration(milliseconds: 300));
      expect(source.tasks, hasLength(2));
      source.respond([fresh()]);
      await tester.pumpAndSettle();
      // The proof is fresh, so the row shows the ownership it proved.
      expect(find.text(l10n.sessionsOwnershipHostOwned), findsOneWidget);

      // A refresh in flight (the shortcut's, since the toolbar has none): the
      // rows are not the endpoint's current answer, so the label is omitted.
      unawaited(dependencies.sessions!.refresh());
      await tester.pump();
      expect(find.text(l10n.sessionsOwnershipUnknown), findsNothing);
      expect(find.text(l10n.sessionsOwnershipHostOwned), findsNothing);
      expect(
        find.byKey(
          ValueKey('session-ownership-${fresh().info.ref.storageKey}'),
        ),
        findsNothing,
      );
      source.respond([fresh()]);
      await tester.pumpAndSettle();
      expect(find.text(l10n.sessionsOwnershipHostOwned), findsOneWidget);

      // A failed re-read marks the list as behind: same omission. The
      // automatic re-read waits for its cooldown.
      clock = clock.add(const Duration(seconds: 3));
      directory.feeds.last.emit(const SessionCatalogChanged());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      source.fail(SessionCatalogFailure.connection);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // The list recovers quietly (#562), but it is not current.
      expect(dependencies.sessions!.behind, isTrue);
      expect(find.text(l10n.sessionsOwnershipUnknown), findsNothing);
      expect(find.text(l10n.sessionsOwnershipHostOwned), findsNothing);
      expect(
        find.byKey(
          ValueKey('session-ownership-${fresh().info.ref.storageKey}'),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      rig.dispose();
    },
  );

  testWidgets('the label stops when its proof goes stale', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var clock = DateTime.utc(2026, 10, 20, 12);
    final rig = CatalogRig();
    await rig.save('a');
    final dependencies = createAppDependencies(
      initialLink: Uri(path: '/sessions'),
      profileRepository: rig.repository,
      endpointProber: FakeProber(),
      sessionCatalogFactory: rig.create,
      sessionLiveDirectory: LiveDirectory.new,
      sessionClock: () => clock,
    );
    await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
    await showSessionList(tester);
    final l10n = dependencies.localizations.current;
    final source = rig.sources.single;
    source.respond([
      source.row(
        'proven',
        title: 'Proven',
        ownership: OwnershipInfo.known(
          OwnershipKind.hostOwned,
          proof: OwnershipProof(
            source: 'adapterObservation',
            observedAt: clock,
          ),
        ),
      ),
    ]);
    await tester.pumpAndSettle();
    expect(find.text(l10n.sessionsOwnershipHostOwned), findsOneWidget);

    // The proof leaves its freshness window. The list wakes up at the
    // deadline, without any catalog event or user interaction, and the label
    // is omitted.
    clock = clock.add(const Duration(minutes: 6));
    await tester.pump(const Duration(minutes: 6));
    expect(find.text(l10n.sessionsOwnershipUnknown), findsNothing);
    expect(find.text(l10n.sessionsOwnershipHostOwned), findsNothing);
    expect(
      find.byKey(
        ValueKey(
          'session-ownership-${source.row('proven').info.ref.storageKey}',
        ),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    rig.dispose();
  });

  testWidgets('the label stops exactly when its proof goes stale', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var clock = DateTime.utc(2026, 10, 20, 12);
    final rig = CatalogRig();
    await rig.save('a');
    final dependencies = createAppDependencies(
      initialLink: Uri(path: '/sessions'),
      profileRepository: rig.repository,
      endpointProber: FakeProber(),
      sessionCatalogFactory: rig.create,
      sessionLiveDirectory: LiveDirectory.new,
      sessionClock: () => clock,
    );
    await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
    await showSessionList(tester);
    final l10n = dependencies.localizations.current;
    final source = rig.sources.single;
    source.respond([
      source.row(
        'proven',
        title: 'Proven',
        ownership: OwnershipInfo.known(
          OwnershipKind.hostOwned,
          proof: OwnershipProof(
            source: 'adapterObservation',
            observedAt: clock,
          ),
        ),
      ),
    ]);
    await tester.pumpAndSettle();
    expect(find.text(l10n.sessionsOwnershipHostOwned), findsOneWidget);

    // The exact instant the proof leaves its window. The label is omitted
    // and the deadline timer drains: it must not re-arm itself at
    // the boundary, which would keep the list awake forever.
    clock = clock.add(
      sessionOwnershipProofMaxAge + const Duration(microseconds: 1),
    );
    await tester.pump(const Duration(minutes: 6));
    expect(find.text(l10n.sessionsOwnershipUnknown), findsNothing);
    expect(find.text(l10n.sessionsOwnershipHostOwned), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text(l10n.sessionsOwnershipUnknown), findsNothing);
    expect(find.text(l10n.sessionsOwnershipHostOwned), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    rig.dispose();
  });

  testWidgets('the list groups the sessions by their project', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final rig = CatalogRig();
    await rig.save('a');
    final dependencies = createAppDependencies(
      initialLink: Uri(path: '/sessions'),
      profileRepository: rig.repository,
      endpointProber: FakeProber(),
      sessionCatalogFactory: rig.create,
      sessionLiveDirectory: LiveDirectory.new,
    );
    await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
    await showSessionList(tester);
    final l10n = dependencies.localizations.current;
    final source = rig.sources.single;
    source.respond([
      source.row('one', directory: '/work/alpha', title: 'One'),
      source.row('two', directory: '/work/beta', title: 'Two'),
      source.row('three', directory: '/work/alpha', title: 'Three'),
    ], next: 'A');
    await tester.pumpAndSettle();

    // One header per project, in the order the server returned the groups.
    expect(find.text('alpha'), findsOneWidget);
    expect(find.text('beta'), findsOneWidget);
    expect(find.text('/work/alpha'), findsOneWidget);
    expect(find.text('/work/beta'), findsOneWidget);
    expect(find.text('One'), findsOneWidget);
    expect(find.text('Two'), findsNothing);
    expect(find.text('Three'), findsOneWidget);
    // The sessions the server did not attribute share one marked group.
    expect(find.text(l10n.sessionsUnknownProject), findsNothing);

    // The grouping is recomputed from the loaded rows: a page that appends a
    // row to an earlier group keeps that row inside its group.
    final more = find.byKey(const ValueKey('sessions-more'));
    await tester.ensureVisible(more);
    await tester.tap(more);
    await tester.pump();
    source.respond([
      source.row('four', directory: '/work/alpha', title: 'Four'),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('alpha'), findsOneWidget);
    expect(find.text('beta'), findsOneWidget);
    expect(find.text('Four'), findsOneWidget);
    expect(find.text('One'), findsOneWidget);
    // The order is the projected order: the alpha group keeps its rows
    // together, the beta group follows it, and the row the later page added
    // stays inside the alpha group. Only the first group shows its rows.
    double topOf(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(topOf('alpha'), lessThan(topOf('One')));
    expect(topOf('One'), lessThan(topOf('Three')));
    expect(topOf('Three'), lessThan(topOf('Four')));
    expect(topOf('Four'), lessThan(topOf('beta')));
    expect(find.text('Two'), findsNothing);

    // Choosing the other project shows its sessions instead.
    await tester.tap(find.byKey(const ValueKey('session-project-/work/beta')));
    await tester.pumpAndSettle();
    expect(find.text('One'), findsNothing);
    expect(topOf('alpha'), lessThan(topOf('beta')));
    expect(topOf('beta'), lessThan(topOf('Two')));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    rig.dispose();
  });

  testWidgets('a session moved elsewhere changes its group', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final rig = CatalogRig();
    final directory = LiveDirectory();
    await rig.save('a');
    final dependencies = createAppDependencies(
      initialLink: Uri(path: '/sessions'),
      profileRepository: rig.repository,
      endpointProber: FakeProber(),
      sessionCatalogFactory: rig.create,
      sessionLiveDirectory: () => directory,
    );
    await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
    await showSessionList(tester);
    final source = rig.sources.single;
    source.respond([source.row('one', directory: '/work/alpha', title: 'One')]);
    await tester.pumpAndSettle();
    // The feed opens after the first read.
    await tester.pump(const Duration(milliseconds: 10));
    expect(find.text('alpha'), findsOneWidget);

    // The endpoint moved the session: the re-read puts it in the new group.
    directory.feeds.last.emit(const SessionCatalogChanged());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    source.respond([source.row('one', directory: '/work/beta', title: 'One')]);
    await tester.pumpAndSettle();
    expect(find.text('beta'), findsOneWidget);
    expect(find.text('alpha'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    rig.dispose();
  });

  testWidgets('the sessions the server did not attribute keep a marked group', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final rig = CatalogRig();
    await rig.save('a');
    final dependencies = createAppDependencies(
      initialLink: Uri(path: '/sessions'),
      profileRepository: rig.repository,
      endpointProber: FakeProber(),
      sessionCatalogFactory: rig.create,
      sessionLiveDirectory: LiveDirectory.new,
    );
    await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
    await showSessionList(tester);
    final l10n = dependencies.localizations.current;
    final source = rig.sources.single;
    source.respond([
      source.row('one', directory: '/work/alpha', title: 'One'),
      source.row('two', title: 'Two'),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('alpha'), findsOneWidget);
    expect(find.text(l10n.sessionsUnknownProject), findsOneWidget);
    expect(find.text('Two'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('session-project-')));
    await tester.pumpAndSettle();
    expect(find.text('Two'), findsOneWidget);
    expect(find.text('One'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    rig.dispose();
  });
  group('children', () {
    Future<(CatalogSource, V2Localizations, LiveDirectory)> openList(
      WidgetTester tester, {
      Size size = const Size(390, 844),
      Locale? locale,
      double scale = 1,
      DateTime Function()? clock,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final rig = CatalogRig();
      addTearDown(rig.dispose);
      final directory = LiveDirectory();
      await rig.save('a');
      final dependencies = createAppDependencies(
        initialLink: Uri(path: '/sessions'),
        profileRepository: rig.repository,
        endpointProber: FakeProber(),
        sessionCatalogFactory: rig.create,
        sessionLiveDirectory: () => directory,
        sessionClock: clock,
      );
      if (locale != null) dependencies.preferences.setLocale(locale);
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: CodeWalkV2Bootstrap(dependencies: dependencies),
        ),
      );
      await showSessionList(tester);
      return (
        rig.sources.single,
        dependencies.localizations.current,
        directory,
      );
    }

    for (final size in [const Size(390, 844), const Size(1280, 800)]) {
      for (final locale in [const Locale('en'), const Locale('ar')]) {
        testWidgets('a child is never drawn at $size/${locale.languageCode}', (
          tester,
        ) async {
          final (source, l10n, _) = await openList(
            tester,
            size: size,
            locale: locale,
          );
          source.respond([
            source.row(
              'grand',
              directory: '/work/alpha',
              title: 'Grand',
              parent: 'child',
            ),
            source.row(
              'child',
              directory: '/work/alpha',
              title: 'Child',
              parent: 'root',
            ),
            source.row('root', directory: '/work/alpha', title: 'Root'),
          ]);
          await tester.pumpAndSettle();
          expect(find.text('Root'), findsOneWidget);
          expect(find.text('Child'), findsNothing);
          expect(find.text('Grand'), findsNothing);
          expect(
            find.byKey(ValueKey(source.row('child').info.ref)),
            findsNothing,
          );
          expect(
            find.byKey(ValueKey(source.row('grand').info.ref)),
            findsNothing,
          );
          expect(find.text(l10n.sessionsChildSession), findsNothing);
          expect(find.text(l10n.sessionsChildParentElsewhere), findsNothing);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        });
      }
    }

    testWidgets('the project counts only the conversations it lists', (
      tester,
    ) async {
      final (source, l10n, _) = await openList(tester);
      source.respond([
        source.row('root', directory: '/work/alpha', title: 'Root'),
        source.row(
          'child',
          directory: '/work/alpha',
          title: 'Child',
          parent: 'root',
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Root'), findsOneWidget);
      expect(find.text('Child'), findsNothing);
      // The count names the primary sessions, so the child is not in it.
      expect(find.text('2'), findsNothing);
      expect(find.text('1'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a child whose parent is on the next page is not drawn', (
      tester,
    ) async {
      final (source, l10n, _) = await openList(tester);
      source.respond([
        source.row('c', directory: '/work/alpha', title: 'Child', parent: 'p'),
      ], next: 'A');
      await tester.pumpAndSettle();
      expect(find.text('Child'), findsNothing);
      expect(find.text(l10n.sessionsChildParentElsewhere), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('the live re-read never draws a child', (tester) async {
      // The automatic re-read keeps a cooldown on the session clock.
      var now = DateTime.utc(2026, 10, 20, 12);
      final (source, l10n, directory) = await openList(
        tester,
        clock: () => now,
      );
      source.respond([
        source.row('root', directory: '/work/alpha', title: 'Root'),
      ]);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 10));

      // A subagent child was created: the quiet re-read leaves the list as
      // it was, because a child is never a row.
      directory.feeds.last.emit(const SessionCatalogChanged());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      source.respond([
        source.row(
          'child',
          directory: '/work/alpha',
          title: 'Child',
          parent: 'root',
        ),
        source.row('root', directory: '/work/alpha', title: 'Root'),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Root'), findsOneWidget);
      expect(find.text('Child'), findsNothing);
      expect(find.text(l10n.sessionsLoading), findsNothing);
      expect(find.text(l10n.sessionsPreviousResults), findsNothing);

      // The root keeps its own actions.
      await tester.longPress(find.text('Root'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.sessionsActionRename), findsOneWidget);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      // The parent is gone from the next answer: the child goes with it.
      // The automatic re-read waits for its cooldown.
      now = now.add(const Duration(seconds: 3));
      directory.feeds.last.emit(const SessionCatalogChanged());
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      source.respond([
        source.row(
          'child',
          directory: '/work/alpha',
          title: 'Child',
          parent: 'root',
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Child'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
