import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/sessions/permission_mode.dart';
import '../../shared/sessions/session_attachments.dart';
import '../../shared/sessions/session_live_source.dart';
import '../../shared/sessions/session_unrestricted.dart';
import '../storage/payload_store.dart';
import 'antigravity/antigravity_entry.dart';
import 'claude/claude_entry.dart';
import 'codex/codex_entry.dart';
import 'omp/omp_entry.dart';
import 'routed_live_directory.dart';
import 'session_live_factory_connected.dart' as platform;
import 'session_snapshot_store.dart';

SessionLiveDirectory? createSessionLiveDirectory({
  DateTime Function()? now,
  PayloadStore? payloads,
  AttachmentBlobRepository? blobs,
  PermissionModePolicy? permissionModes,
  UnrestrictedOwnershipLedger? unrestrictedOwnership,
  CommandId Function()? commandIds,
  SessionSnapshotStore? snapshots,
}) {
  final web = platform.createSessionLiveDirectory(
    now: now,
    payloads: payloads,
    blobs: blobs,
    permissionModes: permissionModes,
    unrestrictedOwnership: unrestrictedOwnership,
    commandIds: commandIds,
    snapshots: snapshots,
  );
  final ssh = codexLiveDirectory(
    payloads: payloads,
    blobs: blobs,
    permissionModes: permissionModes,
    now: now,
  );
  final claude = claudeLiveDirectory(
    payloads: payloads,
    blobs: blobs,
    permissionModes: permissionModes,
    now: now,
  );
  final antigravity = antigravityLiveDirectory(
    payloads: payloads,
    blobs: blobs,
    permissionModes: permissionModes,
    now: now,
  );
  final omp = ompLiveDirectory(
    payloads: payloads,
    blobs: blobs,
    permissionModes: permissionModes,
    now: now,
  );
  return web == null
      ? null
      : RoutedLiveDirectory(
          web: web,
          ssh: ssh ?? const NoSshDirectory(),
          claude: claude ?? const NoSshDirectory(),
          antigravity: antigravity ?? const NoSshDirectory(),
          omp: omp ?? const NoSshDirectory(),
        );
}
