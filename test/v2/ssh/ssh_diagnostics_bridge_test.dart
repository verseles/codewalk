import 'package:codewalk/platform/ssh/ssh_diagnostics_bridge.dart';
import 'package:codewalk/shared/diagnostics/diagnostics_controller.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bridge detaches observer while disabled and resets links on clear', () {
    final diagnostics = DiagnosticsController();
    final pool = SshConnectionPool();
    final bridge = SshDiagnosticsBridge(diagnostics: diagnostics, pool: pool);
    addTearDown(bridge.dispose);
    addTearDown(diagnostics.dispose);

    expect(bridge.enabled, isFalse);
    expect(bridge.nextLink(), 0);
    bridge.onEvent(
      const SshConnectEvent(
        outcome: SshEventOutcome.success,
        severity: SshEventSeverity.info,
        elapsedMs: 12,
        link: 1,
      ),
    );
    expect(diagnostics.events, isEmpty);

    diagnostics.setEnabled(true);
    expect(bridge.enabled, isTrue);
    final link1 = bridge.nextLink();
    expect(link1, 1);
    bridge.onEvent(
      SshChannelOpenEvent(
        kind: SshChannelKind.exec,
        refusalStage: SshRefusalStage.open,
        outcome: SshEventOutcome.failure,
        severity: SshEventSeverity.warning,
        elapsedMs: 5,
        count: 10,
        link: link1,
      ),
    );
    expect(diagnostics.events, hasLength(1));
    final json = diagnostics.events.single.serialize();
    expect(json, contains('"operation":"sshChannelOpen"'));
    expect(json, contains('"detail":"openRefused"'));
    expect(json, contains('"count":10'));
    expect(json, contains('"link":1'));

    diagnostics.clear();
    expect(diagnostics.events, isEmpty);
    expect(bridge.nextLink(), 1);
  });

  test('copyFiltered keeps newest events within clipboard cap', () async {
    final diagnostics = DiagnosticsController()..setEnabled(true);
    addTearDown(diagnostics.dispose);
    for (var i = 0; i < 600; i++) {
      diagnostics.record(
        DiagnosticOperation.sshExec,
        DiagnosticOutcome.success,
        elapsedMs: i,
      );
    }
    late String copied;
    final result = await diagnostics.copyFiltered(
      write: (text) async => copied = text,
    );
    expect(result, DiagnosticCopyResult.truncated);
    expect(copied, contains('"elapsedMs":599'));
    expect(copied, isNot(contains('"elapsedMs":0\n')));
  });
}
