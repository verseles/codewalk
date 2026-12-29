import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/sessions/session_actions.dart';
import '../../shared/sessions/session_catalog_changes.dart';
import '../../shared/sessions/session_live_source.dart';
import '../endpoints/connect_options.dart';
import '../endpoints/ssh_harness.dart';

/// Sends each server to the directory that speaks to it: Claude Code
/// servers to [claude], Antigravity servers to
/// [antigravity], Codex servers to [ssh], and every server spoken to over
/// HTTP to [web].
final class RoutedLiveDirectory
    implements
        SessionLiveDirectory,
        SessionSnapshotSource,
        SessionCreationDirectory {
  RoutedLiveDirectory({
    required this.web,
    required this.ssh,
    this.claude = const NoSshDirectory(),
    this.antigravity = const NoSshDirectory(),
    this.omp = const NoSshDirectory(),
  });

  final SessionLiveDirectory web;
  final SessionLiveDirectory ssh;
  final SessionLiveDirectory claude;
  final SessionLiveDirectory antigravity;
  final SessionLiveDirectory omp;

  /// An SSH server of a harness this build does not know reaches none.
  static const SessionLiveDirectory _unknown = NoSshDirectory();

  SessionLiveDirectory _of(EndpointProfile profile) =>
      profile.isLocal && !isLocalHarnessAllowed(profile.harnessKind)
      ? _unknown
      : !runsOnHost(profile)
      ? web
      : switch (sshHarnessOf(profile.harnessKind)) {
          SshHarness.claude => claude,
          SshHarness.antigravity => antigravity,
          SshHarness.omp => omp,
          SshHarness.codex => ssh,
          null => _unknown,
        };

  @override
  SessionCreationPort? creationFor(
    EndpointProfile profile,
    EndpointCredential credential,
  ) => switch (_of(profile)) {
    final SessionCreationDirectory directory => directory.creationFor(
      profile,
      credential,
    ),
    _ => null,
  };

  /// Each side hears only of its own servers; the other's are not removed
  /// ones, so neither forgets anything of them.
  @override
  void reconcileProfiles({
    required List<EndpointProfile> profiles,
    required Map<String, EndpointCredential> credentials,
    required bool available,
    bool complete = true,
    String? changingProfile,
  }) {
    for (final side in [web, ssh, claude, antigravity, omp]) {
      side.reconcileProfiles(
        profiles: [
          for (final profile in profiles)
            if (identical(_of(profile), side)) profile,
        ],
        credentials: credentials,
        available: available,
        complete: complete,
        changingProfile: changingProfile,
      );
    }
  }

  @override
  Future<SessionLiveHandle> open({
    required EndpointProfile profile,
    required EndpointCredential credential,
    required SessionRef session,
    bool watching = true,
  }) => _of(profile).open(
    profile: profile,
    credential: credential,
    session: session,
    watching: watching,
  );

  @override
  Future<SessionLiveView?> kept({
    required EndpointProfile profile,
    required SessionRef session,
  }) async => switch (_of(profile)) {
    final SessionSnapshotSource source => source.kept(
      profile: profile,
      session: session,
    ),
    _ => null,
  };

  @override
  Future<SessionCatalogChanges> catalogChanges({
    required EndpointProfile profile,
    required EndpointCredential credential,
  }) => _of(profile).catalogChanges(profile: profile, credential: credential);

  @override
  void wake({bool resumed = false}) {
    web.wake(resumed: resumed);
    ssh.wake(resumed: resumed);
    claude.wake(resumed: resumed);
    antigravity.wake(resumed: resumed);
    omp.wake(resumed: resumed);
  }

  @override
  Future<void> close() => Future.wait([
    web.close(),
    ssh.close(),
    claude.close(),
    antigravity.close(),
    omp.close(),
  ]);
}

/// Where SSH cannot be opened, a saved server of that kind says so.
final class NoSshDirectory implements SessionLiveDirectory {
  const NoSshDirectory();

  static const _refusal = SessionLiveException(
    SessionLiveFailure.unsupportedPlatform,
  );

  @override
  void reconcileProfiles({
    required List<EndpointProfile> profiles,
    required Map<String, EndpointCredential> credentials,
    required bool available,
    bool complete = true,
    String? changingProfile,
  }) {}

  @override
  Future<SessionLiveHandle> open({
    required EndpointProfile profile,
    required EndpointCredential credential,
    required SessionRef session,
    bool watching = true,
  }) => Future.error(_refusal);

  @override
  Future<SessionCatalogChanges> catalogChanges({
    required EndpointProfile profile,
    required EndpointCredential credential,
  }) => Future.error(_refusal);

  @override
  void wake({bool resumed = false}) {}

  @override
  Future<void> close() async {}
}
