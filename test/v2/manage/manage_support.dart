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
    this.offered = const {ManageCapabilities.savedApprovals},
    FakeApprovals? approvals,
  }) : approvals = approvals ?? FakeApprovals();

  Set<String> offered;
  final FakeApprovals approvals;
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
