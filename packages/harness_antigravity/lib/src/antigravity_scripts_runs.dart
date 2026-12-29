import 'package:codewalk_ssh/detached.dart';

import 'antigravity_current_script.dart';
import 'antigravity_scripts.dart';

const antigravityShState = 'harness=antigravity\n$runShState';

const antigravityShLiveness = runShLiveness;
const antigravityShLock = runShLock;

/// The variables of an `agy` run that must reach a systemd unit.
const antigravityShDetach =
    r'''
forwards() {
  case "$1" in
    SSH_CONNECTION|HTTP_PROXY|HTTPS_PROXY|NO_PROXY|ALL_PROXY|http_proxy|https_proxy|no_proxy|all_proxy|GEMINI_*|GOOGLE_*|AGY_*) ;;
    *) return 1 ;;
  esac
}
''' +
    runShDetach;

const antigravityShPresence = r'''
# The interactive CLI holds an advisory flock on presence/<session>.lock
# while a conversation is open; agy acp does not create or lock it.
presence_held() {
  session_dir "$1"
  command -v flock >/dev/null || return 0
  case "${HOME:-}" in /*) ;; *) return 0 ;; esac
  for d in "$HOME/.gemini" "$HOME/.gemini/antigravity-cli" "$HOME/.gemini/antigravity-cli/presence"; do
    [ ! -L "$d" ] || return 0
    [ ! -e "$d" ] || { [ -d "$d" ] && [ -x "$d" ]; } || return 0
  done
  plock="$HOME/.gemini/antigravity-cli/presence/$session.lock"
  [ ! -L "$plock" ] || return 0
  [ -e "$plock" ] || return 1
  [ -f "$plock" ] || return 0
  ! flock -s -n "$plock" true
}
''';

/// Arguments: session ids. Prints each id whose CLI presence lock is held
/// by another process, or whose presence path cannot be verified safely.
const antigravityHeldScript =
    antigravityShState +
    antigravityShPresence +
    r'''
for s do
  session_dir "$s"
  if presence_held "$session"; then printf '%s\n' "$session"; fi
done
''';

/// Mark a session returned by session/new, session/fork, or a closed external
/// session adopted for writing. Exit 9 if an interactive CLI holds it open.
const antigravityOwnScript =
    antigravityShState +
    antigravityShPresence +
    r'''
[ "$#" = 1 ] || [ "$#" = 2 ] || exit 64
session_dir "$1"
if presence_held "$session"; then exit 9; fi
mkdir -p "$sd"
[ ! -L "$sd/owned" ] || exit 64
if [ "$#" = 2 ]; then
  case "$2" in /*) ;; *) exit 64 ;; esac
  tmp=$(mktemp "$sd/.cwd.XXXXXXXX")
  printf %s "$2" > "$tmp"
  mv -T "$tmp" "$sd/cwd"
fi
: > "$sd/owned"
''';

/// NUL-separated pairs preserve spaces and newlines in project paths.
const antigravityDirectoriesScript =
    antigravityShState +
    r'''
for file in "$root"/*/owned; do
  [ -f "$file" ] && [ ! -L "$file" ] || continue
  parent=${file%/owned}
  session_dir "${parent##*/}"
  [ -f "$sd/cwd" ] && [ ! -L "$sd/cwd" ] || continue
  printf '%s\0' "$session"
  cat "$sd/cwd"
  printf '\0'
done
''';

/// Read a consistent input suffix and the output that was already visible
/// before releasing the writer lock. The output may end in a partial line.
const antigravityJournalScript =
    antigravityShState +
    antigravityShLiveness +
    antigravityShLock +
    antigravityShJournal;

const antigravityShJournal = runShJournal;

/// Atomically replace the remembered selection of an owned session. The third
/// argument is `confirmed` for what its run already reported; `asked` exits 9
/// while an interactive CLI holds the session.
///
/// What a run reported comes with the run and the size of its input when that
/// was read. It exits 12, saving nothing, when the run was asked for another
/// change since, or ended and something newer is saved, and 6 when the lock
/// stays taken for 5 seconds.
const antigravitySelectionScript =
    antigravityShState +
    antigravityShPresence +
    antigravityShLiveness +
    antigravityShLock +
    r'''
case "$#:${3:-}" in 3:asked|5:asked|5:confirmed) ;; *) exit 64 ;; esac
[ "${#2}" -le 16384 ] || exit 64
session_dir "$1"
[ -f "$sd/owned" ] && [ ! -L "$sd/owned" ] || exit 8
if [ "$3" = asked ] && presence_held "$session"; then exit 9; fi
tmp=
owner=
trap '[ -z "$tmp" ] || rm -f "$tmp"; [ -z "$owner" ] || unlock' EXIT
if [ "$#" = 5 ]; then
  run_dir "$1" "$4"
  case "$5" in ''|*[!0-9]*) exit 64 ;; esac
  [ -f "$rd/in.jsonl" ] || exit 12
  quiet=true
  deadline=$(($(date +%s)+5))
  acquire
  if tail -c "+$(($5+1))" "$rd/in.jsonl" |
    LC_ALL=C grep -aq '^{"jsonrpc":"2.0","id":"[^"]*","method":"session/set_config_option"'; then
    exit 12
  fi
  # Equal times, as of a file system without fractions, count as newer.
  if ! alive && [ -e "$sd/selection" ] && ! [ "$rd/in.jsonl" -nt "$sd/selection" ]; then
    exit 12
  fi
fi
tmp=$(mktemp "$sd/.selection.XXXXXXXX")
printf '%s\n' "$2" > "$tmp"
mv -f "$tmp" "$sd/selection"
''';

/// Arguments: zero or more session ids. Without ids, list all owned sessions.
const antigravityOwnedScript =
    antigravityShState +
    r'''
owned() {
  session_dir "$1"
  if [ -f "$sd/owned" ] && [ ! -L "$sd/owned" ]; then printf '%s\n' "$session"; fi
}
if [ "$#" = 0 ]; then
  for f in "$root"/*/owned; do
    [ -f "$f" ] || continue
    s=${f%/owned}
    valid "${s##*/}" && owned "${s##*/}"
  done
else
  for s do owned "$s"; done
fi
''';

const _callerUmask = r'''
mask=$(umask)
''';

/// What [antigravityLaunchScript] exits with when `agy` started and ended.
const antigravityEndedAtOnce = 13;

/// Arguments: absolute agy path, session, fresh run, absolute project path,
/// and optionally the length of the history and `skip` to start agy without
/// permission requests. Exit 4 for a live or duplicate run, 8 for an external
/// session, [antigravityEndedAtOnce] when `agy` started and ended.
///
/// The agent works in the user's project, so it runs with the umask this was
/// called with; what CodeWalk keeps stays private. A systemd unit has another
/// umask, so the value travels as an argument.
const antigravityLaunchScript =
    _callerUmask +
    antigravityShState +
    antigravityShLiveness +
    antigravityShDetach +
    r'''
[ "$#" -ge 4 ] && [ "$#" -le 6 ] || exit 64
case "${5:-0}" in *[!0-9]*) exit 64 ;; esac
case "${6:-}" in ''|skip) ;; *) exit 64 ;; esac
[ "$(uname -s)" = Linux ] || exit 64
case "$1" in /*) [ -x "$1" ] || exit 127 ;; *) exit 64 ;; esac
case "$4" in /*) [ -d "$4" ] || exit 64 ;; *) exit 64 ;; esac
run_dir "$2" "$3"
[ -f "$sd/owned" ] && [ ! -L "$sd/owned" ] || exit 8
version=$("$1" --version 2>/dev/null | head -n 1)
case "$version" in ''|*[!a-zA-Z0-9.+-]*) exit 1 ;; esac
result=$(mktemp -d "$sd/.start.XXXXXXXX")
runner=$(cat <<'AGY_RUN'
''' +
    antigravityShState +
    antigravityShPresence +
    antigravityShLiveness +
    antigravityShLock +
    antigravityShWork +
    r'''
run_dir "$2" "$3"
finish() {
  code=$?
  if [ -n "${owner:-}" ]; then unlock; fi
  printf '%s\n' "$code" > "$5/status"
}
trap 'finish "$@"' EXIT
acquire
for file in "$sd"/*/meta; do
  [ -f "$file" ] || continue
  rd=${file%/meta}
  run=${rd##*/}
  if alive; then exit 4; fi
done
if presence_held "$session"; then exit 9; fi
run_dir "$2" "$3"
mkdir "$rd" || exit 4
mkfifo "$rd/in"
for f in in.jsonl answers.log out.jsonl err.log offsets; do : > "$rd/$f"; done
printf '%s\n' "$9" > "$rd/base"
exec 3<>"$rd/in"
cd "$4"
start=$(ticks "$$")
[ -n "$start" ]
{
  printf 'pid=%s\nboot=%s\nticks=%s\n' "$$" "$boot" "$start"
  printf 'session=%s\nrun=%s\nversion=%s\n' "$session" "$run" "$6"
  printf 'started=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  printf 'access=%s\n' "${11}"
} > "$rd/meta.tmp"
mv "$rd/meta.tmp" "$rd/meta"
minutes=$7
interval=$8
case "$minutes" in ''|*[!0-9]*) minutes=1440 ;; esac
case "$interval" in ''|0*|*[!0-9]*) interval=60 ;; esac
agent=$$
(
  trap - EXIT
  waited=$interval
  while [ "$(ticks "$agent")" = "$start" ]; do
    record_work || :
    if [ "$waited" -ge "$interval" ]; then
      waited=0
      if [ -z "$(find "$rd/in.jsonl" "$rd/out.jsonl" ! -mmin +"$minutes" 2>/dev/null)" ]; then
        if [ "$(ticks "$agent")" = "$start" ]; then kill -TERM "$agent" || :; fi
        break
      fi
    fi
    sleep 2
    waited=$((waited+2))
  done
) 3>&- &
printf '{"run":"%s","pid":%s,"boot":"%s"}\n' "$run" "$$" "$boot" > "$5/info"
unlock
trap - EXIT
printf '0\n' > "$5/status"
case "${10}" in [0-7][0-7][0-7]|0[0-7][0-7][0-7]) umask "${10}" ;; esac
if [ "${11}" = skip ]; then set -- "$1" --dangerously-skip-permissions; else set -- "$1"; fi
agy=$1
shift
unset CODEWALK_LOCAL CODEWALK_STATE_HOME CODEWALK_SCOPE
exec "$agy" acp "$@" <&3 >>"$rd/out.jsonl" 2>>"$rd/err.log"
AGY_RUN
)
detach sh -c "$runner" sh "$1" "$2" "$3" "$4" "$result" "$version" \
  "${CODEWALK_AGY_WATCHDOG_MINUTES:-1440}" "${CODEWALK_AGY_WATCHDOG_INTERVAL:-60}" "${5:-0}" "$mask" "${6:-}" ||
  { rm -rf "$result"; exit 1; }
i=0
while [ ! -s "$result/status" ]; do
  [ "$i" -lt 400 ] || exit 1
  sleep 0.05
  i=$((i+1))
done
code=$(cat "$result/status")
if [ "$code" = 0 ]; then
  # The child published its pid just before exec. Catch immediate failures.
  sleep 0.05
  if alive; then cat "$result/info"; else code=13; fi
fi
rm -rf "$result"
exit "$code"
''';

/// Arguments: session, run, byte offset. Resync on exit 5.
const antigravityFollowScript =
    antigravityShState + runShLiveness + runShFollow;

const _report = r'''
size() {
  if [ -f "$1" ] && [ ! -L "$1" ]; then wc -c < "$1" || printf 0
  else printf 0; fi
}
report() {
  matches || return 0
  # Before looking at what the run knows: a stop that depends on these sizes
  # then refuses a run that got a prompt since.
  in_size=$(size "$rd/in.jsonl")
  out_size=$(size "$rd/out.jsonl")
  live=false
  stale=false
  skips=false
  if [ "$(meta access)" = skip ]; then skips=true; fi
  step=0
  if alive; then
    live=true
    step=$(last_step) || step=0
    if behind; then stale=true; fi
  fi
  pid=$(meta pid)
  case "$pid" in ''|0*|*[!0-9]*) return 0 ;; esac
  started=$(meta started)
  case "$started" in *[!0-9TZ:-]*) return 0 ;; esac
  input_time=$(stat -c %Y "$rd/in.jsonl" 2>/dev/null || printf 0)
  output_time=$(stat -c %Y "$rd/out.jsonl" 2>/dev/null || printf 0)
  [ "$input_time" -le "$output_time" ] || output_time=$input_time
  printf '{"session":"%s","run":"%s","pid":%s,"started":"%s","alive":%s,"stale":%s,"skips":%s,"step":%s,"inSize":%s,"outSize":%s,"activity":%s}\n' \
    "$session" "$run" "$pid" "$started" "$live" "$stale" "$skips" "$step" "$in_size" "$out_size" "$output_time"
}
''';

/// Argument: session. One trip for what opening a session needs: a line with
/// the owned and held flags, the recorded directory and the remembered
/// selection, each ended by NUL, then one JSON object per run.
const antigravitySessionScript =
    antigravityShState +
    antigravityShPresence +
    antigravityShLiveness +
    antigravityShJson +
    antigravityShCurrent +
    _report +
    r'''
[ "$#" = 1 ] || exit 64
session_dir "$1"
owned=0
held=0
if [ -f "$sd/owned" ] && [ ! -L "$sd/owned" ]; then owned=1; fi
if presence_held "$session"; then held=1; fi
printf '%s %s\n' "$owned" "$held"
if [ "$owned" = 1 ] && [ -f "$sd/cwd" ] && [ ! -L "$sd/cwd" ]; then cat "$sd/cwd"; fi
printf '\0'
if [ "$owned" = 1 ] && [ -f "$sd/selection" ] && [ ! -L "$sd/selection" ]; then
  # Never let its bytes end the field: a NUL makes it unreadable instead.
  { head -c 16385 "$sd/selection" 2>/dev/null || :; } | tr '\000' '\001'
fi
printf '\0'
for file in "$sd"/*/meta; do
  [ -f "$file" ] || continue
  dir=${file%/meta}
  run_dir "$session" "${dir##*/}"
  report
done
''';

/// Arguments: optional session and optional run. One JSON object per run.
const antigravityStatusScript =
    antigravityShState +
    antigravityShLiveness +
    antigravityShJson +
    antigravityShCurrent +
    _report +
    r'''
case "$#" in
  0) set -- "$root"/*/*/meta ;;
  1) session_dir "$1"; set -- "$sd"/*/meta ;;
  2) run_dir "$1" "$2"; matches || exit 4; report; exit 0 ;;
  *) exit 64 ;;
esac
for file do
  [ -f "$file" ] || continue
  dir=${file%/meta}; parent=${dir%/*}
  run_dir "${parent##*/}" "${dir##*/}"
  report
done
''';

/// Arguments: session, run and optionally the sizes of both journals, to stop
/// it only if they are unchanged. Never signal a recycled pid. Exit 4 if it
/// had already ended, 6 if it changed or, with sizes, on lock timeout.
///
/// A run that does not read its input keeps its writer, and so the lock, for
/// up to 30 seconds. Stopping needs only its verified pid, so after 5 seconds
/// it goes ahead without the lock, which also frees that writer.
const antigravityStopScript =
    antigravityShState + runShLiveness + runShLock + runShStop;

/// Arguments: session, run. Asks an exchange in progress to give up between
/// calls, and returns once it released the lock.
const antigravityYieldScript =
    antigravityShState + runShLiveness + runShLock + runShYield;

/// Argument: retention in days. Preserve ownership and all live runs.
const antigravityPruneScript =
    antigravityShState + runShLiveness + runShLock + runShPrune;
