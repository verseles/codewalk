import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

void main() {
  Set<String> offered(String? version) => {
    for (final MapEntry(:key, :value) in openCodeManageCapabilities(
      version,
    ).entries)
      if (value.isAvailable) key,
  };

  test('only a known, supported version offers management', () {
    for (final version in [null, '', '1.9.0', '2.0.19', '2.4.0-beta.1']) {
      expect(offered(version), isEmpty, reason: '$version');
    }
    const early = {
      ManageCapabilities.savedApprovals,
      ManageCapabilities.mcp,
      ManageCapabilities.mcpEvents,
    };
    expect(offered('2.0.20'), early);
    expect(offered('2.3.9'), early);
    expect(offered('2.4.0'), contains(ManageCapabilities.automations));
    // What it connects or disconnects lasts until it restarts.
    expect(
      offered('2.6.7'),
      ManageCapabilities.keys.toSet()..remove(ManageCapabilities.mcpKept),
    );
  });

  test('an automation runs on request from 2.4.5 on', () {
    expect(openCodeRunsAutomationsNow(null), isFalse);
    expect(openCodeRunsAutomationsNow('2.4.4'), isFalse);
    expect(openCodeRunsAutomationsNow('2.4.5'), isTrue);
  });
}
