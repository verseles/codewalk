import 'package:codewalk/features/hosts/hosts_controller.dart';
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

import '../../hosts/fakes.dart';

EndpointProfile _profile(String id, String? kind) => EndpointProfile(
  id: 'profile_${id.padRight(6, '0')}',
  label: 'Server $id',
  endpoint: Uri.parse('ssh://desk.local:22/'),
  harnessKind: kind,
);

final _credential = EndpointCredential(
  kind: EndpointAuthKind.sshLogin,
  secret: 'not an ssh sign-in',
);

void main() {
  test('the catalog factory routes Claude Code, Codex and legacy SSH', () {
    final claude = _profile('claude', 'claude');
    final claudeSource = createSessionCatalogSource(claude, _credential);
    expect(claudeSource, isA<SessionCatalogSource>());
    claudeSource.close();
    for (final kind in ['codex', null]) {
      final source = createSessionCatalogSource(
        _profile('k$kind', kind),
        _credential,
      );
      expect(source, isA<SessionCatalogSource>());
      source.close();
    }
  });

  test('the history factory routes Claude Code, Codex and legacy SSH', () {
    final claude = _profile('claude', 'claude');
    final session = SessionRef(
      HostId(claude.id),
      HarnessInstanceId(claude.id),
      'session-one',
    );
    final claudeSource = createSessionHistorySource(
      claude,
      _credential,
      session,
    );
    expect(claudeSource, isA<SessionHistorySource>());
    claudeSource.close();
    for (final kind in ['codex', null]) {
      final profile = _profile('h$kind', kind);
      final source = createSessionHistorySource(
        profile,
        _credential,
        SessionRef(
          HostId(profile.id),
          HarnessInstanceId(profile.id),
          'session-one',
        ),
      );
      expect(source, isA<SessionHistorySource>());
      source.close();
    }
  });

  test('the action factory routes Claude Code, Codex and legacy SSH', () async {
    final claude = _profile('claude', 'claude');
    final claudeSource = createSessionActionSource(
      claude,
      _credential,
      const _NeverProber(),
    );
    expect(claudeSource, isA<SessionActionSource>());
    expect(
      (await claudeSource.support()).reason,
      SessionActionReason.authenticationRequired,
    );
    claudeSource.close();
    for (final kind in ['codex', null]) {
      final source = createSessionActionSource(
        _profile('a$kind', kind),
        _credential,
        const _NeverProber(),
      );
      expect(
        (await source.support()).reason,
        isNot(SessionActionReason.unsupportedPlatform),
      );
      source.close();
    }
  });

  test('a source with its own creation keeps the adapter\'s capabilities', () {
    SessionActionSource wrapped(String kind) {
      final source = createSessionActionSource(
        _profile(kind, kind),
        _credential,
        const _NeverProber(),
        creation: const _NoCreation(),
      );
      addTearDown(source.close);
      return source;
    }

    expect(
      wrapped('claude').actionCapabilities.keys,
      unorderedEquals([
        SessionActionCapabilities.rename,
        SessionActionCapabilities.delete,
      ]),
    );
    expect(
      wrapped('codex').actionCapabilities.keys,
      unorderedEquals([
        ...SessionActionCapabilities.keys,
        SessionTitleCapabilities.regenerate,
      ]),
    );
    expect(wrapped('antigravity').actionCapabilities, isEmpty);
    // The wrapper hands on who writes titles; the other two have nobody.
    expect(wrapped('codex').titleSource, isNotNull);
    expect(wrapped('claude').titleSource, isNull);
    expect(wrapped('antigravity').titleSource, isNull);
  });

  test('the live directory sends Claude Code and Codex to unsupported or '
      'their adapter', () async {
    final directory = createSessionLiveDirectory()!;
    addTearDown(directory.close);
    final claude = _profile('claude', 'claude');
    final claudeSession = SessionRef(
      HostId(claude.id),
      HarnessInstanceId(claude.id),
      'session-one',
    );
    await expectLater(
      directory.open(
        profile: claude,
        credential: _credential,
        session: claudeSession,
      ),
      throwsA(
        isA<SessionLiveException>().having(
          (error) => error.failure,
          'failure',
          SessionLiveFailure.authenticationRequired,
        ),
      ),
    );
    final codex = _profile('codex', 'codex');
    final codexSession = SessionRef(
      HostId(codex.id),
      HarnessInstanceId(codex.id),
      'session-one',
    );
    await expectLater(
      directory.open(
        profile: codex,
        credential: _credential,
        session: codexSession,
      ),
      throwsA(
        isA<SessionLiveException>().having(
          (error) => error.failure,
          'failure',
          isNot(SessionLiveFailure.unsupportedPlatform),
        ),
      ),
    );
  });

  test('the add-server probe and saved checks carry the chosen kind', () async {
    final prober = FakeProber();
    final profile = _profile('probe', 'claude');
    const access = SshAccess.password(user: 'me', password: 'x');
    final profiles = MemoryProfiles()
      ..profiles.add(profile)
      ..credentials[profile.id] = EndpointCredential(
        kind: EndpointAuthKind.sshLogin,
        secret: access.encode(),
      );
    final hosts = HostsController(repository: profiles, prober: prober);
    addTearDown(hosts.dispose);
    await hosts.load();
    await hosts.probe(
      Uri.parse('ssh://desk.local:22/'),
      profiles.credentials[profile.id]!.secret,
      harnessKind: 'claude',
    );
    expect(prober.kinds.last, 'claude');
    await hosts.check(profile);
    expect(prober.kinds.last, 'claude');
  });

  test('both Claude Code and Codex expose provider quotas over SSH', () {
    final claude = _profile('claude', 'claude');
    expect(providerQuotaSupported(claude), isTrue);
    final usage = createProviderQuotaSource(claude, _credential);
    expect(usage, isNotNull);
    usage?.close();
    final codex = _profile('codex', 'codex');
    expect(providerQuotaSupported(codex), isTrue);
    final source = createProviderQuotaSource(codex, _credential);
    expect(source, isNotNull);
    source?.close();
  });
}

final class _NoCreation implements SessionCreationPort {
  const _NoCreation();

  @override
  Future<SessionActionReason> createReason() async =>
      SessionActionReason.unavailable;

  @override
  Future<SessionCreateResult> create({
    required String directory,
    String? title,
    Selection? initialSelection,
  }) async => const SessionCreateResult(SessionActionOutcome.unavailable);
}

final class _NeverProber implements EndpointProber {
  const _NeverProber();

  @override
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
    String? harnessKind,
  }) => throw StateError('the Claude action source is unavailable in C4');
}
