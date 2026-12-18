import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';

final _access = const SshAccess.password(user: 'me', password: 'secret');
final _secret = _access.encode();

ClaudeEndpointProber _prober(
  TestHarness harness, {
  Map<String, String> environment = const {},
  ClaudeProbeAdopt? adopt,
}) => ClaudeEndpointProber(
  shell: LocalClaudeShell(
    sh: harness.shellInfo.path,
    environment: {...harness.env, ...environment},
  ),
  adopt: adopt,
);

void _linkTools(Directory bin, Iterable<String> tools) {
  bin.createSync(recursive: true);
  for (final tool in tools) {
    final result = Process.runSync('/bin/sh', [
      '-c',
      r'command -v "$1"',
      'sh',
      tool,
    ]);
    final path = (result.stdout as String).trim();
    if (path.isEmpty) throw StateError('missing tool $tool');
    Link('${bin.path}/$tool').createSync(path);
  }
}

const _probeAnswer = {
  'os': 'linux',
  'arch': 'x86_64',
  'shell': '/bin/bash',
  'claude': '/usr/bin/claude',
  'version': '2.1.350 (Claude Code)',
  'auth': {
    'loggedIn': true,
    'authMethod': 'claude.ai',
    'apiProvider': 'firstParty',
  },
  'helpers': {
    'setsid': true,
    'perl': false,
    'systemd-run': false,
    'tail': true,
    'mkfifo': true,
  },
  'killUserProcesses': false,
  'linger': null,
  'stateRoot': '/home/me/.local/state/codewalk/claude',
};

final class _FakeConnection implements SshConnection {
  _FakeConnection(this.answer);
  final String answer;
  bool closed = false;
  final _done = Completer<void>();

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> close() async {
    closed = true;
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<SshRunResult> run(
    String command, {
    List<int>? stdin,
    Duration? timeout,
  }) async =>
      SshRunResult(stdout: utf8.encode(answer), stderr: const [], exitCode: 0);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('probe over LocalClaudeShell and fake_claude.py', () {
    for (final shell in availableShells()) {
      test(
        '[${shell.name}] signed in is compatible with its version',
        () async {
          final harness = TestHarness.create(shell);
          addTearDown(harness.dispose);
          final found = await _prober(
            harness,
          ).start(Uri.parse('ssh://desk'), _secret).result;
          expect(found.status, EndpointStatus.compatible);
          expect(found.version, '2.1.350');
          expect(found.detail, isNull);
        },
      );

      test('[${shell.name}] signed out is harnessSignedOut', () async {
        final harness = TestHarness.create(
          shell,
          extraEnv: {'FAKE_CLAUDE_LOGGED_IN': '0'},
        );
        addTearDown(harness.dispose);
        final found = await _prober(
          harness,
        ).start(Uri.parse('ssh://desk'), _secret).result;
        expect(found.status, EndpointStatus.harnessSignedOut);
        expect(found.version, '2.1.350');
      });

      test('[${shell.name}] no claude is harnessMissing', () async {
        final harness = TestHarness.create(shell, installClaude: false);
        addTearDown(harness.dispose);
        final found = await _prober(
          harness,
        ).start(Uri.parse('ssh://desk'), _secret).result;
        expect(found.status, EndpointStatus.harnessMissing);
      });

      test('[${shell.name}] 2.1.300 is belowMinimum', () async {
        final harness = TestHarness.create(
          shell,
          extraEnv: {'FAKE_CLAUDE_VERSION': '2.1.300'},
        );
        addTearDown(harness.dispose);
        final found = await _prober(
          harness,
        ).start(Uri.parse('ssh://desk'), _secret).result;
        expect(found.status, EndpointStatus.belowMinimum);
        expect(found.version, '2.1.300');
      });

      test('[${shell.name}] minimal 2.1.322 is compatible', () async {
        final harness = TestHarness.create(
          shell,
          extraEnv: {'FAKE_CLAUDE_VERSION': '2.1.322'},
        );
        addTearDown(harness.dispose);
        final found = await _prober(
          harness,
        ).start(Uri.parse('ssh://desk'), _secret).result;
        expect(found.status, EndpointStatus.compatible);
        expect(found.version, '2.1.322');
      });

      test(
        '[${shell.name}] a Windows-like uname is unsupportedPlatform',
        () async {
          final harness = TestHarness.create(shell);
          addTearDown(harness.dispose);
          final bin = Directory('${harness.temp.path}/fake-bin')
            ..createSync(recursive: true);
          final uname = File('${bin.path}/uname')
            ..writeAsStringSync('#!/bin/sh\nprintf "%s\\n" MINGW64_NT-10.0\n');
          final result = Process.runSync('chmod', ['+x', uname.path]);
          expect(result.exitCode, 0);
          final found = await _prober(
            harness,
            environment: {'PATH': '${bin.path}:${harness.env['PATH']}'},
          ).start(Uri.parse('ssh://desk'), _secret).result;
          expect(found.status, EndpointStatus.unsupportedPlatform);
          expect(found.detail, EndpointDetail.unsupportedSystem);
        },
      );

      test(
        '[${shell.name}] no setsid and no perl is unsupportedPlatform',
        () async {
          final harness = TestHarness.create(shell);
          addTearDown(harness.dispose);
          final bin = Directory('${harness.temp.path}/limited-bin');
          _linkTools(bin, [
            'sh',
            'uname',
            'tr',
            'awk',
            'grep',
            'sed',
            'head',
            'python3',
          ]);
          final found = await _prober(
            harness,
            environment: {'PATH': bin.path},
          ).start(Uri.parse('ssh://desk'), _secret).result;
          expect(found.status, EndpointStatus.unsupportedPlatform);
          expect(found.detail, EndpointDetail.cannotKeepRunning);
        },
      );
    }
  });

  group('probe task and SSH failures', () {
    test('every failure of the connection has its own meaning', () {
      EndpointStatus status(SshFailure failure) =>
          claudeSshAssessment(SshException(failure)).status;
      expect(
        {for (final f in SshFailure.values) f: status(f)},
        {
          SshFailure.unreachable: EndpointStatus.unreachable,
          SshFailure.disconnected: EndpointStatus.unreachable,
          SshFailure.unknownHostKey: EndpointStatus.identityUnconfirmed,
          SshFailure.changedHostKey: EndpointStatus.identityChanged,
          SshFailure.invalidPrivateKey: EndpointStatus.credentialUnusable,
          SshFailure.passphraseNeeded: EndpointStatus.credentialUnusable,
          SshFailure.refusedLogin: EndpointStatus.authenticationRequired,
          SshFailure.channelRefused: EndpointStatus.serviceUnavailable,
        },
      );
      const key = SshHostKey(type: 'ssh-ed25519', key: 'QUJD');
      final unconfirmed = claudeSshAssessment(
        const SshException(
          SshFailure.unknownHostKey,
          hostKey: key,
          fingerprint: 'SHA256:abc',
        ),
      );
      expect(unconfirmed.status, EndpointStatus.identityUnconfirmed);
      expect(unconfirmed.identity?.fingerprint, 'SHA256:abc');
      expect(unconfirmed.identity?.proof, '$key');
    });

    test('a cancelled check answers at once', () async {
      final gate = Completer<SshConnection>();
      final task = ClaudeEndpointProber(
        connector: (_, _) => gate.future,
      ).start(Uri.parse('ssh://desk'), _secret);
      task.cancel();
      expect((await task.result).status, EndpointStatus.cancelled);
    });

    test('an unreadable sign-in never reaches the network', () async {
      final task = ClaudeEndpointProber(
        connector: (_, _) => fail('connected'),
      ).start(Uri.parse('ssh://desk'), 'a plain password');
      expect((await task.result).status, EndpointStatus.credentialUnusable);
    });

    test(
      'a compatible probe hands its connection over instead of closing it',
      () async {
        final adopted = <EndpointAssessment>[];
        final connection = _FakeConnection(jsonEncode(_probeAnswer));
        final found = await ClaudeEndpointProber(
          connector: (_, _) async => connection,
          adopt: (ssh, assessment, probe) {
            expect(ssh, same(connection));
            expect(probe.claudePath, '/usr/bin/claude');
            adopted.add(assessment);
          },
        ).start(Uri.parse('ssh://desk'), _secret).result;
        expect(found.status, EndpointStatus.compatible);
        expect(adopted, hasLength(1));
        expect(connection.closed, isFalse);
        await connection.close();
      },
    );

    test('a signed-out probe closes its connection', () async {
      final answer = {
        ..._probeAnswer,
        'auth': {'loggedIn': false, 'authMethod': null, 'apiProvider': null},
      };
      final connection = _FakeConnection(jsonEncode(answer));
      final found = await ClaudeEndpointProber(
        connector: (_, _) async => connection,
        adopt: (_, _, _) => fail('adopted'),
      ).start(Uri.parse('ssh://desk'), _secret).result;
      expect(found.status, EndpointStatus.harnessSignedOut);
      expect(connection.closed, isTrue);
    });

    test('probe and agents calls carry a 20 second timeout', () async {
      final shell = _TimeoutShell(
        onRun: (script, args, timeout) async => ClaudeShellResult(
          exitCode: 0,
          stdout: utf8.encode(
            script == claudeProbeScript ? jsonEncode(_probeAnswer) : '[]',
          ),
          stderr: const [],
        ),
      );
      final probe = await runClaudeProbe(shell);
      expect(probe.claudePath, '/usr/bin/claude');
      expect(shell.timeouts.first, const Duration(seconds: 20));
      final runs = ClaudeRuns(shell: shell, stateRoot: '/tmp/state');
      expect(await runs.agents('/usr/bin/claude'), '[]');
      expect(shell.timeouts.last, const Duration(seconds: 20));
      final slow = _TimeoutShell(
        onRun: (script, args, timeout) async =>
            throw TimeoutException('slow probe'),
      );
      await expectLater(runClaudeProbe(slow), throwsA(isA<TimeoutException>()));
    });
  });
}

final class _TimeoutShell implements ClaudeShell {
  _TimeoutShell({required this.onRun});

  final Future<ClaudeShellResult> Function(
    String script,
    List<String> args,
    Duration? timeout,
  )
  onRun;
  final timeouts = <Duration?>[];

  @override
  Future<ClaudeProcess> start(String script, List<String> args) =>
      throw StateError('disconnected');

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) {
    timeouts.add(timeout);
    return onRun(script, args, timeout);
  }
}
