@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:codewalk_ssh/local.dart';
import 'package:harness_antigravity/harness_antigravity.dart';
import 'package:test/test.dart';

import 'support/antigravity_harness.dart';

/// Antigravity on the computer of the app (#763): the same scripts, without
/// SSH.
void main() {
  test('a run goes on without the app and is found again', () async {
    // The system ends what a logout leaves; over SSH a unit would be needed.
    final h = AgyHarness(systemd: true);
    addTearDown(h.dispose);
    final scope = File('${h.home}/scope')
      ..writeAsStringSync(
        '#!/bin/sh\necho "\$1" >> "\$HOME/scoped"\nexec "\$@"\n',
      );
    Process.runSync('chmod', ['755', scope.path]);
    SshAntigravityShell open() => SshAntigravityShell(
      LocalHostConnection(
        LocalEnvironment(
          login: {
            ...h.shell.environment,
            // Of the agent alone.
            'XDG_STATE_HOME': '${h.home}/of-the-agent',
          }..remove('SSH_CONNECTION'),
          stateHome: '${h.home}/state',
          scope: 'scope',
        ),
      ),
    );
    Future<Map<String, Object?>> json(
      AntigravityShell shell,
      String script,
      List<String> args,
    ) async {
      final result = await shell.run(
        script,
        args,
        timeout: const Duration(seconds: 20),
      );
      expect(result.exitCode, 0, reason: result.stderrText);
      return jsonDecode(result.stdoutText) as Map<String, Object?>;
    }

    final first = open();
    final probe = await runAntigravityProbe(first);
    expect((probe.local, probe.sshConnectionSet), (true, false));
    expect(probe.canKeepRunning, isTrue);
    expect(await probe.checkLogin(first), AntigravityLogin.signedIn);
    expect((await first.run(antigravityOwnScript, ['s1'])).exitCode, 0);
    final run = await json(first, antigravityLaunchScript, [
      h.agy,
      's1',
      'r1',
      h.project,
    ]);
    // Where a phone over SSH looks too.
    expect(Directory(h.run).existsSync(), isTrue);
    expect(File('${h.home}/scoped').readAsLinesSync(), ['setsid']);
    expect(File('${h.home}/flags').existsSync(), isFalse);
    final names = File(
      '/proc/${run['pid']}/environ',
    ).readAsStringSync().split('\u0000');
    expect(names, contains('XDG_STATE_HOME=${h.home}/of-the-agent'));
    expect(names.where((name) => name.startsWith('CODEWALK_LOCAL')), isEmpty);
    expect(names.where((name) => name.startsWith('CODEWALK_S')), isEmpty);
    await first.connection.close();

    final status = await json(open(), antigravityStatusScript, ['s1', 'r1']);
    expect(status['alive'], isTrue);
  });
}
