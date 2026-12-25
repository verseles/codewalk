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
import '../../manage/claude_manage_source.dart';
import '../../quotas/claude_quota_source.dart';
import '../../storage/payload_store.dart';
import 'claude_action_source.dart';
import 'claude_catalog_source.dart';
import 'claude_history_source.dart';
import 'claude_live_directory.dart';

// C4 makes Claude Code a server the app can probe and route. Its catalog,
// history, live sessions and actions arrive in C5-C7; until then each entry
// answers like an SSH server without an adapter and the UI shows its usual
// unavailable state.

SessionCatalogSource? claudeCatalogSource(
  EndpointProfile profile,
  EndpointCredential credential,
) => ClaudeCatalogSource(profile, credential);

SessionActionSource? claudeActionSource(
  EndpointProfile profile,
  EndpointCredential credential, {
  void Function(SessionRef session)? onDeleted,
  L10nBridge? localizations,
}) => ClaudeActionSource(
  profile,
  credential,
  onDeleted: onDeleted,
  localizations: localizations,
);

SessionHistorySource? claudeHistorySource(
  EndpointProfile profile,
  EndpointCredential credential,
  SessionRef session, {
  AttachmentBlobRepository? blobs,
}) => ClaudeHistorySource(profile, credential, session, blobs: blobs);

SessionLiveDirectory? claudeLiveDirectory({
  PayloadStore? payloads,
  AttachmentBlobRepository? blobs,
  PermissionModePolicy? permissionModes,
  DateTime Function()? now,
}) => ClaudeLiveDirectory(
  payloads: payloads,
  blobs: blobs,
  permissionModes: permissionModes,
  now: now,
);

ProviderQuotaSource? claudeQuotaSource(
  EndpointProfile profile,
  EndpointCredential credential,
) => ClaudeQuotaSource(profile, credential);

ServerManageSource? claudeManageSource(
  EndpointProfile profile,
  EndpointCredential credential,
) => ClaudeManageSource(profile, credential);
