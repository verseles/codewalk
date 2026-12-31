import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

import '../../storage/metadata_store.dart';
import '../../storage/preferences_backend.dart';
import '../host/host_failures.dart';
import '../host/host_servers.dart';
import 'antigravity_live_data.dart';

typedef AntigravityLease = HostLease<AntigravityServer>;

/// One saved Antigravity server in use, and the runs manager shared by every
/// reader.
final class AntigravityServer extends HostServer<AntigravityProbe> {
  AntigravityServer(super.profile, super.setup, {AntigravityLiveData? data})
    : data = data ?? AntigravityLiveData();

  final AntigravityLiveData data;
  // First used once connected: what the probe told is not asked again.
  late final AntigravityRuns runs = AntigravityRuns(
    shell: shell,
    stateRoot: probe?.stateRoot,
  );

  String? get agyPath => probe?.agyPath;

  @override
  Future<HostFound<AntigravityProbe>?> examine(
    AntigravityShell shell,
    bool Function() overtaken,
  ) async {
    final probe = await runAntigravityProbe(shell);
    if (overtaken()) return null;
    final login = probe.compatible && probe.canKeepRunning
        ? await probe.checkLogin(shell)
        : AntigravityLogin.failed;
    if (overtaken()) return null;
    return (assessment: antigravityAssessment(probe, login), probe: probe);
  }

  @override
  EndpointAssessment unreachable(SshException error) =>
      antigravitySshAssessment(error);

  @override
  Object get refusal => const AntigravityRunException('connect', null);

  @override
  String? get printedVersion => probe?.version;

  @override
  String get stateFolder => 'antigravity';

  /// Nothing of the CLI's credentials lives in CodeWalk's own state.
  @override
  Iterable<String> get hiddenRoots => [?probe?.stateRoot];

  @override
  HostFailureKind? failureOf(Object error) {
    if (error is! AntigravityRunException) return null;
    return switch (error.exitCode) {
      AcpError.authenticationRequired => HostFailureKind.authenticationRequired,
      AcpError.sessionNotFound => HostFailureKind.notFound,
      124 => HostFailureKind.timeout,
      64 => HostFailureKind.incompatibleResponse,
      _ when phase != HostServerPhase.live => hostAssessmentFailure(
        assessment?.status,
      ),
      _ => HostFailureKind.unavailable,
    };
  }
}

final class AntigravityServers
    extends HostServers<AntigravityServer, AntigravityProbe> {
  AntigravityServers({
    super.connect,
    super.pool,
    super.linger,
    super.now,
    super.backoff,
    super.runShell,
    this.catalogStore,
  });

  /// The servers of the running app.
  static final shared = AntigravityServers(
    catalogStore: V2MetadataStore(backend: PreferencesMetadataBackend()),
  );

  final V2MetadataStore? catalogStore;
  final _data = <String, AntigravityLiveData>{};

  @override
  AntigravityServer build(EndpointProfile profile, HostServerSetup setup) =>
      AntigravityServer(
        profile,
        setup,
        data: _data.putIfAbsent(
          profile.id,
          () => AntigravityLiveData(
            catalogStore: catalogStore,
            catalogKey: 'cw2.antigravity.catalog.${profile.id}',
          ),
        ),
      );
}
