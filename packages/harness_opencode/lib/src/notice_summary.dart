import 'package:codewalk_core/codewalk_core.dart';

const _labelLimit = 256;
const _sourcesLimit = 32;
const _instructionsPrefix = 'Instructions updated:';

/// The instructions that changed, by the names the server gives them; null
/// when it gives none.
NoticeSummary? openCodeInstructionsSummary(Iterable<Object?> names) {
  final sources = <String>[];
  for (final name in names) {
    if (sources.length == _sourcesLimit) break;
    if (_label(name) case final label?) sources.add(label);
  }
  return sources.isEmpty
      ? null
      : NoticeSummary(topic: NoticeTopic.instructions, sources: sources);
}

/// What a `system` row says in few words (#753): the changed instructions,
/// from its metadata or, as older servers wrote it, from its description, or
/// that description.
NoticeSummary? openCodeSystemSummary(Map<String, Object?> row) {
  final metadata = row['metadata'];
  if (metadata is Map<String, Object?> &&
      metadata['notice'] == 'instructions') {
    final names = metadata['instructionSources'];
    final summary = names is List ? openCodeInstructionsSummary(names) : null;
    if (summary != null) return summary;
  }
  final description = row['description'];
  if (description is String &&
      description.trimLeft().startsWith(_instructionsPrefix)) {
    return openCodeInstructionsSummary(
      redactCredentialText(
        description,
      ).trimLeft().substring(_instructionsPrefix.length).split(','),
    );
  }
  final label = _label(description);
  return label == null ? null : NoticeSummary(label: label);
}

/// Whether a `synthetic` row only tells the model to go on after the server
/// restarted.
bool openCodeIsResumeNotice(Map<String, Object?> row) {
  final metadata = row['metadata'];
  final description = row['description'];
  return (metadata is Map<String, Object?> &&
          metadata['notice'] == 'restart') ||
      (description is String &&
          description.trim() == 'Continuing after restart');
}

/// What a `synthetic` row of neither a subagent nor a shell says in few words
/// (#753): the [script] or other [job] that ended, or the row's description,
/// which the server's API means for people.
NoticeSummary? openCodeSyntheticSummary(
  Map<String, Object?> row, {
  required bool script,
  required bool job,
  required String? state,
}) {
  final raw = row['metadata'];
  final metadata = raw is Map<String, Object?> ? raw : const {};
  final description = row['description'];
  final label = _label(
    description is String && metadata['source'] == 'automation'
        ? _wholeAutomationName(description, metadata['automation'])
        : description,
  );
  final jobId = metadata['jobID'];
  if (!script && !job && (jobId is! String || jobId.isEmpty)) {
    return label == null ? null : NoticeSummary(label: label);
  }
  if (!script && label == null) return null;
  return NoticeSummary(
    topic: script ? NoticeTopic.script : NoticeTopic.job,
    label: label,
    outcome: switch (metadata['state'] ?? state) {
      'completed' => OutcomeKind.succeeded,
      'error' => OutcomeKind.failed,
      'cancelled' => OutcomeKind.interrupted,
      _ => null,
    },
  );
}

/// The server cuts an automation's name in the description of its wake at 48
/// UTF-16 units, an ellipsis included; the metadata has it whole. Any other
/// shape is left as it is.
String _wholeAutomationName(String description, Object? automation) {
  const start = 'Automation "';
  const limit = 48;
  final raw = automation is Map<String, Object?> ? automation['name'] : null;
  if (raw is! String) return description;
  final name = raw.replaceAll(_blank, ' ').trim();
  if (name.length <= limit) return description;
  final high = name.codeUnitAt(limit - 2);
  final cut = high >= 0xd800 && high <= 0xdbff ? limit - 2 : limit - 1;
  final clipped = '$start${name.substring(0, cut)}…"';
  if (!description.startsWith(clipped)) return description;
  final rest = description.substring(clipped.length);
  if (rest.isNotEmpty && !rest.startsWith(' · ')) return description;
  return '$start$name"$rest';
}

final _blank = RegExp(r'[\s\p{Cc}\p{Cf}]+', unicode: true);

/// [value] on one line, without credentials, and only then cut.
String? _label(Object? value) {
  if (value is! String) return null;
  final line = redactCredentialText(value).replaceAll(_blank, ' ').trim();
  if (line.isEmpty) return null;
  final runes = line.runes;
  if (runes.any((rune) => rune >= 0xd800 && rune <= 0xdfff)) return null;
  if (runes.length <= _labelLimit) return line;
  return '${String.fromCharCodes(runes.take(_labelLimit - 1))}…';
}
