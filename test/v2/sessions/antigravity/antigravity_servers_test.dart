import 'package:codewalk/platform/sessions/antigravity/antigravity_servers.dart';
import 'package:codewalk/platform/sessions/host/host_servers.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'antigravity_rig.dart';

Future<void> _until(bool Function() check) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!check()) {
    if (DateTime.now().isAfter(deadline)) fail('timed out');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  test(
    'a recovered connection is known and handed to the next server',
    () async {
      final harness = AgyHarness();
      addTearDown(harness.dispose);
      final servers = serversFor(harness);
      final connection = harness.connect();
      const assessment = EndpointAssessment(
        EndpointStatus.compatible,
        version: '1.6.1',
      );
      servers.recovered(
        antigravityProfile.endpoint,
        antigravityCredential.secret,
        connection,
        assessment,
      );
      expect(
        servers
            .known(
              Uri.parse('ssh://desk.local:22/'),
              antigravityCredential.secret,
            )
            ?.status,
        EndpointStatus.compatible,
      );
      final lease = servers.acquire(antigravityProfile, antigravityCredential);
      expect(lease.server.phase, HostServerPhase.live);
      expect(lease.server.connection, same(connection));
      expect(lease.server.assessment?.version, '1.6.1');
      lease.release();
      await _until(() => connection.closed);
    },
  );

  test(
    'a server connects, probes, checks login and closes when idle',
    () async {
      final harness = AgyHarness();
      addTearDown(harness.dispose);
      final servers = serversFor(harness);
      final lease = servers.acquire(antigravityProfile, antigravityCredential);
      final connection = await lease.server.ready();
      expect(lease.server.phase, HostServerPhase.live);
      expect(lease.server.probe?.agyPath, harness.agy);
      expect(lease.server.assessment?.version, '1.6.1');
      expect(
        servers
            .known(antigravityProfile.endpoint, antigravityCredential.secret)
            ?.status,
        EndpointStatus.compatible,
      );
      lease.release();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(
        servers.known(
          antigravityProfile.endpoint,
          antigravityCredential.secret,
        ),
        isNull,
      );
      expect((connection as AntigravityTestConnection).closed, isTrue);
    },
  );

  test('a dropped connection reconnects and is known again', () async {
    final harness = AgyHarness();
    addTearDown(harness.dispose);
    final connections = <AntigravityTestConnection>[];
    final servers = AntigravityServers(
      linger: Duration.zero,
      backoff: const [0],
      connect: (_, _) async {
        final connection = harness.connect();
        connections.add(connection);
        return connection;
      },
    );
    final lease = servers.acquire(antigravityProfile, antigravityCredential);
    final first = await lease.server.ready();
    expect(connections, hasLength(1));
    connections.first.drop();
    await _until(
      () =>
          lease.server.connection != null &&
          !identical(lease.server.connection, first),
    );
    expect(lease.server.connection, same(connections[1]));
    expect(connections[1].closed, isFalse);
    lease.release();
    await Future<void>.delayed(const Duration(milliseconds: 30));
  });

  test('an unsupported platform is refused', () async {
    final harness = AgyHarness(extra: {'FAKE_AGY_VERSION': '1.6.0'});
    addTearDown(harness.dispose);
    final servers = serversFor(harness);
    final lease = servers.acquire(antigravityProfile, antigravityCredential);
    expect(lease.server.phase, HostServerPhase.connecting);
    await _until(() => lease.server.phase == HostServerPhase.refused);
    expect(lease.server.assessment?.status, EndpointStatus.belowMinimum);
    lease.release();
  });

  test('a saved sign-in that cannot be read throws FormatException', () {
    final harness = AgyHarness();
    addTearDown(harness.dispose);
    final servers = serversFor(harness);
    expect(
      () => servers.acquire(
        antigravityProfile,
        EndpointCredential(kind: EndpointAuthKind.sshLogin, secret: 'bad'),
      ),
      throwsFormatException,
    );
  });
}
