import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/sessions/session_attachments.dart';
import '../../shared/sessions/session_history_source.dart';
import 'codex/codex_entry.dart';
import 'session_history_factory_connected.dart' as platform;

SessionHistorySource createSessionHistorySource(
  EndpointProfile profile,
  EndpointCredential credential,
  SessionRef session, {
  AttachmentBlobRepository? blobs,
}) => profile.endpoint.scheme == 'ssh'
    ? codexHistorySource(profile, credential, session) ??
          (throw const SessionHistoryException(
            SessionHistoryFailure.unsupportedPlatform,
          ))
    : platform.createSessionHistorySource(
        profile,
        credential,
        session,
        blobs: blobs,
      );
