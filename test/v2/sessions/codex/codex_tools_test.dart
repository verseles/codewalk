@Timeout(Duration(minutes: 3))
library;

import 'package:flutter_test/flutter_test.dart';

import '../../../../packages/harness_codex/test/support/real_codex.dart';
import 'codex_target.dart';
import 'codex_tools_scenarios.dart';
import 'codex_turn_controller_scenario.dart';
import 'fake_codex.dart';

/// What the user does beside talking, on the fake by default or the installed
/// Codex with `CODEX_LIVE=1`.
void main() {
  defineCodexToolsScenarios(
    label: RealCodex.enabled ? 'installed Codex tools' : 'fake Codex tools',
    start: () async =>
        RealCodex.enabled ? LiveCodex(await RealCodex.start()) : FakeCodex(),
  );
  defineCodexTurnControllerScenario();
}
