import 'dart:async';

import 'package:codewalk/features/hosts/hosts_controller.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/manage/server_manage.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../hosts/fakes.dart';

final manageProfile = EndpointProfile(
  id: 'profile_a',
  label: 'Server A',
  endpoint: Uri.parse('http://127.0.0.1:4096/'),
);

Future<(HostsController, MemoryProfiles)> manageHosts() async {
  final repository = MemoryProfiles();
  await repository.save(manageProfile, 'first');
  final hosts = HostsController(repository: repository, prober: FakeProber());
  await hosts.load();
  return (hosts, repository);
}

/// A server that offers [offered] and answers from its ports; it keeps the
/// sources it opened.
class FakeManage implements ServerManage {
  FakeManage({
    this.offered = const {
      ManageCapabilities.savedApprovals,
      ManageCapabilities.automations,
    },
    FakeApprovals? approvals,
    FakeAutomations? automations,
  }) : approvals = approvals ?? FakeApprovals(),
       automations = automations ?? FakeAutomations();

  Set<String> offered;
  final FakeApprovals approvals;
  final FakeAutomations automations;
  final sources = <FakeManageSource>[];

  @override
  Map<String, Capability> capabilities(
    EndpointProfile profile, {
    required String? version,
  }) => {
    for (final name in ManageCapabilities.keys)
      name: Capability(
        support: const OpenValue.known(Support.native),
        verified: version != null && offered.contains(name),
      ),
  };

  @override
  ServerManageSource open(
    EndpointProfile profile,
    EndpointCredential credential, {
    required String version,
  }) {
    final source = FakeManageSource(this, profile, credential.secret);
    sources.add(source);
    return source;
  }
}

class FakeManageSource implements ServerManageSource {
  FakeManageSource(this.manage, this.profile, this.secret);

  final FakeManage manage;
  final EndpointProfile profile;
  final String secret;
  bool closed = false;

  @override
  SavedApprovalsPort? get approvals => manage.approvals;

  @override
  AutomationsPort? get automations => manage.automations;

  @override
  void close() => closed = true;
}

class FakeApprovals implements SavedApprovalsPort {
  FakeApprovals([this.rules = const []]);

  List<SavedApproval> rules;
  Object? readError;
  Completer<void>? readGate;
  Completer<ManageResult>? removeGate;

  /// What a removal answers without a gate; done takes the rule away.
  ManageResult removal = const ManageResult(ManageOutcome.done);
  final reads = <String>[];
  final removed = <String>[];

  @override
  Future<List<SavedApproval>> read(String directory) async {
    reads.add(directory);
    final answer = rules;
    await readGate?.future;
    if (readError case final error?) throw error;
    return answer;
  }

  @override
  Future<ManageResult> remove(SavedApproval approval) async {
    removed.add(approval.id);
    final result = await (removeGate?.future ?? Future.value(removal));
    if (result.outcome == ManageOutcome.done) {
      rules = [
        for (final rule in rules)
          if (rule.id != approval.id) rule,
      ];
    }
    return result;
  }
}

class FakeAutomations implements AutomationsPort {
  FakeAutomations([this.rows = const []]);

  List<Automation> rows;
  Object? readError;

  /// `action id` of each request, in order.
  final sent = <String>[];
  int reads = 0;

  /// Holds each action, by its name, until the test completes it.
  final gates = <String, Completer<ManageResult>>{};

  /// What the server does with an action it accepts.
  void Function(String action, Automation row)? onAction;

  @override
  Future<List<Automation>> read(String directory) async {
    reads++;
    if (readError case final error?) throw error;
    return rows;
  }

  Future<ManageResult> _send(String action, Automation row) async {
    sent.add('$action ${row.id}');
    final result =
        await (gates[action]?.future ??
            Future.value(const ManageResult(ManageOutcome.done)));
    if (result.outcome == ManageOutcome.done) onAction?.call(action, row);
    return result;
  }

  @override
  Future<ManageResult> pause(Automation row) => _send('pause', row);
  @override
  Future<ManageResult> resume(Automation row) => _send('resume', row);
  @override
  Future<ManageResult> run(Automation row) => _send('run', row);
  @override
  Future<ManageResult> remove(Automation row) => _send('delete', row);
}

Automation automation(
  String id, {
  String? name,
  String group = 'a',
  String directory = '/work/alpha',
  AutomationTrigger trigger = const AutomationEvery(
    '5 minutes',
    interval: Duration(minutes: 5),
  ),
  AutomationKind kind = AutomationKind.prompt,
  String work = 'Check the build',
  AutomationStatus status = AutomationStatus.active,
  bool running = false,
  bool? canRunNow,
  int runCount = 0,
  DateTime? nextRunAt,
  DateTime? lastRunAt,
  AutomationOutcome? outcome,
  String? output,
  SessionRef? conversation,
}) => Automation(
  id: id,
  name: name ?? 'Job $id',
  groupKey: group,
  directory: directory,
  trigger: trigger,
  timeZone: 'America/Sao_Paulo',
  kind: OpenValue.known(kind),
  work: work,
  status: OpenValue.known(status),
  running: running,
  nextRunAt: nextRunAt,
  runCount: runCount,
  lastRunAt: lastRunAt,
  lastOutcome: outcome == null ? null : OpenValue.known(outcome),
  lastOutput: output,
  conversation: conversation,
  canRunNow: canRunNow ?? status == AutomationStatus.active && !running,
  runHeld: kind == AutomationKind.program,
);

SavedApproval rule(
  String id, {
  String action = 'shell',
  String pattern = 'git status*',
  int day = 1,
  bool shared = false,
}) => SavedApproval(
  id: id,
  action: action,
  pattern: pattern,
  savedAt: DateTime.utc(2026, 1, day),
  sharedAcrossFolders: shared,
);

/// Shows [page] alone, in a window of [size].
Future<void> pumpManage(
  WidgetTester tester,
  Widget page, {
  Size size = const Size(390, 844),
  double scale = 1,
  Locale? locale,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: V2Localizations.localizationsDelegates,
      supportedLocales: V2Localizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(body: page),
    ),
  );
  await tester.pump();
  await tester.pump();
}
