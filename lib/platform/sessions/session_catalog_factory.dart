import 'package:codewalk_core/codewalk_core.dart';
import '../../shared/sessions/session_catalog_source.dart';
import 'claude/claude_entry.dart';
import 'codex/codex_entry.dart';
import 'session_catalog_factory_connected.dart' as platform;
import 'session_snapshot_store.dart';

SessionCatalogSource createSessionCatalogSource(
  EndpointProfile profile,
  EndpointCredential credential, {
  SessionSnapshotStore? snapshots,
}) => profile.endpoint.scheme == 'ssh'
    ? profile.harnessKind == 'claude'
          ? claudeCatalogSource(profile, credential) ??
                (throw const SessionCatalogException(
                  SessionCatalogFailure.unsupportedPlatform,
                ))
          : codexCatalogSource(profile, credential) ??
                (throw const SessionCatalogException(
                  SessionCatalogFailure.unsupportedPlatform,
                ))
    : platform.createSessionCatalogSource(
        profile,
        credential,
        snapshots: snapshots,
      );
