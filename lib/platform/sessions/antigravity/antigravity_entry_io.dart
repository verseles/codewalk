import 'package:codewalk_core/codewalk_core.dart';

import '../../../shared/l10n/l10n_bridge.dart';
import '../../../shared/quotas/provider_quota_source.dart';
import '../../../shared/sessions/permission_mode.dart';
import '../../../shared/sessions/session_actions.dart';
import '../../../shared/sessions/session_attachments.dart';
import '../../../shared/sessions/session_catalog_source.dart';
import '../../../shared/sessions/session_history_source.dart';
import '../../../shared/sessions/session_live_source.dart';
import '../../quotas/antigravity_quota_source.dart';
import '../../storage/payload_store.dart';
import 'antigravity_action_source.dart';
import 'antigravity_catalog_source.dart';
import 'antigravity_history_source.dart';
import 'antigravity_live_directory.dart';

SessionCatalogSource? antigravityCatalogSource(
  EndpointProfile profile,
  EndpointCredential credential,
) => AntigravityCatalogSource(profile, credential);

SessionActionSource? antigravityActionSource(
  EndpointProfile profile,
  EndpointCredential credential, {
  void Function(SessionRef session)? onDeleted,
  L10nBridge? localizations,
}) => AntigravityActionSource(
  profile,
  credential,
  onDeleted: onDeleted,
  localizations: localizations,
);

SessionHistorySource? antigravityHistorySource(
  EndpointProfile profile,
  EndpointCredential credential,
  SessionRef session, {
  AttachmentBlobRepository? blobs,
}) => AntigravityHistorySource(profile, credential, session, blobs: blobs);

SessionLiveDirectory? antigravityLiveDirectory({
  PayloadStore? payloads,
  AttachmentBlobRepository? blobs,
  PermissionModePolicy? permissionModes,
  DateTime Function()? now,
}) => AntigravityLiveDirectory(
  payloads: payloads,
  blobs: blobs,
  permissionModes: permissionModes,
  now: now,
);

ProviderQuotaSource? antigravityQuotaSource(
  EndpointProfile profile,
  EndpointCredential credential,
) => AntigravityQuotaSource(profile, credential);
