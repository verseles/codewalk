import 'package:codewalk_core/codewalk_core.dart';
import '../../shared/sessions/session_catalog_source.dart';
import '../endpoints/connect_options.dart';
import '../endpoints/ssh_harness.dart';
import 'antigravity/antigravity_entry.dart';
import 'claude/claude_entry.dart';
import 'codex/codex_entry.dart';
import 'omp/omp_entry.dart';
import 'session_catalog_factory_connected.dart' as platform;
import 'session_snapshot_store.dart';

SessionCatalogSource createSessionCatalogSource(
  EndpointProfile profile,
  EndpointCredential credential, {
  SessionSnapshotStore? snapshots,
}) => profile.isLocal && !isLocalHarnessAllowed(profile.harnessKind)
    ? (throw const SessionCatalogException(
        SessionCatalogFailure.unsupportedPlatform,
      ))
    : runsOnHost(profile)
    ? switch (sshHarnessOf(profile.harnessKind)) {
            SshHarness.claude => claudeCatalogSource(profile, credential),
            SshHarness.antigravity => antigravityCatalogSource(
              profile,
              credential,
            ),
            SshHarness.omp => ompCatalogSource(profile, credential),
            SshHarness.codex => codexCatalogSource(profile, credential),
            null => null,
          } ??
          (throw const SessionCatalogException(
            SessionCatalogFailure.unsupportedPlatform,
          ))
    : platform.createSessionCatalogSource(
        profile,
        credential,
        snapshots: snapshots,
      );
