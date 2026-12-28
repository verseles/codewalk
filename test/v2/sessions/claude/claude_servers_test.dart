import 'dart:async';
import 'dart:convert';

import 'package:codewalk/platform/sessions/claude/claude_servers.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:flutter_test/flutter_test.dart';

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
  _FakeConnection();
  bool closed = false;
  final _done = Completer<void>();

  void drop() {
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> close() async {
    closed = true;
    drop();
  }

  @override
  Future<SshRunResult> run(
    String command, {
    List<int>? stdin,
    Duration? timeout,
  }) async => SshRunResult(
    stdout: utf8.encode(jsonEncode(_probeAnswer)),
    stderr: const [],
    exitCode: 0,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _endpoint = Uri.parse('ssh://desk.local:22/');
final _secret = const SshAccess.password(user: 'me', password: 'x').encode();
final _credential = EndpointCredential(
  kind: EndpointAuthKind.sshLogin,
  secret: _secret,
);
final _profile = EndpointProfile(
  id: 'profile_claude1',
  label: 'Desk',
  endpoint: _endpoint,
  harnessKind: 'claude',
);

Future<void> _until(bool Function() check) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!check()) {
    if (DateTime.now().isAfter(deadline)) fail('timed out');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  test(
    'a recovered connection is known and handed to the next server',
    () async {
      final servers = ClaudeServers(linger: const Duration(milliseconds: 40));
      final connection = _FakeConnection();
      const assessment = EndpointAssessment(
        EndpointStatus.compatible,
        version: '2.1.350',
      );
      servers.recovered(_endpoint, _secret, connection, assessment);
      expect(
        servers.known(_endpoint, _secret)?.status,
        EndpointStatus.compatible,
      );
      final lease = servers.acquire(_profile, _credential);
      expect(lease.server.phase, ClaudeServerPhase.live);
      expect(lease.server.connection, same(connection));
      expect(lease.server.assessment?.version, '2.1.350');
      expect(
        servers.known(_endpoint, _secret)?.status,
        EndpointStatus.compatible,
      );
      lease.release();
      await _until(() => connection.closed);
    },
  );

  test('a server connects, probes and closes when idle', () async {
    final connection = _FakeConnection();
    final servers = ClaudeServers(
      connect: (_, _) async => connection,
      linger: const Duration(milliseconds: 40),
    );
    final lease = servers.acquire(_profile, _credential);
    expect(await lease.server.ready(), same(connection));
    expect(lease.server.phase, ClaudeServerPhase.live);
    expect(lease.server.probe?.claudePath, '/usr/bin/claude');
    expect(lease.server.assessment?.version, '2.1.350');
    expect(
      servers.known(_endpoint, _secret)?.status,
      EndpointStatus.compatible,
    );
    lease.release();
    await _until(() => connection.closed);
  });

  test('a dropped connection reconnects and is known again', () async {
    final first = _FakeConnection();
    final second = _FakeConnection();
    var connections = 0;
    final servers = ClaudeServers(
      connect: (_, _) async => connections++ == 0 ? first : second,
      linger: const Duration(milliseconds: 40),
      backoff: const [0],
    );
    final lease = servers.acquire(_profile, _credential);
    expect(await lease.server.ready(), same(first));
    first.drop();
    await _until(() => lease.server.connection == second);
    expect(second.closed, isFalse);
    expect(
      servers.known(_endpoint, _secret)?.status,
      EndpointStatus.compatible,
    );
    lease.release();
    await _until(() => second.closed);
  });

  test(
    'non-destructive _adopt keeps live same-transport lease intact',
    () async {
      const confirmed = SshAccess.password(
        user: 'me',
        password: 'x',
        identity: 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAItest',
      );
      final secret = confirmed.encode();
      final credential = EndpointCredential(
        kind: EndpointAuthKind.sshLogin,
        secret: secret,
      );
      final shared = _FakeSharedLease();
      final incoming = _FakeSharedLease(token: shared.transportToken);
      final pool = SshConnectionPool();
      var calls = 0;
      final servers = ClaudeServers(
        pool: pool,
        connect: (_, _) async => calls++ == 0 ? shared : incoming,
        linger: const Duration(milliseconds: 40),
      );
      final lease = servers.acquire(_profile, credential);
      await _until(() => lease.server.phase == ClaudeServerPhase.live);
      expect(lease.server.connection, same(shared));

      servers.recovered(
        _endpoint,
        secret,
        incoming,
        const EndpointAssessment(EndpointStatus.compatible, version: '2.1.351'),
      );
      await _until(() => incoming.closed);
      expect(lease.server.connection, same(shared));
      expect(shared.closed, isFalse);
      expect(lease.server.assessment?.version, '2.1.351');
      expect(shared.promoted, greaterThan(0));
      lease.release();
      await _until(() => shared.closed);
    },
  );

  test(
    'two profiles sharing endpoint and secret keep both servers alive',
    () async {
      final c1 = _FakeConnection();
      final c2 = _FakeConnection();
      var calls = 0;
      final servers = ClaudeServers(
        connect: (_, _) async => calls++ == 0 ? c1 : c2,
        linger: const Duration(milliseconds: 40),
      );
      final profile2 = EndpointProfile(
        id: 'profile_claude2',
        label: 'Desk 2',
        endpoint: _endpoint,
        harnessKind: 'claude',
      );
      final l1 = servers.acquire(_profile, _credential);
      final l2 = servers.acquire(profile2, _credential);
      await _until(() => l1.server.phase == ClaudeServerPhase.live);
      await _until(() => l2.server.phase == ClaudeServerPhase.live);
      expect(c1.closed, isFalse);
      expect(c2.closed, isFalse);
      l1.release();
      l2.release();
      await _until(() => c1.closed && c2.closed);
    },
  );
}

final class _FakeSharedLease implements SharedSshLease {
  _FakeSharedLease({Object? token}) : transportToken = token ?? Object();

  @override
  final Object transportToken;
  bool closed = false;
  int promoted = 0;
  final _done = Completer<void>();

  @override
  void promoteFromProbe() => promoted++;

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
  }) async => SshRunResult(
    stdout: utf8.encode(jsonEncode(_probeAnswer)),
    stderr: const [],
    exitCode: 0,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
