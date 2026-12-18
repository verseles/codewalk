import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/sessions/session_actions.dart';
import '../../shared/sessions/session_catalog_changes.dart';
import '../../shared/sessions/session_live_source.dart';

/// Sends each server to the directory that speaks to it: Claude Code
/// servers reached over SSH to [claude], other SSH servers to [ssh], and
/// every other to [web].
final class RoutedLiveDirectory
    implements
        SessionLiveDirectory,
        SessionSnapshotSource,
        SessionCreationDirectory {
  RoutedLiveDirectory({
    required this.web,
    required this.ssh,
    this.claude = const NoSshDirectory(),
  });

  final SessionLiveDirectory web;
  final SessionLiveDirectory ssh;
  final SessionLiveDirectory claude;

  static bool isClaude(EndpointProfile profile) =>
      profile.endpoint.scheme == 'ssh' && profile.harnessKind == 'claude';

  static bool isSsh(EndpointProfile profile) =>
      profile.endpoint.scheme == 'ssh' && !isClaude(profile);

  SessionLiveDirectory _of(EndpointProfile profile) =>
      isClaude(profile) ? claude : (isSsh(profile) ? ssh : web);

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
    for (final side in [web, ssh, claude]) {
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
  }

  @override
  Future<void> close() =>
      Future.wait([web.close(), ssh.close(), claude.close()]);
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
