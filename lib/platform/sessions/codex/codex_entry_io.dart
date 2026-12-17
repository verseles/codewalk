import 'package:codewalk_core/codewalk_core.dart';

import '../../../shared/quotas/provider_quota_source.dart';
import '../../../shared/sessions/permission_mode.dart';
import '../../../shared/sessions/session_actions.dart';
import '../../../shared/sessions/session_attachments.dart';
import '../../../shared/sessions/session_catalog_source.dart';
import '../../../shared/sessions/session_history_source.dart';
import '../../../shared/sessions/session_live_source.dart';
import '../../quotas/codex_quota_source.dart';
import '../../storage/payload_store.dart';
import 'codex_action_source.dart';
import 'codex_catalog_source.dart';
import 'codex_history_source.dart';
import 'codex_live_directory.dart';

SessionCatalogSource? codexCatalogSource(
  EndpointProfile profile,
  EndpointCredential credential,
) => CodexCatalogSource(profile, credential);

SessionActionSource? codexActionSource(
  EndpointProfile profile,
  EndpointCredential credential, {
  void Function(SessionRef session)? onDeleted,
}) => CodexActionSource(profile, credential, onDeleted: onDeleted);

SessionHistorySource? codexHistorySource(
  EndpointProfile profile,
  EndpointCredential credential,
  SessionRef session,
) => CodexHistorySource(profile, credential, session);

SessionLiveDirectory? codexLiveDirectory({
  PayloadStore? payloads,
  AttachmentBlobRepository? blobs,
  PermissionModePolicy? permissionModes,
  DateTime Function()? now,
}) => CodexLiveDirectory(
  payloads: payloads,
  blobs: blobs,
  permissionModes: permissionModes,
  now: now,
);

ProviderQuotaSource? codexQuotaSource(
  EndpointProfile profile,
  EndpointCredential credential,
) => CodexQuotaSource(profile, credential);
