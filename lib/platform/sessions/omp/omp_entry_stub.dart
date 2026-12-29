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

// A browser opens no SSH connection (#761): nothing of OMP is built there.

SessionCatalogSource? ompCatalogSource(
  EndpointProfile profile,
  EndpointCredential credential,
) => null;

SessionActionSource? ompActionSource(
  EndpointProfile profile,
  EndpointCredential credential, {
  void Function(SessionRef session)? onDeleted,
  L10nBridge? localizations,
}) => null;

SessionHistorySource? ompHistorySource(
  EndpointProfile profile,
  EndpointCredential credential,
  SessionRef session, {
  AttachmentBlobRepository? blobs,
}) => null;

SessionLiveDirectory? ompLiveDirectory({
  PayloadStore? payloads,
  AttachmentBlobRepository? blobs,
  PermissionModePolicy? permissionModes,
  DateTime Function()? now,
}) => null;

ProviderQuotaSource? ompQuotaSource(
  EndpointProfile profile,
  EndpointCredential credential,
) => null;
