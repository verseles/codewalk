import 'package:codewalk/platform/endpoints/ssh_harness.dart';
import 'package:codewalk/platform/endpoints/ssh_prober_io.dart';
import 'package:codewalk/platform/quotas/provider_quota_factory.dart';
import 'package:codewalk/platform/sessions/session_action_source.dart';
import 'package:codewalk/platform/sessions/session_catalog_factory.dart';
import 'package:codewalk/platform/sessions/session_history_factory.dart';
import 'package:codewalk/platform/sessions/session_live_factory.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk/shared/sessions/session_history_source.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

// A kind a newer build might save; this build reaches no adapter for it.
const _unknown = 'future-harness';

final _profile = EndpointProfile(
  id: 'profile_unknown',
  label: 'Server from a newer build',
  endpoint: Uri.parse('ssh://desk.local:22/'),
  harnessKind: _unknown,
);

final _session = SessionRef(
  HostId(_profile.id),
  HarnessInstanceId(_profile.id),
  'session-one',
);

final _credential = EndpointCredential(
  kind: EndpointAuthKind.sshLogin,
  secret: 'not an ssh sign-in',
);

void main() {
  test('saved kinds map to their SSH harness, unknown ones to none', () {
    expect(sshHarnessOf('claude'), SshHarness.claude);
    expect(sshHarnessOf('antigravity'), SshHarness.antigravity);
    expect(sshHarnessOf('codex'), SshHarness.codex);
    // Saved before a harness was chosen: Codex came first over SSH.
    expect(sshHarnessOf(null), SshHarness.codex);
    expect(sshHarnessOf(_unknown), isNull);
    expect(sshHarnessOf('opencode'), isNull);
  });

  test('an unknown SSH kind never falls into the Codex adapter', () async {
    expect(
      () => createSessionCatalogSource(_profile, _credential),
      throwsA(
        isA<SessionCatalogException>().having(
          (error) => error.failure,
          'failure',
          SessionCatalogFailure.unsupportedPlatform,
        ),
      ),
    );
    expect(
      () => createSessionHistorySource(_profile, _credential, _session),
      throwsA(
        isA<SessionHistoryException>().having(
          (error) => error.failure,
          'failure',
          SessionHistoryFailure.unsupportedPlatform,
        ),
      ),
    );
    final actions = createSessionActionSource(
      _profile,
      _credential,
      const _NeverProber(),
    );
    addTearDown(actions.close);
    expect(actions.actionCapabilities, isEmpty);
    expect(
      (await actions.support()).reason,
      SessionActionReason.unsupportedPlatform,
    );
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
          SessionLiveFailure.unsupportedPlatform,
        ),
      ),
    );
    expect(providerQuotaSupported(_profile), isFalse);
    expect(createProviderQuotaSource(_profile, _credential), isNull);
  });

  test('probing an unknown SSH kind reports it unrecognized', () async {
    final task = createSshProber()!.start(
      _profile.endpoint,
      _credential.secret,
      harnessKind: _unknown,
    );
    expect((await task.result).status, EndpointStatus.unrecognized);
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
  }) => throw StateError('an unknown SSH kind is never probed');
}
