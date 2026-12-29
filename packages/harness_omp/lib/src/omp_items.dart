import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_core/projection_json.dart';

import 'omp_form_html.dart';

const ompOutputLimit = 64 * 1024;

DateTime? ompTime(Object? milliseconds) => switch (milliseconds) {
  final num value when value.isFinite && value > 0 && value < 8.64e15 =>
    DateTime.fromMillisecondsSinceEpoch(value.round(), isUtc: true),
  _ => null,
};

/// The time in milliseconds of a message or of the entry that keeps it.
int? ompMillis(Object? value) => switch (value) {
  final num number when number.isFinite => number.round(),
  final String text => DateTime.tryParse(text)?.millisecondsSinceEpoch,
  _ => null,
};

/// A short key of [text] for messages that omp gives no lasting id.
String ompTextKey(String text) {
  var hash = 7;
  for (final unit in text.codeUnits) {
    hash = (hash * 31 + unit) & 0x3fffffff;
  }
  return '${text.length}.${hash.toRadixString(36)}';
}

/// The text of a message's or a tool result's content.
String ompText(Object? content) => content is String
    ? content
    : [
        for (final block in objects(content))
          if (block case {'type': 'text', 'text': final String text}) text,
      ].join('\n');

num? _amount(Object? value) =>
    value is num && value.isFinite && value >= 0 ? value : null;

/// omp counts what was read from the cache apart from the input, and the
/// reasoning as a part of the output. Canonical parts never overlap.
TokenBreakdown? ompTokens(Object? usage) {
  final json = object(usage);
  final output = count(json['output']);
  final reasoning = count(json['reasoningTokens']);
  final tokens = TokenBreakdown(
    input: count(json['input']),
    output: output == null
        ? null
        : (output - (reasoning ?? 0)).clamp(0, output),
    reasoning: reasoning,
    cacheRead: count(json['cacheRead']),
    cacheWrite: count(json['cacheWrite']),
  );
  // A request that never got an answer reports zeros.
  return (tokens.input ?? 0) +
              (output ?? 0) +
              (tokens.cacheRead ?? 0) +
              (tokens.cacheWrite ?? 0) ==
          0
      ? null
      : tokens;
}

num? ompCost(Object? usage) => _amount(object(object(usage)['cost'])['total']);

/// What a failed request says, without the path of the log omp adds to it.
ErrorInfo ompError(String? message, {Object? httpStatus, bool? retryable}) {
  final text = [
    for (final line in (message ?? '').split('\n'))
      if (!line.startsWith('raw-http-request=')) line,
  ].join('\n').trim();
  final kind = switch (httpStatus) {
    401 || 403 => ErrorKind.auth,
    429 => ErrorKind.rateLimit,
    _ when text.startsWith('No API key found') => ErrorKind.auth,
    _ => ErrorKind.provider,
  };
  return ErrorInfo(
    kind: OpenValue.known(kind),
    rawType: httpStatus is int ? 'http_$httpStatus' : 'omp',
    rawMessage: safeText(text.isEmpty ? 'omp failed' : text, 4000),
    retryable: retryable ?? false,
  );
}

UserInput ompUser(ItemMeta meta, Object? content, {CommandId? commandId}) {
  final said = splitAttachmentNotes(ompText(content), '${meta.id.value}:note');
  final images = objects(content).where((b) => b['type'] == 'image').toList();
  return UserInput(
    meta: meta,
    text: said.text,
    commandId: commandId,
    confirmed: true,
    createdAt: meta.message?.created,
    delivery: const OpenValue.known(DeliveryState.delivered),
    attachments: [
      for (final (index, image) in images.indexed)
        AttachmentRef(
          id: '${meta.id.value}:$index',
          content: OutputRef(id: 'omp-${meta.ordinal}-$index'),
          mimeType: nonempty(image['mimeType']) ?? 'application/octet-stream',
          kind: const OpenValue.known(AttachmentKind.image),
          availability: const OpenValue.known(AttachmentAvailability.omitted),
        ),
      ...said.attachments,
    ],
  );
}

ToolKind _toolKind(String name) => switch (name) {
  'bash' || 'ssh' => ToolKind.shell,
  'read' => ToolKind.read,
  'edit' || 'ast_edit' => ToolKind.edit,
  'write' => ToolKind.write,
  'grep' || 'search' || 'find' || 'glob' || 'ast_grep' => ToolKind.search,
  'fetch' => ToolKind.fetch,
  'web_search' => ToolKind.webSearch,
  'task' => ToolKind.subagent,
  'ask' => ToolKind.question,
  'skill' => ToolKind.skill,
  _ when name.startsWith('mcp_') => ToolKind.mcp,
  _ => ToolKind.other,
};

/// A tool call. [result] is null until it ends, or partial while it runs.
ToolCall ompTool(
  ItemMeta meta,
  String name,
  Object? arguments, {
  required ItemStatus status,
  Json? result,
}) {
  final details = object(result?['details']);
  final job = object(details['async']);
  final diff = nonempty(details['diff']);
  final text = ompText(result?['content']);
  final jobId = nonempty(job['jobId']);
  final ended = status == ItemStatus.completed || status == ItemStatus.failed;
  final exit =
      details['exitCode'] ??
      (ended && job.isEmpty ? object(details['trace'])['status'] : null);
  final facts = ToolRunFacts(
    exitCode: exit is int ? exit : null,
    interrupted: status == ItemStatus.interrupted,
    background: job.isNotEmpty,
    shellId: job['type'] == 'bash' && jobId != null
        ? safeText(jobId, 200)
        : null,
  );
  // A question is written in HTML: its words are enough here.
  final question = name == 'ask'
      ? OmpForm.titleOf(nonempty(object(arguments)['html']) ?? '')
      : null;
  return ToolCall(
    meta: meta.withStatus(OpenValue.known(status)),
    kind: OpenValue.known(_toolKind(name)),
    rawName: safeText(name, 200),
    input: safeValue(question == null ? arguments : {'question': question}),
    output: text.isEmpty && diff == null
        ? null
        : safeValue(diff ?? text, limit: ompOutputLimit),
    runFacts: facts.isEmpty ? null : facts,
    error: status == ItemStatus.failed
        ? ErrorInfo(
            kind: const OpenValue.known(ErrorKind.toolFailure),
            rawType: 'tool_result',
            rawMessage: safeText(
              text.isEmpty ? 'Tool failed' : text,
              ompOutputLimit,
            ),
          )
        : null,
  );
}

/// How a call ended. A stop leaves its own words as the result.
ItemStatus ompToolStatus(Json result, {required bool isError}) => !isError
    ? ItemStatus.completed
    : ompText(result['content']).trim() == '[aborted]'
    ? ItemStatus.interrupted
    : ItemStatus.failed;

/// A message that no person wrote: the end of a background job, or the words
/// of an extension.
Notice ompCustom(ItemMeta meta, String type, Json message) {
  final text = ompText(
    message['content'],
  ).replaceAll(RegExp(r'^\s*<system-notice>\s*|\s*</system-notice>\s*$'), '');
  final jobs = objects(object(message['details'])['jobs']).toList();
  OutcomeKind? outcome(Json job) => switch (job['status']) {
    'completed' => OutcomeKind.succeeded,
    'failed' || 'error' => OutcomeKind.failed,
    'cancelled' || 'aborted' => OutcomeKind.interrupted,
    _ => null,
  };
  final only = jobs.length == 1 ? jobs.single : null;
  final label = switch (nonempty(only?['label'])) {
    final label? => safeText(label, 400),
    null => null,
  };
  return Notice(
    meta: meta,
    kind: OpenValue.known(
      type == 'async-result' ? NoticeKind.workCompletion : NoticeKind.system,
    ),
    text: safeText(text, ompOutputLimit),
    shellReport: only?['type'] == 'bash'
        ? ShellReport(command: label, outcome: outcome(only!))
        : null,
    report: only?['type'] == 'task'
        ? SubagentReport(description: label, outcome: outcome(only!))
        : null,
    summary: jobs.isEmpty
        ? null
        : NoticeSummary(
            topic: NoticeTopic.job,
            label: label,
            outcome: only == null ? null : outcome(only),
          ),
  );
}
