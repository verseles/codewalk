import 'dart:convert';

import 'omp_scripts.dart';

/// Scans saved session files without starting `omp` or mutating any file.
/// Optional single argument filters strictly by `cwd`.
///
/// Emits NUL-separated records of 7 fields:
/// `id`, `cwd`, `parentSession`, `mtimeSeconds`, `bytes`, `title`, `firstUser`.
const ompListScript =
    ompShState +
    ompShFind +
    r'''
[ "$#" = 0 ] || exit 64
while IFS= read -r root_dir; do
  case "$root_dir" in /*) ;; *) continue ;; esac
  [ -d "$root_dir" ] || continue
  for f in "$root_dir"/*/*.jsonl; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    case "$f" in *_*.jsonl) ;; *) continue ;; esac
    mtime=$(stat -c %Y "$f" 2>/dev/null || printf 0)
    size=$(wc -c < "$f" 2>/dev/null || printf 0)
    late_title=$(grep -E '^[[:space:]]*\{[[:space:]]*"type"[[:space:]]*:[[:space:]]*"title(_change)?"' "$f" 2>/dev/null | tail -n 1 || :)
    LATE_TITLE="$late_title" LC_ALL=C awk -v mtime="$mtime" -v size="$size" '
      function jstr(line, key,   pat,rest,i,ch,esc) {
        pat = "\"" key "\"[[:space:]]*:[[:space:]]*\""
        if (!match(line, pat)) return ""
        rest = substr(line, RSTART + RLENGTH)
        esc = 0
        for (i = 1; i <= length(rest); i++) {
          ch = substr(rest, i, 1)
          if (esc) { esc = 0; continue }
          if (ch == "\\") { esc = 1; continue }
          if (ch == "\"") return substr(rest, 1, i - 1)
        }
        return ""
      }
      BEGIN { id = ""; cwd = ""; parent = ""; title = ""; first = ""; seen_msg = 0 }
      NR <= 120 {
        if ($0 ~ /^[[:space:]]*\{[[:space:]]*"type"[[:space:]]*:[[:space:]]*"session"/) {
          if (id == "") id = jstr($0, "id")
          if (cwd == "") cwd = jstr($0, "cwd")
          if (parent == "") parent = jstr($0, "parentSession")
        } else if (!seen_msg && $0 ~ /"type"[[:space:]]*:[[:space:]]*"message"/ && $0 ~ /"role"[[:space:]]*:[[:space:]]*"user"/) {
          txt = jstr($0, "text")
          if (txt != "") {
            if (length(txt) <= 16384) first = txt
            seen_msg = 1
          }
        }
      }
      NR > 120 { exit }
      END {
        if (id == "" || cwd == "") exit 0
        if (substr(parent, 1, 1) == "/") exit 0
        if (ENVIRON["LATE_TITLE"] != "") {
          t = jstr(ENVIRON["LATE_TITLE"], "title")
          if (t != "") title = t
        }
        printf "%s%c%s%c%s%c%s%c%s%c%s%c%s%c", id, 0, cwd, 0, parent, 0, mtime, 0, size, 0, title, 0, first, 0
      }
    ' "$f"
  done
done <<END
$(session_roots)
END
''';

/// One session discovered from disk without starting `omp`.
final class OmpListedSession {
  const OmpListedSession({
    required this.id,
    required this.directory,
    required this.parentSession,
    required this.updatedAt,
    required this.bytes,
    this.title,
    this.firstUser,
  });

  final String id;
  final String directory;
  final String? parentSession;
  final DateTime updatedAt;
  final int bytes;
  final String? title;
  final String? firstUser;

  String? get displayTitle => (title != null && title!.trim().isNotEmpty)
      ? title!.trim()
      : (firstUser != null && firstUser!.trim().isNotEmpty)
      ? firstUser!.trim()
      : null;
}

/// Parses [ompListScript] output, deduplicated by session id (newest wins) and
/// sorted newest first.
List<OmpListedSession> parseOmpSessionList(String output) {
  String unescape(String raw) {
    if (raw.isEmpty) return raw;
    try {
      final decoded = jsonDecode('"$raw"');
      return decoded is String ? decoded : raw;
    } on FormatException {
      return raw;
    }
  }

  final parts = output.split('\x00');
  final byId = <String, OmpListedSession>{};
  for (var i = 0; i + 6 < parts.length; i += 7) {
    final id = unescape(parts[i]);
    final cwd = unescape(parts[i + 1]);
    if (id.isEmpty || cwd.isEmpty) continue;
    final parent = parts[i + 2].isEmpty ? null : unescape(parts[i + 2]);
    final mtime = int.tryParse(parts[i + 3]) ?? 0;
    final bytes = int.tryParse(parts[i + 4]) ?? 0;
    final title = parts[i + 5].isEmpty ? null : unescape(parts[i + 5]);
    final first = parts[i + 6].isEmpty ? null : unescape(parts[i + 6]);
    final item = OmpListedSession(
      id: id,
      directory: cwd,
      parentSession: parent,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(mtime * 1000, isUtc: true),
      bytes: bytes,
      title: title,
      firstUser: first,
    );
    final prev = byId[id];
    if (prev == null || item.updatedAt.isAfter(prev.updatedAt)) {
      byId[id] = item;
    }
  }
  final list = byId.values.toList()
    ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  return List.unmodifiable(list);
}
