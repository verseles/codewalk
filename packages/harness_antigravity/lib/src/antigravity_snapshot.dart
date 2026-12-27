import 'package:codewalk_core/codewalk_core.dart';

/// A session as its history tells it, before what its live run adds.
SessionSnapshot antigravitySnapshot(
  SessionInfo info, {
  required Selection selection,
  required Iterable<TimelineItem> items,
  required SnapshotBoundary boundary,
}) => SessionSnapshot(
  ref: info.ref,
  hydrationGeneration: boundary.hydrationGeneration,
  info: SnapshotValue(value: info, boundary: boundary),
  selection: SnapshotValue(value: selection, boundary: boundary),
  timeline: SnapshotCollection(values: items, boundary: boundary),
  execution: SnapshotValue(
    value: ExecutionState(kind: const OpenValue.known(ExecutionKind.idle)),
    boundary: boundary,
  ),
  interactions: SnapshotCollection(
    values: const <InteractionRequest>[],
    boundary: boundary,
  ),
);

/// [row] under the [title] an open watch knows.
SessionSummary retitledAntigravitySummary(SessionSummary row, String title) =>
    SessionSummary(
      info: SessionInfo(
        ref: row.info.ref,
        title: title,
        project: row.info.project,
        ownership: row.info.ownership,
        lineage: row.info.lineage,
        metadata: row.info.metadata,
      ),
      execution: row.execution,
      updatedAt: row.updatedAt,
      createdAt: row.createdAt,
      outcome: row.outcome,
      view: row.view,
      archivedAt: row.archivedAt,
    );
