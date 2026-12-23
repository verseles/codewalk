import 'dart:async';

import 'package:codewalk/features/hosts/hosts_controller.dart';
import 'package:codewalk/features/manage/manage_screen.dart';
import 'package:codewalk/features/manage/saved_approvals_page.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/manage/server_manage.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'manage_support.dart';

void main() {
  final l10n = lookupV2Localizations(const Locale('en'));

  Future<(FakeManage, HostsController)> open(
    WidgetTester tester,
    List<SavedApproval> rules, {
    Object? error,
    Size size = const Size(390, 844),
    double scale = 1,
    Locale? locale,
  }) async {
    final (hosts, _) = await manageHosts();
    addTearDown(hosts.dispose);
    final manage = FakeManage(
      approvals: FakeApprovals(rules)..readError = error,
    );
    await pumpManage(
      tester,
      SavedApprovalsPage(
        hosts: hosts,
        manage: manage,
        profile: manageProfile,
        version: '2.6.7',
        directory: '/work/alpha',
      ),
      size: size,
      scale: scale,
      locale: locale,
    );
    return (manage, hosts);
  }

  Finder stop(String id) => find.byKey(ValueKey('manage-approval-stop-$id'));

  testWidgets('lists what is always allowed and revokes after asking', (
    tester,
  ) async {
    final (manage, _) = await open(tester, [
      rule('1', pattern: 'rm -rf build', day: 1),
      rule('2', action: 'edit', pattern: '*', day: 2),
    ]);
    expect(find.text('Server A · alpha'), findsOneWidget);
    expect(find.text(l10n.manageApprovalsNote), findsOneWidget);
    expect(find.text('rm -rf build'), findsOneWidget);
    expect(find.text(l10n.manageApprovalsAnything), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('edit')).dy,
      lessThan(tester.getTopLeft(find.text('shell')).dy),
    );

    await tester.tap(stop('1'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.manageApprovalsStopBody('alpha')), findsOneWidget);
    // Enter does not confirm.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text(l10n.manageApprovalsStopTitle), findsOneWidget);
    await tester.tap(find.text(l10n.commonCancel));
    await tester.pumpAndSettle();
    expect(manage.approvals.removed, isEmpty);

    await tester.tap(stop('1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('manage-confirm')));
    await tester.pumpAndSettle();
    expect(manage.approvals.removed, ['1']);
    expect(find.text('rm -rf build'), findsNothing);
    expect(find.byKey(const ValueKey('manage-problem')), findsNothing);
  });

  testWidgets('hidden characters and shared folders are said', (tester) async {
    await open(tester, [rule('1', pattern: 'echo a\u202Eb', shared: true)]);
    expect(find.text('echo a⟨U+202E⟩b'), findsOneWidget);
    expect(find.text(l10n.manageApprovalsShared), findsOneWidget);
    await tester.tap(stop('1'));
    await tester.pumpAndSettle();
    expect(find.text('echo a⟨U+202E⟩b'), findsNWidgets(2));
    expect(find.text(l10n.manageApprovalsShared), findsNWidgets(2));
  });

  testWidgets('an unclear answer names the rule and never repeats', (
    tester,
  ) async {
    final (manage, _) = await open(tester, [rule('1')]);
    manage.approvals.removal = const ManageResult(ManageOutcome.uncertain);
    await tester.tap(stop('1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('manage-confirm')));
    await tester.pumpAndSettle();
    expect(
      find.text(l10n.manageUncertain('shell git status*')),
      findsOneWidget,
    );
    expect(manage.approvals.removed, hasLength(1));
    await tester.tap(find.byKey(const ValueKey('manage-refresh')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('manage-problem')), findsNothing);
  });

  testWidgets('empty, failed and previous results each say so', (tester) async {
    final (manage, _) = await open(
      tester,
      [],
      error: const ManageException(ManageFailure.unsupported),
    );
    expect(find.text(l10n.manageUnsupported), findsOneWidget);
    manage.approvals.readError = null;
    await tester.tap(find.byKey(const ValueKey('manage-retry')));
    await tester.pumpAndSettle();
    expect(find.text(l10n.manageApprovalsEmpty), findsOneWidget);

    manage.approvals.rules = [rule('1')];
    await tester.fling(
      find.byKey(const ValueKey('manage-list')),
      const Offset(0, 400),
      1000,
    );
    await tester.pumpAndSettle();
    expect(find.text('git status*'), findsOneWidget);

    manage.approvals.readError = const ManageException(ManageFailure.offline);
    await tester.tap(find.byKey(const ValueKey('manage-refresh')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        '${l10n.messageForwardOffline}\n${l10n.sessionsPreviousResults}',
      ),
      findsOneWidget,
    );
    expect(find.text('git status*'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(
            find.descendant(of: stop('1'), matching: find.byType(TextButton)),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('it reads again when the app comes back', (tester) async {
    final (manage, _) = await open(tester, []);
    expect(manage.approvals.reads, hasLength(1));
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(manage.approvals.reads, hasLength(1));
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(manage.approvals.reads, hasLength(2));
  });

  for (final (size, scale, locale) in [
    (const Size(320, 640), 2.0, const Locale('en')),
    (const Size(390, 844), 1.0, const Locale('ar')),
    (const Size(1200, 800), 1.0, const Locale('de')),
  ]) {
    testWidgets('fits $size at ${scale}x in $locale', (tester) async {
      await open(
        tester,
        [
          rule('1', pattern: 'a' * 6000, shared: true),
          rule('2', pattern: 'touch \u05D0 \u05D1'),
        ],
        size: size,
        scale: scale,
        locale: locale,
      );
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        stop('1'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(stop('1'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('it closes, and its question too, when the app goes elsewhere', (
    tester,
  ) async {
    final (hosts, _) = await manageHosts();
    addTearDown(hosts.dispose);
    final manage = FakeManage(approvals: FakeApprovals([rule('1')]));
    late BuildContext home;
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) {
            home = context;
            return const Scaffold(body: Text('home'));
          },
          routes: [
            GoRoute(
              path: 'other',
              builder: (_, _) => const Scaffold(body: Text('other')),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
      ),
    );
    unawaited(
      showManageScreen(
        home,
        builder: (_) => SavedApprovalsPage(
          hosts: hosts,
          manage: manage,
          profile: manageProfile,
          version: '2.6.7',
          directory: '/work/alpha',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(stop('1'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.manageApprovalsStopTitle), findsOneWidget);
    router.go('/other');
    await tester.pumpAndSettle();
    expect(find.text('other'), findsOneWidget);
    expect(find.byType(SavedApprovalsPage), findsNothing);
    expect(find.text(l10n.manageApprovalsStopTitle), findsNothing);
    expect(manage.approvals.removed, isEmpty);
    expect(manage.sources.single.closed, isTrue);
    expect(tester.takeException(), isNull);
  });
}
