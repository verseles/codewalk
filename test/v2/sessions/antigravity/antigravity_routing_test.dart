import 'package:codewalk/platform/endpoints/ssh_harness.dart';
import 'package:codewalk/platform/endpoints/ssh_prober_io.dart';
import 'package:codewalk/platform/quotas/provider_quota_factory.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_action_source.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_catalog_source.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_history_source.dart';
import 'package:codewalk/platform/sessions/session_action_source.dart';
import 'package:codewalk/platform/sessions/session_catalog_factory.dart';
import 'package:codewalk/platform/sessions/session_history_factory.dart';
import 'package:codewalk/platform/sessions/session_live_factory.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

import 'antigravity_rig.dart';

final _profile = EndpointProfile(
  id: 'profile_agy_route',
  label: 'Desk',
  endpoint: Uri.parse('ssh://desk.local:22/'),
  harnessKind: 'antigravity',
);

final _credential = EndpointCredential(
  kind: EndpointAuthKind.sshLogin,
  secret: 'not an ssh sign-in',
);

final _session = SessionRef(
  HostId(_profile.id),
  HarnessInstanceId(_profile.id),
  's-one',
);

void main() {
  test('antigravity maps to its SSH harness and every factory routes it', () {
    expect(sshHarnessOf('antigravity'), SshHarness.antigravity);
    final catalog = createSessionCatalogSource(_profile, _credential);
    expect(catalog, isA<AntigravityCatalogSource>());
    catalog.close();
    final history = createSessionHistorySource(_profile, _credential, _session);
    expect(history, isA<AntigravityHistorySource>());
    history.close();
    final actions = createSessionActionSource(
      _profile,
      _credential,
      const _NeverProber(),
    );
    expect(actions, isA<AntigravityActionSource>());
    actions.close();
    expect(providerQuotaSupported(_profile), isTrue);
    final quota = createProviderQuotaSource(_profile, _credential);
    expect(quota, isNotNull);
    quota?.close();
  });

  test('the live directory sends antigravity to its adapter', () async {
    final directory = createSessionLiveDirectory()!;
    addTearDown(directory.close);
    await expectLater(
      directory.open(
        profile: _profile,
        credential: _credential,
        session: _session,
      ),
      throwsA(
        isA<SessionLiveException>().having(
          (error) => error.failure,
          'failure',
          SessionLiveFailure.authenticationRequired,
        ),
      ),
    );
  });

  test('the prober route for antigravity decodes its SSH credential', () async {
    final task = createSshProber()!.start(
      Uri.parse('ssh://127.0.0.1:1/'),
      'not an ssh sign-in',
      harnessKind: 'antigravity',
      connectionTimeout: const Duration(seconds: 1),
    );
    final assessment = await task.result;
    expect(assessment.status, EndpointStatus.credentialUnusable);
  });

  test('the Antigravity prober adopts a signed-in server', () async {
    final harness = AgyHarness();
    addTearDown(harness.dispose);
    EndpointAssessment? adopted;
    final task = AntigravityEndpointProber(
      connector: (_, _) async => harness.connect(),
      adopt: (_, assessment, _) => adopted = assessment,
    ).start(Uri.parse('ssh://desk.local:22/'), antigravityCredential.secret);
    final assessment = await task.result;
    expect(assessment.status, EndpointStatus.compatible);
    expect(assessment.version, '1.6.1');
    expect(adopted?.status, EndpointStatus.compatible);
  });
}

final class _NeverProber implements EndpointProber {
  const _NeverProber();

  @override
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
    String? harnessKind,
  }) => throw StateError('the Antigravity action source is unavailable here');
}
