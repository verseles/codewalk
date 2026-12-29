import 'package:codewalk_core/codewalk_core.dart';

import '../../../shared/sessions/session_attachments.dart';
import 'host_attachments.dart';
import 'host_project_files.dart';
import 'host_servers.dart';
import 'host_terminal.dart';
import 'host_workspace_sftp.dart';

/// Opens the SFTP seam for one server.
typedef HostServerWorkspaceOpener =
    Future<HostWorkspace> Function(HostServer server);

/// Where the workspace building blocks reach the server. The app leaves these
/// null and uses the server's own SSH connection; tests replace them.
final class HostWorkspaceHooks {
  const HostWorkspaceHooks({this.sftp, this.uploads, this.pty});

  final HostServerWorkspaceOpener? sftp;
  final HostUploadOpener? uploads;
  final HostPtyOpener? pty;
}

HostProjectFiles hostProjectFilesFor(
  HostServer server,
  ProjectRef project,
  bool Function() usable, {
  HostServerWorkspaceOpener? openSftp,
}) => HostProjectFiles(
  project,
  usable,
  openSftp == null ? () => openHostWorkspace(server) : () => openSftp(server),
  hiddenRoots: () => server.hiddenRoots,
);

HostAttachments hostAttachmentsFor(
  HostServer server, {
  required AttachmentBlobRepository? blobs,
  required bool Function() usable,
  HostUploadOpener? openUploads,
  HostAttachmentRejector? reject,
}) => openUploads == null
    ? HostAttachments.forServer(
        server,
        blobs: blobs,
        usable: usable,
        reject: reject,
      )
    : HostAttachments(
        blobs: blobs,
        usable: usable,
        openUploads: openUploads,
        stateFolder: server.stateFolder,
        reject: reject,
      );

HostTerminals hostTerminalsFor(HostServer server, {HostPtyOpener? open}) =>
    open == null
    ? HostTerminals.forServer(server)
    : HostTerminals(() => hostTerminalConnection(server), open: open);
