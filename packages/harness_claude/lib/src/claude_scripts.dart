/// POSIX `sh` scripts sent to the server, plus the validation and quoting
/// rules they rely on. User data never enters a script text: it travels as a
/// single-quoted argument or on stdin, and only after validation here and in
/// the script itself.
library;

export 'claude_write_script.dart';

/// Claude Code CLI versions and values CodeWalk accepts.
const claudeMinimumVersion = '2.1.322';

/// Launch selections accept safe CLI tokens; the live catalog names models
/// and agents, and the CLI accepts custom names. Efforts and permission modes
/// stay fixed sets.
const claudeLaunchEfforts = {
  'low',
  'medium',
  'high',
  'xhigh',
  'max',
  'ultracode',
};

/// Native permission modes the user picks from. `bypassPermissions` is not one:
/// it follows Allow all (`claude_session_unattended.dart`).
const claudeLaunchModes = {'default', 'acceptEdits', 'plan', 'auto'};

/// What the server probe reports before a connection is accepted.
const claudeProbeScript = r'''set -u
root="${CODEWALK_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}}/codewalk/claude"
config="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
os=$(uname -s 2>/dev/null | tr '[:upper:]' '[:lower:]')
arch=$(uname -m 2>/dev/null)
shell=${SHELL:-}

is_path() {
  case "$1" in
    /*) [ -x "$1" ] ;;
    *) return 1 ;;
  esac
}

pick_path() {
  while IFS= read -r line; do
    line=$(printf '%s' "$line" | tr -d '\r')
    if is_path "$line"; then
      printf '%s' "$line"
      return 0
    fi
  done
  return 1
}

find_claude() {
  if [ -n "$shell" ] && [ -x "$shell" ]; then
    p=$("$shell" -lc 'command -v claude' 2>/dev/null | pick_path) && {
      printf '%s' "$p"
      return 0
    }
  fi
  if command -v bash >/dev/null 2>&1; then
    p=$(bash -lc 'command -v claude' 2>/dev/null | pick_path) && {
      printf '%s' "$p"
      return 0
    }
  fi
  p=$(PATH="$PATH:$HOME/.local/bin:$HOME/.claude/local:/opt/homebrew/bin:/usr/local/bin" sh -c 'command -v claude' 2>/dev/null | pick_path) && {
    printf '%s' "$p"
    return 0
  }
  return 1
}

json_escape() {
  printf '%s' "$1" | awk 'BEGIN { ORS = "" } {
    gsub(/\\/, "\\\\")
    gsub(/"/, "\\\"")
    gsub(/\t/, "\\t")
    gsub(/\r/, "\\r")
    if (NR > 1) printf "\\n"
    printf "%s", $0
  }'
}

has() {
  command -v "$1" >/dev/null 2>&1 && printf true || printf false
}

claude=$(find_claude || true)
version=null
logged=false
auth_method=null
api_provider=null
if [ -n "$claude" ]; then
  first=$("$claude" --version 2>/dev/null | head -n 1 | tr -d '\r' || true)
  if [ -n "$first" ]; then
    version="\"$(json_escape "$first")\""
  fi
  auth=$("$claude" auth status 2>/dev/null || true)
  if [ -n "$auth" ]; then
    clean=$(printf '%s' "$auth" | tr '\n\r' '  ')
    value=$(printf '%s' "$clean" | grep -Eo '"loggedIn"[[:space:]]*:[[:space:]]*(true|false)' | head -n 1 | sed 's/.*://' | tr -d ' ')
    case "$value" in
      true|false) logged=$value ;;
    esac
    value=$(printf '%s' "$clean" | grep -Eo '"authMethod"[[:space:]]*:[[:space:]]*"[^"]*"' | head -n 1 | sed 's/^"authMethod"[[:space:]]*:[[:space:]]*"//; s/"$//')
    if [ -n "$value" ]; then
      auth_method="\"$(json_escape "$value")\""
    fi
    value=$(printf '%s' "$clean" | grep -Eo '"apiProvider"[[:space:]]*:[[:space:]]*"[^"]*"' | head -n 1 | sed 's/^"apiProvider"[[:space:]]*:[[:space:]]*"//; s/"$//')
    if [ -n "$value" ]; then
      api_provider="\"$(json_escape "$value")\""
    fi
  fi
fi

killup=null
linger=null
if command -v loginctl >/dev/null 2>&1; then
  user=$(id -un 2>/dev/null || printf '%s' "${USER:-}")
  if [ -n "$user" ]; then
    value=$(loginctl show-user "$user" -p Linger 2>/dev/null | sed -n 's/^Linger=//p' | head -n 1 | tr -d '\r ')
    case "$value" in
      yes|true|1) linger=true ;;
      no|false|0) linger=false ;;
    esac
  fi
fi
if command -v busctl >/dev/null 2>&1; then
  out=$(busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager KillUserProcesses 2>/dev/null || true)
  value=$(printf '%s\n' "$out" | sed -n 's/^b[[:space:]]*//p' | head -n 1 | tr -d '\r ')
  case "$value" in
    true) killup=true ;;
    false) killup=false ;;
  esac
fi

claude_json=null
if [ -n "$claude" ]; then
  claude_json="\"$(json_escape "$claude")\""
fi
printf '{'
printf '"os":"%s",' "$(json_escape "$os")"
printf '"arch":"%s",' "$(json_escape "$arch")"
printf '"shell":"%s",' "$(json_escape "$shell")"
printf '"claude":%s,' "$claude_json"
printf '"version":%s,' "$version"
printf '"auth":{"loggedIn":%s,"authMethod":%s,"apiProvider":%s},' "$logged" "$auth_method" "$api_provider"
printf '"helpers":{"setsid":%s,"perl":%s,"systemd-run":%s,"tail":%s,"mkfifo":%s},' "$(has setsid)" "$(has perl)" "$(has systemd-run)" "$(has tail)" "$(has mkfifo)"
printf '"killUserProcesses":%s,' "$killup"
printf '"linger":%s,' "$linger"
[ -z "${CODEWALK_LOCAL-}" ] || printf '"local":true,'
printf '"stateRoot":"%s",' "$(json_escape "$root")"
printf '"configRoot":"%s"' "$(json_escape "$config")"
printf '}\n'
''';

/// Launches one detached `claude -p` run and prints one JSON line with the
/// run id, pid and boot id.
///
/// Arguments: claude path, session uuid, run uuid, `session-id` or `resume`,
/// permission mode, model (empty: none), effort (empty: none), agent (empty:
/// none), project directory, `skip` to run without permission prompts, which
/// plan mode and root keep, and the transcript entry to resume at (empty: the
/// last), which leaves what follows it out of the conversation. The last one is
/// a line `claude` finds first in its input, sent with the launch instead of
/// after it (empty: none).
///
/// `claude` works in the user's project, so it runs with the umask this was
/// called with (#648); what CodeWalk keeps stays private. A systemd unit has
/// another umask, so the value travels as an argument.
const claudeLaunchScript = r'''set -u
mask=$(umask)
umask 077
if [ "$#" -lt 9 ]; then
  echo 'usage: launch claude session run flag mode model effort agent project' >&2
  exit 64
fi
claude=$1
session=$2
run=$3
flag=$4
mode=$5
model=$6
effort=$7
agent=$8
project=$9
skip=${10-}
at=${11-}
first=${12-}
root="${CODEWALK_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}}/codewalk/claude"

is_uuid() {
  [ "${#1}" -eq 36 ] || return 1
  case "$1" in
    *[!0-9a-fA-F-]*) return 1 ;;
  esac
  printf '%s\n' "$1" | grep -Eq '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
}

is_token() {
  case "$1" in
    ''|-*) return 1 ;;
  esac
  [ "${#1}" -le 200 ] || return 1
  case "$1" in
    *[!A-Za-z0-9._:@/\[\]-]*) return 1 ;;
  esac
  return 0
}

boot_id() {
  if [ -r /proc/sys/kernel/random/boot_id ]; then
    tr -cd 'A-Za-z0-9_.:-' < /proc/sys/kernel/random/boot_id
  else
    sysctl -n kern.boottime 2>/dev/null | tr -cd 'A-Za-z0-9_.:,={}-'
  fi
}

is_alive() {
  kill -0 "$1" 2>/dev/null || return 1
  if [ -r "/proc/$1/stat" ]; then
    st=$(sed -n 's/^[0-9]* (.*) \([A-Za-z]\).*/\1/p' "/proc/$1/stat" 2>/dev/null | head -n 1)
    case "$st" in
      Z|X) return 1 ;;
    esac
  fi
  return 0
}

meta_get() {
  [ -f "$1" ] || return 0
  sed -n "s/^$2=//p" "$1" 2>/dev/null | head -n 1 | tr -d '\r'
}

case "$claude" in
  /*) ;;
  *) echo 'claude path must be absolute' >&2; exit 64 ;;
esac
is_uuid "$session" || { echo 'session must be a uuid' >&2; exit 64; }
is_uuid "$run" || { echo 'run must be a uuid' >&2; exit 64; }
[ -z "$at" ] || is_uuid "$at" || { echo 'resume point must be a uuid' >&2; exit 64; }
case "$flag" in
  session-id|resume) ;;
  *) echo 'invalid session flag' >&2; exit 64 ;;
esac
case "$mode" in
  default|acceptEdits|plan|auto) ;;
  *) echo 'invalid permission mode' >&2; exit 64 ;;
esac
# Claude Code refuses to start as root with either of the flags below.
skippable=yes
[ "$(id -u)" != 0 ] || skippable=no
if [ "$skip" = skip ] && [ "$skippable" = yes ] && [ "$mode" != plan ]; then
  mode=bypassPermissions
fi
case "$model" in
  '') ;;
  *) is_token "$model" || { echo 'invalid model' >&2; exit 64; } ;;
esac
case "$effort" in
  ''|low|medium|high|xhigh|max|ultracode) ;;
  *) echo 'invalid effort' >&2; exit 64 ;;
esac
case "$agent" in
  '') ;;
  *) is_token "$agent" || { echo 'invalid agent' >&2; exit 64; } ;;
esac
case "$project" in
  /*) ;;
  *) echo 'project must be absolute' >&2; exit 64 ;;
esac
[ -d "$project" ] || { echo 'project is not a directory' >&2; exit 64; }
[ -x "$claude" ] || { echo 'claude is not executable' >&2; exit 127; }

boot=$(boot_id)
LOCK_DIR=
# The find of BusyBox and macOS takes no fraction of a minute.
lock_aged() {
  aged=$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null) || return 1
  case "$aged" in
    ''|*[!0-9]*) return 1 ;;
  esac
  [ "$(($(date +%s) - aged))" -gt 30 ]
}
reap_owned() {
  [ "$(cat "$1/pid" 2>/dev/null || true)" = "$$" ] &&
    [ "$(cat "$1/boot" 2>/dev/null || true)" = "$boot" ]
}
lock_stale() {
  sl=$1
  slp=$(cat "$sl/pid" 2>/dev/null || true)
  slb=$(cat "$sl/boot" 2>/dev/null || true)
  case "$slp" in
    ''|*[!0-9]*) lock_aged "$sl" ;;
    *)
      ! kill -0 "$slp" 2>/dev/null ||
        { [ -n "$slb" ] && [ "$slb" != "$boot" ]; }
      ;;
  esac
}
# The folder alone proves nothing: when several processes create it at once,
# the mkdir of uutils (Ubuntu since 25.10) tells more than one that it did.
# Only one can create the pid file, which the shell does itself.
claim() {
  mkdir "$1" 2>/dev/null || return 1
  (set -C; printf '%s\n' "$$" > "$1/pid") 2>/dev/null || return 1
  printf '%s\n' "$boot" > "$1/boot"
  return 0
}
# The pid goes last, and a folder that got a new claim since then stays.
unclaim() {
  rm -f "$1/boot" "$1/pid"
  rmdir "$1" 2>/dev/null && return 0
  # On NFS a removed file that someone is reading stays a moment longer.
  if [ -d "$1" ] && [ ! -e "$1/pid" ]; then
    sleep 0.05
    rmdir "$1" 2>/dev/null || true
  fi
}
release_lock() {
  if [ -n "$LOCK_DIR" ]; then
    if [ "$(cat "$LOCK_DIR/pid" 2>/dev/null || true)" = "$$" ] &&
      [ "$(cat "$LOCK_DIR/boot" 2>/dev/null || true)" = "$boot" ]; then
      unclaim "$LOCK_DIR"
    fi
    LOCK_DIR=
  fi
}
trap 'release_lock' 0

acquire_lock() {
  l=$1
  cs=0
  while [ "$cs" -lt 3500 ]; do
    if claim "$l"; then
      LOCK_DIR=$l
      return 0
    fi
    lp=$(cat "$l/pid" 2>/dev/null || true)
    lb=$(cat "$l/boot" 2>/dev/null || true)
    if ! lock_stale "$l"; then
      limit=1000
      case "$lp" in
        ''|*[!0-9]*) limit=3500 ;;
      esac
      [ "$cs" -lt "$limit" ] || return 1
      sleep 0.05
      cs=$((cs + 5))
      continue
    fi
    if claim "$l.reap"; then
      if reap_owned "$l.reap"; then
        np=$(cat "$l/pid" 2>/dev/null || true)
        nb=$(cat "$l/boot" 2>/dev/null || true)
        if [ "$np" = "$lp" ] && [ "$nb" = "$lb" ] && lock_stale "$l"; then
          unclaim "$l"
        fi
        if reap_owned "$l.reap"; then
          unclaim "$l.reap"
        fi
      fi
    else
      rp=$(cat "$l.reap/pid" 2>/dev/null || true)
      rb=$(cat "$l.reap/boot" 2>/dev/null || true)
      reap_gone=0
      case "$rp" in
        ''|*[!0-9]*) ;;
        *)
          if ! kill -0 "$rp" 2>/dev/null || { [ -n "$rb" ] && [ "$rb" != "$boot" ]; }; then
            reap_gone=1
          fi
          ;;
      esac
      if [ "$reap_gone" = 1 ] || lock_aged "$l.reap"; then
        if [ "$(cat "$l.reap/pid" 2>/dev/null || true)" = "$rp" ] &&
          [ "$(cat "$l.reap/boot" 2>/dev/null || true)" = "$rb" ]; then
          if [ "$reap_gone" = 1 ] || lock_aged "$l.reap"; then
            unclaim "$l.reap"
          fi
        fi
      else
        limit=1000
        case "$rp" in
          ''|*[!0-9]*) limit=3500 ;;
        esac
        [ "$cs" -lt "$limit" ] || return 1
      fi
    fi
    sleep 0.01
    cs=$((cs + 1))
  done
  return 1
}

mkdir -p "$root" || exit 1
sdir="$root/$session"
mkdir -p "$sdir" || exit 1
acquire_lock "$sdir/.launch.lock" || { echo 'session launch lock timed out' >&2; exit 1; }

for m in "$sdir"/*/meta; do
  [ -f "$m" ] || continue
  mp=$(meta_get "$m" pid)
  ms=$(meta_get "$m" session)
  mb=$(meta_get "$m" boot)
  case "$mp" in
    ''|*[!0-9]*) continue ;;
  esac
  if is_alive "$mp" && [ "$mb" = "$boot" ] && [ "$ms" = "$session" ]; then
    echo 'a live run of this session already exists' >&2
    exit 4
  fi
done

rdir="$sdir/$run"
if [ -e "$rdir" ]; then
  echo 'run directory already exists' >&2
  exit 4
fi
created=0
child_pid=
stop_child() {
  if [ -n "$child_pid" ]; then
    if is_alive "$child_pid"; then
      kill -TERM "$child_pid" 2>/dev/null || true
      w=0
      while is_alive "$child_pid" && [ "$w" -lt 100 ]; do
        sleep 0.05
        w=$((w + 1))
      done
      if is_alive "$child_pid"; then
        kill -KILL "$child_pid" 2>/dev/null || true
        w=0
        while is_alive "$child_pid" && [ "$w" -lt 50 ]; do
          sleep 0.05
          w=$((w + 1))
        done
      fi
      wait "$child_pid" 2>/dev/null || true
    fi
    child_pid=
  fi
}
fail_run() {
  stop_child
  if [ "$created" = 1 ]; then
    if [ -f "$rdir/err.log" ]; then
      tail -n 20 "$rdir/err.log" >&2 2>/dev/null || true
    fi
    rm -rf "$rdir"
  fi
  echo "$1" >&2
  exit "${2:-1}"
}
mkdir "$rdir" || fail_run 'cannot create run directory'
created=1
mkdir "$rdir/msg" || fail_run 'cannot create message directory'
mkfifo "$rdir/in" || fail_run 'cannot create input fifo'
: > "$rdir/out.jsonl" || fail_run 'cannot create output log'
{ [ -z "$first" ] || printf '%s\n' "$first"; } > "$rdir/in.jsonl" || fail_run 'cannot create input journal'
: > "$rdir/err.log" || fail_run 'cannot create error log'

set -- "$claude" -p --input-format stream-json --output-format stream-json --verbose --include-partial-messages --replay-user-messages --permission-prompt-tool stdio --permission-mode "$mode"
if [ "$flag" = session-id ]; then
  set -- "$@" --session-id "$session"
else
  set -- "$@" --resume "$session"
  [ -z "$at" ] || set -- "$@" --resume-session-at "$at"
fi
# Lets the app's Allow all be turned on later in a live run.
if [ "$skippable" = yes ]; then
  set -- "$@" --allow-dangerously-skip-permissions
fi
if [ -n "$model" ]; then
  set -- "$@" --model "$model"
fi
if [ -n "$effort" ]; then
  set -- "$@" --effort "$effort"
fi
if [ -n "$agent" ]; then
  set -- "$@" --agent "$agent"
fi

export CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING=true
export CLAUDE_CODE_ENABLE_TODO_TOOLS=1
runner='mask=$1; shift; p=$1; shift; in=$1; shift; out=$1; shift; err=$1; shift; proj=$1; shift; first=$1; shift; echo "$$" > "$p.tmp" && mv "$p.tmp" "$p" || exit 1; exec 3<>"$in" || exit 1; [ -z "$first" ] || printf "%s\n" "$first" >&3; cd "$proj" || exit 1; case "$mask" in [0-7][0-7][0-7]|0[0-7][0-7][0-7]) umask "$mask" ;; esac; unset CODEWALK_LOCAL CODEWALK_STATE_HOME CODEWALK_SCOPE; exec "$@" <&3 >>"$out" 2>>"$err"'
pidfile="$rdir/.pid"

detach=
killup=unknown
linger=no
if command -v loginctl >/dev/null 2>&1; then
  user=$(id -un 2>/dev/null || printf '%s' "${USER:-}")
  if [ -n "$user" ]; then
    l=$(loginctl show-user "$user" -p Linger 2>/dev/null | sed -n 's/^Linger=//p' | head -n 1 | tr -d '\r ')
    case "$l" in yes|true|1) linger=yes ;; esac
  fi
fi
if command -v busctl >/dev/null 2>&1; then
  out=$(busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager KillUserProcesses 2>/dev/null || true)
  k=$(printf '%s\n' "$out" | sed -n 's/^b[[:space:]]*//p' | head -n 1 | tr -d '\r ')
  case "$k" in true) killup=yes ;; false) killup=no ;; esac
fi
# On this computer the scope takes the place of a unit.
scope=${CODEWALK_SCOPE-}
[ -z "${CODEWALK_LOCAL-}" ] || killup=no
if [ "$killup" = yes ]; then
  if [ "$linger" = yes ] && command -v systemd-run >/dev/null 2>&1; then
    detach=systemd
  else
    fail_run 'KillUserProcesses=yes requires lingering and systemd-run'
  fi
elif [ "$killup" = unknown ] && [ "$linger" = yes ] && command -v systemd-run >/dev/null 2>&1; then
  detach=systemd
elif command -v setsid >/dev/null 2>&1; then
  detach=setsid
elif command -v perl >/dev/null 2>&1; then
  detach=perl
else
  fail_run 'no way to detach the run (no setsid, perl or systemd-run)'
fi

systemd_env_names() {
  env 2>/dev/null | while IFS= read -r line; do
    case "$line" in
      *=*) ;;
      *) continue ;;
    esac
    name=${line%%=*}
    case "$name" in
      ''|[0-9]*|*[!A-Za-z0-9_]*) continue ;;
    esac
    case "$name" in
      PATH|CLAUDE_CONFIG_DIR|ANTHROPIC_*|CLAUDE_CODE_*|HTTP_PROXY|HTTPS_PROXY|NO_PROXY|ALL_PROXY|http_proxy|https_proxy|no_proxy|all_proxy) ;;
      *) continue ;;
    esac
    eval "present=\${$name+x}" 2>/dev/null || continue
    [ "$present" = x ] || continue
    printf '%s\n' "$name"
  done | sort -u
}
launch_with_systemd() {
  if ! systemd-run --help 2>&1 | grep -q -- '--expand-environment'; then
    fail_run 'systemd-run lacks --expand-environment=no; systemd 254 or newer is required'
  fi
  names=$(systemd_env_names || true)
  set -- sh "$mask" "$pidfile" "$rdir/in" "$rdir/out.jsonl" "$rdir/err.log" "$project" "$first" "$@"
  set -- sh -c "$runner" "$@"
  oldifs=$IFS
  set -f
  IFS='
'
  for name in $names; do
    set -- "--setenv=$name" "$@"
  done
  IFS=$oldifs
  set +f
  set -- "--expand-environment=no" "$@"
  set -- systemd-run --user --collect --quiet --unit="codewalk-claude-$run" "$@"
  "$@" </dev/null >/dev/null 2>&1 || fail_run 'systemd-run failed to start claude'
}

if [ "$detach" = systemd ]; then
  launch_with_systemd "$@"
elif [ "$detach" = setsid ]; then
  if command -v nohup >/dev/null 2>&1; then
    $scope setsid nohup sh -c "$runner" sh "$mask" "$pidfile" "$rdir/in" "$rdir/out.jsonl" "$rdir/err.log" "$project" "$first" "$@" </dev/null >/dev/null 2>&1 &
  else
    $scope setsid sh -c "$runner" sh "$mask" "$pidfile" "$rdir/in" "$rdir/out.jsonl" "$rdir/err.log" "$project" "$first" "$@" </dev/null >/dev/null 2>&1 &
  fi
else
  $scope perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV or exit 127' -- sh -c "$runner" sh "$mask" "$pidfile" "$rdir/in" "$rdir/out.jsonl" "$rdir/err.log" "$project" "$first" "$@" </dev/null >/dev/null 2>&1 &
fi

i=0
while [ ! -s "$pidfile" ] && [ "$i" -lt 200 ]; do
  sleep 0.05
  i=$((i + 1))
done
pid=$(cat "$pidfile" 2>/dev/null || true)
rm -f "$pidfile"
case "$pid" in
  ''|*[!0-9]*) fail_run 'claude did not report its pid' ;;
esac
if ! is_alive "$pid"; then
  fail_run 'claude exited during launch'
fi
child_pid=$pid

started=$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date)
{
  printf 'pid=%s\n' "$pid"
  printf 'boot=%s\n' "$boot"
  printf 'session=%s\n' "$session"
  printf 'run=%s\n' "$run"
  printf 'started=%s\n' "$started"
  printf 'mode=%s\n' "$mode"
} > "$rdir/meta.tmp" || fail_run 'cannot write meta'
mv "$rdir/meta.tmp" "$rdir/meta" || fail_run 'cannot write meta'
created=0
watchdog_minutes=${CODEWALK_CLAUDE_WATCHDOG_MINUTES:-1440}
case "$watchdog_minutes" in
  ''|*[!0-9]*) watchdog_minutes=1440 ;;
esac
watchdog_interval=${CODEWALK_CLAUDE_WATCHDOG_INTERVAL:-60}
watcher='pid=$1; in=$2; out=$3; minutes=$4; interval=$5
while kill -0 "$pid" 2>/dev/null; do
  in_old=0
  out_old=0
  if [ ! -f "$in" ] || [ ! -f "$out" ]; then
    if [ ! -f "$in" ] || [ -n "$(find "$in" -mmin +"$minutes" 2>/dev/null)" ]; then
      in_old=1
    fi
    if [ ! -f "$out" ] || [ -n "$(find "$out" -mmin +"$minutes" 2>/dev/null)" ]; then
      out_old=1
    fi
  else
    old=$(find "$in" "$out" -mmin +"$minutes" 2>/dev/null || true)
    case "$old" in *"$in"*) in_old=1 ;; esac
    case "$old" in *"$out"*) out_old=1 ;; esac
  fi
  if [ "$in_old" = 1 ] && [ "$out_old" = 1 ]; then
    kill -TERM "$pid" 2>/dev/null || true
    break
  fi
  sleep "$interval"
done'
if [ "$detach" = systemd ]; then
  systemd-run --user --collect --quiet --expand-environment=no --unit="codewalk-claude-watch-$run" sh -c "$watcher" sh "$pid" "$rdir/in.jsonl" "$rdir/out.jsonl" "$watchdog_minutes" "$watchdog_interval" </dev/null >/dev/null 2>&1 || true
elif command -v setsid >/dev/null 2>&1; then
  $scope setsid sh -c "$watcher" sh "$pid" "$rdir/in.jsonl" "$rdir/out.jsonl" "$watchdog_minutes" "$watchdog_interval" </dev/null >/dev/null 2>&1 &
elif command -v perl >/dev/null 2>&1; then
  $scope perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV or exit 127' -- sh -c "$watcher" sh "$pid" "$rdir/in.jsonl" "$rdir/out.jsonl" "$watchdog_minutes" "$watchdog_interval" </dev/null >/dev/null 2>&1 &
else
  nohup sh -c "$watcher" sh "$pid" "$rdir/in.jsonl" "$rdir/out.jsonl" "$watchdog_minutes" "$watchdog_interval" </dev/null >/dev/null 2>&1 &
fi
release_lock
printf '{"run":"%s","pid":%s,"boot":"%s"}\n' "$run" "$pid" "$boot"
''';

/// Follows `out.jsonl` from a byte offset. When the run changed or the file
/// is shorter than the offset, prints the resync marker and exits 5.
const claudeFollowScript = r'''set -u
if [ "$#" -lt 3 ]; then
  exit 64
fi
rdir=$1
run=$2
offset=$3

case "$offset" in
  ''|*[!0-9]*) exit 64 ;;
esac
root="${CODEWALK_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}}/codewalk/claude"
is_uuid() {
  [ "${#1}" -eq 36 ] || return 1
  case "$1" in
    *[!0-9a-fA-F-]*) return 1 ;;
  esac
  printf '%s\n' "$1" | grep -Eq '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
}
case "$rdir" in
  "$root"/*/*) ;;
  *) exit 64 ;;
esac
rest=${rdir#"$root"/}
path_session=${rest%%/*}
path_run=${rest#*/}
case "$path_run" in
  */*) exit 64 ;;
esac
is_uuid "$path_session" || exit 64
is_uuid "$path_run" || exit 64
[ "$rdir" = "$root/$path_session/$path_run" ] || exit 64
meta="$rdir/meta"
out="$rdir/out.jsonl"
resync() {
  printf '{"codewalk":"resync"}\n'
  exit 5
}
[ -f "$meta" ] || resync
actual=$(sed -n 's/^run=//p' "$meta" | head -n 1 | tr -d '\r')
[ "$actual" = "$run" ] || resync
[ -f "$out" ] || resync
size=$(wc -c < "$out" | tr -d ' \t\r\n')
[ "$size" -ge "$offset" ] || resync
next=$((offset + 1))
exec tail -c "+$next" -f "$out"
''';

/// Reports a run's meta, liveness and log size as one JSON object.
const claudeStateScript = r'''set -u
if [ "$#" -lt 1 ]; then
  exit 64
fi
rdir=$1
root="${CODEWALK_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}}/codewalk/claude"
is_uuid() {
  [ "${#1}" -eq 36 ] || return 1
  case "$1" in
    *[!0-9a-fA-F-]*) return 1 ;;
  esac
  printf '%s\n' "$1" | grep -Eq '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
}
case "$rdir" in
  "$root"/*/*) ;;
  *) exit 64 ;;
esac
rest=${rdir#"$root"/}
path_session=${rest%%/*}
path_run=${rest#*/}
case "$path_run" in
  */*) exit 64 ;;
esac
is_uuid "$path_session" || exit 64
is_uuid "$path_run" || exit 64
[ "$rdir" = "$root/$path_session/$path_run" ] || exit 64
meta_get() {
  [ -f "$1" ] || return 0
  sed -n "s/^$2=//p" "$1" 2>/dev/null | head -n 1 | tr -d '\r'
}
boot_id() {
  if [ -r /proc/sys/kernel/random/boot_id ]; then
    tr -cd 'A-Za-z0-9_.:-' < /proc/sys/kernel/random/boot_id
  else
    sysctl -n kern.boottime 2>/dev/null | tr -cd 'A-Za-z0-9_.:,={}-'
  fi
}
json_escape() {
  printf '%s' "$1" | awk 'BEGIN { ORS = "" } {
    gsub(/\\/, "\\\\")
    gsub(/"/, "\\\"")
    gsub(/\t/, "\\t")
    gsub(/\r/, "\\r")
    if (NR > 1) printf "\\n"
    printf "%s", $0
  }'
}
outsize=0
if [ -f "$rdir/out.jsonl" ]; then
  outsize=$(wc -c < "$rdir/out.jsonl" | tr -d ' \t\r\n')
fi
insize=0
if [ -f "$rdir/in.jsonl" ]; then
  insize=$(wc -c < "$rdir/in.jsonl" | tr -d ' \t\r\n')
fi
meta="$rdir/meta"
if [ ! -f "$meta" ]; then
  printf '{"meta":null,"alive":false,"outSize":%s,"inSize":%s,"reason":"missing-meta"}\n' "$outsize" "$insize"
  exit 4
fi
pid=$(meta_get "$meta" pid)
boot=$(meta_get "$meta" boot)
session=$(meta_get "$meta" session)
run=$(meta_get "$meta" run)
started=$(meta_get "$meta" started)
mode=$(meta_get "$meta" mode)
parent=$(basename "$(dirname "$rdir")")
base=$(basename "$rdir")
current=$(boot_id)
alive=false
case "$pid" in
  ''|*[!0-9]*) ;;
  *)
    if kill -0 "$pid" 2>/dev/null && [ "$boot" = "$current" ] && [ "$session" = "$parent" ] && [ "$run" = "$base" ]; then
      alive=true
    fi
    ;;
esac
pid_json=null
case "$pid" in
  ''|*[!0-9]*) ;;
  *) pid_json=$pid ;;
esac
printf '{"meta":{"pid":%s,"boot":"%s","session":"%s","run":"%s","started":"%s","mode":"%s"},"alive":%s,"outSize":%s,"inSize":%s}\n' \
  "$pid_json" "$(json_escape "$boot")" "$(json_escape "$session")" "$(json_escape "$run")" \
  "$(json_escape "$started")" "$(json_escape "$mode")" "$alive" "$outsize" "$insize"
''';

/// Sends SIGTERM only when pid, boot id and session all match.
const claudeStopScript = r'''set -u
if [ "$#" -lt 2 ]; then
  exit 64
fi
rdir=$1
session=$2
root="${CODEWALK_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}}/codewalk/claude"
is_uuid() {
  [ "${#1}" -eq 36 ] || return 1
  case "$1" in
    *[!0-9a-fA-F-]*) return 1 ;;
  esac
  printf '%s\n' "$1" | grep -Eq '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
}
meta_get() {
  [ -f "$1" ] || return 0
  sed -n "s/^$2=//p" "$1" 2>/dev/null | head -n 1 | tr -d '\r'
}
boot_id() {
  if [ -r /proc/sys/kernel/random/boot_id ]; then
    tr -cd 'A-Za-z0-9_.:-' < /proc/sys/kernel/random/boot_id
  else
    sysctl -n kern.boottime 2>/dev/null | tr -cd 'A-Za-z0-9_.:,={}-'
  fi
}
refuse() {
  printf '{"stopped":false,"reason":"%s"}\n' "$1"
  exit "${2:-4}"
}
is_uuid "$session" || exit 64
case "$rdir" in
  "$root"/*/*) ;;
  *) exit 64 ;;
esac
rest=${rdir#"$root"/}
path_session=${rest%%/*}
path_run=${rest#*/}
case "$path_run" in
  */*) exit 64 ;;
esac
is_uuid "$path_session" || exit 64
is_uuid "$path_run" || exit 64
[ "$rdir" = "$root/$path_session/$path_run" ] || exit 64
meta="$rdir/meta"
[ -f "$meta" ] || refuse missing-meta
pid=$(meta_get "$meta" pid)
boot=$(meta_get "$meta" boot)
meta_session=$(meta_get "$meta" session)
meta_run=$(meta_get "$meta" run)
case "$pid" in
  ''|*[!0-9]*) refuse not-running ;;
esac
kill -0 "$pid" 2>/dev/null || refuse not-running
if [ "$meta_session" != "$session" ] || [ "$path_session" != "$session" ] || [ "$meta_run" != "$path_run" ]; then
  refuse session-mismatch
fi
current=$(boot_id)
[ "$boot" = "$current" ] || refuse boot-mismatch
if [ "$#" -ge 3 ] && [ -n "$3" ]; then
  case "$3" in
    ''|*[!0-9]*) exit 64 ;;
  esac
  if [ -f "$rdir/in.jsonl" ]; then
    insize=$(wc -c < "$rdir/in.jsonl" | tr -d ' \t\r\n')
    case "$insize" in
      ''|*[!0-9]*) ;;
      *)
        if [ "$insize" -gt "$3" ]; then
          printf '{"stopped":false,"reason":"input-grown"}\n'
          exit 6
        fi
        ;;
    esac
  fi
fi
if ! kill -TERM "$pid" 2>/dev/null; then
  refuse kill-failed 1
fi
printf '{"stopped":true,"pid":%s,"signal":"TERM"}\n' "$pid"
''';

/// Lists every run directory with its meta and liveness, and the log size of
/// the live ones. It runs at each opening and launch over all the runs of a
/// week, so the loop starts no process for an ended run (#760).
const claudeRunsScript = r'''set -u
root="${CODEWALK_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}}/codewalk/claude"
boot_id() {
  if [ -r /proc/sys/kernel/random/boot_id ]; then
    tr -cd 'A-Za-z0-9_.:-' < /proc/sys/kernel/random/boot_id
  else
    sysctl -n kern.boottime 2>/dev/null | tr -cd 'A-Za-z0-9_.:,={}-'
  fi
}
# Sets q to the text of $1 inside a JSON string.
quote() {
  case "$1" in
    *[\\\"]*|*[[:cntrl:]]*)
      q=$(printf '%s' "$1" | awk 'BEGIN { ORS = "" } {
        gsub(/\\/, "\\\\")
        gsub(/"/, "\\\"")
        gsub(/\t/, "\\t")
        gsub(/\r/, "\\r")
        if (NR > 1) printf "\\n"
        printf "%s", $0
      }')
      ;;
    *) q=$1 ;;
  esac
}
current=$(boot_id)
cr=$(printf '\r')
printf '{"runs":['
comma=
for meta in "$root"/*/*/meta; do
  [ -f "$meta" ] || continue
  dir=${meta%/meta}
  run=${dir##*/}
  session=${dir%/*}
  session=${session##*/}
  pid= boot= m_session= m_run= started= mode=
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%"$cr"}
    case "$line" in
      pid=*) : "${pid:=${line#*=}}" ;;
      boot=*) : "${boot:=${line#*=}}" ;;
      session=*) : "${m_session:=${line#*=}}" ;;
      run=*) : "${m_run:=${line#*=}}" ;;
      started=*) : "${started:=${line#*=}}" ;;
      mode=*) : "${mode:=${line#*=}}" ;;
    esac
  done < "$meta"
  alive=false
  outsize=0
  case "$pid" in
    ''|*[!0-9]*) pid=null ;;
    *)
      if [ "$boot" = "$current" ] && [ "$m_session" = "$session" ] && [ "$m_run" = "$run" ] && kill -0 "$pid" 2>/dev/null; then
        alive=true
        if [ -f "$dir/out.jsonl" ]; then
          outsize=$(wc -c < "$dir/out.jsonl" | tr -d ' \t\r\n')
        fi
      fi
      ;;
  esac
  quote "$dir"
  printf '%s{"dir":"%s"' "$comma" "$q"
  quote "$session"
  printf ',"session":"%s"' "$q"
  quote "$run"
  printf ',"run":"%s","meta":{"pid":%s' "$q" "$pid"
  quote "$boot"
  printf ',"boot":"%s"' "$q"
  quote "$m_session"
  printf ',"session":"%s"' "$q"
  quote "$m_run"
  printf ',"run":"%s"' "$q"
  quote "$started"
  printf ',"started":"%s"' "$q"
  quote "$mode"
  printf ',"mode":"%s"},"alive":%s,"outSize":%s}' "$q" "$alive" "$outsize"
  comma=,
done
printf ']}\n'
''';

/// Deletes dead run directories with no entry modified in the last 7 days.
const claudePruneScript = r'''set -u
root="${CODEWALK_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}}/codewalk/claude"
is_uuid() {
  [ "${#1}" -eq 36 ] || return 1
  case "$1" in
    *[!0-9a-fA-F-]*) return 1 ;;
  esac
  printf '%s\n' "$1" | grep -Eq '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
}
meta_get() {
  [ -f "$1" ] || return 0
  sed -n "s/^$2=//p" "$1" 2>/dev/null | head -n 1 | tr -d '\r'
}
boot_id() {
  if [ -r /proc/sys/kernel/random/boot_id ]; then
    tr -cd 'A-Za-z0-9_.:-' < /proc/sys/kernel/random/boot_id
  else
    sysctl -n kern.boottime 2>/dev/null | tr -cd 'A-Za-z0-9_.:,={}-'
  fi
}
json_escape() {
  printf '%s' "$1" | awk 'BEGIN { ORS = "" } {
    gsub(/\\/, "\\\\")
    gsub(/"/, "\\\"")
    gsub(/\t/, "\\t")
    gsub(/\r/, "\\r")
    if (NR > 1) printf "\\n"
    printf "%s", $0
  }'
}
current=$(boot_id)
printf '{"pruned":['
first=1
kept=0
for dir in "$root"/*/*; do
  [ -d "$dir" ] || continue
  run=$(basename "$dir")
  session=$(basename "$(dirname "$dir")")
  is_uuid "$run" || continue
  is_uuid "$session" || continue
  alive=false
  meta="$dir/meta"
  if [ -f "$meta" ]; then
    pid=$(meta_get "$meta" pid)
    boot=$(meta_get "$meta" boot)
    m_session=$(meta_get "$meta" session)
    m_run=$(meta_get "$meta" run)
    case "$pid" in
      ''|*[!0-9]*) ;;
      *)
        if kill -0 "$pid" 2>/dev/null && [ "$boot" = "$current" ] && [ "$m_session" = "$session" ] && [ "$m_run" = "$run" ]; then
          alive=true
        fi
        ;;
    esac
  fi
  if [ "$alive" = true ]; then
    kept=$((kept + 1))
    continue
  fi
  recent=$(find "$dir" -mtime -7 2>/dev/null | head -n 1 || true)
  if [ -n "$recent" ]; then
    kept=$((kept + 1))
    continue
  fi
  if rm -rf "$dir" 2>/dev/null; then
    if [ "$first" = 1 ]; then
      first=0
    else
      printf ','
    fi
    printf '"%s"' "$(json_escape "$dir")"
  else
    kept=$((kept + 1))
  fi
done
printf '],"kept":%s}\n' "$kept"
''';

/// Runs `claude agents --json --all` with the installed CLI.
const claudeAgentsScript = r'''set -u
if [ "$#" -lt 1 ]; then
  exit 64
fi
claude=$1
case "$claude" in
  /*) ;;
  *) exit 64 ;;
esac
[ -x "$claude" ] || { echo 'claude is not executable' >&2; exit 127; }
unset CODEWALK_LOCAL CODEWALK_STATE_HOME CODEWALK_SCOPE
exec "$claude" agents --json --all
''';

/// Locates one transcript for a validated session UUID without reading its
/// contents: `projects/*/<id>.jsonl`, or the subagent transcript when asked.
///
/// Arguments: config root (absolute), session UUID, `main` or `subagent`.
/// Prints one JSON line with the relative path and size; exits 4 when absent.
const claudeLocateScript = r'''set -u
if [ "$#" -lt 3 ]; then
  exit 64
fi
root=$1
session=$2
kind=$3
case "$root" in
  /*) ;;
  *) exit 64 ;;
esac
root=${root%/}
[ -n "$root" ] || root=/

is_uuid() {
  [ "${#1}" -eq 36 ] || return 1
  case "$1" in
    *[!0-9a-fA-F-]*) return 1 ;;
  esac
  printf '%s\n' "$1" | grep -Eq '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
}

is_token() {
  [ "${#1}" -le 200 ] || return 1
  case "$1" in
    *[!A-Za-z0-9._:-]*) return 1 ;;
  esac
  case "$1" in
    *[!.]*) ;;
    *) return 1 ;;
  esac
  return 0
}

json_escape() {
  printf '%s' "$1" | awk 'BEGIN { ORS = "" } {
    gsub(/\\/, "\\\\")
    gsub(/"/, "\\\"")
    gsub(/\t/, "\\t")
    gsub(/\r/, "\\r")
    if (NR > 1) printf "\\n"
    printf "%s", $0
  }'
}

case "$kind" in
  main) is_uuid "$session" || exit 64 ;;
  subagent) is_uuid "$session" || is_token "$session" || exit 64 ;;
  *) exit 64 ;;
esac

emit_file() {
  f=$1
  [ -f "$f" ] || return 1
  [ -L "$f" ] && return 1
  rel=${f#"$root"/}
  size=$(stat -c %s "$f" 2>/dev/null || stat -f %z "$f" 2>/dev/null || wc -c < "$f" 2>/dev/null)
  size=$(printf '%s' "$size" | tr -d ' \t\r\n')
  case "$size" in
    ''|*[!0-9]*) return 1 ;;
  esac
  printf '{"path":"%s","size":%s}\n' "$(json_escape "$rel")" "$size"
  return 0
}

if [ "$kind" = main ]; then
  for f in "$root"/projects/*/"$session.jsonl"; do
    if emit_file "$f"; then
      exit 0
    fi
  done
else
  for f in \
    "$root"/projects/*/*/subagents/"agent-$session.jsonl" \
    "$root"/projects/*/*/subagents/*/"agent-$session.jsonl" \
    "$root"/projects/*/*/subagents/*/*/"agent-$session.jsonl"; do
    if emit_file "$f"; then
      exit 0
    fi
  done
fi
exit 4
''';

/// Lists main transcripts newest first. Each JSON header is followed by the
/// raw head and tail bytes. A page includes all files tied at its final mtime
/// so the caller can apply the transcript's creation-time tie-breaker.
///
/// Arguments: config root (absolute), optional limit (0 = all), an optional
/// exclusive whole-second mtime boundary, and an optional mode: `full`
/// (default) or `projects`, which reads only the start of each file for its
/// cwd and emits no tail.
const claudeSessionsScript = r'''set -u
root=${1-}
limit=${2-0}
before=${3-}
mode=${4-full}
case "$limit" in ''|*[!0-9]*) exit 64 ;; esac
case "$before" in *[!0-9]*) exit 64 ;; esac
case "$mode" in full|projects) ;; *) exit 64 ;; esac
case "$root" in
  /*) ;;
  *) exit 64 ;;
esac
root=${root%/}
export LC_ALL=C
nl='
'

json_escape() {
  case "$1" in
    *[\"\\]*|*[[:cntrl:]]*)
      esc_trailing=0
      case "$1" in *"$nl") esc_trailing=1 ;; esac
      json_out=$(printf '%s' "$1" | awk -v trailing="$esc_trailing" '
        BEGIN {
          for (i = 1; i < 32; i++) ord[sprintf("%c", i)] = i
        }
        {
          if (NR > 1) printf "\\n"
          out = ""
          for (i = 1; i <= length($0); i++) {
            c = substr($0, i, 1)
            if (c == "\\") out = out "\\\\"
            else if (c == "\"") out = out "\\\""
            else if (c == "\t") out = out "\\t"
            else if (c == "\r") out = out "\\r"
            else if ((c in ord) && ord[c] < 32)
              out = out sprintf("\\u%04x", ord[c])
            else out = out c
          }
          printf "%s", out
        }
        END { if (trailing) printf "\\n" }
      ')
      ;;
    *) json_out=$1 ;;
  esac
}

root_real=$(cd -- "$root" 2>/dev/null && pwd -P && printf x) || root_real=''
root_real=${root_real%x}
root_real=${root_real%?}
projects_root="$root_real/projects"
# A directory the read script accepts: its resolved path must stay inside the
# resolved root's projects directory, as claudeReadScript checks.
dir_allowed() {
  [ -n "$root_real" ] || return 1
  [ -d "$1" ] || return 1
  pdir=$(cd -- "$1" 2>/dev/null && pwd -P && printf x) || return 1
  pdir=${pdir%x}
  pdir=${pdir%?}
  case "$pdir" in
    "$projects_root"|"$projects_root"/*) return 0 ;;
  esac
  return 1
}

metadata_loop() {
  for d in "$root"/projects/*; do
    rel=${d#"$root"/}
    case "$rel" in *"$nl"*) continue ;; esac
    dir_allowed "$d" || continue
    for f in "$d"/*.jsonl; do
      rel=${f#"$root"/}
      case "$rel" in *"$nl"*) continue ;; esac
      [ -f "$f" ] && [ ! -L "$f" ] || continue
      if [ "$gnu_stat" = 1 ]; then
        pair=$(stat -c '%Y %s' "$f" 2>/dev/null) || continue
      else
        pair=$(stat -f '%m %z' "$f" 2>/dev/null) || continue
      fi
      mtime=${pair%% *}
      case "$mtime" in -*) mtime=0 ;; esac
      if [ -n "$before" ] && [ "$mtime" -ge "$before" ]; then continue; fi
      size=${pair#* }
      # Escape record separators without changing spaces, tabs or backslashes.
      case "$rel" in
        *\\*)
          rel=$(printf '%s' "$rel" | od -An -v -to1 |
            awk 'BEGIN { ORS = "" } { for (i = 1; i <= NF; i++) printf "\\0%s", $i }')
          ;;
      esac
      printf '%s %s %s\n' "$mtime" "$size" "$rel"
    done
  done
}

metadata_find() {
  set --
  for d in "$root"/projects/*; do
    rel=${d#"$root"/}
    case "$rel" in *"$nl"*) continue ;; esac
    dir_allowed "$d" || continue
    set -- "$@" "$d"
  done
  [ "$#" -gt 0 ] || return 0
  find -L "$@" -mindepth 1 -maxdepth 1 -type f -name '*.jsonl' \
    ! -xtype l -printf '%T@ %s %p\0' 2>/dev/null |
    awk -v root="$root" -v before="$before" -v nl="$nl" '
      BEGIN {
        RS = "\0"
        for (i = 1; i < 256; i++) ord[sprintf("%c", i)] = i
      }
      length($0) == 0 { next }
      {
        line = $0
        if (!match(line, /^-?[0-9]+(\.[0-9]+)? /)) next
        stamp = substr(line, 1, RLENGTH - 1)
        line = substr(line, RLENGTH + 1)
        if (!match(line, /^[0-9]+ /)) next
        size = substr(line, 1, RLENGTH - 1)
        path = substr(line, RLENGTH + 1)
        mtime = (stamp + 0 < 0) ? 0 : int(stamp + 0)
        if (before != "" && mtime >= before + 0) next
        rel = substr(path, length(root) + 2)
        if (index(rel, nl) > 0) next
        if (rel ~ /[\\]/) {
          out = ""
          for (i = 1; i <= length(rel); i++) {
            out = out sprintf("\\0%03o", ord[substr(rel, i, 1)] + 0)
          }
          rel = out
        }
        printf "%d %d %s\n", mtime, size + 0, rel
      }
    '
}

gnu_stat=0
if stat -c %s "$root/" >/dev/null 2>&1; then gnu_stat=1; fi
gnu_find=0
if find "$root/" -maxdepth 0 -printf '' >/dev/null 2>&1; then gnu_find=1; fi
if [ "$gnu_find" = 1 ]; then
  metadata_find
else
  metadata_loop
fi | sort -k1,1nr | (
  emitted=0
  boundary=
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    mtime=${row%% *}
    if [ "$limit" -gt 0 ] && [ "$emitted" -ge "$limit" ] &&
       [ "$mtime" != "$boundary" ]; then break; fi
    rest=${row#* }
    size=${rest%% *}
    rel=${rest#* }
    case "$rel" in \\*) rel=$(printf '%b' "$rel") ;; esac
    f=$root/$rel
    json_escape "$rel"
    path=$json_out
    # Open both readers before writing the header so a concurrently removed
    # transcript cannot invalidate frames for its neighbors.
    if [ -f "$f" ] && [ ! -L "$f" ] && {
      hsize=$size
      tsize=0
      if [ "$mode" = projects ]; then
        if [ "$hsize" -gt 8192 ]; then hsize=8192; fi
      elif [ "$size" -gt 65536 ]; then
        hsize=65536
        tsize=65536
      fi
      printf '{"path":"%s","size":%s,"mtimeMs":%s,"head":%s,"tail":%s}\n' \
        "$path" "$size" "$((mtime * 1000))" "$hsize" "$tsize"
      head -c "$hsize" <&3 || exit 1
      if [ "$tsize" -gt 0 ]; then tail -c "$tsize" <&4 || exit 1; fi
    } 3< "$f" 4< "$f"; then
      :
    else
      # Keep the file's place in the page if it disappeared after stat.
      printf '{"path":"%s","size":0,"mtimeMs":%s,"head":0,"tail":0}\n' \
        "$path" "$((mtime * 1000))"
    fi
    emitted=$((emitted + 1))
    boundary=$mtime
  done
)
''';

/// Prints exactly [offset, offset + length) bytes of a transcript.
///
/// Arguments: config root, path relative to the root under `projects/`,
/// offset, length. Refuses paths outside `<root>/projects/`, any `..` or `.`
/// component, and symlinks; exits 64 on a refused path, 4 on a missing file.
const claudeReadScript = r'''set -u
if [ "$#" -lt 4 ]; then
  exit 64
fi
root=$1
rel=$2
offset=$3
length=$4

case "$root" in
  /*) ;;
  *) exit 64 ;;
esac
case "$offset" in
  ''|*[!0-9]*) exit 64 ;;
esac
case "$length" in
  ''|*[!0-9]*) exit 64 ;;
esac
case "$rel" in
  projects/*) ;;
  *) exit 64 ;;
esac
case "/$rel/" in
  *//*|*/../*|*/./*) exit 64 ;;
esac
case "$rel" in
  *'
'*) exit 64 ;;
esac
root_real=$(cd -- "$root" 2>/dev/null && pwd -P && printf x) || exit 64
root_real=${root_real%x}
root_real=${root_real%?}
projects="$root_real/projects"
target="$root_real/$rel"
parent=$(dirname "$target")
base=$(basename "$target")
pdir=$(cd -- "$parent" 2>/dev/null && pwd -P && printf x) || exit 4
pdir=${pdir%x}
pdir=${pdir%?}
case "$pdir" in
  "$projects"|"$projects"/*) ;;
  *) exit 64 ;;
esac
file="$pdir/$base"
[ -L "$file" ] && exit 64
[ -f "$file" ] || exit 4
if [ "$length" -eq 0 ]; then
  exit 0
fi
start=$((offset + 1))
tail -c "+$start" "$file" 2>/dev/null | head -c "$length" 2>/dev/null
exit 0
''';

/// Whether [value] is a canonical UUID, as required for session and run ids.
bool isClaudeUuid(String value) => RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
).hasMatch(value);

final _tokenPattern = RegExp(r'^[A-Za-z0-9._:-]{1,200}$');

/// Whether [value] is safe as a request id argument to the write script.
bool isClaudeToken(String value) =>
    _tokenPattern.hasMatch(value) && !RegExp(r'^\.+$').hasMatch(value);

final _launchTokenPattern = RegExp(r'^[A-Za-z0-9._:@/\[\]-]{1,200}$');

/// Whether [value] is a safe model id or agent name for the launch script.
bool isClaudeLaunchToken(String value) =>
    !value.startsWith('-') && _launchTokenPattern.hasMatch(value);
