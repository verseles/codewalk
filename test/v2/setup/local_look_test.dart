@TestOn('linux || mac-os')
library;

import 'dart:io';

import 'package:codewalk/platform/endpoints/local_prober_io.dart';
import 'package:codewalk/platform/endpoints/ssh_prober_io.dart';
import 'package:codewalk/platform/sessions/claude/claude_servers.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/local.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a look at a ready agent keeps nothing of its connection', () async {
    final home = Directory.systemTemp.createTempSync('cw-look-');
    addTearDown(() => home.deleteSync(recursive: true));
    final bin = Directory('${home.path}/bin')..createSync();
    final program = File('${bin.path}/claude')
      ..writeAsStringSync(r'''#!/bin/sh
case "$*" in
  --version) echo '99.0.0 (Claude Code)' ;;
  'auth status') echo '{"loggedIn": true}' ;;
esac
''');
    Process.runSync('chmod', ['+x', program.path]);
    final opened = <LocalHostConnection>[];
    final found =
        await createLocalProber(
              fresh: true,
              startServices: false,
              open: ({refresh = false}) async {
                final host = LocalHostConnection(
                  LocalEnvironment(
                    login: {
                      'HOME': home.path,
                      'PATH': '${bin.path}:/usr/bin:/bin',
                    },
                    stateHome: '${home.path}/state',
                  ),
                );
                opened.add(host);
                return host;
              },
            )!
            .start(EndpointProfile.localEndpoint, 'look', harnessKind: 'claude')
            .result;
    expect(found.status, EndpointStatus.compatible);
    await opened.single.done.timeout(const Duration(seconds: 5));
    expect(
      ClaudeServers.shared.known(EndpointProfile.localEndpoint, 'look'),
      isNull,
    );
  });

  group('the look at Codex over SSH', () {
    final server = Uri.parse('ssh://desk.local:22/');
    final access = const SshAccess.password(
      user: 'me',
      password: 'pw',
    ).encode();

    Future<EndpointStatus> look(
      Future<HostConnection> Function() open, {
      String? secret,
    }) async => (await CodexInstallationLook(
      server,
      secret ?? access,
      open:
          ({required host, required port, required login, required timeout}) =>
              open(),
    ).result).status;

    test('tells the access from what fails after it', () async {
      Future<HostConnection> refuse(SshFailure failure) async =>
          throw SshException(failure);
      expect(
        await look(() => refuse(SshFailure.refusedLogin)),
        EndpointStatus.authenticationRequired,
      );
      expect(
        await look(() => refuse(SshFailure.unreachable)),
        EndpointStatus.unreachable,
      );
      expect(
        await look(() => refuse(SshFailure.unreachable), secret: 'nonsense'),
        EndpointStatus.credentialUnusable,
      );
      // It let us in, and then fell: the others may still answer.
      expect(
        await look(() async {
          final host = LocalHostConnection(
            LocalEnvironment(login: {'HOME': '/'}, stateHome: '/nowhere'),
          );
          await host.close();
          return host;
        }),
        EndpointStatus.unrecognized,
      );
    });
  });
}
