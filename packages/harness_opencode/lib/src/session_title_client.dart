import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'json_reads.dart';
import 'session_projection.dart';
import 'session_read_failure.dart';
import 'session_title_mark.dart';

/// One session's title as the server stores it, with the metadata map a write
/// of its mark has to send back whole (#670).
final class OpenCodeTitleRecord {
  const OpenCodeTitleRecord({
    required this.info,
    required this.title,
    required this.metadata,
    required this.archived,
  });

  final SessionInfo info;

  /// The stored title, uncleaned; empty when there is none.
  final String title;
  final Object? metadata;
  final bool archived;

  SessionTitleMark? get mark => info.titleMark;
  bool get untitled => openCodeUntitled(title);

  /// Neither a sub-conversation nor a fork.
  bool get root => info.lineage.parent == null && info.lineage.fork == null;

  /// The metadata to send for [mark]; see [openCodeMergeTitleMark].
  Map<String, Object?>? merge(SessionTitleMark mark) =>
      openCodeMergeTitleMark(metadata, info.ref.nativeId, mark);
}

/// Reads the title of a session together with its mark. The transport is
/// borrowed.
final class OpenCodeSessionTitleClient {
  OpenCodeSessionTitleClient(
    EndpointHttpTransport transport, {
    required this.harness,
    Duration deadline = const Duration(seconds: 20),
    int maxBodyBytes = 2 * 1024 * 1024,
  }) : _reads = OpenCodeJsonReads(
         transport,
         deadline: deadline,
         maxBodyBytes: maxBodyBytes,
         checkOpen: () {},
       );

  final HarnessRef harness;
  final OpenCodeJsonReads _reads;

  /// Null when it could not be read, whatever the reason: without the current
  /// title nothing may be written about it.
  Future<OpenCodeTitleRecord?> read(
    SessionRef session, {
    RequestCancellation? cancellation,
  }) async {
    if (session.harnessRef != harness) return null;
    try {
      openCodeSessionId(session.nativeId);
      return await _reads.read(
        Uri(pathSegments: ['api', 'session', session.nativeId]).toString(),
        (value) {
          if (value case {'data': final Map<String, Object?> data}) {
            final row = projectOpenCodeSession(data, harness);
            if (row.info.ref == session) {
              return OpenCodeTitleRecord(
                info: row.info,
                title: data['title'] as String? ?? '',
                metadata: data['metadata'],
                archived: row.archivedAt != null,
              );
            }
          }
          throw const FormatException('Malformed OpenCode session response.');
        },
        cancellation,
      );
    } on FormatException {
      return null;
    } on OpenCodeSessionReadException {
      return null;
    }
  }

  void dispose() => _reads.dispose();
}
