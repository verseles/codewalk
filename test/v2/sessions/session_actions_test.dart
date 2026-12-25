import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk/app/app_dependencies.dart';
import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/sessions/session_actions_menu.dart';
import 'package:codewalk/features/sessions/sessions_controller.dart';
import 'package:codewalk/platform/sessions/session_action_source_connected.dart';
import 'package:codewalk/platform/sessions/session_tabs_store.dart';
import 'package:codewalk/platform/sessions/workspace_draft_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_catalog_changes.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk/shared/sessions/session_title.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../hosts/fakes.dart';
import '../storage/storage_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';
import 'title_fakes.dart';
import 'workspace_support.dart';

void main() {
  late FakeActionSource actions;
  late LiveDirectory live;
  late AppDependencies app;

  Future<
    (CatalogSource source, V2Localizations l10n, SessionsController controller)
  >
  open(
    WidgetTester tester, {
    List<SessionSummary> Function(CatalogSource source)? rows,
    SessionActionSupport support = const SessionActionSupport(
      SessionActionReason.none,
    ),
    Map<String, SessionViewState> viewStates = const {},
    int? children = 0,
    Iterable<String> offers = SessionActionCapabilities.keys,
  }) async {
    actions = FakeActionSource(endpointSupport: support, offers: offers);
    final rig = CatalogRig();
    await rig.save('a');
    live = LiveDirectory();
    final metadata = V2MetadataStore(backend: FakeMetadataBackend());
    final dependencies = app = createAppDependencies(
      metadataStore: metadata,
      sessionClock: () => tester.binding.clock.now(),
      workspaceDraftStore: WorkspaceDraftStore(
        payloads: PreferencesPayloadStore(metadata),
        index: metadata,
      ),
      initialLink: Uri(path: '/sessions'),
      profileRepository: rig.repository,
      endpointProber: FakeProber(),
      sessionCatalogFactory: rig.create,
      sessionLiveDirectory: () => live,
      sessionActionFactory: (profile, credential) => actions,
    );
    await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
    await showSessionList(tester);
    final source = rig.sources.single;
    actions.viewStates.addAll(viewStates);
    actions.children = children;
    source.respond(rows?.call(source) ?? [source.row('first', title: 'First')]);
    await tester.pumpAndSettle();
    // The project context opened on the rows above; later reads are driven
    // by hand.
    source.autoContexts = false;
    return (source, dependencies.localizations.current, dependencies.sessions!);
  }

  testWidgets('the row offers the actions without filter or hide', (
    tester,
  ) async {
    final (source, l10n, _) = await open(tester);
    expect(find.byKey(const ValueKey('sessions-filter')), findsNothing);
    expect(find.text('First'), findsOneWidget);
    await tester.tap(
      find.byKey(
        ValueKey('session-actions-${source.row('first').info.ref.storageKey}'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.sessionsActionRename), findsOneWidget);
    expect(find.text(l10n.sessionsActionFork), findsOneWidget);
    expect(find.text(l10n.sessionsActionDelete), findsOneWidget);
    expect(find.text(l10n.sessionsActionHide), findsNothing);
    expect(find.text(l10n.sessionsActionUnhide), findsNothing);
  });

  testWidgets('the mark as viewed entry needs an unread row', (tester) async {
    final (source, l10n, _) = await open(tester);
    await tester.tap(
      find.byKey(
        ValueKey('session-actions-${source.row('first').info.ref.storageKey}'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.sessionsActionMarkViewed), findsNothing);
  });

  testWidgets('the unread mark follows the endpoint epochs', (tester) async {
    final (source, l10n, _) = await open(tester, viewStates: {});
    final key = source.row('first').info.ref.storageKey;
    // The endpoint's marker arrives with the row: the catch-up read that
    // follows the feed's opening returns it.
    actions.viewStates[key] = SessionViewState.unread;
    await tester.pump(const Duration(milliseconds: 300));
    expect(source.tasks, hasLength(2));
    source.respond([source.row('first', title: 'First')]);
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('session-unread-$key')), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('session-actions-$key')));
    await tester.pumpAndSettle();
    expect(find.text(l10n.sessionsActionMarkViewed), findsOneWidget);
    await tester.tap(find.text(l10n.sessionsActionMarkViewed));
    await tester.pumpAndSettle();
    expect(actions.calls, contains('markViewed'));
  });

  testWidgets('an unavailable action is disabled with its reason', (
    tester,
  ) async {
    final (source, l10n, _) = await open(
      tester,
      support: const SessionActionSupport(
        SessionActionReason.versionUnverified,
      ),
    );
    final key = source.row('first').info.ref.storageKey;
    await tester.tap(find.byKey(ValueKey('session-actions-$key')));
    await tester.pumpAndSettle();
    final item = tester.widget<PopupMenuItem<SessionRowAction>>(
      find.ancestor(
        of: find.text(l10n.sessionsActionRename),
        matching: find.byType(PopupMenuItem<SessionRowAction>),
      ),
    );
    expect(item.enabled, isFalse);
    // Every unavailable native entry carries the reason.
    expect(find.text(l10n.sessionsActionUnavailableVersion), findsWidgets);
  });

  testWidgets('a list whose read failed says so instead of a sync', (
    tester,
  ) async {
    final (source, l10n, sessions) = await open(tester);
    final key = source.row('first').info.ref.storageKey;
    unawaited(sessions.refresh());
    await tester.pump();
    // A failure that is not retried by itself: promising a sync would leave
    // the user waiting for one that never comes (#532).
    source.fail(SessionCatalogFailure.incompatibleResponse);
    await tester.pumpAndSettle();
    expect(sessions.failure, SessionCatalogFailure.incompatibleResponse);
    await tester.tap(find.byKey(ValueKey('session-actions-$key')));
    await tester.pumpAndSettle();
    final item = tester.widget<PopupMenuItem<SessionRowAction>>(
      find.ancestor(
        of: find.text(l10n.sessionsActionRename),
        matching: find.byType(PopupMenuItem<SessionRowAction>),
      ),
    );
    expect(item.enabled, isFalse);
    expect(find.text(l10n.sessionsActionUnavailableList), findsNothing);
    expect(
      find.descendant(
        of: find.byType(PopupMenuItem<SessionRowAction>),
        matching: find.text(l10n.sessionsReadFailed),
      ),
      findsWidgets,
    );
  });

  testWidgets('a rename sends the new title', (tester) async {
    final (source, l10n, _) = await open(tester);
    final row = source.row('first', title: 'First');
    await tester.tap(
      find.byKey(ValueKey('session-actions-${row.info.ref.storageKey}')),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.sessionsActionRename), findsOneWidget);
    await tester.tap(find.text(l10n.sessionsActionRename));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Renamed');
    await tester.tap(find.text(l10n.sessionsActionRenameSave));
    await tester.pumpAndSettle();
    expect(actions.calls, contains('rename'));
    expect(actions.titles, contains('Renamed'));
  });

  testWidgets('the delete warns about the child sessions', (tester) async {
    final (source, l10n, _) = await open(tester);
    final row = source.row('first', title: 'First');
    await tester.tap(
      find.byKey(ValueKey('session-actions-${row.info.ref.storageKey}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.sessionsActionDelete));
    await tester.pumpAndSettle();
    expect(find.textContaining('First'), findsWidgets);
    // The dialog's own button: the menu entry carried the same word.
    await tester.tap(find.text(l10n.commonDelete).last);
    await tester.pumpAndSettle();
    expect(actions.calls, contains('delete'));
  });

  testWidgets('an accepted delete forgets the session tab glyph', (
    tester,
  ) async {
    final (source, l10n, _) = await open(tester);
    final row = source.row('first', title: 'First');
    final tabs = app.sessionTabs!;
    // The glyph outlives the tab: no open tab learns of the deletion.
    expect(
      await tabs.setIcon(
        SessionTab(
          ref: row.info.ref,
          project: row.info.project,
          title: 'First',
          lastOpenedAtMs: 0,
        ),
        'bug',
      ),
      isTrue,
    );
    expect(tabs.iconFor(row.info.ref), 'bug');
    await tester.tap(
      find.byKey(ValueKey('session-actions-${row.info.ref.storageKey}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.sessionsActionDelete));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.commonDelete).last);
    await tester.pumpAndSettle();
    expect(actions.calls, contains('delete'));
    expect(tabs.iconFor(row.info.ref), isNull);
  });

  testWidgets('the long press opens the row menu', (tester) async {
    final (source, l10n, _) = await open(tester);
    // The long press is on the row, not on the overflow button.
    await tester.longPress(find.text('First'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.sessionsActionRename), findsOneWidget);
  });

  test(
    'the action source observes the version with the profile probe',
    () async {
      final prober = FakeProber();
      final source = createSessionActionSource(
        profile('a'),
        EndpointCredential(kind: EndpointAuthKind.password, secret: 'secret'),
        prober,
      );
      // The probe observed 2.0.22, so the endpoint's own commands are
      // available.
      expect((await source.support()).available, isTrue);
      source.close();
    },
  );

  test('only a confirmed delete forgets what was kept (#452)', () async {
    // The widget binding answers every request with 400 otherwise.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    var status = 404;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.statusCode = status;
      await request.response.close();
    });
    final deleted = <String>[];
    final source = createSessionActionSource(
      EndpointProfile(
        id: 'profile_a',
        label: 'A',
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/'),
      ),
      EndpointCredential(kind: EndpointAuthKind.password, secret: 'secret'),
      FakeProber(),
      onDeleted: (session) => deleted.add(session.nativeId),
    );
    addTearDown(source.close);
    expect((await source.support()).available, isTrue);
    final row = CatalogSource(profile('a')).row('one');
    expect(await source.delete(row), isNot(SessionActionOutcome.accepted));
    expect(deleted, isEmpty);
    status = 204;
    expect(await source.delete(row), SessionActionOutcome.accepted);
    expect(deleted, ['ses_one']);
  });

  test('only a session created untitled may have its title renewed', () async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final bodies = <Map<String, Object?>>[];
    server.listen((request) async {
      final body = await utf8.decodeStream(request);
      if (body.isNotEmpty) {
        bodies.add(jsonDecode(body) as Map<String, Object?>);
      }
      request.response
        ..statusCode = request.method == 'PATCH' ? 204 : 200
        ..headers.contentType = ContentType.json;
      if (request.method != 'PATCH') {
        request.response.write(
          jsonEncode({
            'data': {
              'id': 'ses_one',
              'title': 'Old',
              'time': {'created': 1, 'updated': 1},
            },
          }),
        );
      }
      await request.response.close();
    });
    final source = createSessionActionSource(
      EndpointProfile(
        id: 'profile_a',
        label: 'A',
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/'),
      ),
      EndpointCredential(kind: EndpointAuthKind.password, secret: 'secret'),
      FakeProber(),
    );
    addTearDown(source.close);
    final row = CatalogSource(profile('a')).row('one');
    expect(
      await source.titleSource!.suggest(row),
      SessionTitleOutcome.unavailable,
      reason: 'the version was not verified yet',
    );
    await source.support();
    await source.create(directory: '/work');
    expect(bodies.removeLast()['metadata'], openCodeTitleStamp);
    await source.create(directory: '/work', title: 'Mine');
    expect(bodies.removeLast(), isNot(contains('metadata')));

    expect(await source.rename(row, 'Mine'), SessionActionOutcome.accepted);
    expect(bodies.removeLast()['title'], 'Mine');
    expect(
      await source.titleSource!.suggest(row),
      SessionTitleOutcome.unchanged,
    );
    expect(bodies.single, {'title': ''});
  });

  test('a newer v2 server allows session actions', () async {
    final prober = FakeProber()
      ..assessment = const EndpointAssessment(
        EndpointStatus.compatible,
        version: '2.2.2',
      );
    final source = createSessionActionSource(
      profile('a'),
      EndpointCredential(kind: EndpointAuthKind.password, secret: 'secret'),
      prober,
    );
    expect((await source.support()).available, isTrue);
    source.close();
  });

  test('a server the browser blocks has no session actions', () async {
    final prober = FakeProber()
      ..assessment = const EndpointAssessment(
        EndpointStatus.unsupportedPlatform,
      );
    final source = createSessionActionSource(
      profile('a'),
      EndpointCredential(kind: EndpointAuthKind.password, secret: 'secret'),
      prober,
    );
    expect(
      (await source.support()).reason,
      SessionActionReason.unsupportedPlatform,
    );
    // Settled: a second ask does not probe again.
    await source.support();
    expect(prober.tasks, hasLength(1));
    source.close();
  });

  test('a transient probe failure is observed again', () async {
    final prober = FakeProber()
      ..assessment = const EndpointAssessment(EndpointStatus.unreachable);
    final source = createSessionActionSource(
      profile('a'),
      EndpointCredential(kind: EndpointAuthKind.password, secret: 'secret'),
      prober,
    );
    expect((await source.support()).available, isFalse);
    // The endpoint answers now, so the actions come back.
    prober.assessment = const EndpointAssessment(
      EndpointStatus.compatible,
      version: '2.0.22',
    );
    expect((await source.support()).available, isTrue);
    source.close();
  });

  testWidgets('an uncertain command waits for the re-read', (tester) async {
    final (source, l10n, _) = await open(tester);
    actions.outcomes['rename'] = SessionActionOutcome.uncertain;
    final row = source.row('first', title: 'First');
    await tester.tap(
      find.byKey(ValueKey('session-actions-${row.info.ref.storageKey}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.sessionsActionRename));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Renamed');
    await tester.tap(find.text(l10n.sessionsActionRenameSave));
    await tester.pumpAndSettle();
    // The command's answer was lost: the list waits instead of calling it a
    // failure.
    expect(find.text(l10n.sessionsActionPending), findsOneWidget);
    expect(find.text(l10n.sessionsActionFailed), findsNothing);
  });

  testWidgets('the delete warning carries the child count', (tester) async {
    final (source, l10n, _) = await open(tester, children: 3);
    final row = source.row('first', title: 'First');
    await tester.tap(
      find.byKey(ValueKey('session-actions-${row.info.ref.storageKey}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.sessionsActionDelete));
    await tester.pumpAndSettle();
    expect(find.text(l10n.sessionsActionDeleteBody('First')), findsOneWidget);
    expect(find.text(l10n.sessionsActionDeleteChildren(3)), findsOneWidget);
  });

  /// Opens the first row's menu.
  Future<void> openMenu(WidgetTester tester, CatalogSource source) async {
    await tester.tap(
      find.byKey(
        ValueKey('session-actions-${source.row('first').info.ref.storageKey}'),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The delete button of the open confirmation.
  Finder confirmDelete(V2Localizations l10n) => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.widgetWithText(TextButton, l10n.commonDelete),
  );

  testWidgets('a failed child count keeps delete off until a retry answers', (
    tester,
  ) async {
    final (source, l10n, _) = await open(tester, children: null);
    await openMenu(tester, source);
    await tester.tap(find.text(l10n.sessionsActionDelete));
    await tester.pumpAndSettle();
    expect(find.text(l10n.sessionsActionDeleteChildrenUnknown), findsOneWidget);
    expect(tester.widget<TextButton>(confirmDelete(l10n)).onPressed, isNull);

    actions.children = 2;
    await tester.tap(find.text(l10n.chatRetry));
    await tester.pumpAndSettle();
    expect(find.text(l10n.sessionsActionDeleteChildren(2)), findsOneWidget);
    expect(find.text(l10n.chatRetry), findsNothing);
    expect(actions.counted, 2);
    await tester.tap(confirmDelete(l10n));
    await tester.pumpAndSettle();
    expect(actions.calls, contains('delete'));
  });

  testWidgets('a harness that does not count deletes without waiting', (
    tester,
  ) async {
    final (source, l10n, _) = await open(
      tester,
      children: null,
      offers: const [
        SessionActionCapabilities.rename,
        SessionActionCapabilities.delete,
      ],
    );
    await openMenu(tester, source);
    await tester.tap(find.text(l10n.sessionsActionDelete));
    await tester.pump();
    expect(
      find.text(l10n.sessionsActionDeleteBodyInUse('First')),
      findsOneWidget,
    );
    expect(find.text(l10n.sessionsActionDeleteBody('First')), findsNothing);
    expect(find.text(l10n.sessionsActionDeleteChildrenUnknown), findsOneWidget);
    expect(find.text(l10n.sessionsActionDeleteCounting), findsNothing);
    expect(tester.widget<TextButton>(confirmDelete(l10n)).onPressed, isNotNull);
    await tester.pumpAndSettle();
    expect(find.text(l10n.chatRetry), findsNothing);
    expect(actions.counted, 0);
    await tester.tap(confirmDelete(l10n));
    await tester.pumpAndSettle();
    expect(actions.calls, contains('delete'));
  });

  testWidgets('a source that no longer says it deletes keeps the strict '
      'confirmation', (tester) async {
    final (source, l10n, _) = await open(tester, children: null);
    await openMenu(tester, source);
    // The answer left between the menu and the dialog.
    actions.actionCapabilities.clear();
    await tester.tap(find.text(l10n.sessionsActionDelete));
    await tester.pumpAndSettle();
    expect(actions.counted, 1);
    expect(tester.widget<TextButton>(confirmDelete(l10n)).onPressed, isNull);
    expect(find.text(l10n.chatRetry), findsOneWidget);
  });

  for (final reason in [
    SessionActionReason.none,
    SessionActionReason.unavailable,
  ]) {
    testWidgets('an action the harness lacks is left out (${reason.name})', (
      tester,
    ) async {
      final (source, l10n, _) = await open(
        tester,
        support: SessionActionSupport(reason),
        offers: const [],
      );
      await openMenu(tester, source);
      expect(find.text(l10n.sessionsActionRename), findsNothing);
      expect(find.text(l10n.sessionsActionDelete), findsNothing);
      final fork = tester.widget<PopupMenuItem<SessionRowAction>>(
        find.ancestor(
          of: find.text(l10n.sessionsActionFork),
          matching: find.byType(PopupMenuItem<SessionRowAction>),
        ),
      );
      expect(fork.enabled, reason == SessionActionReason.none);
    });
  }

  Finder entry(CatalogSource source) => find.byKey(
    ValueKey(
      'session-suggest-title-${source.row('first').info.ref.storageKey}',
    ),
  );
  const suggests = [
    ...SessionActionCapabilities.keys,
    SessionTitleCapabilities.regenerate,
  ];

  testWidgets('a new title is suggested while the other entries go on', (
    tester,
  ) async {
    final (source, l10n, controller) = await open(tester, offers: suggests);
    final titles = _Suggests();
    actions.titleSource = titles;
    await openMenu(tester, source);
    await tester.tap(entry(source));
    await tester.pumpAndSettle();
    expect(titles.asked, ['ses_first']);
    expect(find.text(l10n.sessionsActionSuggestingTitle), findsOneWidget);

    await openMenu(tester, source);
    expect(
      tester.widget<PopupMenuItem<SessionRowAction>>(entry(source)).enabled,
      isFalse,
    );
    await tester.tap(find.text(l10n.sessionsActionRename));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Mine');
    await tester.tap(find.text(l10n.sessionsActionRenameSave));
    await tester.pumpAndSettle();
    expect(actions.titles, ['Mine']);
    expect(
      await controller.titles.suggest(source.row('first')),
      SessionTitleOutcome.unavailable,
      reason: 'one at a time',
    );
    expect(titles.asked, hasLength(1));

    titles.answers.single.complete(SessionTitleOutcome.changed);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(controller.titles.suggesting(source.row('first').info.ref), isFalse);
  });

  for (final (outcome, text) in <(SessionTitleOutcome, _Text)>[
    (SessionTitleOutcome.unchanged, (l) => l.sessionsTitleUnchanged),
    (SessionTitleOutcome.uncertain, (l) => l.sessionsTitleUncertain),
    (SessionTitleOutcome.rejected, (l) => l.sessionsActionFailed),
    (SessionTitleOutcome.unavailable, (l) => l.sessionsActionFailed),
  ]) {
    testWidgets('a suggestion that ends ${outcome.name} says so', (
      tester,
    ) async {
      final (source, l10n, _) = await open(tester, offers: suggests);
      final titles = _Suggests();
      actions.titleSource = titles;
      await openMenu(tester, source);
      await tester.tap(entry(source));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      titles.answers.single.complete(outcome);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.text(text(l10n)),
        ),
        findsOneWidget,
      );
    });
  }

  testWidgets('a harness that writes no titles offers none', (tester) async {
    final (source, l10n, _) = await open(tester);
    await openMenu(tester, source);
    expect(entry(source), findsNothing);
    expect(find.text(l10n.sessionsActionSuggestTitle), findsNothing);
  });

  testWidgets('the rename dialog restores the previous title with one tap', (
    tester,
  ) async {
    SessionSummary row(CatalogSource source) {
      final plain = source.row('first', title: 'First');
      return SessionSummary(
        info: SessionInfo(
          ref: plain.info.ref,
          title: 'First',
          ownership: plain.info.ownership,
          titleMark: const SessionTitleMark(previous: 'Before'),
        ),
        updatedAt: plain.updatedAt,
      );
    }

    final (source, l10n, _) = await open(tester, rows: (s) => [row(s)]);
    await openMenu(tester, source);
    await tester.tap(find.text(l10n.sessionsActionRename));
    await tester.pumpAndSettle();
    expect(find.text(l10n.sessionsActionRenamePrevious), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('session-rename-previous')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(actions.titles, ['Before']);
  });

  testWidgets('a rename left as it was sends nothing', (tester) async {
    final (source, l10n, _) = await open(tester);
    await openMenu(tester, source);
    await tester.tap(find.text(l10n.sessionsActionRename));
    await tester.pumpAndSettle();
    expect(find.text(l10n.sessionsActionRenamePrevious), findsNothing);
    await tester.tap(find.text(l10n.sessionsActionRenameSave));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(actions.calls, isNot(contains('rename')));
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('saving a title that still renews makes it a chosen one', (
    tester,
  ) async {
    // The last milestone is spent while its request runs.
    SessionSummary row(CatalogSource source, String title, bool renews) {
      final plain = source.row('first');
      return SessionSummary(
        info: SessionInfo(
          ref: plain.info.ref,
          title: title,
          ownership: plain.info.ownership,
          titleMark: SessionTitleMark(
            renews: renews,
            automatic: title,
            turns: 8,
            renewedAt: 8,
          ),
        ),
        updatedAt: plain.updatedAt,
      );
    }

    final (source, l10n, _) = await open(
      tester,
      rows: (s) => [row(s, 'First', true)],
    );
    await openMenu(tester, source);
    await tester.tap(find.text(l10n.sessionsActionRename));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.sessionsActionRenameSave));
    await tester.pumpAndSettle();
    expect(actions.titles, ['First']);

    // Renewed while the dialog was open: what is saved is a rename again.
    await tester.pump(const Duration(seconds: 1));
    source.respond([row(source, 'First', false)]);
    await tester.pumpAndSettle();
    await openMenu(tester, source);
    await tester.tap(find.text(l10n.sessionsActionRename));
    await tester.pumpAndSettle();
    live.feeds.last.emit(const SessionCatalogChanged());
    await tester.pump(const Duration(seconds: 3));
    source.respond([row(source, 'Renewed', false)]);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.sessionsActionRenameSave));
    await tester.pumpAndSettle();
    expect(actions.titles, ['First', 'First']);
  });

  test('without a mark the title replaced in this run is remembered', () async {
    final titles = _Suggests();
    final asked = titleActionsOf(titles);
    final source = CatalogSource(profile('a'));
    final old = source.row('one', title: 'Old');
    expect(asked.previous(old), isNull);
    final answer = asked.suggest(old);
    await pumpEventQueue();
    titles.answers.single.complete(SessionTitleOutcome.changed);
    expect(await answer, SessionTitleOutcome.changed);
    // Until the list reads the new one, the old one is not "previous".
    expect(asked.previous(old), isNull);
    expect(asked.previous(source.row('one', title: 'New')), 'Old');

    // An answer that was lost can have replaced it too.
    final two = source.row('two', title: 'Old');
    final lost = asked.suggest(two);
    await pumpEventQueue();
    titles.answers.last.complete(SessionTitleOutcome.uncertain);
    expect(await lost, SessionTitleOutcome.uncertain);
    expect(asked.previous(source.row('two', title: 'New')), 'Old');
  });

  test('the previous title is the one last replaced', () async {
    final titles = _Suggests();
    final asked = titleActionsOf(titles);
    final source = CatalogSource(profile('a'));
    SessionSummary row(String title, [SessionTitleMark? mark]) {
      final plain = source.row('one', title: title);
      return SessionSummary(
        info: SessionInfo(
          ref: plain.info.ref,
          title: title,
          ownership: plain.info.ownership,
          titleMark: mark,
        ),
      );
    }

    Future<void> suggest(SessionSummary row, SessionTitleOutcome with_) async {
      final answer = asked.suggest(row);
      await pumpEventQueue();
      titles.answers.last.complete(with_);
      await answer;
    }

    // The app stopped before the 8th reply's title was recorded.
    const last = SessionTitleMark(
      renews: true,
      automatic: '\u{1F399}\uFE0F T2',
      previous: 'T1',
      turns: 8,
      renewedAt: 8,
    );
    expect(asked.previous(row('T3', last)), 'T2');
    expect(asked.previous(row('T2', last)), 'T1');

    // Unconfirmed on a session renewed before: its mark still says T1.
    const closed = SessionTitleMark(previous: 'T1');
    await suggest(row('T2', closed), SessionTitleOutcome.uncertain);
    expect(asked.previous(row('T2', closed)), 'T1');
    expect(asked.previous(row('T3', closed)), 'T2');
    // The mark was written since, and knows better.
    const newer = SessionTitleMark(previous: 'T3');
    expect(asked.previous(row('T4', newer)), 'T3');
    expect(asked.previous(row('T4', closed)), 'T1');
  });

  test('an unanswered sample keeps the title replaced before it', () async {
    final titles = _Suggests();
    final asked = titleActionsOf(titles);
    final source = CatalogSource(profile('a'));
    asked.replaced(source.row('one', title: 'Old'));
    final now = source.row('one', title: 'Now');
    final answer = asked.suggest(now);
    await pumpEventQueue();
    titles.answers.single.complete(SessionTitleOutcome.uncertain);
    await answer;
    expect(asked.previous(now), 'Old');
    expect(asked.previous(source.row('one', title: 'New')), 'Now');
  });

  testWidgets('a refused delete says so over the page', (tester) async {
    final (source, l10n, _) = await open(tester);
    actions.outcomes['delete'] = SessionActionOutcome.rejected;
    await openMenu(tester, source);
    await tester.tap(find.text(l10n.sessionsActionDelete));
    await tester.pumpAndSettle();
    await tester.tap(confirmDelete(l10n));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text(l10n.sessionsActionFailed),
      ),
      findsOneWidget,
    );
  });

  test(
    'the OpenCode source has every action, and a failed count is null',
    () async {
      // The widget binding answers every request with 400 otherwise.
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = overrides);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var reads = 0;
      server.listen((request) {
        reads++;
        request.response.statusCode = 500;
        unawaited(request.response.close());
      });
      final source = createSessionActionSource(
        EndpointProfile(
          id: 'profile_a',
          label: 'A',
          endpoint: Uri.parse('http://127.0.0.1:${server.port}/'),
        ),
        EndpointCredential(kind: EndpointAuthKind.password, secret: 'secret'),
        FakeProber(),
      );
      addTearDown(source.close);
      expect(
        source.actionCapabilities.keys,
        unorderedEquals([
          ...SessionActionCapabilities.keys,
          ...SessionTitleCapabilities.keys,
          ...SessionMoveCapabilities.keys,
        ]),
      );
      expect(source.titleSource, isA<SessionTitleRenewalSource>());
      expect(
        source.actionCapabilities.values.every((c) => c.isAvailable),
        isTrue,
      );
      final row = CatalogSource(profile('a')).row('one');
      expect(await source.childCount(row), isNull);
      expect(reads, greaterThan(0));
    },
  );

  Future<void> startDraft(
    WidgetTester tester,
    CatalogSource source, {
    String? directory,
  }) async {
    // The debounce can outlive pumpAndSettle when no frame is scheduled.
    await tester.pump(const Duration(milliseconds: 300));
    // Finish the feed's initial authoritative catch-up before a send intent.
    if (!source.tasks.last.completion.isCompleted) {
      source.respond(app.sessions!.sessions);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const ValueKey('sessions-create')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('workspace-draft')), findsOneWidget);
    expect(actions.calls.where((call) => call == 'create'), isEmpty);
    if (directory != null) {
      await tester.enterText(
        find.byKey(const ValueKey('workspace-draft-directory')),
        directory,
      );
      await tester.tap(
        find.byKey(const ValueKey('workspace-draft-project-confirm')),
      );
      await tester.pumpAndSettle();
    }
    await tester.enterText(
      find.byKey(const ValueKey('workspace-draft-text')),
      'First prompt',
    );
    await tester.pump();
  }

  Future<void> sendDraft(WidgetTester tester) async {
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('workspace-draft-send')),
          )
          .onPressed,
      isNotNull,
      reason:
          'loading=${app.workspaceDrafts!.loading} draft=${app.workspaceDrafts!.status} reason=${app.sessions!.createReason} pending=${app.sessions!.reconciling} quiet=${app.sessions!.quietRefreshing}',
    );
    await tester.tap(find.byKey(const ValueKey('workspace-draft-send')));
    await tester.pumpAndSettle();
  }

  testWidgets('first send creates in the chosen project directory', (
    tester,
  ) async {
    final (source, _, _) = await open(
      tester,
      rows: (source) => [
        source.row('first', title: 'First', directory: '/work/alpha'),
      ],
    );
    await startDraft(tester, source);
    await sendDraft(tester);
    expect(actions.created, ['/work/alpha']);
  });

  testWidgets('first send creates in an explicit free-form directory', (
    tester,
  ) async {
    final (source, _, _) = await open(tester);
    await startDraft(tester, source, directory: '/work/other');
    await sendDraft(tester);
    expect(actions.created, ['/work/other']);
  });

  testWidgets('a refused create keeps the draft and reports failure', (
    tester,
  ) async {
    final (source, _, controller) = await open(tester);
    actions.outcomes['create'] = SessionActionOutcome.rejected;
    await startDraft(tester, source, directory: '/work/other');
    await sendDraft(tester);
    expect(controller.actionFailure, SessionActionOutcome.rejected);
    expect(
      find.byKey(const ValueKey('workspace-draft-notice')),
      findsOneWidget,
    );
    expect(app.workspaceDrafts!.draft.text, 'First prompt');
    expect(app.workspaceDrafts!.status, WorkspaceDraftStatus.failed);
  });

  testWidgets('an unverified endpoint still permits a local draft', (
    tester,
  ) async {
    final (source, l10n, _) = await open(
      tester,
      support: const SessionActionSupport(
        SessionActionReason.versionUnverified,
      ),
    );
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('sessions-create')))
          .onPressed,
      isNotNull,
    );
    await startDraft(tester, source, directory: '/work/other');
    expect(find.byKey(const ValueKey('workspace-draft')), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('workspace-draft-send')),
          )
          .onPressed,
      isNull,
    );
    expect(find.text(l10n.sessionsActionUnavailableVersion), findsWidgets);
    expect(actions.calls.where((call) => call == 'create'), isEmpty);
  });

  for (final path in ['work/other', '/work/${'x' * 5000}']) {
    testWidgets('invalid directory is refused before sending: ${path.length}', (
      tester,
    ) async {
      final (source, _, _) = await open(tester);
      await startDraft(tester, source, directory: path);
      expect(app.workspaceDrafts!.needsDirectory, isTrue);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('workspace-draft-directory')),
            )
            .decoration!
            .errorText,
        isNotNull,
      );
      expect(
        tester
            .widget<IconButton>(
              find.byKey(const ValueKey('workspace-draft-send')),
            )
            .onPressed,
        isNull,
      );
      expect(actions.calls, isNot(contains('create')));
    });
  }

  testWidgets('send stays disabled while create is in flight', (tester) async {
    final (source, _, _) = await open(tester);
    actions.createDelay = const Duration(seconds: 2);
    await startDraft(tester, source, directory: '/work/other');
    await tester.tap(find.byKey(const ValueKey('workspace-draft-send')));
    await tester.pump();
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('workspace-draft-send')),
          )
          .onPressed,
      isNull,
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(actions.created, ['/work/other']);
  });

  testWidgets(
    'a lost create answer retains text and forbids automatic replay',
    (tester) async {
      final (source, _, _) = await open(tester);
      actions.outcomes['create'] = SessionActionOutcome.uncertain;
      await startDraft(tester, source, directory: '/work/other');
      await sendDraft(tester);
      expect(app.workspaceDrafts!.status, WorkspaceDraftStatus.uncertain);
      expect(app.workspaceDrafts!.draft.text, 'First prompt');
      expect(
        find.byKey(const ValueKey('workspace-draft-reset')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<IconButton>(
              find.byKey(const ValueKey('workspace-draft-send')),
            )
            .onPressed,
        isNull,
      );
      expect(actions.created, ['/work/other']);
    },
  );

  testWidgets('the receipt never becomes a catalog row', (tester) async {
    final (source, _, controller) = await open(
      tester,
      rows: (source) => [
        source.row('first', title: 'First', directory: '/work/alpha'),
      ],
    );
    await startDraft(tester, source);
    await sendDraft(tester);
    expect(controller.sessions.map((row) => row.info.title), ['First']);
    // The catalog changes only when the endpoint's authoritative read answers.
    await tester.pump(const Duration(milliseconds: 400));
    expect(source.tasks.last.completion.isCompleted, isFalse);
    source.respond([
      source.row('first', title: 'First', directory: '/work/alpha'),
      source.row('second', title: 'Second', directory: '/work/alpha'),
    ]);
    await tester.pumpAndSettle();
    expect(controller.sessions.map((row) => row.info.title), [
      'First',
      'Second',
    ]);
  });

  testWidgets('background rows never replace the chosen draft context', (
    tester,
  ) async {
    final (source, _, controller) = await open(
      tester,
      rows: (source) => [source.row('first', directory: '/work/alpha')],
    );
    await startDraft(tester, source);
    final refresh = controller.refresh();
    await tester.pump();
    source.respond([source.row('first')]);
    await refresh;
    await tester.pumpAndSettle();
    expect(app.workspaceDrafts!.currentKey!.canonicalDirectory, '/work/alpha');
    expect(app.workspaceDrafts!.draft.text, 'First prompt');
    expect(actions.calls, isNot(contains('create')));
  });

  testWidgets('a stale catalog blocks the draft send', (tester) async {
    final (source, _, controller) = await open(tester);
    await startDraft(tester, source, directory: '/work/other');
    final refresh = controller.refresh();
    await tester.pump();
    source.fail(SessionCatalogFailure.connection);
    await refresh;
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('workspace-draft-send')),
          )
          .onPressed,
      isNull,
    );
    expect(actions.calls, isNot(contains('create')));
  });

  testWidgets('a pending authoritative re-read blocks draft send', (
    tester,
  ) async {
    final (source, _, _) = await open(tester);
    await startDraft(tester, source, directory: '/work/other');
    live.feeds.last.emit(const SessionCatalogChanged());
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(source.tasks.last.completion.isCompleted, isFalse);
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('workspace-draft-send')),
          )
          .onPressed,
      isNull,
    );
    expect(actions.calls, isNot(contains('create')));
  });
}

typedef _Text = String Function(V2Localizations l10n);

/// A harness whose titles the test answers.
final class _Suggests implements SessionTitleSource {
  final asked = <String>[];
  final answers = <Completer<SessionTitleOutcome>>[];

  @override
  Future<SessionTitleOutcome> suggest(SessionSummary row) {
    asked.add(row.info.ref.nativeId);
    final answer = Completer<SessionTitleOutcome>();
    answers.add(answer);
    return answer.future;
  }
}
