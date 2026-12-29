import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/sessions/session_attachments.dart';
import '../../shared/sessions/session_history_source.dart';
import '../endpoints/connect_options.dart';
import '../endpoints/ssh_harness.dart';
import 'antigravity/antigravity_entry.dart';
import 'claude/claude_entry.dart';
import 'codex/codex_entry.dart';
import 'omp/omp_entry.dart';
import 'session_history_factory_connected.dart' as platform;

SessionHistorySource createSessionHistorySource(
  EndpointProfile profile,
  EndpointCredential credential,
  SessionRef session, {
  AttachmentBlobRepository? blobs,
}) => profile.isLocal && !isLocalHarnessAllowed(profile.harnessKind)
    ? (throw const SessionHistoryException(
        SessionHistoryFailure.unsupportedPlatform,
      ))
    : runsOnHost(profile)
    ? switch (sshHarnessOf(profile.harnessKind)) {
            SshHarness.claude => claudeHistorySource(
              profile,
              credential,
              session,
              blobs: blobs,
            ),
            SshHarness.antigravity => antigravityHistorySource(
              profile,
              credential,
              session,
              blobs: blobs,
            ),
            SshHarness.omp => ompHistorySource(
              profile,
              credential,
              session,
              blobs: blobs,
            ),
            SshHarness.codex => codexHistorySource(
              profile,
              credential,
              session,
            ),
            null => null,
          } ??
          (throw const SessionHistoryException(
            SessionHistoryFailure.unsupportedPlatform,
          ))
    : platform.createSessionHistorySource(
        profile,
        credential,
        session,
        blobs: blobs,
      );
