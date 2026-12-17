import 'package:codewalk_core/codewalk_core.dart';

import 'history_projection.dart';

/// The state a conversation had when [page], the newest history page a
/// hydration read, was kept (#452): its rows only, never live. What waits,
/// runs or asks is not in it, so nothing can be answered from it, and the
/// first read of the session replaces it whole.
///
/// Throws when [page] cannot be projected, as by a newer version.
SessionState openCodeCachedSession(
  SessionRef ref,
  Object? page, {
  required String sourceVersion,
  required DateTime readAt,
  int maxItems = 500,
}) {
  if (page is! Map<String, Object?> || page['data'] is! List) {
    throw const FormatException('Malformed history page.');
  }
  const generation = 'cache';
  final start = StreamPosition(
    id: generation,
    epoch: generation,
    seq: BigInt.zero,
  );
  final store = SessionStore(maxSessions: 1)
    ..open(ref)
    ..startHydration(ref, generation: generation, readStart: start)
    ..applySnapshot(
      ref,
      SessionSnapshot(
        ref: ref,
        hydrationGeneration: generation,
        timeline: SnapshotCollection(
          values: projectOpenCodeHistory(
            (page['data']! as List).reversed.toList(),
            ref,
            sourceVersion: sourceVersion,
            maxItems: maxItems,
          ),
          boundary: SnapshotBoundary(
            owner: SessionOwner(ref),
            hydrationGeneration: generation,
            readStart: start,
            readStartedAt: readAt,
            readCompletedAt: readAt,
            source: SourceProvenance(
              harness: ref.harnessRef,
              version: sourceVersion,
              nativeType: 'session.message.list',
            ),
            authority: const OpenValue.known(SnapshotAuthority.authoritative),
          ),
        ),
      ),
    );
  return store.disconnected(ref)!;
}
