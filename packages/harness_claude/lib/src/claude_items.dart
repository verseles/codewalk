import 'package:codewalk_core/codewalk_core.dart';

import 'claude_images.dart';
import 'claude_json.dart';
import 'claude_protocol.dart';

const claudeOutputLimit = 64 * 1024;

String claudeBlockId(String messageId, int index) => 'block:$messageId:$index';

TimelineItem claudeText(
  ItemMeta meta,
  DeltaField field,
  String text, {
  bool complete = false,
  bool prefixMissing = false,
}) => switch (field) {
  DeltaField.reasoning => Reasoning(
    meta: meta,
    text: text,
    complete: complete,
    prefixMissing: prefixMissing,
  ),
  _ => AssistantText(
    meta: meta,
    text: text,
    complete: complete,
    prefixMissing: prefixMissing,
  ),
};

ToolCall claudeTool(ItemMeta meta, ClaudeBlock block) {
  final name = block.toolName ?? 'unknown';
  return ToolCall(
    meta: meta,
    kind: OpenValue.known(switch (name) {
      'Bash' || 'PowerShell' => ToolKind.shell,
      'Read' => ToolKind.read,
      'Write' => ToolKind.write,
      'Edit' || 'MultiEdit' || 'NotebookEdit' => ToolKind.edit,
      'Glob' || 'Grep' || 'ToolSearch' => ToolKind.search,
      'WebFetch' => ToolKind.fetch,
      'WebSearch' => ToolKind.webSearch,
      'Task' || 'Agent' => ToolKind.subagent,
      'AskUserQuestion' => ToolKind.question,
      'Skill' => ToolKind.skill,
      'EnterPlanMode' ||
      'ExitPlanMode' ||
      'TodoWrite' ||
      'TaskCreate' ||
      'TaskUpdate' ||
      'TaskList' ||
      'TaskGet' => ToolKind.plan,
      _ when name.startsWith('mcp__') => ToolKind.mcp,
      _ => ToolKind.other,
    }),
    rawName: safeText(name, 200),
    input: safeValue(block.input),
    proposal: name == 'ExitPlanMode' ? _proposal(block.input) : null,
  );
}

ProposedPlan? _proposal(ClaudeJson input) => switch (nonempty(input['plan'])) {
  final plan? => switch (approvalText(plan)) {
    (:final text, :final cut) => ProposedPlan(text, partial: cut),
  },
  null => null,
};

/// How a plan that no person answered fails: the turn was interrupted, or
/// Claude Code refused the call itself.
final _notAnswer = RegExp(
  r"^(The user doesn't want to|\[Request interrupted|<tool_use_error>|"
  'You are not in plan mode|Only the main conversation)',
);

/// [plan] with what the person made of it. An interrupted turn leaves it
/// without an answer.
ProposedPlan? _decided(ProposedPlan? plan, bool refused, String? told) {
  if (plan == null) return null;
  // Claude Code's own terminal wraps the note in its words.
  const said = 'the user said:';
  final note = told != null && _notAnswer.hasMatch(told)
      ? told.contains(said)
            ? told.substring(told.indexOf(said) + said.length).trim()
            : null
      : told;
  return ProposedPlan(
    plan.text,
    partial: plan.partial,
    decision: !refused
        ? PlanDecision.approved
        : note == null
        ? null
        : PlanDecision.refused,
    note:
        refused && note != null && note.isNotEmpty && note != claudePlanRefused
        ? safeText(note, 4000)
        : null,
  );
}

/// What a plan sent back without a note is answered with.
const claudePlanRefused = 'Plan not approved';

ToolCall claudeToolWithChild(ToolCall tool, SessionRef child) => _copy(
  tool,
  child: child,
  childEvidence: ToolChildEvidence(
    kind: ToolChildEvidenceKind.observed,
    origin: tool.source,
    generation: tool.generation,
  ),
);

/// [tool] with the [plan] its request told, which the call itself may not hold.
ToolCall claudeToolWithPlan(ToolCall tool, ClaudeJson plan) =>
    tool.proposal != null || tool.rawName != 'ExitPlanMode'
    ? tool
    : _copy(tool, proposal: _proposal(plan));

ToolCall claudeToolInterrupted(ToolCall tool) => _copy(
  tool,
  meta: tool.meta.withStatus(const OpenValue.known(ItemStatus.interrupted)),
);

ToolCall _copy(
  ToolCall tool, {
  ItemMeta? meta,
  SessionRef? child,
  ToolChildEvidence? childEvidence,
  ProposedPlan? proposal,
}) => ToolCall(
  meta: meta ?? tool.meta,
  kind: tool.kind,
  rawName: tool.rawName,
  input: tool.input,
  output: tool.output,
  outputRef: tool.outputRef,
  error: tool.error,
  runFacts: tool.runFacts,
  label: tool.label,
  nested: tool.nested,
  media: tool.media,
  generatedMedia: tool.generatedMedia,
  proposal: proposal ?? tool.proposal,
  child: child ?? tool.child,
  childEvidence: childEvidence ?? tool.childEvidence,
);

/// [tool] with what it returned; [remember] keeps its pictures (#695), whose
/// bytes are never part of the output.
ToolCall claudeToolResult(
  ToolCall tool,
  ClaudeBlock block,
  Object? details, {
  ClaudeRememberImage? remember,
}) {
  final parts = block.parts;
  final pictured = parts.any((part) => part.image != null);
  final text = claudeOutputText(block.content);
  final patch = _patch(object(details));
  final output = patch ?? text;
  return ToolCall(
    meta: tool.meta.withStatus(
      OpenValue.known(block.isError ? ItemStatus.failed : ItemStatus.completed),
    ),
    kind: tool.kind,
    rawName: tool.rawName,
    input: tool.input,
    output: safeValue(
      // The details repeat the bytes of a picture.
      output ?? (pictured ? _withoutImages(parts) : block.content ?? details),
      limit: claudeOutputLimit,
    ),
    media: claudeToolImages(parts, block.toolUseId, remember),
    child: tool.child,
    childEvidence: tool.childEvidence,
    error: block.isError
        ? ErrorInfo(
            kind: const OpenValue.known(ErrorKind.toolFailure),
            rawType: 'tool_result',
            rawMessage: safeText(text ?? 'Tool failed', claudeOutputLimit),
          )
        : null,
    proposal: _decided(
      claudeToolWithPlan(tool, object(details)).proposal,
      block.isError,
      text,
    ),
  );
}

List<Object?>? _withoutImages(List<ClaudeBlock> parts) {
  final rest = [
    for (final part in parts)
      if (part.image == null) part.raw,
  ];
  return rest.isEmpty ? null : rest;
}

String? claudeOutputText(Object? content) {
  if (content is String) return content;
  final lines = objects(content).map((block) => nonempty(block['text']));
  final text = lines.nonNulls.join('\n');
  return text.isEmpty ? null : text;
}

// The same unified diff shape other adapters put in ToolCall.output.
String? _patch(ClaudeJson details) {
  final path = nonempty(details['filePath']);
  final patch = details['structuredPatch'];
  if (path == null || patch is! List<Object?>) return null;
  final diff = StringBuffer(
    '--- ${details['type'] == 'create' ? '/dev/null' : path}\n+++ $path\n',
  );
  if (patch.isEmpty && details['type'] == 'create') {
    final content = details['content'];
    if (content is! String || content.isEmpty) return null;
    final lines = content.split('\n');
    if (lines.last.isEmpty) lines.removeLast();
    diff.writeln('@@ -0,0 +1,${lines.length} @@');
    for (final line in lines) {
      diff.writeln('+$line');
    }
    return diff.toString();
  }
  var wroteHunk = false;
  for (final hunk in objects(patch)) {
    final oldStart = indexOf(hunk['oldStart']);
    final oldLines = indexOf(hunk['oldLines']);
    final newStart = indexOf(hunk['newStart']);
    final newLines = indexOf(hunk['newLines']);
    if (oldStart == null ||
        oldLines == null ||
        newStart == null ||
        newLines == null) {
      continue;
    }
    wroteHunk = true;
    diff.writeln('@@ -$oldStart,$oldLines +$newStart,$newLines @@');
    for (final line in strings(hunk['lines'])) {
      diff.writeln(line);
    }
  }
  return wroteHunk ? diff.toString() : null;
}

num? _minus(num? whole, num? part) =>
    whole == null ? null : (whole - (part ?? 0)).clamp(0, whole);

TokenBreakdown? claudeTokens(ClaudeJson usage) {
  if (usage.isEmpty) return null;
  final output = count(usage['output_tokens']);
  final reasoning = count(
    object(usage['output_tokens_details'])['thinking_tokens'],
  );
  return TokenBreakdown(
    input: count(usage['input_tokens']),
    // Canonical parts never overlap: thinking tokens are part of output.
    output: _minus(output, reasoning),
    reasoning: reasoning,
    cacheRead: count(usage['cache_read_input_tokens']),
    cacheWrite: count(usage['cache_creation_input_tokens']),
  );
}
