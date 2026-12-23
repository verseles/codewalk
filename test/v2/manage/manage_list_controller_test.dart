import 'dart:async';

import 'package:codewalk/features/hosts/hosts_controller.dart';
import 'package:codewalk/features/manage/manage_list_controller.dart';
import 'package:codewalk/shared/manage/server_manage.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../hosts/fakes.dart';
import 'manage_support.dart';

void main() {
  late HostsController hosts;
  late MemoryProfiles repository;
  late FakeManage manage;
  late ManageListController<SavedApproval> controller;

  setUp(() async {
    (hosts, repository) = await manageHosts();
    manage = FakeManage(
      approvals: FakeApprovals([rule('1', day: 1), rule('2', day: 2)]),
    );
    controller = ManageListController(
      hosts: hosts,
      profile: manageProfile,
      manage: manage,
      version: '2.6.7',
      read: (source) => source.approvals!.read('/w'),
      idOf: (rule) => rule.id,
      nameOf: (rule) => rule.pattern,
      order: (a, b) => b.savedAt!.compareTo(a.savedAt!),
    );
    addTearDown(hosts.dispose);
    addTearDown(controller.dispose);
  });

  List<String> ids() => [for (final rule in controller.rows!) rule.id];
  Future<void> remove(SavedApproval rule) => controller.act(
    rule,
    (source) => source.approvals!.remove(rule),
    settled: (now) => now == null,
  );

  test('rows keep their places and new ones go last', () async {
    await controller.reload();
    expect(ids(), ['2', '1']);
    manage.approvals.rules = [
      rule('3', day: 3),
      rule('1', day: 1, pattern: 'changed'),
      rule('2', day: 2),
    ];
    await controller.reload();
    expect(ids(), ['2', '1', '3']);
    expect(controller.rows![1].pattern, 'changed');
  });

  test('two taps send one request, and the list is read again', () async {
    await controller.reload();
    final gate = manage.approvals.removeGate = Completer();
    final target = controller.rows!.first;
    final first = remove(target);
    await remove(target);
    expect(controller.isBusy(target), isTrue);
    expect(controller.canAct(controller.rows!.last), isTrue);
    gate.complete(const ManageResult(ManageOutcome.done));
    await first;
    expect(manage.approvals.removed, ['2']);
    expect(manage.approvals.reads, hasLength(2));
    expect(ids(), ['1']);
    expect(controller.problem, isNull);
    expect(controller.isBusy(target), isFalse);
  });

  test('the next read decides what an unclear or refused answer was', () async {
    for (final outcome in [ManageOutcome.uncertain, ManageOutcome.refused]) {
      await controller.refresh();
      final target = controller.rows!.last;
      manage.approvals.removal = ManageResult(outcome, detail: 'why');
      final before = manage.approvals.removed.length;
      await remove(target);
      expect(manage.approvals.removed, hasLength(before + 1));
      expect(controller.problem, (
        name: target.pattern,
        kind: outcome == ManageOutcome.refused
            ? ManageProblemKind.refused
            : ManageProblemKind.uncertain,
        detail: 'why',
      ));
      // Another device did it, or the server got it after all.
      manage.approvals.rules = [
        for (final rule in manage.approvals.rules)
          if (rule.id != target.id) rule,
      ];
      await controller.reload();
      expect(controller.problem, isNull);
      manage.approvals.rules = [...manage.approvals.rules, target];
    }
  });

  test('actions wait for a read that succeeds', () async {
    await controller.reload();
    manage.approvals
      ..removal = const ManageResult(ManageOutcome.uncertain)
      ..readError = const ManageException(ManageFailure.offline);
    final target = controller.rows!.first;
    await remove(target);
    expect(controller.rows, hasLength(2));
    expect(controller.failure, ManageFailure.offline);
    expect(controller.problem!.kind, ManageProblemKind.uncertain);
    expect(controller.canAct(target), isFalse);
    await remove(target);
    expect(manage.approvals.removed, hasLength(1));
    manage.approvals.readError = null;
    await controller.reload();
    expect(controller.canAct(target), isTrue);
  });

  test('an answer of an older read never replaces a newer one', () async {
    await controller.reload();
    final gate = manage.approvals.readGate = Completer();
    final older = controller.reload();
    manage.approvals.readGate = null;
    await remove(controller.rows!.first);
    expect(ids(), ['1']);
    gate.complete();
    await older;
    expect(ids(), ['1']);
    expect(controller.loading, isFalse);
  });

  test('another credential closes the connection and drops the rows', () async {
    await controller.reload();
    repository.secrets['profile_a'] = 'second';
    await hosts.load();
    expect(manage.sources.single.closed, isTrue);
    expect(controller.rows, isNull);
    expect(controller.failure, ManageFailure.authenticationRequired);
    // The same server with its new password can be asked again.
    await controller.refresh();
    expect(manage.sources.last.secret, 'second');
    expect(controller.rows, hasLength(2));
  });

  test('a removed server is never asked again', () async {
    await controller.reload();
    await repository.remove(manageProfile);
    await hosts.load();
    await controller.refresh();
    expect(controller.rows, isNull);
    expect(manage.sources, hasLength(1));
    expect(manage.approvals.reads, hasLength(1));
  });

  test('an answer after the screen closed changes nothing', () async {
    final other = ManageListController<SavedApproval>(
      hosts: hosts,
      profile: manageProfile,
      manage: manage,
      version: '2.6.7',
      read: (source) => source.approvals!.read('/w'),
      idOf: (rule) => rule.id,
      nameOf: (rule) => rule.pattern,
    );
    await other.reload();
    final gate = manage.approvals.removeGate = Completer();
    final target = other.rows!.first;
    final removal = other.act(
      target,
      (source) => source.approvals!.remove(target),
      settled: (now) => now == null,
    );
    other.dispose();
    gate.complete(const ManageResult(ManageOutcome.done));
    await removal;
    expect(manage.approvals.reads, hasLength(1));
  });

  group('a list that moves', () {
    late ManageListController<Automation> automations;

    Future<void> start(WidgetTester tester) async {
      automations = ManageListController(
        hosts: hosts,
        profile: manageProfile,
        manage: manage,
        version: '2.6.7',
        read: (source) => source.automations!.read('/w'),
        idOf: (row) => row.id,
        nameOf: (row) => row.name,
        moving: (row) => row.running,
      );
      unawaited(automations.refresh());
      await tester.pump();
    }

    testWidgets('is read every 3 s while it moves, for 5 minutes at most', (
      tester,
    ) async {
      final port = manage.automations..rows = [automation('1')];
      await start(tester);
      await tester.pump(const Duration(minutes: 1));
      expect(port.reads, 1);

      port.rows = [automation('1', running: true)];
      unawaited(automations.refresh());
      await tester.pump();
      expect(port.reads, 2);
      await tester.pump(const Duration(seconds: 9));
      expect(port.reads, 5);

      automations.setVisible(false);
      await tester.pump(const Duration(minutes: 1));
      expect(port.reads, 5);
      automations.setVisible(true);
      await tester.pump(const Duration(hours: 1));
      expect(port.reads, inInclusiveRange(100, 107));

      port.rows = [automation('1')];
      final before = port.reads;
      unawaited(automations.refresh());
      await tester.pump(const Duration(minutes: 1));
      expect(port.reads, before + 1);
      automations.dispose();
    });

    testWidgets('a held run leaves the other actions free', (tester) async {
      final row = automation('1', kind: AutomationKind.program);
      final port = manage.automations..rows = [row];
      final gate = port.gates['run'] = Completer();
      await start(tester);
      void run() => unawaited(
        automations.act(
          row,
          (source) => source.automations!.run(row),
          settled: (now) => (now?.runCount ?? 0) > row.runCount,
          held: true,
        ),
      );
      run();
      run();
      await tester.pump(const Duration(seconds: 40));
      expect(port.sent, ['run 1']);
      expect(automations.isHeld(row), isTrue);
      expect(automations.canAct(row), isTrue);
      unawaited(
        automations.act(
          row,
          (source) => source.automations!.pause(row),
          settled: (_) => true,
        ),
      );
      await tester.pump();
      expect(port.sent, ['run 1', 'pause 1']);
      port.rows = [automation('1', kind: AutomationKind.program, runCount: 1)];
      gate.complete(const ManageResult(ManageOutcome.done));
      await tester.pump();
      expect(automations.isHeld(row), isFalse);
      expect(automations.problem, isNull);
      automations.dispose();
    });

    testWidgets('a run whose automation vanished did not succeed', (
      tester,
    ) async {
      final row = automation('1');
      final port = manage.automations..rows = [row];
      port.onAction = (_, _) => port.rows = const [];
      await start(tester);
      unawaited(
        automations.act(
          row,
          (source) => source.automations!.run(row),
          settled: (now) => now != null && now.runCount > row.runCount,
        ),
      );
      await tester.pump();
      expect(automations.problem!.kind, ManageProblemKind.gone);
      automations.dispose();
    });
  });
}
