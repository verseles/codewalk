import 'dart:async';

import 'package:codewalk/features/manage/automations_page.dart';
import 'package:codewalk/features/manage/manage_screen.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/manage/server_manage.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'manage_support.dart';

void main() {
  final l10n = lookupV2Localizations(const Locale('en'));

  Future<(FakeAutomations, List<SessionRef>)> open(
    WidgetTester tester,
    List<Automation> rows, {
    Object? error,
    Size size = const Size(390, 844),
    double scale = 1,
    Locale? locale,
  }) async {
    final (hosts, _) = await manageHosts();
    addTearDown(hosts.dispose);
    final manage = FakeManage(
      automations: FakeAutomations(rows)..readError = error,
    );
    final opened = <SessionRef>[];
    await pumpManage(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => unawaited(
            showManageScreen(
              context,
              builder: (_) => AutomationsPage(
                hosts: hosts,
                manage: manage,
                profile: manageProfile,
                version: '2.6.7',
                directory: '/work/alpha',
                onOpenConversation: opened.add,
              ),
            ),
          ),
          child: const Text('open'),
        ),
      ),
      size: size,
      scale: scale,
      locale: locale,
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return (manage.automations, opened);
  }

  Finder button(String action, String id) =>
      find.byKey(ValueKey('manage-automation-$action-$id'));

  Future<void> expand(WidgetTester tester, String id) async {
    await tester.scrollUntilVisible(
      find.text('Job $id'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Job $id'));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  bool enabled(WidgetTester tester, String action, String id) =>
      tester
          .widget<TextButton>(
            find.descendant(
              of: button(action, id),
              matching: find.byType(TextButton),
            ),
          )
          .onPressed !=
      null;

  testWidgets('every project of the server, with what each one does', (
    tester,
  ) async {
    await open(tester, [
      automation('1', nextRunAt: DateTime(2020, 1, 2, 3, 4)),
      automation(
        '2',
        directory: '/work/alpha-tree',
        status: AutomationStatus.paused,
        lastRunAt: DateTime(2020, 1, 1, 9),
        outcome: AutomationOutcome.failed,
      ),
      automation(
        '3',
        group: 'b',
        directory: '/work/beta',
        status: AutomationStatus.done,
      ),
    ]);
    expect(find.text('Server A'), findsOneWidget);
    expect(find.text(l10n.manageAutomationsNote), findsOneWidget);
    expect(find.text('alpha'), findsOneWidget);
    expect(find.text('beta'), findsOneWidget);
    expect(find.text('Prompt · Every 5 minutes'), findsNWidgets(3));
    expect(find.text('Next run Jan 2, 2020 03:04'), findsOneWidget);
    expect(find.text('Last run Jan 1, 2020 09:00 · failed'), findsOneWidget);
    expect(find.text(l10n.manageAutomationNeverRan), findsNWidgets(2));
    // Only the copy in another folder names it.
    expect(find.text('/work/alpha-tree'), findsOneWidget);
    expect(find.text('/work/alpha'), findsNothing);
  });

  testWidgets('pause asks nothing and shows the state read again', (
    tester,
  ) async {
    final (port, _) = await open(tester, [automation('1')]);
    port.onAction = (action, _) =>
        port.rows = [automation('1', status: AutomationStatus.paused)];
    await expand(tester, '1');
    await tap(tester, button('pause', '1'));
    expect(port.sent, ['pause 1']);
    expect(find.text(l10n.manageAutomationPaused), findsOneWidget);
    expect(button('pause', '1'), findsNothing);
    expect(button('run', '1'), findsNothing);
    // Without a passed time, resuming asks nothing either.
    await tap(tester, button('resume', '1'));
    expect(port.sent, ['pause 1', 'resume 1']);
  });

  testWidgets('resuming one whose only time passed asks first', (tester) async {
    final (port, _) = await open(tester, [
      automation(
        '1',
        trigger: const AutomationAt('2020-01-01T09:00'),
        status: AutomationStatus.paused,
        nextRunAt: DateTime(2020),
      ),
    ]);
    await expand(tester, '1');
    await tap(tester, button('resume', '1'));
    expect(find.text(l10n.manageAutomationResumeBody('Job 1')), findsOneWidget);
    expect(port.sent, isEmpty);
    await tap(tester, find.byKey(const ValueKey('manage-confirm')));
    expect(port.sent, ['resume 1']);
  });

  testWidgets('deleting asks first and names it', (tester) async {
    final (port, _) = await open(tester, [automation('1'), automation('2')]);
    port.onAction = (_, _) => port.rows = [automation('2')];
    await expand(tester, '1');
    await tap(tester, button('delete', '1'));
    expect(find.text(l10n.manageAutomationDeleteBody('Job 1')), findsOneWidget);
    expect(port.sent, isEmpty);
    await tap(tester, find.byKey(const ValueKey('manage-confirm')));
    expect(port.sent, ['delete 1']);
    expect(find.text('Job 1'), findsNothing);
    expect(find.text('Job 2'), findsOneWidget);
  });

  testWidgets('a program reads Running while its request is held', (
    tester,
  ) async {
    final (port, _) = await open(tester, [
      automation('1', kind: AutomationKind.program, work: 'return 1'),
    ]);
    final gate = port.gates['run'] = Completer();
    await expand(tester, '1');
    expect(find.text(l10n.manageAutomationHeld), findsOneWidget);
    await tester.ensureVisible(button('run', '1'));
    await tester.tap(button('run', '1'));
    await tester.pump();
    expect(find.text(l10n.liveRunning), findsOneWidget);
    expect(enabled(tester, 'run', '1'), isFalse);
    expect(enabled(tester, 'pause', '1'), isTrue);
    expect(enabled(tester, 'delete', '1'), isTrue);
    port.rows = [automation('1', kind: AutomationKind.program, runCount: 1)];
    gate.complete(const ManageResult(ManageOutcome.done));
    await tester.pumpAndSettle();
    expect(port.sent, ['run 1']);
    expect(find.text(l10n.liveRunning), findsNothing);
    expect(enabled(tester, 'run', '1'), isTrue);
    expect(find.byKey(const ValueKey('manage-problem')), findsNothing);
  });

  testWidgets('a run whose answer was lost waits for a read', (tester) async {
    final (port, _) = await open(tester, [automation('1')]);
    port.gates['run'] = Completer()
      ..complete(const ManageResult(ManageOutcome.uncertain));
    await expand(tester, '1');
    port.readError = const ManageException(ManageFailure.offline);
    await tap(tester, button('run', '1'));
    expect(enabled(tester, 'run', '1'), isFalse);
    expect(find.text(l10n.manageUncertain('Job 1')), findsOneWidget);
    port
      ..readError = null
      ..rows = [automation('1', runCount: 1)];
    await tap(tester, find.byKey(const ValueKey('manage-retry')));
    expect(find.byKey(const ValueKey('manage-problem')), findsNothing);
    expect(port.sent, ['run 1']);
  });

  testWidgets('its conversation opens and the screen closes', (tester) async {
    const conversation = SessionRef(
      HostId('profile_a'),
      HarnessInstanceId('profile_a'),
      'ses_1',
    );
    final (_, opened) = await open(tester, [
      automation('1', output: 'fine', conversation: conversation),
    ]);
    await expand(tester, '1');
    expect(find.text('Check the build'), findsOneWidget);
    expect(find.text('fine'), findsOneWidget);
    await tap(tester, button('open', '1'));
    expect(opened, [conversation]);
    expect(find.byType(AutomationsPage), findsNothing);
  });

  testWidgets('nothing scheduled and turned off are told apart', (
    tester,
  ) async {
    final (port, _) = await open(tester, []);
    expect(find.text(l10n.manageAutomationsEmpty), findsOneWidget);
    port.readError = const ManageException(ManageFailure.notAllowed);
    await tap(tester, find.byKey(const ValueKey('manage-refresh')));
    expect(
      find.textContaining(l10n.manageAutomationsOff('alpha')),
      findsOneWidget,
    );
  });

  for (final (size, scale, locale) in [
    (const Size(320, 640), 2.0, const Locale('de')),
    (const Size(390, 844), 1.0, const Locale('ur')),
    (const Size(1200, 800), 1.0, const Locale('ja')),
  ]) {
    testWidgets('fits $size at ${scale}x in $locale', (tester) async {
      await open(
        tester,
        [
          automation(
            '1',
            kind: AutomationKind.program,
            work: 'x' * 5000,
            output: List.filled(80, 'line').join('\n'),
            directory: '/${'long/' * 40}folder',
            lastRunAt: DateTime(2020),
            outcome: AutomationOutcome.turnedOff,
          ),
        ],
        size: size,
        scale: scale,
        locale: locale,
      );
      await expand(tester, '1');
      await tester.ensureVisible(button('delete', '1'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
