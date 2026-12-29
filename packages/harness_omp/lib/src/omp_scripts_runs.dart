/// POSIX scripts for owning, launching, inspecting and configuring detached
/// Oh My Pi (`omp`) RPC runs (#761).
library;

import 'package:codewalk_ssh/detached.dart';

import 'omp_scripts.dart';

/// Exit code when `omp` started and exited immediately.
const ompEndedAtOnce = 13;

/// Exit code when `omp` started without acquiring a daemon lease.
const ompDaemonUnavailableCode = 14;

/// Forwards every environment variable by NAME except shell/systemd internals.
const ompShDetach =
    r'''
forwards() {
  case "$1" in
    _|SHLVL|PWD|OLDPWD|IFS|PS1|PS2|OPTIND|OPTERR|CODEWALK_*|INVOCATION_ID|JOURNAL_STREAM|SYSTEMD_*) return 1 ;;
    *) return 0 ;;
  esac
}
''' +
    runShDetach;

/// Returns 0 when free, 9 when held by another process, 10 when unknown/failed.
const ompShLease = r'''
lease_state() {
  valid "$2" || return 10
  lout=$(cd / && timeout -k 1 15 "$1" session lease --json -- "$2" </dev/null 2>/dev/null) || return 10
  printf '%s' "$lout" | grep -Eq '"unknown"[[:space:]]*:[[:space:]]*\[\]' || return 10
  if printf '%s' "$lout" | grep -Fq "\"$2\""; then return 9; fi
  return 0
}
''';

/// Arguments: ompPath, session, cwd, optional sourceSession (for forks).
/// Exit 9 when another process holds the lease.
const ompOwnScript =
    ompShState +
    ompShLease +
    r'''
[ "$#" -ge 3 ] && [ "$#" -le 4 ] || exit 64
case "$1" in /*) [ -x "$1" ] || exit 127 ;; *) exit 64 ;; esac
session_dir "$2"
case "$3" in /*) ;; *) exit 64 ;; esac
rc=0
lease_state "$1" "$session" || rc=$?
[ "$rc" = 0 ] || exit "$rc"
mkdir -p "$sd"
[ ! -L "$sd/owned" ] || exit 64
tmp=$(mktemp "$sd/.cwd.XXXXXXXX")
printf %s "$3" > "$tmp"
mv -f "$tmp" "$sd/cwd"
if [ "$#" = 4 ] && [ -n "$4" ]; then
  valid "$4" || exit 64
  tmp=$(mktemp "$sd/.source.XXXXXXXX")
  printf %s "$4" > "$tmp"
  mv -f "$tmp" "$sd/source"
fi
: > "$sd/owned"
''';

/// NUL-separated `(session, cwd)` pairs for every owned omp session.
const ompDirectoriesScript =
    ompShState +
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

/// Arguments: zero or more session ids. Lists owned omp sessions.
const ompOwnedScript =
    ompShState +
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

/// Arguments: session, selectionJson. Atomically saves the launch selection
/// (removed once the session file exists).
const ompSelectionScript =
    ompShState +
    r'''
[ "$#" = 2 ] || exit 64
[ "${#2}" -le 16384 ] || exit 64
session_dir "$1"
[ -f "$sd/owned" ] && [ ! -L "$sd/owned" ] || exit 8
tmp=$(mktemp "$sd/.selection.XXXXXXXX")
printf '%s\n' "$2" > "$tmp"
mv -f "$tmp" "$sd/selection"
''';

/// Argument: session. Removes any pending launch selection.
const ompDeleteSelectionScript =
    ompShState +
    r'''
[ "$#" = 1 ] || exit 64
session_dir "$1"
rm -f "$sd/selection"
''';

/// Arguments: session, `yolo`|`always-ask`, optional run. Atomically updates
/// the session's remembered approval mode and, when a run is given with
/// `always-ask`, tightens the live `approval.yml` overlay immediately without
/// waiting behind the run's FIFO writer lock. Never relaxes a live `always-ask`
/// run to `yolo` mid-run.
const ompApprovalScript =
    ompShState +
    r'''
case "$#:$2" in 2:yolo|2:always-ask|3:yolo|3:always-ask) ;; *) exit 64 ;; esac
session_dir "$1"
[ -f "$sd/owned" ] && [ ! -L "$sd/owned" ] || exit 8
write_yaml() {
  tmp=$(mktemp "$1/.approval.XXXXXXXX")
  printf 'tools:\n  approvalMode: %s\n' "$2" > "$tmp"
  mv -f "$tmp" "$1/approval.yml"
}
if [ "$#" = 3 ] && [ -n "$3" ] && [ "$2" = always-ask ]; then
  run_dir "$1" "$3"
  if [ -d "$rd" ]; then
    write_yaml "$rd" always-ask
  fi
fi
write_yaml "$sd" "$2"
''';

const _callerUmask = 'mask=\$(umask)\n';

/// Arguments:
/// 1 ompPath, 2 session, 3 run, 4 cwd, 5 base, 6 approvalMode (`yolo`|`always-ask`),
/// 7 launchMode (`new`|`resume`|`fork`), 8 sourceId (for `fork`, else empty),
/// 9 model (`provider/id` or empty), 10 thinking (level or empty).
///
/// Pre-writes `negotiate_protocol`, `set_event_filter`, and `get_state`, waits
/// for `get_state` to confirm `sessionId == session` (else stops and exits 9),
/// then checks `omp session lease` for ~3 s (else stops and exits 14).
const ompLaunchScript =
    _callerUmask +
    ompShState +
    ompShFind +
    ompShLease +
    runShLiveness +
    ompShDetach +
    r'''
[ "$#" = 10 ] || exit 64
case "$1" in /*) [ -x "$1" ] || exit 127 ;; *) exit 64 ;; esac
case "$4" in /*) [ -d "$4" ] || exit 64 ;; *) exit 64 ;; esac
case "$5" in ''|*[!0-9]*) exit 64 ;; esac
case "$6" in yolo|always-ask) ;; *) exit 64 ;; esac
case "$7" in new|resume|fork) ;; *) exit 64 ;; esac
[ "$(uname -s)" = Linux ] || exit 64
run_dir "$2" "$3"
[ -f "$sd/owned" ] && [ ! -L "$sd/owned" ] || exit 8
source_file=
if [ "$7" = resume ]; then
  session_file "$session" || exit 5
  source_file=$found
elif [ "$7" = fork ]; then
  valid "$8" || exit 64
  session_file "$8" || exit 5
  source_file=$found
fi
lrc=0
lease_state "$1" "$session" || lrc=$?
[ "$lrc" = 0 ] || exit "$lrc"
version=$("$1" --version 2>/dev/null | head -n 1)
case "$version" in ''|*[!a-zA-Z0-9./+-]*) exit 1 ;; esac
result=$(mktemp -d "$sd/.start.XXXXXXXX")
runner=$(cat <<'OMP_RUN'
''' +
    ompShState +
    ompShLease +
    runShLiveness +
    runShLock +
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
run_dir "$2" "$3"
mkdir "$rd" || exit 4
mkfifo "$rd/in"
for f in in.jsonl answers.log out.jsonl err.log offsets; do : > "$rd/$f"; done
printf '%s\n' "$9" > "$rd/base"
printf 'tools:\n  approvalMode: %s\n' "${11}" > "$rd/approval.yml"
exec 3<>"$rd/in"
init='{"id":"cw.init.1","type":"negotiate_protocol","protocolVersion":2}
{"id":"cw.init.2","type":"set_event_filter","events":null,"messageUpdates":"delta"}
{"id":"cw.init.3","type":"get_state"}'
printf '0\n0\n0\n' > "$rd/offsets"
printf '%s\n' "$init" > "$rd/in.jsonl"
printf '%s\n' "$init" >&3
cd "$4"
start=$(ticks "$$")
[ -n "$start" ]
{
  printf 'pid=%s\nboot=%s\nticks=%s\n' "$$" "$boot" "$start"
  printf 'session=%s\nrun=%s\nversion=%s\n' "$session" "$run" "$6"
  printf 'started=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  printf 'approval=%s\n' "${11}"
} > "$rd/meta.tmp"
mv "$rd/meta.tmp" "$rd/meta"
if [ "${11}" = yolo ]; then : > "$rd/ever_yolo"; fi
minutes=$7
interval=$8
case "$minutes" in ''|*[!0-9]*) minutes=1440 ;; esac
case "$interval" in ''|0*|*[!0-9]*) interval=60 ;; esac
agent=$$
(
  trap - EXIT
  d=0
  while [ "$d" -lt 250 ] && [ "$(ticks "$agent")" = "$start" ]; do
    [ ! -f "$rd/ready" ] || exit 0
    sleep 0.2
    d=$((d+1))
  done
  if [ ! -f "$rd/ready" ] && [ "$(ticks "$agent")" = "$start" ]; then
    kill -TERM "$agent" 2>/dev/null || :
  fi
) 3>&- &
(
  trap - EXIT
  waited=$interval
  while [ "$(ticks "$agent")" = "$start" ]; do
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
omp=$1
mode=${12}
src=${13}
model=${14}
thinking=${15}
set -- --mode rpc-ui --config "$rd/approval.yml"
case "$mode" in
  new) set -- "$@" --session-id "$session" ;;
  resume) set -- "$@" --resume "$src" ;;
  fork) set -- "$@" --fork "$src" --session-id "$session" ;;
esac
[ -z "$model" ] || set -- "$@" --model "$model"
[ -z "$thinking" ] || set -- "$@" --thinking "$thinking"
unset CODEWALK_LOCAL CODEWALK_STATE_HOME CODEWALK_SCOPE
exec "$omp" "$@" <&3 >>"$rd/out.jsonl" 2>>"$rd/err.log"
OMP_RUN
)
detach sh -c "$runner" sh "$1" "$2" "$3" "$4" "$result" "$version" \
  "${CODEWALK_OMP_WATCHDOG_MINUTES:-1440}" "${CODEWALK_OMP_WATCHDOG_INTERVAL:-60}" \
  "${5:-0}" "$mask" "$6" "$7" "$source_file" "$9" "${10}" ||
  { rm -rf "$result"; exit 1; }
i=0
while [ ! -s "$result/status" ]; do
  [ "$i" -lt 400 ] || { rm -rf "$result"; exit 1; }
  sleep 0.05
  i=$((i+1))
done
code=$(cat "$result/status")
if [ "$code" = 0 ]; then
  # Wait for get_state response and confirm omp stayed on our sessionId.
  confirmed=0
  j=0
  while [ "$j" -lt 400 ]; do
    if ! alive; then code=13; break; fi
    line=$(grep -E '"id"[[:space:]]*:[[:space:]]*"cw\.init\.3"' "$rd/out.jsonl" 2>/dev/null | head -n 1 || :)
    if [ -n "$line" ]; then
      if printf '%s' "$line" | grep -Eq "\"sessionId\"[[:space:]]*:[[:space:]]*\"$session\""; then
        confirmed=1
      else
        code=9
      fi
      break
    fi
    sleep 0.05
    j=$((j+1))
  done
  if [ "$code" = 0 ] && [ "$confirmed" = 0 ]; then code=13; fi
  if [ "$code" = 0 ]; then
    held=0
    k=0
    while [ "$k" -lt 6 ]; do
      lrc=0
      lease_state "$1" "$session" || lrc=$?
      if [ "$lrc" = 9 ]; then held=1; break; fi
      if ! alive; then code=13; break; fi
      sleep 0.3
      k=$((k+1))
    done
    if [ "$code" = 0 ] && [ "$held" = 0 ]; then code=14; fi
  fi
  if [ "$code" != 0 ] && alive; then
    pid=$(meta pid)
    kill -TERM "$pid" 2>/dev/null || :
  fi
  if [ "$code" = 0 ]; then
    : > "$rd/ready.tmp"
    mv -f "$rd/ready.tmp" "$rd/ready"
  else
    rm -f "$rd/ready"
  fi
fi
if [ "$code" = 0 ]; then cat "$result/info"; fi
rm -rf "$result"
exit "$code"
''';

const _report = r'''
size() {
  if [ -f "$1" ] && [ ! -L "$1" ]; then wc -c < "$1" || printf 0
  else printf 0; fi
}
report() {
  matches || return 0
  in_size=$(size "$rd/in.jsonl")
  out_size=$(size "$rd/out.jsonl")
  live=false
  if alive; then live=true; fi
  pid=$(meta pid)
  case "$pid" in ''|0*|*[!0-9]*) return 0 ;; esac
  started=$(meta started)
  case "$started" in *[!0-9TZ:-]*) return 0 ;; esac
  launch_approval=$(meta approval)
  case "$launch_approval" in yolo) ;; *) launch_approval=always-ask ;; esac
  if [ -f "$rd/approval.yml" ] && [ ! -L "$rd/approval.yml" ]; then
    if grep -q 'approvalMode: yolo' "$rd/approval.yml" 2>/dev/null; then
      approval=yolo
    else
      approval=always-ask
    fi
  else
    approval=$launch_approval
  fi
  ready=false
  if [ -f "$rd/ready" ] && [ ! -L "$rd/ready" ]; then ready=true; fi
  ever_yolo=false
  if [ "$launch_approval" = yolo ] || [ "$approval" = yolo ] || { [ -f "$rd/ever_yolo" ] && [ ! -L "$rd/ever_yolo" ]; }; then ever_yolo=true; fi
  input_time=$(stat -c %Y "$rd/in.jsonl" 2>/dev/null || printf 0)
  output_time=$(stat -c %Y "$rd/out.jsonl" 2>/dev/null || printf 0)
  [ "$input_time" -le "$output_time" ] || output_time=$input_time
  printf '{"session":"%s","run":"%s","pid":%s,"started":"%s","alive":%s,"ready":%s,"everYolo":%s,"approval":"%s","inSize":%s,"outSize":%s,"activity":%s}\n' \
    "$session" "$run" "$pid" "$started" "$live" "$ready" "$ever_yolo" "$approval" "$in_size" "$out_size" "$output_time"
}
''';

/// Argument: ompPath, session. One trip: header line `owned held approval`,
/// then NUL-terminated `cwd`, `source`, `selection`, then one JSON line per run.
const ompSessionScript =
    ompShState +
    ompShLease +
    runShLiveness +
    _report +
    r'''
[ "$#" = 2 ] || exit 64
session_dir "$2"
owned=0
held=0
approval=always-ask
if [ -f "$sd/owned" ] && [ ! -L "$sd/owned" ]; then owned=1; fi
if [ -f "$sd/approval.yml" ] && grep -q 'approvalMode: yolo' "$sd/approval.yml" 2>/dev/null; then approval=yolo; fi
live_any=0
for file in "$sd"/*/meta; do
  [ -f "$file" ] || continue
  dir=${file%/meta}
  run_dir "$session" "${dir##*/}"
  if alive; then live_any=1; fi
done
if [ "$live_any" = 0 ] && [ -x "$1" ]; then
  lrc=0
  lease_state "$1" "$session" || lrc=$?
  if [ "$lrc" = 9 ]; then held=1; fi
fi
printf '%s %s %s\n' "$owned" "$held" "$approval"
if [ "$owned" = 1 ] && [ -f "$sd/cwd" ] && [ ! -L "$sd/cwd" ]; then cat "$sd/cwd"; fi
printf '\0'
if [ "$owned" = 1 ] && [ -f "$sd/source" ] && [ ! -L "$sd/source" ]; then cat "$sd/source"; fi
printf '\0'
if [ "$owned" = 1 ] && [ -f "$sd/selection" ] && [ ! -L "$sd/selection" ]; then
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
const ompStatusScript =
    ompShState +
    runShLiveness +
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
