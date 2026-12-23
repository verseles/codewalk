import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'goal_projection.dart' show openCodeInstant;
import 'json_reads.dart';
import 'json_writes.dart';
import 'session_reader.dart';

/// The project id OpenCode gives every folder outside a repository.
const openCodeSharedProjectId = 'global';

/// The permissions saved for a project (`permission/saved`): listed whole and
/// removed one by one, never changed (#680). The transport is borrowed.
final class OpenCodeSavedPermissionClient {
  OpenCodeSavedPermissionClient(
    this.transport, {
    this.deadline = const Duration(seconds: 20),
    this.maxBodyBytes = 2 * 1024 * 1024,
    this.maxEntries = 5000,
  });

  final EndpointHttpTransport transport;
  final Duration deadline;
  final int maxBodyBytes;
  final int maxEntries;
  late final _reads = OpenCodeJsonReads(
    transport,
    deadline: deadline,
    maxBodyBytes: maxBodyBytes,
    checkOpen: _checkOpen,
  );
  late final _writes = OpenCodeJsonWrites(transport);
  bool _disposed = false;

  void _checkOpen() {
    if (_disposed || transport.isClosed) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.closed,
      );
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _reads.dispose();
  }

  /// The permissions saved for [projectId], which owns [directory]. A row of
  /// another project is left out; one that cannot be read fails the whole
  /// read, so that no saved permission goes unnoticed.
  Future<List<SavedApproval>> list({
    required String directory,
    required String projectId,
  }) async {
    _checkOpen();
    return _reads.read(
      Uri(
        path: 'api/permission/saved',
        queryParameters: {
          'projectID': projectId,
          'location[directory]': directory,
        },
      ).toString(),
      (value) {
        final rows = value is Map ? value['data'] : null;
        if (rows is! List || rows.length > maxEntries) {
          throw const FormatException('Malformed saved permission list.');
        }
        return [
          for (final row in rows) ?_project(row, projectId),
        ];
      },
      null,
    );
  }

  static SavedApproval? _project(Object? row, String projectId) {
    if (row case {
      'id': final String id,
      'projectID': final String project,
      'action': final String action,
      'resource': final String resource,
    } when id.isNotEmpty) {
      if (project != projectId) return null;
      final time = row['time'];
      return SavedApproval(
        id: id,
        action: redactApprovalText(action),
        pattern: redactApprovalText(resource),
        savedAt: openCodeInstant(time is Map ? time['created'] : null),
        sharedAcrossFolders: project == openCodeSharedProjectId,
      );
    }
    throw const FormatException('Malformed saved permission.');
  }

  /// Removes one saved permission; the endpoint also accepts it when it is
  /// already gone.
  Future<OpenCodeWriteAnswer> remove(String id) => _writes.send(
    method: 'DELETE',
    path: ['api', 'permission', 'saved', id],
    expected: 204,
    deadline: deadline,
  );
}
