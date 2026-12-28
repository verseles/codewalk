import 'package:codewalk_core/codewalk_core.dart';

import 'claude_runs.dart';

/// Tells what each live run of CodeWalk does now, from the end of its logs
/// (#729): nothing is sent to Claude Code, and no text of a conversation
/// leaves the server.
///
/// Arguments: how much of the end of each log tells whether it works, in bytes.
/// Requests, their answers and turn ends are looked for in the whole log, since
/// one line alone may be longer than that. For each run it prints
/// `run <session> <run> <time its output last grew>`, then
/// `end <uuid> <outcome>` of its last finished turn, `work` when a
/// turn is under way and `ask <request> <tool or subtype>` of each request that
/// waits.
const claudeRunWorkScript = r'''set -u
bytes=${1:-}
case "$bytes" in ''|*[!0-9]*) exit 64 ;; esac
root="${CODEWALK_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}}/codewalk/claude"
meta_get() {
  sed -n "s/^$2=//p" "$1" 2>/dev/null | head -n 1 | tr -d '\r'
}
if [ -r /proc/sys/kernel/random/boot_id ]; then
  current=$(tr -cd 'A-Za-z0-9_.:-' < /proc/sys/kernel/random/boot_id)
else
  current=$(sysctl -n kern.boottime 2>/dev/null | tr -cd 'A-Za-z0-9_.:,={}-')
fi
for meta in "$root"/*/*/meta; do
  [ -f "$meta" ] || continue
  dir=${meta%/meta}
  run=${dir##*/}
  session=${dir%/*}
  session=${session##*/}
  case "$session$run" in *[!0-9a-fA-F-]*) continue ;; esac
  pid=$(meta_get "$meta" pid)
  case "$pid" in ''|*[!0-9]*) continue ;; esac
  [ "$(meta_get "$meta" boot)" = "$current" ] || continue
  kill -0 "$pid" 2>/dev/null || continue
  [ -f "$dir/out.jsonl" ] || continue
  grew=$(stat -c %Y "$dir/out.jsonl" 2>/dev/null || stat -f %m "$dir/out.jsonl" 2>/dev/null) || continue
  printf 'run %s %s %s\n' "$session" "$run" "$grew"
  # The answers to CodeWalk itself, one at each opening, tell nothing here.
  talk() { grep -av '^{"type":"control_response"' "$dir/out.jsonl" 2>/dev/null; }
  size=$(talk | wc -c | tr -d ' ')
  {
    grep -aF '"control_response"' "$dir/in.jsonl" 2>/dev/null
    printf '\n@log\n'
    grep -aE '^\{"type":"control_(cancel_)?request"|"type":"result"' "$dir/out.jsonl" 2>/dev/null
    printf '\n@tail\n'
    talk | tail -c "$bytes"
    printf '\n'
  } | LC_ALL=C awk -v cut="$((size > bytes))" '
    function field(name,   m) {
      if (!match($0, "\"" name "\":\"[A-Za-z0-9._:-]+\"")) return ""
      m = substr($0, RSTART, RLENGTH)
      sub("^\"" name "\":\"", "", m)
      sub("\"$", "", m)
      return m
    }
    function starts(kind) { return index($0, "{\"type\":\"" kind "\"") == 1 }
    function ends() {
      return starts("result") || (index($0, "{\"type\":") != 1 && index($0, "{") == 1 && index($0, "\"type\":\"result\""))
    }
    function waiting(   id) { for (id in queued) return 1; return 0 }
    BEGIN { busy = cut }
    $0 == "@log" || $0 == "@tail" { part = $0; next }
    part == "" { answered[field("request_id")] = 1; next }
    part == "@log" && starts("control_request") {
      id = field("request_id")
      kind = field("subtype")
      if (kind == "can_use_tool") kind = field("tool_name")
      else if (kind != "elicitation") next
      if (id != "" && !(id in answered)) asks[id] = (kind == "" ? "tool" : kind)
      child[id] = index($0, "\"agent_id\":\"")
      next
    }
    part == "@log" && starts("control_cancel_request") { delete asks[field("request_id")]; next }
    part == "@log" && ends() {
      rest = $0
      id = ""
      while (match(rest, /"uuid":"[0-9a-fA-F-]+"/)) {
        id = substr(rest, RSTART + 8, RLENGTH - 9)
        rest = substr(rest, RSTART + RLENGTH)
      }
      reason = field("terminal_reason")
      kind = field("subtype")
      # The outcome as ClaudeEvents tells it for an open conversation.
      stopped = (index(reason, "aborted") == 1)
      if (kind == "error_during_execution" && (reason == "" || stopped)) how = "interrupted"
      else if (stopped) how = "interrupted"
      else if (kind == "success" && !index($0, "\"is_error\":true")) how = "succeeded"
      else how = "failed"
      # A turn that ended waits for nothing; a sub-agent in the background may,
      # unless it was stopped too.
      for (ask in asks) if (stopped || !child[ask]) delete asks[ask]
      if (id != "") last = id " " how
      next
    }
    part != "@tail" { next }
    ends() { busy = waiting(); next }
    starts("command_lifecycle") {
      id = field("command_uuid")
      state = field("state")
      if (state == "queued") queued[id] = 1
      else delete queued[id]
      busy = (state == "started" || waiting())
      next
    }
    starts("user") || starts("assistant") || starts("stream_event") { busy = 1 }
    END {
      if (last != "") print "end " last
      if (busy) print "work"
      for (id in asks) print "ask " id " " asks[id]
    }
  '
done
''';

/// How a turn of a run ended.
typedef ClaudeRunEnd = ({String id, SessionOutcome outcome});

/// What one live run does now, as its logs tell.
final class ClaudeRunWork {
  const ClaudeRunWork({
    required this.sessionId,
    required this.runId,
    required this.grewAt,
    required this.busy,
    this.asks = const {},
    this.end,
  });

  final String sessionId;
  final String runId;

  /// When its output last grew, by the server's clock.
  final DateTime grewAt;

  /// Whether a turn is under way, one that waits for the user included.
  final bool busy;

  /// The requests that wait for the user, by their id.
  final Map<String, InteractionKind> asks;

  /// The last turn that ended.
  final ClaudeRunEnd? end;
}

List<ClaudeRunWork> parseClaudeRunWork(String text) {
  final runs = <ClaudeRunWork>[];
  List<String>? head;
  var busy = false;
  ClaudeRunEnd? end;
  final asks = <String, InteractionKind>{};
  void close() {
    final at = head == null ? null : int.tryParse(head[3]);
    if (at != null) {
      runs.add(
        ClaudeRunWork(
          sessionId: head![1],
          runId: head[2],
          grewAt: DateTime.fromMillisecondsSinceEpoch(at * 1000, isUtc: true),
          busy: busy || asks.isNotEmpty,
          asks: Map.of(asks),
          end: end,
        ),
      );
    }
    busy = false;
    end = null;
    asks.clear();
  }

  for (final line in text.split('\n')) {
    final words = line.split(' ');
    switch (words) {
      case ['run', _, _, _]:
        close();
        head = words;
      case ['work']:
        busy = true;
      case ['ask', final id, final tool]:
        asks[id] = switch (tool) {
          'AskUserQuestion' => InteractionKind.question,
          'ExitPlanMode' => InteractionKind.planApproval,
          'elicitation' => InteractionKind.form,
          _ => InteractionKind.permission,
        };
      case ['end', final id, final how]:
        end = (
          id: id,
          outcome: switch (how) {
            'interrupted' => SessionOutcome.interrupted,
            'failed' => SessionOutcome.failed,
            _ => SessionOutcome.succeeded,
          },
        );
    }
  }
  close();
  return runs;
}

/// What the live runs do now. Throws when the server does not tell.
Future<List<ClaudeRunWork>> readClaudeRunWork(
  ClaudeRuns runs, {
  int tailBytes = 256 * 1024,
}) async {
  final result = await runs.shell.run(claudeRunWorkScript, [
    '$tailBytes',
  ], timeout: const Duration(seconds: 20));
  if (result.exitCode != 0) {
    throw ClaudeRunException(
      'the runs could not be read',
      exitCode: result.exitCode,
    );
  }
  return parseClaudeRunWork(result.stdoutText);
}
