import 'package:codewalk_core/codewalk_core.dart';

import 'claude_json.dart';

/// The task-tool results are separate from worker lifecycle notifications.
final class ClaudeTaskPlan {
  final _entries = <String, PlanEntry>{};

  PlanSnapshot? observe(ToolCall tool, Object? details, SessionOwner owner) {
    final body = object(details);
    switch (tool.rawName) {
      case 'TaskCreate':
        final task = object(body['task']);
        final id = nonempty(task['id']);
        final title = nonempty(task['subject']);
        if (id == null || title == null) return null;
        _entries[id] = PlanEntry(
          id: id,
          title: safeText(title, 400),
          status: const OpenValue.known(PlanStatus.pending),
        );
      case 'TaskUpdate':
        if (body['success'] != true) return null;
        final id = nonempty(body['taskId']);
        final existing = _entries[id];
        if (existing == null) return null;
        final fields = strings(body['updatedFields']);
        final title = fields.contains('subject')
            ? nonempty(object(tool.input?.value)['subject'])
            : null;
        final status = switch (object(body['statusChange'])['to']) {
          'pending' => PlanStatus.pending,
          'in_progress' => PlanStatus.inProgress,
          'completed' => PlanStatus.completed,
          _ => existing.status.known!,
        };
        _entries[id!] = PlanEntry(
          id: id,
          title: title == null ? existing.title : safeText(title, 400),
          status: OpenValue.known(status),
        );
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
