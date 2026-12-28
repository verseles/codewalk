import 'package:codewalk_core/codewalk_core.dart';

import '../../../shared/sessions/session_attachments.dart';
import 'claude_attachments.dart';
import 'claude_project_files.dart';
import 'claude_servers.dart';
import 'claude_support.dart';
import 'claude_terminal.dart';
import 'claude_workspace_sftp.dart';

/// Opens the SFTP seam for one Claude Code server.
typedef ClaudeServerWorkspaceOpener =
    Future<ClaudeWorkspaceSftp> Function(ClaudeServer server);

/// Where the workspace building blocks reach the server. The app leaves these
/// null and uses the server's own SSH connection; tests replace them.
final class ClaudeWorkspaceHooks {
  const ClaudeWorkspaceHooks({this.sftp, this.uploads, this.pty});

  final ClaudeServerWorkspaceOpener? sftp;
  final ClaudeUploadOpener? uploads;
  final ClaudePtyOpener? pty;
}

ClaudeProjectFiles claudeProjectFilesFor(
  ClaudeServer server,
  ProjectRef project,
  bool Function() usable, {
  ClaudeServerWorkspaceOpener? openSftp,
}) => ClaudeProjectFiles(
  project,
  usable,
  openSftp == null
      ? () => openClaudeWorkspaceSftp(server)
      : () => openSftp(server),
  configRootOf: () {
    try {
      return claudeConfigRoot(server);
    } on FormatException {
      return null;
    }
  },
);

ClaudeAttachments claudeAttachmentsFor(
  ClaudeServer server, {
  required AttachmentBlobRepository? blobs,
  required bool Function() usable,
  ClaudeUploadOpener? openUploads,
}) => openUploads == null
    ? ClaudeAttachments.forServer(server, blobs: blobs, usable: usable)
    : ClaudeAttachments(blobs: blobs, usable: usable, openUploads: openUploads);

ClaudeTerminals claudeTerminalsFor(
  ClaudeServer server, {
  ClaudePtyOpener? open,
}) => open == null
    ? ClaudeTerminals.forServer(server)
    : ClaudeTerminals(() => claudeTerminalConnection(server), open: open);
