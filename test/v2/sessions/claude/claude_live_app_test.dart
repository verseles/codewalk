@Timeout(Duration(minutes: 4))
library;

import 'package:flutter_test/flutter_test.dart';

import 'claude_fake_scenarios.dart';
import 'claude_shared_scenarios.dart';
import 'claude_target.dart';
import 'claude_wiring_scenarios.dart';
import 'claude_workspace_fake_scenarios.dart';

void main() {
  defineSharedClaudeScenarios(
    label: claudeLive ? 'installed Claude Code' : 'fake Claude Code',
    start: () async =>
        claudeLive ? LiveClaudeTarget.start() : FakeClaudeTarget.start(),
  );
  defineSharedClaudeWiringScenarios(
    label: claudeLive ? 'installed Claude Code' : 'fake Claude Code',
    start: () async =>
        claudeLive ? LiveClaudeTarget.start() : FakeClaudeTarget.start(),
  );
  if (!claudeLive) {
    defineFakeClaudeScenarios();
    defineFakeClaudeWiringScenarios();
    defineFakeClaudeWorkspaceScenarios();
  }
}
