@TestOn('linux || mac-os')
library;

import 'package:codewalk/platform/endpoints/local_detect_io.dart';
import 'package:codewalk/platform/endpoints/local_host_io.dart';
import 'package:codewalk/platform/endpoints/opencode_transport.dart';
import 'package:codewalk/platform/endpoints/probe_factory_connected.dart';
import 'package:codewalk/platform/manage/server_manage.dart';
import 'package:codewalk/platform/quotas/provider_quota_factory.dart';
import 'package:codewalk/platform/sessions/session_action_source.dart';
import 'package:codewalk/platform/sessions/session_catalog_factory.dart';
import 'package:codewalk/platform/sessions/session_history_factory.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk/shared/sessions/session_history_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// A server of this computer found where the app runs none (for example
/// on a phone).
void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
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

  test('saved local Antigravity stays unsupported on macOS', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    for (final fresh in [false, true]) {
      final found = await createEndpointProber(fresh: fresh)
          .start(
            EndpointProfile.localEndpoint,
            'local',
            harnessKind: 'antigravity',
          )
          .result;
      expect(
        (found.status, found.detail),
        (EndpointStatus.unsupportedPlatform, EndpointDetail.unsupportedSystem),
      );
    }
    final profile = EndpointProfile(
      id: 'local_ag_mac',
      label: 'This computer',
      endpoint: EndpointProfile.localEndpoint,
      harnessKind: 'antigravity',
    );
    final credential = EndpointCredential(
      kind: EndpointAuthKind.password,
      secret: 'local',
    );
    const session = SessionRef(
      HostId('local_ag_mac'),
      HarnessInstanceId('local_ag_mac'),
      'ses_1',
    );
    expect(
      () => createSessionCatalogSource(profile, credential),
      throwsA(
        isA<SessionCatalogException>().having(
          (e) => e.failure,
          'failure',
          SessionCatalogFailure.unsupportedPlatform,
        ),
      ),
    );
    expect(
      () => createSessionHistorySource(profile, credential, session),
      throwsA(
        isA<SessionHistoryException>().having(
          (e) => e.failure,
          'failure',
          SessionHistoryFailure.unsupportedPlatform,
        ),
      ),
    );
    final actions = createSessionActionSource(
      profile,
      credential,
      createEndpointProber(),
    );
    addTearDown(actions.close);
    expect(
      (await actions.support()).reason,
      SessionActionReason.unsupportedPlatform,
    );
    expect(providerQuotaSupported(profile), isFalse);
    expect(createProviderQuotaSource(profile, credential), isNull);
    expect(
      createServerManage().capabilities(profile, version: '1.6.1'),
      isEmpty,
    );
  });
}
