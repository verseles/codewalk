import 'dart:convert';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';

import 'claude_json.dart';
import 'claude_paths.dart';

/// Bytes read from the head and tail of a transcript for the session list,
/// matching the official Agent SDK's lite read.
const claudeTranscriptLiteBytes = 65536;

/// Bytes the projects listing reads from each transcript's head.
const claudeTranscriptProjectsHeadBytes = 8192;

/// One transcript file as the `sessions` script reports it: its path relative
/// to the config root, its size and mtime, and its decoded head and tail.
final class ClaudeTranscriptLite {
  const ClaudeTranscriptLite({
    required this.path,
    required this.size,
    required this.modifiedAt,
    required this.head,
    required this.tail,
  });

  final String path;
  final int size;
  final DateTime modifiedAt;

  /// The first [claudeTranscriptLiteBytes] bytes, decoded with replacement.
  final String head;

  /// The last [claudeTranscriptLiteBytes] bytes (the head too when the file is
  /// that short), decoded with replacement.
  final String tail;
}

/// Parses the framed output of [claudeSessionsScript].
List<ClaudeTranscriptLite> parseClaudeTranscriptsListing(List<int> bytes) {
  final result = <ClaudeTranscriptLite>[];
  var index = 0;
  while (index < bytes.length) {
    var newline = index;
    while (newline < bytes.length && bytes[newline] != 0x0a) {
      newline++;
    }
    if (newline >= bytes.length) {
      throw const FormatException('Truncated transcript listing header');
    }
    final header = utf8.decode(
      bytes.sublist(index, newline),
      allowMalformed: true,
    );
    final decoded = jsonDecode(header);
    if (decoded is! ClaudeJson) {
      throw const FormatException('Invalid transcript listing header');
    }
    final path = nonempty(decoded['path']);
    final size = indexOf(decoded['size']);
    final mtimeMs = indexOf(decoded['mtimeMs']);
    final headLength = indexOf(decoded['head']);
    final tailLength = indexOf(decoded['tail']);
    if (path == null ||
        size == null ||
        mtimeMs == null ||
        headLength == null ||
        tailLength == null) {
      throw const FormatException('Incomplete transcript listing header');
    }
    final headStart = newline + 1;
    final tailStart = headStart + headLength;
    final reuseHead = tailLength == 0 && size <= claudeTranscriptLiteBytes;
    final next = reuseHead ? tailStart : tailStart + tailLength;
    if (next > bytes.length) {
      throw const FormatException('Truncated transcript listing body');
    }
    final head = utf8.decode(
      bytes.sublist(headStart, tailStart),
      allowMalformed: true,
    );
    final tail = reuseHead
        ? head
        : utf8.decode(bytes.sublist(tailStart, next), allowMalformed: true);
    result.add(
      ClaudeTranscriptLite(
        path: path,
        size: size,
        modifiedAt: DateTime.fromMillisecondsSinceEpoch(mtimeMs, isUtc: true),
        head: head,
        tail: tail,
      ),
    );
    index = next;
  }
  return result;
}

final _uuidPattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
  r'[0-9a-fA-F]{12}$',
);

/// The session id a transcript path names, when its file is `<uuid>.jsonl`.
String? claudeTranscriptSessionId(String path) {
  final name = path.split('/').last;
  if (!name.endsWith('.jsonl')) return null;
  final id = name.substring(0, name.length - '.jsonl'.length);
  return _uuidPattern.hasMatch(id) ? id : null;
}

String? _cwd(ClaudeTranscriptLite lite) =>
    switch (nonempty(_firstStringField(lite.head, 'cwd'))) {
      final cwd? => claudeShownPath(cwd),
      null => null,
    };

/// One transcript's project directory and timestamps, read from the head.
final class ClaudeTranscriptProject {
  const ClaudeTranscriptProject({
    required this.sessionId,
    required this.directory,
    required this.modifiedAt,
    required this.createdAt,
  });

  final String sessionId;
  final String directory;
  final DateTime modifiedAt;
  final DateTime? createdAt;
}

String _firstLine(String head) {
  final newline = head.indexOf('\n');
  return newline < 0 ? head : head.substring(0, newline);
}

/// Whether [lite] is an eligible main transcript whose small projects head
/// may still hide a cwd further into the file.
bool claudeTranscriptNeedsLargerHead(ClaudeTranscriptLite lite) {
  if (claudeTranscriptSessionId(lite.path) == null) return false;
  if (_hasJsonTrue(_firstLine(lite.head), 'isSidechain')) return false;
  if (nonempty(_firstStringField(lite.head, 'cwd')) != null) return false;
  return lite.size > claudeTranscriptProjectsHeadBytes;
}

/// The project of one transcript from its head alone. Null for sidechain
/// files and transcripts without a cwd in the head.
ClaudeTranscriptProject? claudeTranscriptProject(ClaudeTranscriptLite lite) {
  final id = claudeTranscriptSessionId(lite.path);
  if (id == null) return null;
  final firstLine = _firstLine(lite.head);
  if (_hasJsonTrue(firstLine, 'isSidechain')) return null;
  final directory = _cwd(lite);
  if (directory == null) return null;
  final timestamp = nonempty(_firstStringField(lite.head, 'timestamp'));
  final created = timestamp == null ? null : DateTime.tryParse(timestamp);
  return ClaudeTranscriptProject(
    sessionId: id,
    directory: directory,
    modifiedAt: lite.modifiedAt.toUtc(),
    createdAt: created?.toUtc(),
  );
}

/// The canonical summary of one transcript, derived from its lite read the
/// way the Agent SDK's `_parse_session_info_from_lite` does, except that an
/// untitled one is named by its first message, not its last, so the title
/// does not change at each message (#716). Null for sidechain files and
/// metadata-only sessions with no summary.
SessionSummary? claudeTranscriptSummary(
  ClaudeTranscriptLite lite, {
  required HarnessRef harness,
  required String version,
  required DateTime readAt,
}) {
  final id = claudeTranscriptSessionId(lite.path);
  if (id == null) return null;
  final firstNewline = lite.head.indexOf('\n');
  final firstLine = firstNewline < 0
      ? lite.head
      : lite.head.substring(0, firstNewline);
  if (_hasJsonTrue(firstLine, 'isSidechain')) return null;

  final customTitle =
      _lastStringField(lite.tail, 'customTitle') ??
      _lastStringField(lite.head, 'customTitle') ??
      _lastStringField(lite.tail, 'aiTitle') ??
      _lastStringField(lite.head, 'aiTitle');
  final firstPrompt = _firstPromptFromHead(lite.head);
  final summary =
      nonempty(customTitle) ??
      nonempty(_compactionSummary(lite.tail)) ??
      nonempty(firstPrompt) ??
      nonempty(_lastStringField(lite.tail, 'lastPrompt'));
  if (summary == null) return null;

  final branch =
      nonempty(_lastStringField(lite.tail, 'gitBranch')) ??
      nonempty(_firstStringField(lite.head, 'gitBranch'));
  final cwd = _cwd(lite);
  String? tag;
  for (final line in lite.tail.split('\n').reversed) {
    if (line.startsWith('{"type":"tag"')) {
      tag = nonempty(_lastStringField(line, 'tag'));
      break;
    }
  }
  final timestamp = nonempty(_firstStringField(lite.head, 'timestamp'));
  final created = timestamp == null ? null : DateTime.tryParse(timestamp);
  final title = safeText(sessionTitleText(summary), 200);

  return SessionSummary(
    info: SessionInfo(
      ref: SessionRef(harness.host, harness.harness, id),
      title: title,
      ownership: OwnershipInfo.known(
        OwnershipKind.savedHistory,
        proof: OwnershipProof(
          source: 'claude.transcript/$version',
          observedAt: readAt,
        ),
      ),
      project: cwd == null ? null : ProjectRef(harness.host, cwd),
      metadata: safeValue({'branch': ?branch, 'tag': ?tag}),
    ),
    createdAt: created?.toUtc(),
    updatedAt: lite.modifiedAt.toUtc(),
  );
}

/// The title an older Claude Code wrote as a line of its own; a tool result
/// may hold a `summary` too.
String? _compactionSummary(String text) {
  for (final line in text.split('\n').reversed) {
    if (line.startsWith('{"type":"summary"')) {
      return _lastStringField(line, 'summary');
    }
  }
  return null;
}

bool _hasJsonTrue(String text, String key) =>
    text.contains('"$key":true') || text.contains('"$key": true');

String? _firstStringField(String text, String key) {
  for (final pattern in ['"$key":"', '"$key": "']) {
    final index = text.indexOf(pattern);
    if (index < 0) continue;
    final raw = _rawStringAt(text, index + pattern.length);
    if (raw != null) return _unescape(raw);
  }
  return null;
}

String? _lastStringField(String text, String key) {
  String? last;
  for (final pattern in ['"$key":"', '"$key": "']) {
    var from = 0;
    while (true) {
      final index = text.indexOf(pattern, from);
      if (index < 0) break;
      final start = index + pattern.length;
      final end = _stringEnd(text, start);
      if (end == null) break;
      last = _unescape(text.substring(start, end));
      from = end + 1;
    }
  }
  return last;
}

/// The start of the string [key] holds, whose own end may be cut off.
String? _cutString(String text, String key) {
  final start = RegExp('"$key": ?"').firstMatch(text)?.end;
  if (start == null) return null;
  final limit = min(text.length, start + 1000);
  var end = start;
  while (end < limit && text[end] != '"') {
    final next = text[end] != r'\'
        ? end + 1
        : end + (text.startsWith(r'\u', end) ? 6 : 2);
    if (next > limit) break; // An escape cut in half.
    end = next;
  }
  return _unescape(text.substring(start, end));
}

String? _rawStringAt(String text, int start) {
  final end = _stringEnd(text, start);
  return end == null ? null : text.substring(start, end);
}

int? _stringEnd(String text, int start) {
  var index = start;
  while (index < text.length) {
    if (text.codeUnitAt(index) == 0x5c) {
      index += 2;
      continue;
    }
    if (text.codeUnitAt(index) == 0x22) return index;
    index++;
  }
  return null;
}

String _unescape(String raw) {
  if (!raw.contains('\\')) return raw;
  try {
    final value = jsonDecode('"$raw"');
    return value is String ? value : raw;
  } on FormatException {
    return raw;
  }
}

final _commandName = RegExp(r'<command-name>(.*?)</command-name>');
final _skipFirstPrompt = RegExp(
  r'^(?:<local-command-stdout>|<session-start-hook>|<tick>|<goal>|'
  r'\[Request interrupted by user[^\]]*\]|'
  r'\s*<ide_opened_file>[\s\S]*</ide_opened_file>\s*$|'
  r'\s*<ide_selection>[\s\S]*</ide_selection>\s*$)',
);

String _firstPromptFromHead(String head) {
  var commandFallback = '';
  for (final line in head.split('\n')) {
    if (!line.contains('"type":"user"') && !line.contains('"type": "user"')) {
      continue;
    }
    if (line.contains('"tool_result"') ||
        _hasJsonTrue(line, 'isMeta') ||
        _hasJsonTrue(line, 'isCompactSummary')) {
      continue;
    }
    ClaudeJson entry;
    try {
      final decoded = jsonDecode(line);
      if (decoded is! ClaudeJson) continue;
      entry = decoded;
    } on FormatException {
      // Cut by the end of the head, as with an image: its text comes first.
      final text = _cutString(line, 'text') ?? _cutString(line, 'content');
      if (text == null) continue;
      entry = {
        'type': 'user',
        'message': {'content': text},
      };
    }
    if (entry['type'] != 'user') continue;
    final message = object(entry['message']);
    if (message.isEmpty) continue;
    final content = message['content'];
    final texts = <String>[];
    if (content is String) {
      texts.add(content);
    } else if (content is List<Object?>) {
      for (final block in content) {
        if (block is ClaudeJson &&
            block['type'] == 'text' &&
            block['text'] is String) {
          texts.add(block['text']! as String);
        }
      }
    }
    for (final raw in texts) {
      final result = raw.replaceAll('\n', ' ').trim();
      if (result.isEmpty) continue;
      final command = _commandName.firstMatch(result);
      if (command != null) {
        if (commandFallback.isEmpty) commandFallback = command.group(1)!;
        continue;
      }
      if (_skipFirstPrompt.hasMatch(result)) continue;
      if (result.length > 200) {
        return '${result.substring(0, 200).trimRight()}\u2026';
      }
      return result;
    }
  }
  return commandFallback;
}
