import 'package:codewalk_core/codewalk_core.dart';

/// Client-side destination guard for a server-wide session search (#555).
/// A server that ignores a query filter cannot leak a child, an archived
/// conversation or a title/project miss into the forward picker.
List<SessionSummary> filterOpenCodeSessionSearch(
  List<SessionSummary> rows,
  String search,
) {
  final needle = search.toLowerCase();
  return rows.where((row) {
    final project = row.info.project?.canonicalDirectory.toLowerCase();
    return row.info.lineage.parent == null &&
        row.archivedAt == null &&
        (row.info.title.toLowerCase().contains(needle) ||
            (project?.contains(needle) ?? false));
  }).toList();
}
