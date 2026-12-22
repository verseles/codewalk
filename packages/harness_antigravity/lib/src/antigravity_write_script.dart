import 'dart:convert';

import 'antigravity_acp.dart';
import 'antigravity_current_script.dart';
import 'antigravity_scripts.dart';
import 'antigravity_shell.dart';

/// Deliver a single message. Responses always use the answer CAS, keyed by
/// the JSON representation of the id (so `"1"` and `1` remain distinct).
Future<AntigravityShellResult> antigravityWrite(
  AntigravityShell shell,
  String session,
  String run,
  AcpMessage message,
) {
  final bytes = utf8.encode(message.encode());
  if (!isAntigravityId(session) ||
      !isAntigravityId(run) ||
      bytes.length > antigravityMaxLineBytes) {
    throw ArgumentError('Invalid run, session or ACP line length');
  }
  return shell.run(
    message is AcpResponse ? antigravityAnswerScript : antigravityWriteScript,
    [
      session,
      run,
      '${bytes.length}',
      ...switch (message) {
        AcpNotification(method: AcpMethod.cancel) => ['urgent'],
        AcpRequest(method: AcpMethod.prompt || AcpMethod.setConfigOption) => [
          'current',
        ],
        _ => const [],
      },
    ],
    stdin: bytes,
    timeout: const Duration(seconds: 65),
  );
}

/// Arguments: session, run, byte count and optionally `urgent`, to make an
/// exchange in progress give way, or `current`, to write only to a run that
/// knows the whole conversation and answered every selection change. Stdin:
/// one JSON object without LF. Exit 2 for invalid input, 3 for a duplicate
/// answer, 4 for a dead run, 6 for lock timeout, 10 when another program
/// continued the conversation of this idle run, 11 when it owes the reply to a
/// selection change; each means that nothing was written. A detached writer
/// completes even if SSH disconnects.
const antigravityWriteScript = 'kind=call\n$_write';

/// Same arguments as [antigravityWriteScript]; id comes from the response.
const antigravityAnswerScript = 'kind=reply\n$_write';

const _write =
    antigravityShState +
    antigravityShJson +
    r'''
case "$#:${4:-}" in 3:|4:urgent|4:current) ;; *) exit 64 ;; esac
run_dir "$1" "$2"
case "$3" in ''|*[!0-9]*) exit 64 ;; esac
[ -d "$rd" ] || exit 4
[ "$3" -le 16777216 ] || exit 2
stage=$(mktemp -d "$rd/.write.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
part="$stage/line"
head -c 16777217 > "$part"
[ "$(wc -c < "$part")" = "$3" ] && [ "$(wc -l < "$part")" = 0 ] || exit 2
printf '\n' >> "$part"
tag=$(inspect < "$part") || exit 2
case "$kind:$tag" in
  call:call:*) ;;
  reply:reply:*:*)
    id=${tag#reply:}; id=${id#*:}
    case "$id" in '"'*'"'|[0-9]*|-[0-9]*) ;; *) exit 2 ;; esac
    printf '%s\n' "$id" > "$stage/id" ;;
  *) exit 2 ;;
esac
''' +
    antigravityShDetach +
    _collect +
    r'''
writer=$(cat <<'AGY_WRITE'
''' +
    antigravityShState +
    antigravityShLiveness +
    antigravityShLock +
    antigravityShJson +
    antigravityShCurrent +
    _deliver +
    r'''
[ "$4" != urgent ] || urgent=true
acquire
[ "$4" != current ] || admit
deliver "$stage/line"
AGY_WRITE
)
writer_only=true
detach sh -c "$writer" sh "$1" "$2" "$stage" "${4:-}"
trap - EXIT
collect 55
exit "$code"
''';

// Waits for the detached writer. One that outlives the limit removes its own
// stage; either side may be the last to look.
const _collect = r'''
collect() {
  end=$(($(date +%s)+$1))
  while [ ! -s "$stage/status" ]; do
    if [ -f "$stage/exchange" ] && ! running "$stage/exchange" && [ ! -s "$stage/status" ]; then
      rm -rf "$stage"
      exit 1
    fi
    if [ "$(date +%s)" -ge "$end" ]; then
      : > "$stage/abandoned"
      [ ! -s "$stage/status" ] || rm -rf "$stage"
      exit 1
    fi
    sleep 0.05
  done
  code=$(cat "$stage/status")
  rm -rf "$stage"
}
''';

// Runs detached, so a record is never cut when SSH disconnects. Call deliver
// only while holding the writer lock.
const _deliver = r'''
run_dir "$1" "$2"
stage=$3
finish() {
  code=$?
  if [ "${writing:-0}" = 1 ] && alive; then kill -TERM "$pid" || :; fi
  if [ -n "${owner:-}" ]; then unlock; fi
  # These mean that nothing was written, so not after an earlier call.
  case "${n:-1}:$code" in 1:*) ;; *:4|*:6|*:8) code=1 ;; esac
  printf '%s\n' "$code" > "$stage/status"
  if [ -e "$stage/abandoned" ]; then rm -rf "$stage"; fi
}
trap finish EXIT
trap 'exit 143' TERM
trap 'exit 129' HUP
trap 'exit 130' INT
deliver() {
  alive && [ -p "$rd/in" ] && [ ! -L "$rd/in" ] || exit 4
  [ -f "$sd/owned" ] && [ ! -L "$sd/owned" ] || exit 8
  # A killed copier may have left half a record in the FIFO. Fail closed.
  [ ! -e "$rd/.writing" ] || exit 4
  if [ -f "$stage/id" ]; then
    if grep -Fx -f "$stage/id" "$rd/answers.log" >/dev/null; then exit 3
    else [ "$?" = 1 ] || exit 1; fi
  fi
  : > "$rd/.writing"
  writing=1
  if [ -f "$stage/id" ]; then cat "$stage/id" >> "$rd/answers.log"; fi
  # The boundary places steering and answers between the correct output lines.
  wc -c < "$rd/out.jsonl" >> "$rd/offsets"
  cat "$1" >> "$rd/in.jsonl"
  # The run may have read it, also if it ended meanwhile.
  timeout -k 1 30 sh -c 'cat "$1" > "$2"' sh "$1" "$rd/in" || exit 1
  rm "$rd/.writing"
  writing=0
}
''';

/// Delivers control calls in order, each after the reply to the one before,
/// and reads the journal, all in one trip. The session lock is held from the
/// first call to the last reply, so nobody writes in between and a journal
/// read finds the whole exchange, also after SSH disconnected.
///
/// Arguments: session, run, byte count, feature the first reply must report
/// (or empty), seconds to wait per reply, the three journal offsets, and the
/// seconds to wait for it all. Stdin: LF-terminated calls. Prints what
/// [antigravityJournalScript] does; a call missing its reply there was not
/// sent after an earlier failure, got no answer in time, or gave way to a
/// waiting writer. Exits 9, after the journal, when an interactive CLI holds
/// the session: it is checked before every call. Without a feature to report,
/// the run is not new, and 10 and 11 refuse the calls as for
/// [antigravityWriteScript]. 2, 4, 6, 8, 10, 11 and 64 mean that no call was
/// written; anything else that a call may have been.
const antigravityExchangeScript =
    antigravityShState +
    antigravityShLiveness +
    antigravityShLock +
    antigravityShJson +
    r'''
[ "$#" = 9 ] || exit 64
run_dir "$1" "$2"
case "$3" in ''|*[!0-9]*) exit 64 ;; esac
case "$4" in ''|resume) ;; *) exit 64 ;; esac
case "$5" in ''|0*|*[!0-9]*) exit 64 ;; esac
case "$9" in ''|0*|*[!0-9]*) exit 64 ;; esac
[ -d "$rd" ] || exit 4
[ "$3" -le 16777216 ] || exit 2
stage=$(mktemp -d "$rd/.write.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
# From here a journal read waits for this exchange, before it has the lock.
printf '%s\n' "$boot $$ $(ticks "$$")" > "$stage/exchange"
head -c 16777217 > "$stage/calls"
[ "$(wc -c < "$stage/calls")" = "$3" ] || exit 2
[ "$(tail -c 1 "$stage/calls" | wc -l)" = 1 ] || exit 2
n=0
while IFS= read -r line; do
  n=$((n+1))
  printf '%s\n' "$line" > "$stage/$n"
  tag=$(inspect < "$stage/$n") || exit 2
  case "$tag" in 'call:"cw.'*'"') ;; *) exit 2 ;; esac
  printf '%s\n' "${tag#call:}" > "$stage/$n.id"
done < "$stage/calls"
''' +
    antigravityShDetach +
    _collect +
    r'''
writer=$(cat <<'AGY_WRITE'
''' +
    antigravityShState +
    antigravityShPresence +
    antigravityShLiveness +
    antigravityShLock +
    antigravityShJson +
    antigravityShCurrent +
    _deliver +
    r'''
printf '%s\n' "$boot $$ $(ticks "$$")" > "$stage/exchange.tmp"
mv "$stage/exchange.tmp" "$stage/exchange"
# Looks for the reply in the complete lines after $from, and moves past them.
answer() {
  size=$(wc -c < "$rd/out.jsonl")
  [ "$size" -gt "${seen:-$from}" ] || return 0
  seen=$size
  tail -c "+$((from+1))" "$rd/out.jsonl" | head -c "$((size-from))" > "$stage/new"
  if [ "$(tail -c 1 "$stage/new" | wc -l)" = 0 ]; then
    LC_ALL=C sed '$d' "$stage/new" > "$stage/whole"
    mv "$stage/whole" "$stage/new"
  fi
  from=$((from+$(wc -c < "$stage/new")))
  reply=$(reply_to "$id" < "$stage/new") || :
}
feature=$4
n=1
acquire
while [ -f "$stage/$n" ]; do
  if wanted; then
    if [ "$n" = 1 ]; then exit 6; fi
    break
  fi
  id=$(cat "$stage/$n.id")
  if presence_held "$session"; then exit 9; fi
  if [ "$n" = 1 ] && [ -z "$feature" ]; then admit; fi
  from=$(wc -c < "$rd/out.jsonl")
  seen=
  reply=
  deliver "$stage/$n"
  end=$(($(date +%s)+$5))
  while :; do
    # Look once more after the agent ended or the time ran out.
    last=false
    if [ "$(date +%s)" -ge "$end" ] || ! alive || wanted; then last=true; fi
    answer
    if [ -n "$reply" ] || [ "$last" = true ]; then break; fi
    sleep 0.05
  done
  case "$reply" in ''|"reply:error:"*) break ;; esac
  if [ -n "$feature" ] && [ "$reply" != "reply:1:$id" ]; then break; fi
  feature=
  n=$((n+1))
done
AGY_WRITE
)
writer_only=true
detach sh -c "$writer" sh "$1" "$2" "$stage" "$4" "$5"
trap - EXIT
collect "$9"
case "$code" in 0|9) ;; *) exit "$code" ;; esac
set -- "$1" "$2" "$6" "$7" "$8"
# The calls are out: a failed read must not pass for a refused write.
set +e
(
set -e
''' +
    antigravityShJournal +
    r'''
)
[ "$?" = 0 ] || exit 1
exit "$code"
''';
