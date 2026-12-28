@TestOn('linux || mac-os')
library;

import 'package:codewalk/platform/endpoints/local_detect_io.dart';
import 'package:codewalk/platform/endpoints/local_host_io.dart';
import 'package:codewalk/platform/endpoints/opencode_transport.dart';
import 'package:codewalk/platform/endpoints/probe_factory_connected.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// A server of this computer found where the app runs none, as on macOS until
/// its app leaves the sandbox (#249).
void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.macOS);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('nothing is opened, started or thrown out of a check', () async {
    await expectLater(openLocalHost(), throwsA(isA<SshException>()));
    expect(await detectLocalHarnesses(), isEmpty);
    for (final fresh in [false, true]) {
      for (final kind in ['opencode', 'codex', 'claude', 'antigravity']) {
        final found = await createEndpointProber(fresh: fresh)
            .start(EndpointProfile.localEndpoint, 'local', harnessKind: kind)
            .result;
        expect(
          (found.status, found.detail),
          (
            EndpointStatus.unsupportedPlatform,
            EndpointDetail.unsupportedSystem,
          ),
          reason: kind,
        );
      }
    }
    final transport = createOpenCodeTransport(
      endpoint: EndpointProfile.localEndpoint,
      secret: () => 'local',
      starts: true,
    );
    addTearDown(transport.close);
    await expectLater(
      transport.send(TransportRequest(method: 'GET', path: '/api/info')),
      throwsA(isA<TransportException>()),
    );
  });
}
