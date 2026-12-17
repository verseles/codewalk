@Timeout(Duration(minutes: 3))
library;

import 'package:flutter_test/flutter_test.dart';

import '../../../../packages/harness_codex/test/support/real_codex.dart';
import 'codex_fake_scenarios.dart';
import 'codex_shared_scenarios.dart';
import 'codex_target.dart';
import 'fake_codex.dart';

/// The app's own ports against the fake by default, or the installed Codex
/// with `CODEX_LIVE=1`.
void main() {
  defineSharedCodexScenarios(
    label: RealCodex.enabled ? 'installed Codex' : 'fake Codex',
    start: () async =>
        RealCodex.enabled ? LiveCodex(await RealCodex.start()) : FakeCodex(),
  );
  defineFakeCodexScenarios();
}
