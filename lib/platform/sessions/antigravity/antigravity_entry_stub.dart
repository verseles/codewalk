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

// A browser opens no SSH connection (ADR-074): nothing of it is built there.

SessionCatalogSource? antigravityCatalogSource(
  EndpointProfile profile,
  EndpointCredential credential,
) => null;

SessionActionSource? antigravityActionSource(
  EndpointProfile profile,
  EndpointCredential credential, {
  void Function(SessionRef session)? onDeleted,
  L10nBridge? localizations,
}) => null;

SessionHistorySource? antigravityHistorySource(
  EndpointProfile profile,
  EndpointCredential credential,
  SessionRef session, {
  AttachmentBlobRepository? blobs,
}) => null;

SessionLiveDirectory? antigravityLiveDirectory({
  PayloadStore? payloads,
  AttachmentBlobRepository? blobs,
  PermissionModePolicy? permissionModes,
  DateTime Function()? now,
}) => null;

ProviderQuotaSource? antigravityQuotaSource(
  EndpointProfile profile,
  EndpointCredential credential,
) => null;
