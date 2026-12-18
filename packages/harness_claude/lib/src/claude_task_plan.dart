import 'package:codewalk_core/codewalk_core.dart';

import 'claude_json.dart';

/// The task-tool results are separate from worker lifecycle notifications.
final class ClaudeTaskPlan {
  ClaudeTaskPlan([PlanSnapshot? initial]) {
    if (initial != null) {
      for (final entry in initial.entries) {
        _entries[entry.id] = entry;
      }
    }
  }

  final _entries = <String, PlanEntry>{};

  PlanSnapshot? observe(ToolCall tool, Object? details, SessionOwner owner) {
    final body = object(details);
    final input = object(tool.input?.value);
    switch (tool.rawName) {
      case 'TaskCreate':
        final task = object(body['task']);
        final id = nonempty(task['id']) ?? nonempty(input['id']);
        final title = nonempty(task['subject']) ?? nonempty(input['subject']);
        if (id == null || title == null) return null;
        _entries[id] = PlanEntry(
          id: id,
          title: safeText(title, 400),
          status: const OpenValue.known(PlanStatus.pending),
        );
      case 'TaskUpdate':
        if (body['success'] != true) return null;
        final id = nonempty(body['taskId']) ?? nonempty(input['taskId']);
        if (id == null) return null;
        final existing = _entries[id];
        final fields = strings(body['updatedFields']);
        final title = fields.contains('subject')
            ? nonempty(input['subject'])
            : null;
        final to = object(body['statusChange'])['to'];
        if (to == 'deleted') {
          _entries.remove(id);
        } else {
          final status = switch (to) {
            'pending' => PlanStatus.pending,
            'in_progress' => PlanStatus.inProgress,
            'completed' => PlanStatus.completed,
            'cancelled' => PlanStatus.cancelled,
            _ => existing?.status.known ?? PlanStatus.unknown,
          };
          final titleText = title == null ? null : safeText(title, 400);
          _entries[id] = PlanEntry(
            id: id,
            title: titleText ?? existing?.title ?? safeText(id, 400),
            status: OpenValue.known(status),
          );
        }
      default:
        return null;
    }
    return PlanSnapshot(
      owner: owner,
      entries: _entries.values,
      source: tool.source,
      anchor: tool.meta.anchor,
    );
  }
}
