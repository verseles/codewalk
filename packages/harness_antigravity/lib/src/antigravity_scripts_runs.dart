import 'antigravity_scripts.dart';

const antigravityShState = r'''set -eu
umask 077
root="${XDG_STATE_HOME:-$HOME/.local/state}/codewalk/antigravity"
case "$root" in /*) ;; *) exit 64 ;; esac
[ ! -L "$root" ] || exit 64
valid() {
  case "$1" in ''|*[!A-Za-z0-9-]*) return 1 ;; esac
  [ "${#1}" -le 64 ]
}
session_dir() {
  valid "$1" || exit 64
  session=$1
  sd="$root/$session"
  [ ! -L "$sd" ] || exit 64
}
run_dir() {
  session_dir "$1"
  valid "$2" || exit 64
  case "$2" in owned|lock) exit 64 ;; esac
  run=$2
  rd="$sd/$run"
  [ ! -L "$rd" ] || exit 64
}
''';

// Boot and /proc start ticks both matter: a pid can be reused on one boot.
const antigravityShLiveness = r'''
boot=$(cat /proc/sys/kernel/random/boot_id)
valid "$boot" || exit 1
ticks() {
  case "$1" in ''|0*|1|*[!0-9]*) return 1 ;; esac
  sed 's/^.*) //' "/proc/$1/stat" 2>/dev/null |
    awk '$1!="Z" && $1!="X" && NF>=20 {print $20}'
}
meta() { sed -n "s/^$1=//p" "$rd/meta" 2>/dev/null; }
matches() {
  [ -f "$rd/meta" ] && [ ! -L "$rd/meta" ] &&
    [ "$(meta session)" = "$session" ] && [ "$(meta run)" = "$run" ]
}
alive() {
  matches && [ "$(meta boot)" = "$boot" ] || return 1
  pid=$(meta pid)
  start=$(meta ticks)
  [ -n "$start" ] && [ "$(ticks "$pid")" = "$start" ]
}
''';

// Use one lock for admission, journaling and stopping. A competing reaper
// must recheck ownership after obtaining the right to remove a stale lock.
const antigravityShLock = r'''
unlock() {
  [ "$(cat "$lock/owner" 2>/dev/null)" = "$owner" ] || return 0
  rm -f "$lock/owner"
  rmdir "$lock"
}
acquire() {
  lock="$sd/lock"
  owner="$boot $$ $(ticks "$$")"
  tries=0
  while ! mkdir "$lock" 2>/dev/null; do
    [ "$tries" -lt 200 ] || exit 6
    tries=$((tries+1))
    # The reaper's advisory lock is released even if its process is killed.
    (
      flock -n 9 || exit 0
      old=$(cat "$lock/owner" 2>/dev/null || :)
      stale=false
      if [ -n "$old" ]; then
        read -r b p t <<END
$old
END
        if [ "$b" != "$boot" ] || [ -z "$t" ] || [ "$(ticks "$p")" != "$t" ]; then stale=true; fi
      elif [ -n "$(find "$lock" -prune -mmin +1 2>/dev/null)" ]; then
        stale=true
      fi
      if [ "$stale" = true ] && [ "$(cat "$lock/owner" 2>/dev/null || :)" = "$old" ]; then
        rm -f "$lock/owner" "$lock/owner.tmp"
        rmdir "$lock" 2>/dev/null || :
      fi
    ) 9<"$sd"
    sleep 0.05
  done
  printf '%s\n' "$owner" > "$lock/owner.tmp"
  mv "$lock/owner.tmp" "$lock/owner"
}
''';

// Pass variable names, never secret values on the command line. systemd
// must leave shell program text and paths containing dollar signs intact.
const antigravityShDetach =
    antigravityShPolicy +
    r'''
detach() {
  if [ "$killup" = true ] || {
    [ "$killup" = null ] && [ "$linger" = true ] && command -v systemd-run >/dev/null;
  }; then
    [ "$linger" = true ] && [ -n "${SSH_CONNECTION:-}" ] || exit 1
    systemd-run --help 2>&1 | grep -q -- '--expand-environment' || exit 1
    names=$(env | sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' | sort -u)
    for name in $names; do
      case "$name" in
        PATH|HOME|XDG_*)
          printenv "$name" >/dev/null && set -- "--setenv=$name" "$@" ;;
        SSH_CONNECTION|HTTP_PROXY|HTTPS_PROXY|NO_PROXY|ALL_PROXY|http_proxy|https_proxy|no_proxy|all_proxy|GEMINI_*|GOOGLE_*|AGY_*)
          if [ "${writer_only:-false}" = false ] && printenv "$name" >/dev/null; then
            set -- "--setenv=$name" "$@"
          fi ;;
      esac
    done
    systemd-run --user --collect --quiet --expand-environment=no "$@" </dev/null >/dev/null
  elif command -v setsid >/dev/null; then
    setsid nohup "$@" </dev/null >/dev/null 2>&1 &
  elif command -v perl >/dev/null; then
    perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV or exit 127' -- "$@" </dev/null >/dev/null 2>&1 &
  else
    exit 1
  fi
}
''';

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
    r'''
[ "$#" = 5 ] || exit 64
run_dir "$1" "$2"
for n in "$3" "$4" "$5"; do case "$n" in ''|*[!0-9]*) exit 64 ;; esac; done
[ -d "$sd" ] || exit 5
acquire
trap unlock EXIT
matches || exit 5
[ ! -e "$rd/.writing" ] || exit 5
for f in in.jsonl out.jsonl offsets base; do
  [ -f "$rd/$f" ] && [ ! -L "$rd/$f" ] || exit 5
done
i=$(wc -c < "$rd/in.jsonl")
o=$(wc -c < "$rd/out.jsonl")
[ "$i" -ge "$3" ] && [ "$o" -ge "$4" ] || exit 5
x=$(wc -c < "$rd/offsets")
[ "$x" -ge "$5" ] || exit 5
printf '%s %s %s %s\n' "$i" "$o" "$x" "$(cat "$rd/base")"
unlock
trap - EXIT
suffix() {
  if [ "$3" -gt "$2" ]; then
    tail -c "+$(($2+1))" "$rd/$1" | head -c "$(($3-$2))"
  fi
}
suffix offsets "$5" "$x"
suffix in.jsonl "$3" "$i"
suffix out.jsonl "$4" "$o"
''';

/// Read or atomically replace the remembered selection of an owned session.
const antigravitySelectionScript =
    antigravityShState +
    r'''
[ "$#" -ge 1 ] || exit 64
session_dir "$1"
[ -f "$sd/owned" ] && [ ! -L "$sd/owned" ] || exit 8
if [ "$#" = 1 ]; then
  if [ -f "$sd/selection" ] && [ ! -L "$sd/selection" ]; then
    head -c 16385 "$sd/selection"
  fi
else
  [ "$#" = 2 ] && [ "${#2}" -le 16384 ] || exit 64
  tmp=$(mktemp "$sd/.selection.XXXXXXXX")
  trap 'rm -f "$tmp"' EXIT
  printf '%s\n' "$2" > "$tmp"
  mv -f "$tmp" "$sd/selection"
fi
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

/// Arguments: absolute agy path, session, fresh run, absolute project path.
/// Exit 4 for a live or duplicate run, 8 for an external session.
const antigravityLaunchScript =
    antigravityShState +
    antigravityShLiveness +
    antigravityShDetach +
    r'''
[ "$#" = 4 ] || [ "$#" = 5 ] || exit 64
case "${5:-0}" in *[!0-9]*) exit 64 ;; esac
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
} > "$rd/meta.tmp"
mv "$rd/meta.tmp" "$rd/meta"
minutes=$7
interval=$8
case "$minutes" in ''|*[!0-9]*) minutes=1440 ;; esac
case "$interval" in ''|0*|*[!0-9]*) interval=60 ;; esac
agent=$$
(
  trap - EXIT
  while [ "$(ticks "$agent")" = "$start" ]; do
    if [ -z "$(find "$rd/in.jsonl" "$rd/out.jsonl" ! -mmin +"$minutes" 2>/dev/null)" ]; then
      if [ "$(ticks "$agent")" = "$start" ]; then kill -TERM "$agent" || :; fi
      break
    fi
    sleep "$interval"
  done
) 3>&- &
printf '{"run":"%s","pid":%s,"boot":"%s"}\n' "$run" "$$" "$boot" > "$5/info"
unlock
trap - EXIT
printf '0\n' > "$5/status"
exec "$1" acp <&3 >>"$rd/out.jsonl" 2>>"$rd/err.log"
AGY_RUN
)
detach sh -c "$runner" sh "$1" "$2" "$3" "$4" "$result" "$version" \
  "${CODEWALK_AGY_WATCHDOG_MINUTES:-1440}" "${CODEWALK_AGY_WATCHDOG_INTERVAL:-60}" "${5:-0}" ||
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
  if alive; then cat "$result/info"; else code=1; fi
fi
rm -rf "$result"
exit "$code"
''';

/// Arguments: session, run, byte offset. Resync on exit 5.
const antigravityFollowScript =
    antigravityShState +
    antigravityShLiveness +
    r'''
[ "$#" = 3 ] || exit 64
run_dir "$1" "$2"
case "$3" in ''|*[!0-9]*|0?*) exit 64 ;; esac
resync() { printf '{"codewalk":"resync"}\n'; exit 5; }
matches || resync
out="$rd/out.jsonl"
[ -f "$out" ] && [ ! -L "$out" ] && [ "$(wc -c < "$out")" -ge "$3" ] || resync
exec tail -s 0.1 -c "+$(($3+1))" -f "$out"
''';

/// Arguments: optional session and optional run. One JSON object per run.
const antigravityStatusScript =
    antigravityShState +
    antigravityShLiveness +
    r'''
size() {
  if [ -f "$1" ] && [ ! -L "$1" ]; then wc -c < "$1" || printf 0
  else printf 0; fi
}
report() {
  matches || return 0
  live=false
  if alive; then live=true; fi
  pid=$(meta pid)
  case "$pid" in ''|0*|*[!0-9]*) return 0 ;; esac
  started=$(meta started)
  case "$started" in *[!0-9TZ:-]*) return 0 ;; esac
  input_time=$(stat -c %Y "$rd/in.jsonl" 2>/dev/null || printf 0)
  output_time=$(stat -c %Y "$rd/out.jsonl" 2>/dev/null || printf 0)
  [ "$input_time" -le "$output_time" ] || output_time=$input_time
  printf '{"session":"%s","run":"%s","pid":%s,"started":"%s","alive":%s,"inSize":%s,"outSize":%s,"activity":%s}\n' \
    "$session" "$run" "$pid" "$started" "$live" "$(size "$rd/in.jsonl")" "$(size "$rd/out.jsonl")" "$output_time"
}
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

/// Arguments: session, run. Never signal a recycled pid.
const antigravityStopScript =
    antigravityShState +
    antigravityShLiveness +
    antigravityShLock +
    r'''
[ "$#" = 2 ] || [ "$#" = 4 ] || exit 64
run_dir "$1" "$2"
[ -d "$rd" ] || exit 4
acquire
trap unlock EXIT
alive || exit 4
[ -f "$sd/owned" ] && [ ! -L "$sd/owned" ] || exit 8
if [ "$#" = 4 ]; then
  [ "$(wc -c < "$rd/in.jsonl")" = "$3" ] &&
    [ "$(wc -c < "$rd/out.jsonl")" = "$4" ] || exit 6
fi
kill -TERM "$pid"
i=0
while [ "$(ticks "$pid")" = "$start" ]; do
  i=$((i+1))
  if [ "$i" = 60 ]; then kill -KILL "$pid"; fi
  [ "$i" -lt 100 ] || exit 1
  sleep 0.05
done
''';

/// Argument: retention in days. Preserve ownership and all live runs.
const antigravityPruneScript =
    antigravityShState +
    antigravityShLiveness +
    antigravityShLock +
    r'''
[ "$#" = 1 ] || exit 64
case "$1" in ''|*[!0-9]*) exit 64 ;; esac
for stage in "$root"/*/.start.*; do
  [ -d "$stage" ] && [ ! -L "$stage" ] || continue
  [ -n "$(find "$stage" -prune -mmin +10 -print)" ] || continue
  rm -rf "$stage"
done
for file in "$root"/*/*/meta; do
  [ -f "$file" ] || continue
  dir=${file%/meta}; parent=${dir%/*}
  run_dir "${parent##*/}" "${dir##*/}"
  acquire
  trap unlock EXIT
  if matches && ! alive && recent=$(find "$rd" -mtime "-$1" -print -quit) && [ -z "$recent" ]; then
    rm -rf "$rd"
    printf '%s/%s\n' "$session" "$run"
  fi
  unlock
  trap - EXIT
done
''';
