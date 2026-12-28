@TestOn('linux || mac-os')
library;

import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/local.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';

/// Claude Code on the computer of the app (#763): the same scripts, without
/// SSH.
void main() {
  late TestHarness harness;
  tearDown(() => harness.dispose());

  void program(String name, String text) {
    final file = File('${harness.home.path}/.local/bin/$name')
      ..writeAsStringSync('#!/bin/sh\n$text\n');
    Process.runSync('chmod', ['755', file.path]);
  }

  HostConnection host({String? scope}) => LocalHostConnection(
    LocalEnvironment(
      login: {
        ...harness.env,
        'PATH': '${harness.home.path}/.local/bin:${harness.env['PATH']}',
        // Of the agent alone: CodeWalk keeps its runs where SSH finds them.
        'XDG_STATE_HOME': '${harness.temp.path}/of-the-agent',
      },
      stateHome: harness.state.path,
      scope: scope,
    ),
  );

  test('a run goes on without the app and is found again', () async {
    harness = TestHarness.create(availableShells().first);
    // A system that ends what a logout leaves, without lingering: over SSH no
    // run could stay.
    program('busctl', "echo 'b true'");
    program('loginctl', 'echo Linger=no');
    program('systemd-run', 'echo unit >> "\$HOME/units"; exit 1');
    program('scope', 'echo "\$1" >> "\$HOME/scoped"; exec "\$@"');

    final first = host(scope: 'scope');
    final probe = await runClaudeProbe(SshClaudeShell(first));
    expect(probe.local, isTrue);
    expect(probe.stateRoot, harness.stateRoot);
    expect(claudeAssessment(probe).status, EndpointStatus.compatible);
    final run = await harness.launch(
      manager: ClaudeRuns(
        shell: SshClaudeShell(first),
        stateRoot: probe.stateRoot,
      ),
    );
    expect(run.runDir, startsWith('${harness.stateRoot}/'));
    // The run and its watchdog both leave the app's control group.
    expect(File('${harness.home.path}/scoped').readAsLinesSync(), [
      'setsid',
      'setsid',
    ]);
    expect(File('${harness.home.path}/units').existsSync(), isFalse);
    if (Platform.isLinux) {
      final names = File(
        '/proc/${run.pid}/environ',
      ).readAsStringSync().split('\u0000');
      expect(
        names,
        contains('XDG_STATE_HOME=${harness.temp.path}/of-the-agent'),
      );
      expect(names.where((name) => name.startsWith('CODEWALK_LOCAL')), isEmpty);
      expect(names.where((name) => name.startsWith('CODEWALK_S')), isEmpty);
    }
    await first.close();

    final second = host();
    final again = await ClaudeRuns(
      shell: SshClaudeShell(second),
      stateRoot: probe.stateRoot,
    ).listRuns();
    expect(again.single.runId, run.runId);
    expect(again.single.alive, isTrue);
    await second.close();
  });
}
