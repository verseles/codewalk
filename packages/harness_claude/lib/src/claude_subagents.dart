import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

import 'claude_json.dart';
import 'claude_paths.dart';
import 'claude_scripts.dart';
import 'claude_shell.dart';

/// Prints one tab-separated line per sub-agent transcript: its id, the
/// conversation it belongs to, the sub-agent that started it (when another one
/// did), its size and mtime, its description file and what its transcript
/// first tells of the project and the time, encoded.
///
/// Arguments: config root (absolute), a conversation id or nothing, and a
/// sub-agent id or nothing; one of the two.
const claudeSubagentsScript = r'''set -u
root=${1-}
session=${2-}
agent=${3-}
case "$root" in
  /*) ;;
  *) exit 64 ;;
esac
case "$session$agent" in
  ''|*[!A-Za-z0-9_-]*) exit 64 ;;
esac
root=${root%/}
export LC_ALL=C
encode() {
  base64 | tr -d '\n'
}
one() {
  file=$1
  [ -f "$file" ] && [ ! -L "$file" ] || return 0
  name=${file##*/agent-}
  name=${name%.jsonl}
  # Below it only two folders deep, none of them named the same.
  base=${file%/subagents/*}
  size=$(wc -c < "$file" | tr -d ' ')
  mtime=$(stat -c %Y "$file" 2>/dev/null || stat -f %m "$file" 2>/dev/null) || mtime=0
  about=${file%.jsonl}.meta.json
  told=
  by=
  if [ -f "$about" ] && [ ! -L "$about" ] && [ "$(wc -c < "$about" | tr -d ' ')" -le 65536 ]; then
    told=$(encode < "$about")
    depth=$(sed -n 's/.*"spawnDepth": *\([0-9]*\).*/\1/p' "$about" | head -n 1)
    tool=$(sed -n 's/.*"toolUseId": *"\([A-Za-z0-9_-]*\)".*/\1/p' "$about" | head -n 1)
    if [ "${depth:-1}" -gt 1 ] && [ -n "$tool" ]; then
      for other in "$base"/subagents/agent-*.jsonl "$base"/subagents/*/agent-*.jsonl "$base"/subagents/*/*/agent-*.jsonl; do
        [ "$other" != "$file" ] && [ -f "$other" ] && [ ! -L "$other" ] || continue
        if grep -q "\"id\": *\"$tool\"" "$other"; then
          by=${other##*/agent-}
          by=${by%.jsonl}
          break
        fi
      done
    fi
  fi
  start=$(head -c 65536 "$file" | grep -oE '"(timestamp|cwd)": *"[^"]*"' | head -n 4 | encode)
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$name" "${base##*/}" "$by" "$size" "$mtime" "$told" "$start"
}
if [ -n "$agent" ]; then
  for file in "$root"/projects/*/*/subagents/"agent-$agent.jsonl" \
    "$root"/projects/*/*/subagents/*/"agent-$agent.jsonl" \
    "$root"/projects/*/*/subagents/*/*/"agent-$agent.jsonl"; do
    one "$file"
  done
else
  for file in "$root"/projects/*/"$session"/subagents/agent-*.jsonl \
    "$root"/projects/*/"$session"/subagents/*/agent-*.jsonl \
    "$root"/projects/*/"$session"/subagents/*/*/agent-*.jsonl; do
    one "$file"
  done
fi
''';

/// A sub-agent of a conversation, as its own files on the server tell it.
final class ClaudeSubagent {
  const ClaudeSubagent({
    required this.id,
    required this.session,
    required this.size,
    required this.modifiedAt,
    this.startedBy,
    this.title,
    this.kind,
    this.directory,
    this.createdAt,
    this.finished,
  });

  final String id;

  /// The conversation it belongs to, whatever its depth.
  final String session;

  /// The sub-agent that started it, when the conversation itself did not.
  final String? startedBy;
  final int size;
  final DateTime modifiedAt;
  final String? title;
  final String? kind;
  final String? directory;
  final DateTime? createdAt;

  /// True once its work ended; Claude Code says nothing before that.
  final bool? finished;

  /// Its id is not a conversation's, so nothing is ever sent to it.
  SessionSummary summary(
    HarnessRef harness, {
    required String version,
    required DateTime readAt,
  }) => SessionSummary(
    info: SessionInfo(
      ref: SessionRef(harness.host, harness.harness, id),
      title: title ?? kind ?? id,
      ownership: OwnershipInfo.known(
        OwnershipKind.savedHistory,
        proof: OwnershipProof(
          source: 'claude.subagent/$version',
          observedAt: readAt,
        ),
      ),
      project: directory == null ? null : ProjectRef(harness.host, directory!),
      lineage: SessionLineage(
        parent: SessionRef(harness.host, harness.harness, startedBy ?? session),
      ),
    ),
    createdAt: createdAt,
    updatedAt: modifiedAt,
  );
}

/// Reads the sub-agents Claude Code files beside a conversation's transcript.
final class ClaudeSubagents {
  const ClaudeSubagents({required this.shell, required this.configRoot});

  final ClaudeShell shell;
  final String configRoot;

  /// Those of the conversation [session], at any depth, the oldest first.
  Future<List<ClaudeSubagent>> of(String session) =>
      isClaudeUuid(session) ? _read([session]) : Future.value(const []);

  Future<ClaudeSubagent?> read(String id) async {
    if (!isClaudeSubagentId(id)) return null;
    return (await _read(['', id])).firstOrNull;
  }

  Future<List<ClaudeSubagent>> _read(List<String> which) async {
    final result = await shell.run(claudeSubagentsScript, [
      configRoot,
      ...which,
    ]);
    if (result.exitCode != 0) {
      throw FormatException('subagents ${result.stderrText.trim()}');
    }
    final found = [
      for (final line in const LineSplitter().convert(result.stdoutText))
        ?_parse(line.split('\t')),
    ];
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    return found..sort((a, b) {
      final order = (a.createdAt ?? epoch).compareTo(b.createdAt ?? epoch);
      return order != 0 ? order : a.id.compareTo(b.id);
    });
  }

  static ClaudeSubagent? _parse(List<String> cells) {
    if (cells.length != 7) return null;
    final [id, session, by, size, mtime, told, start] = cells;
    final bytes = int.tryParse(size);
    final seconds = int.tryParse(mtime);
    if (!isClaudeSubagentId(id) ||
        !isClaudeUuid(session) ||
        (by.isNotEmpty && !isClaudeSubagentId(by)) ||
        bytes == null ||
        seconds == null) {
      return null;
    }
    String text(String encoded) {
      try {
        return utf8.decode(base64.decode(encoded), allowMalformed: true);
      } on FormatException {
        return '';
      }
    }

    ClaudeJson about;
    try {
      about = object(jsonDecode(text(told)));
    } on FormatException {
      about = const {};
    }
    final first = <String, String>{};
    for (final field in const LineSplitter().convert(text(start))) {
      try {
        final pair = object(jsonDecode('{$field}'));
        for (final MapEntry(:key, :value) in pair.entries) {
          if (value is String) first.putIfAbsent(key, () => value);
        }
      } on FormatException {
        continue;
      }
    }
    final title = nonempty(about['description']);
    final kind = nonempty(about['agentType']);
    final directory = first['cwd'];
    return ClaudeSubagent(
      id: id,
      session: session,
      startedBy: by.isEmpty ? null : by,
      size: bytes,
      modifiedAt: DateTime.fromMillisecondsSinceEpoch(
        seconds * 1000,
        isUtc: true,
      ),
      title: title == null ? null : safeText(title, 200),
      kind: kind == null ? null : safeText(kind, 200),
      directory: directory != null && claudeIsAbsolute(directory)
          ? claudeShownPath(directory)
          : null,
      createdAt: DateTime.tryParse(first['timestamp'] ?? '')?.toUtc(),
      finished: about['stoppedByUser'] == true
          ? true
          : switch (about['finished']) {
              final bool finished => finished,
              _ => null,
            },
    );
  }
}

final _subagentId = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

/// Whether [id] names a sub-agent's transcript and not a conversation.
bool isClaudeSubagentId(String id) =>
    _subagentId.hasMatch(id) && !isClaudeUuid(id);
