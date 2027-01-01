import 'dart:convert';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';

import 'claude_images.dart';
import 'claude_json.dart';
import 'claude_paths.dart';
import 'claude_transcript_parser.dart';

/// A transcript could not be forked as requested.
final class ClaudeForkException implements Exception {
  const ClaudeForkException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'ClaudeForkException($code): $message';
}

final class ClaudeForkTranscript {
  const ClaudeForkTranscript({required this.sessionId, required this.bytes});

  final String sessionId;
  final List<int> bytes;
}

const _transcriptTypes = {
  'user',
  'assistant',
  'attachment',
  'system',
  'progress',
};

final _random = Random.secure();

String _forkUuid() {
  final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  String hex(int from, int to) => [
    for (var index = from; index < to; index++)
      bytes[index].toRadixString(16).padLeft(2, '0'),
  ].join();
  return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
}

bool _isControlOrNewline(int rune) =>
    rune == 0x0a ||
    rune == 0x0d ||
    rune == 0x85 ||
    rune == 0x2028 ||
    rune == 0x2029 ||
    rune < 0x20 ||
    (rune >= 0x7f && rune <= 0x9f);

/// Trims [raw], turns line breaks and control characters into spaces, caps it
/// at 200 Unicode characters, and returns null when nothing remains.
String? claudeForkNormalizeTitle(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final mapped = String.fromCharCodes([
    for (final rune in trimmed.runes) _isControlOrNewline(rune) ? 0x20 : rune,
  ]).trim();
  if (mapped.isEmpty) return null;
  final runes = mapped.runes.toList();
  final capped = runes.length > 200
      ? String.fromCharCodes(runes.take(200))
      : mapped;
  return capped.isEmpty ? null : capped;
}

bool _truthy(Object? value) => switch (value) {
  true => true,
  final num number => number != 0,
  final String text => text.isNotEmpty,
  _ => false,
};

/// The transcript entry UUID for the canonical history [itemId], using the same
/// id scheme as [claudeTranscriptHistoryRecords].
String? claudeForkEntryUuid(
  List<int> source, {
  required ItemId itemId,
  required HarnessRef harness,
  required String version,
}) {
  final parsed = parseClaudeTranscriptLines(source);
  final chain = buildClaudeTranscriptChain(parsed.entries);
  if (chain.isEmpty) return null;
  final entryByOffset = {
    for (final entry in parsed.entries) entry.offset: entry,
  };
  final records = claudeTranscriptHistoryRecords(
    chain,
    harness: harness,
    version: version,
    rememberImage: claudeImagePlaceholder,
  );
  for (final record in records) {
    if (record.item.meta.id == itemId) {
      return entryByOffset[record.offset]?.uuid;
    }
  }
  return null;
}

/// The first working directory recorded in [source], if any.
String? claudeForkTranscriptCwd(List<int> source) {
  final parsed = parseClaudeTranscriptLines(source);
  for (final entry in parsed.entries) {
    final cwd = nonempty(entry.json['cwd']);
    if (cwd != null) return claudeShownPath(cwd);
  }
  return null;
}

/// Forks [source] the way the Agent SDK's `fork_session` does: fresh UUIDs,
/// remapped `parentUuid` chains and compaction metadata, a new session id,
/// and a custom title entry from [title].
ClaudeForkTranscript claudeForkTranscript(
  List<int> source, {
  required String sourceSessionId,
  required String title,
  String? upToUuid,
  DateTime? now,
  String Function() newUuid = _forkUuid,
}) {
  final forkTitle = claudeForkNormalizeTitle(title);
  if (forkTitle == null) {
    throw const ClaudeForkException('invalidTitle', 'The title is empty');
  }
  final transcript = <ClaudeJson>[];
  final replacements = <Object?>[];
  final content = utf8.decode(source, allowMalformed: true);
  for (final rawLine in content.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      continue;
    }
    if (decoded is! ClaudeJson) continue;
    final type = decoded['type'];
    if (type is String &&
        _transcriptTypes.contains(type) &&
        decoded['uuid'] is String) {
      transcript.add(decoded);
    } else if (type == 'content-replacement' &&
        decoded['sessionId'] == sourceSessionId &&
        decoded['replacements'] is List) {
      replacements.addAll(decoded['replacements'] as List);
    }
  }

  var main = [
    for (final entry in transcript)
      if (!_truthy(entry['isSidechain'])) entry,
  ];
  if (main.isEmpty) {
    throw ClaudeForkException(
      'empty',
      'Session $sourceSessionId has no messages to fork',
    );
  }
  if (upToUuid != null) {
    final cutoff = main.indexWhere((entry) => entry['uuid'] == upToUuid);
    if (cutoff == -1) {
      throw ClaudeForkException(
        'notFound',
        'Message $upToUuid not found in session $sourceSessionId',
      );
    }
    main = _cutWithToolPairs(main, cutoff + 1);
  }

  final uuidMapping = <String, String>{};
  for (final entry in main) {
    uuidMapping[entry['uuid'] as String] = newUuid();
  }
  final writable = [
    for (final entry in main)
      if (entry['type'] != 'progress') entry,
  ];
  if (writable.isEmpty) {
    throw ClaudeForkException(
      'empty',
      'Session $sourceSessionId has no messages to fork',
    );
  }
  final byUuid = <String, ClaudeJson>{
    for (final entry in main) entry['uuid'] as String: entry,
  };
  final forkedSessionId = newUuid();
  final nowIso = (now ?? DateTime.now()).toUtc().toIso8601String();
  final sourceUploads = '/codewalk/claude/$sourceSessionId/uploads/';
  final targetUploads = '/codewalk/claude/$forkedSessionId/uploads/';
  final lines = <String>[];

  for (var index = 0; index < writable.length; index++) {
    final original = writable[index];
    final originalUuid = original['uuid'] as String;
    final newUuidValue = uuidMapping[originalUuid]!;
    String? newParentUuid;
    var parentId = original['parentUuid'];
    final visited = <String>{};
    while (parentId is String && parentId.isNotEmpty) {
      if (!visited.add(parentId)) break;
      final parent = byUuid[parentId];
      if (parent == null) break;
      if (parent['type'] != 'progress') {
        newParentUuid = uuidMapping[parentId];
        break;
      }
      parentId = parent['parentUuid'];
    }
    final timestamp = index == writable.length - 1
        ? nowIso
        : (original.containsKey('timestamp') ? original['timestamp'] : nowIso);
    final logicalParent = original['logicalParentUuid'];
    final newLogicalParent = _truthy(logicalParent)
        ? (logicalParent is String ? uuidMapping[logicalParent] : null)
        : logicalParent;
    final forked = <String, Object?>{
      ...original,
      'uuid': newUuidValue,
      'parentUuid': newParentUuid,
      'logicalParentUuid': newLogicalParent,
      'sessionId': forkedSessionId,
      'timestamp': timestamp,
      'isSidechain': false,
      'forkedFrom': {'sessionId': sourceSessionId, 'messageUuid': originalUuid},
    };
    final compact = original['compactMetadata'];
    if (compact is ClaudeJson) {
      forked['compactMetadata'] = _remapCompactMetadata(
        compact,
        uuidMapping,
        upToUuid,
      );
    }
    for (final key in const [
      'teamName',
      'agentName',
      'slug',
      'sourceToolAssistantUUID',
    ]) {
      forked.remove(key);
    }
    lines.add(
      jsonEncode(
        _rewriteUploadReferences(
          forked.cast<String, Object?>(),
          sourceUploads,
          targetUploads,
        ),
      ),
    );
  }

  if (replacements.isNotEmpty) {
    lines.add(
      jsonEncode({
        'type': 'content-replacement',
        'sessionId': forkedSessionId,
        'replacements': _rewriteUploadValue(
          replacements,
          sourceUploads,
          targetUploads,
        ),
        'uuid': newUuid(),
        'timestamp': nowIso,
      }),
    );
  }
  lines.add(
    jsonEncode({
      'type': 'custom-title',
      'sessionId': forkedSessionId,
      'customTitle': forkTitle,
      'uuid': newUuid(),
      'timestamp': nowIso,
    }),
  );
  return ClaudeForkTranscript(
    sessionId: forkedSessionId,
    bytes: utf8.encode('${lines.join('\n')}\n'),
  );
}

Map<String, Object?> _rewriteUploadReferences(
  Map<String, Object?> entry,
  String from,
  String to,
) {
  var changed = false;
  final out = <String, Object?>{};
  for (final MapEntry(:key, :value) in entry.entries) {
    final rewritten = _rewriteUploadValue(value, from, to);
    if (!identical(rewritten, value)) changed = true;
    out[key] = rewritten;
  }
  return changed ? out : entry;
}

Object? _rewriteUploadValue(Object? value, String from, String to) {
  if (value is String) {
    return value.contains(from) ? value.replaceAll(from, to) : value;
  }
  if (value is List) {
    var changed = false;
    final out = <Object?>[];
    for (final item in value) {
      final rewritten = _rewriteUploadValue(item, from, to);
      if (!identical(rewritten, item)) changed = true;
      out.add(rewritten);
    }
    return changed ? out : value;
  }
  if (value is Map<String, Object?>) {
    var changed = false;
    final out = <String, Object?>{};
    for (final MapEntry(key: key, value: item) in value.entries) {
      final rewritten = _rewriteUploadValue(item, from, to);
      if (!identical(rewritten, item)) changed = true;
      out[key] = rewritten;
    }
    return changed ? out : value;
  }
  return value;
}

Set<String> _toolUseIds(ClaudeJson entry) {
  if (entry['type'] != 'assistant') return const {};
  final content = object(entry['message'])['content'];
  if (content is! List) return const {};
  final ids = <String>{};
  for (final block in content) {
    if (block is ClaudeJson &&
        block['type'] == 'tool_use' &&
        block['id'] is String) {
      ids.add(block['id']! as String);
    }
  }
  return ids;
}

Set<String> _toolResultIds(ClaudeJson entry) {
  if (entry['type'] != 'user') return const {};
  final content = object(entry['message'])['content'];
  if (content is! List) return const {};
  final ids = <String>{};
  for (final block in content) {
    if (block is ClaudeJson &&
        block['type'] == 'tool_result' &&
        block['tool_use_id'] is String) {
      ids.add(block['tool_use_id']! as String);
    }
  }
  return ids;
}

/// Keeps the inclusive cut at [end] without leaving a tool call without its
/// result: results of calls inside the cut are included, and a call that has
/// no result anywhere is dropped with the entry that introduced it.
List<ClaudeJson> _cutWithToolPairs(List<ClaudeJson> main, int end) {
  var cut = end;
  while (cut > 0) {
    final uses = <String>{};
    final results = <String>{};
    for (var i = 0; i < cut; i++) {
      uses.addAll(_toolUseIds(main[i]));
      results.addAll(_toolResultIds(main[i]));
    }
    final pending = uses.difference(results);
    if (pending.isEmpty) return main.sublist(0, cut);
    var cursor = cut;
    while (cursor < main.length && pending.isNotEmpty) {
      if (main[cursor]['type'] == 'progress') {
        cursor++;
        continue;
      }
      final ids = _toolResultIds(main[cursor]);
      if (ids.isEmpty || ids.intersection(pending).isEmpty) break;
      pending.removeAll(ids);
      cursor++;
    }
    if (pending.isEmpty) return main.sublist(0, cursor);
    var owner = -1;
    for (var i = cut - 1; i >= 0; i--) {
      if (_toolUseIds(main[i]).any(pending.contains)) {
        owner = i;
        break;
      }
    }
    if (owner < 0) return const [];
    cut = owner;
  }
  return const [];
}

Object? _remapKept(Object? value, Map<String, String> newUuids) {
  if (value is List) {
    return [for (final item in value) _remapKept(item, newUuids)];
  }
  if (value is String) return newUuids[value] ?? value;
  return value;
}

ClaudeJson _remapCompactMetadata(
  ClaudeJson meta,
  Map<String, String> newUuids,
  String? forkEnd,
) {
  final remapped = Map<String, Object?>.from(meta);
  for (final key in const ['preservedMessages', 'preservedSegment']) {
    final kept = meta[key];
    if (kept is! ClaudeJson) continue;
    final anchor = kept['anchorUuid'];
    if (anchor is String && newUuids.containsKey(anchor) && anchor != forkEnd) {
      remapped[key] = {
        for (final entry in kept.entries)
          entry.key: _remapKept(entry.value, newUuids),
      };
    }
  }
  return remapped;
}
