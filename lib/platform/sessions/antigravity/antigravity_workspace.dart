import 'package:codewalk_core/codewalk_core.dart';

import '../../../shared/sessions/session_attachments.dart';
import 'antigravity_attachments.dart';
import 'antigravity_project_files.dart';
import 'antigravity_servers.dart';
import 'antigravity_support.dart';
import 'antigravity_terminal.dart';
import 'antigravity_workspace_sftp.dart';

/// Opens the SFTP seam for one Antigravity Code server.
typedef AntigravityServerWorkspaceOpener =
    Future<AntigravityWorkspaceSftp> Function(AntigravityServer server);

/// Where the workspace building blocks reach the server. The app leaves these
/// null and uses the server's own SSH connection; tests replace them.
final class AntigravityWorkspaceHooks {
  const AntigravityWorkspaceHooks({this.sftp, this.uploads, this.pty});

  final AntigravityServerWorkspaceOpener? sftp;
  final AntigravityUploadOpener? uploads;
  final AntigravityPtyOpener? pty;
}

AntigravityProjectFiles antigravityProjectFilesFor(
  AntigravityServer server,
  ProjectRef project,
  bool Function() usable, {
  AntigravityServerWorkspaceOpener? openSftp,
}) => AntigravityProjectFiles(
  project,
  usable,
  openSftp == null
      ? () => openAntigravityWorkspaceSftp(server)
      : () => openSftp(server),
  configRootOf: () {
    try {
      return antigravityConfigRoot(server);
    } on FormatException {
      return null;
    }
  },
);

AntigravityAttachments antigravityAttachmentsFor(
  AntigravityServer server, {
  required AttachmentBlobRepository? blobs,
  required bool Function() usable,
  AntigravityUploadOpener? openUploads,
}) => openUploads == null
    ? AntigravityAttachments.forServer(server, blobs: blobs, usable: usable)
    : AntigravityAttachments(
        blobs: blobs,
        usable: usable,
        openUploads: openUploads,
      );

AntigravityTerminals antigravityTerminalsFor(
  AntigravityServer server, {
  AntigravityPtyOpener? open,
}) => open == null
    ? AntigravityTerminals.forServer(server)
    : AntigravityTerminals(
        () => antigravityTerminalConnection(server),
        open: open,
      );
