import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/sessions/session_attachments.dart';
import '../../shared/sessions/session_history_source.dart';
import 'claude/claude_entry.dart';
import 'codex/codex_entry.dart';
import 'session_history_factory_connected.dart' as platform;

SessionHistorySource createSessionHistorySource(
  EndpointProfile profile,
  EndpointCredential credential,
  SessionRef session, {
  AttachmentBlobRepository? blobs,
}) => profile.endpoint.scheme == 'ssh'
    ? profile.harnessKind == 'claude'
          ? claudeHistorySource(profile, credential, session, blobs: blobs) ??
                (throw const SessionHistoryException(
                  SessionHistoryFailure.unsupportedPlatform,
                ))
          : codexHistorySource(profile, credential, session) ??
                (throw const SessionHistoryException(
                  SessionHistoryFailure.unsupportedPlatform,
                ))
    : platform.createSessionHistorySource(
        profile,
        credential,
        session,
        blobs: blobs,
      );
