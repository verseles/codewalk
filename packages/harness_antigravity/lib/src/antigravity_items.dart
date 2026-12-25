import 'package:codewalk_core/codewalk_core.dart';

import 'antigravity_projection_json.dart';

const antigravityOutputLimit = 64 * 1024;

TokenBreakdown? antigravityTokens(Map<String, Object?> usage) {
  if (usage.isEmpty) return null;
  final output = count(usage['outputTokens']);
  final thought = count(usage['thoughtTokens']);
  // In agy 1.6.1 thinking is part of output. Cache reads and writes are
  // separate from input. Canonical components must not overlap.
  return TokenBreakdown(
    input: count(usage['inputTokens']),
    output: output == null ? null : (output - (thought ?? 0)).clamp(0, output),
    reasoning: thought,
    cacheRead: count(usage['cachedReadTokens']),
    cacheWrite: count(usage['cachedWriteTokens']),
  );
}

UserInput antigravityUser(
  ItemMeta meta,
  Iterable<Map<String, Object?>> blocks, {
  UserInput? previous,
  StringBuffer? raw,
}) {
  // [raw] holds the text as it came: a line that names a file is told from
  // words only once nothing follows it.
  final text = raw ?? StringBuffer();
  final attachments = [
    ...?previous?.attachments.where((file) => !file.id.contains(':note:')),
  ];
  for (final block in blocks) {
    final type = block['type'];
    if (type == 'text' && block['text'] is String) {
      text.write(block['text']);
    } else if (type == 'resource_link' ||
        type == 'resource' ||
        type == 'image') {
      final resource = type == 'resource' ? object(block['resource']) : block;
      final uri = nonempty(resource['uri']);
      final name = nonempty(resource['name']) ?? uri?.split('/').last;
      final id = 'agy-${meta.ordinal}-${attachments.length}';
      attachments.add(
        AttachmentRef(
          id: id,
          content: OutputRef(id: id),
          name: name == null ? null : safeText(name, 400),
          mimeType:
              nonempty(resource['mimeType']) ?? 'application/octet-stream',
          kind: OpenValue.known(
            type == 'image' ? AttachmentKind.image : AttachmentKind.file,
          ),
          availability: const OpenValue.known(AttachmentAvailability.omitted),
        ),
      );
    }
  }
  final said = splitAttachmentNotes(
    text.toString(),
    'agy-${meta.ordinal}-${attachments.length}',
  );
  return UserInput(
    meta: meta,
    text: said.text,
    attachments: [...attachments, ...said.attachments],
    confirmed: true,
    delivery: const OpenValue.known(DeliveryState.delivered),
  );
}

/// Tool updates are sparse. Preserve prior facts when a status-only update
/// arrives, without retaining the agent's original unbounded JSON.
ToolCall antigravityTool(
  ItemMeta meta,
  Map<String, Object?> update, {
  ToolCall? previous,
}) {
  final name =
      nonempty(update['name']) ??
      previous?.rawName ??
      nonempty(update['kind']) ??
      'unknown';
  final kind = switch (update['kind']) {
    'read' => ToolKind.read,
    'edit' => ToolKind.edit,
    'execute' => ToolKind.shell,
    'search' => ToolKind.search,
    'fetch' => ToolKind.fetch,
    _ when name == 'ask_question' => ToolKind.question,
    _ => previous?.kind.known ?? ToolKind.other,
  };
  final status = switch (update['status']) {
    'completed' => ItemStatus.completed,
    'failed' => ItemStatus.failed,
    'in_progress' => ItemStatus.streaming,
    'pending' => ItemStatus.pending,
    _ => previous?.status.known ?? ItemStatus.pending,
  };
  final title = nonempty(update['title']);
  final raw = update['rawOutput'];
  final blocks = objects(update['content']);
  final terminal = blocks.where((b) => b['type'] == 'terminal').firstOrNull;
  final shellId =
      nonempty(terminal?['terminalId']) ?? previous?.runFacts?.shellId;
  final exit = object(raw)['exit_code'];
  final facts = ToolRunFacts(
    exitCode: exit is int ? exit : previous?.runFacts?.exitCode,
    shellId: shellId == null ? null : safeText(shellId, 200),
  );
  final content = blocks.map(_content).nonNulls.join('\n');
  final output = content.isNotEmpty ? content : object(raw)['output'] ?? raw;
  final oldInput = previous?.input?.toJson();
  final input = update['rawInput'] ?? update['args'] ?? oldInput;
  final locations = update['locations'] ?? object(oldInput)['locations'];
  return ToolCall(
    meta: meta.withStatus(OpenValue.known(status)),
    kind: OpenValue.known(kind),
    rawName: safeText(name, 200),
    label: title == null ? previous?.label : safeText(title, 400),
    input: safeValue(
      locations == null
          ? input
          : {
              'locations': locations,
              if (input is Json) ...input else 'input': input,
            },
    ),
    output:
        safeValue(output, limit: antigravityOutputLimit) ?? previous?.output,
    runFacts: facts.isEmpty ? null : facts,
    error: status == ItemStatus.failed
        ? ErrorInfo(
            kind: const OpenValue.known(ErrorKind.toolFailure),
            rawType: 'tool_call',
            rawMessage: safeText(
              nonempty(output) ??
                  nonempty(object(raw)['error']) ??
                  previous?.error?.rawMessage ??
                  'Tool failed',
              antigravityOutputLimit,
            ),
          )
        : null,
  );
}

String? _content(Json block) {
  if (block['type'] == 'content') {
    return nonempty(object(block['content'])['text']);
  }
  if (block['type'] != 'diff') return null;
  final path = nonempty(block['path']);
  if (path == null) return null;
  // Redact before adding +/- markers, which can break multiline credentials.
  List<String> lines(Object? text) {
    if (text is! String || text.isEmpty) return [];
    final result = safeText(text, antigravityOutputLimit).split('\n');
    if (result.last.isEmpty) result.removeLast();
    return result;
  }

  final old = lines(block['oldText']);
  final next = lines(block['newText']);
  return [
    '--- ${block['oldText'] == null ? '/dev/null' : path}',
    '+++ ${block['newText'] == null ? '/dev/null' : path}',
    '@@ -${old.isEmpty ? 0 : 1},${old.length} +${next.isEmpty ? 0 : 1},${next.length} @@',
    for (final line in old) '-$line',
    for (final line in next) '+$line',
  ].join('\n');
}
