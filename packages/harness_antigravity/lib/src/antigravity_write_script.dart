import 'dart:convert';

import 'antigravity_acp.dart';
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
    [session, run, '${bytes.length}'],
    stdin: bytes,
    timeout: const Duration(seconds: 65),
  );
}

/// Arguments: session, run, byte count. Stdin: one JSON object without LF.
/// Exit 2 for invalid input, 3 for a duplicate answer, 4 for a dead run,
/// 6 for lock timeout. A detached writer completes even if SSH disconnects.
const antigravityWriteScript = 'kind=call\n$_write';

/// Same arguments as [antigravityWriteScript]; id comes from the response.
const antigravityAnswerScript = 'kind=reply\n$_write';

const _write =
    antigravityShState +
    antigravityShJson +
    r'''
[ "$#" = 3 ] || exit 64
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
    r'''
writer=$(cat <<'AGY_WRITE'
''' +
    antigravityShState +
    antigravityShLiveness +
    antigravityShLock +
    r'''
run_dir "$1" "$2"
stage=$3
finish() {
  code=$?
  if [ "${writing:-0}" = 1 ] && alive; then kill -TERM "$pid" || :; fi
  if [ -n "${owner:-}" ]; then unlock; fi
  printf '%s\n' "$code" > "$stage/status"
}
trap finish EXIT
trap 'exit 143' TERM
trap 'exit 129' HUP
trap 'exit 130' INT
acquire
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
cat "$stage/line" >> "$rd/in.jsonl"
timeout -k 1 30 sh -c 'cat "$1" > "$2"' sh "$stage/line" "$rd/in" || exit 4
rm "$rd/.writing"
writing=0
AGY_WRITE
)
writer_only=true
detach sh -c "$writer" sh "$1" "$2" "$stage"
trap - EXIT
i=0
while [ ! -s "$stage/status" ]; do
  [ "$i" -lt 1100 ] || exit 1
  sleep 0.05
  i=$((i+1))
done
code=$(cat "$stage/status")
rm -rf "$stage"
exit "$code"
''';
