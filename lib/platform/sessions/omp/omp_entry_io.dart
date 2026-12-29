import 'package:codewalk_core/codewalk_core.dart';

import '../../../shared/l10n/l10n_bridge.dart';
import '../../../shared/quotas/provider_quota_source.dart';
import '../../../shared/sessions/permission_mode.dart';
import '../../../shared/sessions/session_actions.dart';
import '../../../shared/sessions/session_attachments.dart';
import '../../../shared/sessions/session_catalog_source.dart';
import '../../../shared/sessions/session_history_source.dart';
import '../../../shared/sessions/session_live_source.dart';
import '../../storage/payload_store.dart';
import 'omp_action_source.dart';
import 'omp_catalog_source.dart';
import 'omp_history_source.dart';
import 'omp_live_directory.dart';

SessionCatalogSource? ompCatalogSource(
  EndpointProfile profile,
  EndpointCredential credential,
) => OmpCatalogSource(profile, credential);

SessionActionSource? ompActionSource(
  EndpointProfile profile,
  EndpointCredential credential, {
  void Function(SessionRef session)? onDeleted,
  L10nBridge? localizations,
}) => OmpActionSource(
  profile,
  credential,
  onDeleted: onDeleted,
  localizations: localizations,
);

SessionHistorySource? ompHistorySource(
  EndpointProfile profile,
  EndpointCredential credential,
  SessionRef session, {
  AttachmentBlobRepository? blobs,
}) => OmpHistorySource(profile, credential, session, blobs: blobs);

SessionLiveDirectory? ompLiveDirectory({
  PayloadStore? payloads,
  AttachmentBlobRepository? blobs,
  PermissionModePolicy? permissionModes,
  DateTime Function()? now,
}) => OmpLiveDirectory(
  payloads: payloads,
  blobs: blobs,
  permissionModes: permissionModes,
  now: now,
);

/// OMP exposes no quota command (#761).
ProviderQuotaSource? ompQuotaSource(
  EndpointProfile profile,
  EndpointCredential credential,
) => null;
