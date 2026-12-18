import 'package:codewalk_core/codewalk_core.dart';

import 'claude_json.dart';
import 'claude_protocol.dart';

/// The task payload for one result block: the frame-level metadata when the
/// frame holds a single result, otherwise the block's own confirmed text.
Object? claudeTaskResultPayload(
  ToolCall tool,
  ClaudeBlock block,
  Object? details,
) {
  final direct = object(details);
  if (direct.isNotEmpty) return direct;
  if (tool.rawName != 'TaskCreate' && tool.rawName != 'TaskUpdate') {
    return details;
  }
  final text = _toolResultText(block);
  if (text == null) return const {};
  final line = text.split('\n').first.trim();
  final input = object(tool.input?.value);
  if (tool.rawName == 'TaskCreate') {
    final match = RegExp(
      r'^Task #(\S+) created successfully:\s*(.+)$',
    ).firstMatch(line);
    final id = match?.group(1);
    final subject = nonempty(match?.group(2));
    if (id == null || subject == null) return const {};
    final inputId = nonempty(input['id']);
    if (inputId != null && inputId != id) return const {};
    return {
      'task': {'id': id, 'subject': subject},
    };
  }
  final match = RegExp(r'^Updated task #(\S+)(?:\s+(.*))?$').firstMatch(line);
  final id = match?.group(1);
  if (id == null) return const {};
  final inputId = nonempty(input['taskId']);
  if (inputId != null && inputId != id) return const {};
  final fields = (match?.group(2) ?? '')
      .trim()
      .split(RegExp(r'\s+'))
      .where((field) => field.isNotEmpty)
      .toList();
  final status = nonempty(input['status']);
  final changedStatus = fields.contains('status') || fields.contains('deleted');
  return {
    'success': true,
    'taskId': id,
    'updatedFields': fields,
    if (status != null && changedStatus) 'statusChange': {'to': status},
  };
}

String? _toolResultText(ClaudeBlock block) {
  final content = block.content;
  if (content is String) return content;
  final parts = <String>[];
  for (final part in objects(content)) {
    final text = part['text'];
    if (text is String && text.isNotEmpty) parts.add(text);
  }
  return parts.isEmpty ? null : parts.join('\n');
}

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
