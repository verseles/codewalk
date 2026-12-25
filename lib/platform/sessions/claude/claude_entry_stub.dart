import 'package:codewalk_core/codewalk_core.dart';

import '../../../shared/l10n/l10n_bridge.dart';
import '../../../shared/manage/server_manage.dart';
import '../../../shared/quotas/provider_quota_source.dart';
import '../../../shared/sessions/permission_mode.dart';
import '../../../shared/sessions/session_actions.dart';
import '../../../shared/sessions/session_attachments.dart';
import '../../../shared/sessions/session_catalog_source.dart';
import '../../../shared/sessions/session_history_source.dart';
import '../../../shared/sessions/session_live_source.dart';
import '../../storage/payload_store.dart';

// A browser opens no SSH connection (ADR-073): nothing of it is built there.

SessionCatalogSource? claudeCatalogSource(
  EndpointProfile profile,
  EndpointCredential credential,
) => null;

SessionActionSource? claudeActionSource(
  EndpointProfile profile,
  EndpointCredential credential, {
  void Function(SessionRef session)? onDeleted,
  L10nBridge? localizations,
}) => null;

SessionHistorySource? claudeHistorySource(
  EndpointProfile profile,
  EndpointCredential credential,
  SessionRef session, {
  AttachmentBlobRepository? blobs,
}) => null;

SessionLiveDirectory? claudeLiveDirectory({
  PayloadStore? payloads,
  AttachmentBlobRepository? blobs,
  PermissionModePolicy? permissionModes,
  DateTime Function()? now,
}) => null;

ProviderQuotaSource? claudeQuotaSource(
  EndpointProfile profile,
  EndpointCredential credential,
) => null;

ServerManageSource? claudeManageSource(
  EndpointProfile profile,
  EndpointCredential credential,
) => null;
