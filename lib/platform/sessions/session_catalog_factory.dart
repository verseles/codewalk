import 'package:codewalk_core/codewalk_core.dart';
import '../../shared/sessions/session_catalog_source.dart';
import 'session_catalog_factory_connected.dart' as platform;
import 'session_snapshot_store.dart';

SessionCatalogSource createSessionCatalogSource(
  EndpointProfile profile,
  EndpointCredential credential, {
  SessionSnapshotStore? snapshots,
}) => platform.createSessionCatalogSource(
  profile,
  credential,
  snapshots: snapshots,
);
