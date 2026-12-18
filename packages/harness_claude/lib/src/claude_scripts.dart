/// POSIX `sh` scripts sent to the server, plus the validation and quoting
/// rules they rely on. User data never enters a script text: it travels as a
/// single-quoted argument or on stdin, and only after validation here and in
/// the script itself.
library;

/// Claude Code CLI versions and values CodeWalk accepts.
const claudeMinimumVersion = '2.1.322';

/// Launch selections accept safe CLI tokens; the live catalog names models
/// and agents, and the CLI accepts custom names. Efforts and permission modes
/// stay fixed sets.
const claudeLaunchEfforts = {'low', 'medium', 'high', 'xhigh', 'max'};

/// Native permission modes offered by CodeWalk. `bypassPermissions` stays
/// hidden in this release.
const claudeLaunchModes = {'default', 'acceptEdits', 'plan', 'auto'};

/// What the server probe reports before a connection is accepted.
const claudeProbeScript = r'''set -u
root="${XDG_STATE_HOME:-$HOME/.local/state}/codewalk/claude"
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
printf '"stateRoot":"%s",' "$(json_escape "$root")"
printf '"configRoot":"%s"' "$(json_escape "$config")"
printf '}\n'
''';

/// Launches one detached `claude -p` run and prints one JSON line with the
/// run id, pid and boot id.
///
/// Arguments: claude path, session uuid, run uuid, `session-id` or `resume`,
/// permission mode, model (empty: none), effort (empty: none), agent (empty:
/// none), project directory.
const claudeLaunchScript = r'''set -u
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
root="${XDG_STATE_HOME:-$HOME/.local/state}/codewalk/claude"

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
case "$flag" in
  session-id|resume) ;;
  *) echo 'invalid session flag' >&2; exit 64 ;;
esac
case "$mode" in
  default|acceptEdits|plan|auto) ;;
  *) echo 'invalid permission mode' >&2; exit 64 ;;
esac
case "$model" in
  '') ;;
  *) is_token "$model" || { echo 'invalid model' >&2; exit 64; } ;;
esac
case "$effort" in
  ''|low|medium|high|xhigh|max) ;;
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
release_lock() {
  if [ -n "$LOCK_DIR" ]; then
    rm -f "$LOCK_DIR/pid" "$LOCK_DIR/boot"
    rmdir "$LOCK_DIR" 2>/dev/null || rm -rf "$LOCK_DIR"
    LOCK_DIR=
  fi
}
trap 'release_lock' 0

acquire_lock() {
  l=$1
  n=0
  missing=0
  while [ "$n" -lt 200 ]; do
    if mkdir "$l" 2>/dev/null; then
      printf '%s\n' "$$" > "$l/pid"
      printf '%s\n' "$boot" > "$l/boot"
      LOCK_DIR=$l
      return 0
    fi
    lp=$(cat "$l/pid" 2>/dev/null || true)
    lb=$(cat "$l/boot" 2>/dev/null || true)
    if [ -z "$lp" ]; then
      missing=$((missing + 1))
      if [ "$missing" -lt 20 ]; then
        sleep 0.05
        n=$((n + 1))
        continue
      fi
    elif kill -0 "$lp" 2>/dev/null && { [ -z "$lb" ] || [ "$lb" = "$boot" ]; }; then
      missing=0
      sleep 0.05
      n=$((n + 1))
      continue
    fi
    if mkdir "$l.reap" 2>/dev/null; then
      printf '%s\n' "$$" > "$l.reap/pid"
      printf '%s\n' "$boot" > "$l.reap/boot"
      np=$(cat "$l/pid" 2>/dev/null || true)
      nb=$(cat "$l/boot" 2>/dev/null || true)
      if [ "$np" = "$lp" ] && [ "$nb" = "$lb" ]; then
        rm -rf "$l" 2>/dev/null || true
      fi
      rm -f "$l.reap/pid" "$l.reap/boot"
      rmdir "$l.reap" 2>/dev/null || rm -rf "$l.reap" 2>/dev/null || true
    else
      rp=$(cat "$l.reap/pid" 2>/dev/null || true)
      rb=$(cat "$l.reap/boot" 2>/dev/null || true)
      reap_dead=0
      case "$rp" in
        ''|*[!0-9]*) reap_dead=1 ;;
        *)
          if ! kill -0 "$rp" 2>/dev/null || { [ -n "$rb" ] && [ "$rb" != "$boot" ]; }; then
            reap_dead=1
          fi
          ;;
      esac
      if [ "$reap_dead" = 1 ] || [ -n "$(find "$l.reap" -prune -mmin +0.5 2>/dev/null)" ]; then
        rm -rf "$l.reap" 2>/dev/null || true
      fi
    fi
    missing=0
    sleep 0.01
    n=$((n + 1))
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
fail_run() {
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
: > "$rdir/in.jsonl" || fail_run 'cannot create input journal'
: > "$rdir/err.log" || fail_run 'cannot create error log'

set -- "$claude" -p --input-format stream-json --output-format stream-json --verbose --include-partial-messages --replay-user-messages --permission-prompt-tool stdio --permission-mode "$mode"
if [ "$flag" = session-id ]; then
  set -- "$@" --session-id "$session"
else
  set -- "$@" --resume "$session"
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
runner='p=$1; shift; in=$1; shift; out=$1; shift; err=$1; shift; proj=$1; shift; echo "$$" > "$p.tmp" && mv "$p.tmp" "$p" || exit 1; exec 3<>"$in" || exit 1; cd "$proj" || exit 1; exec "$@" <&3 >>"$out" 2>>"$err"'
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

launch_with_systemd() {
  set -- sh "$pidfile" "$rdir/in" "$rdir/out.jsonl" "$rdir/err.log" "$project" "$@"
  set -- sh -c "$runner" "$@"
  envs=$(env 2>/dev/null || true)
  oldifs=$IFS
  set -f
  IFS='
'
  for line in $envs; do
    name=${line%%=*}
    val=${line#*=}
    case "$name" in
      PATH|CLAUDE_CONFIG_DIR|ANTHROPIC_*|CLAUDE_CODE_*|HTTP_PROXY|HTTPS_PROXY|NO_PROXY|ALL_PROXY|http_proxy|https_proxy|no_proxy|all_proxy)
        set -- "--setenv=$name=$val" "$@"
        ;;
    esac
  done
  IFS=$oldifs
  set +f
  set -- systemd-run --user --collect --quiet --unit="codewalk-claude-$run" "$@"
  "$@" </dev/null >/dev/null 2>&1 || fail_run 'systemd-run failed to start claude'
}

if [ "$detach" = systemd ]; then
  launch_with_systemd "$@"
elif [ "$detach" = setsid ]; then
  if command -v nohup >/dev/null 2>&1; then
    setsid nohup sh -c "$runner" sh "$pidfile" "$rdir/in" "$rdir/out.jsonl" "$rdir/err.log" "$project" "$@" </dev/null >/dev/null 2>&1 &
  else
    setsid sh -c "$runner" sh "$pidfile" "$rdir/in" "$rdir/out.jsonl" "$rdir/err.log" "$project" "$@" </dev/null >/dev/null 2>&1 &
  fi
else
  perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV or exit 127' -- sh -c "$runner" sh "$pidfile" "$rdir/in" "$rdir/out.jsonl" "$rdir/err.log" "$project" "$@" </dev/null >/dev/null 2>&1 &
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
  systemd-run --user --collect --quiet --unit="codewalk-claude-watch-$run" sh -c "$watcher" sh "$pid" "$rdir/in.jsonl" "$rdir/out.jsonl" "$watchdog_minutes" "$watchdog_interval" </dev/null >/dev/null 2>&1 || true
elif command -v setsid >/dev/null 2>&1; then
  setsid sh -c "$watcher" sh "$pid" "$rdir/in.jsonl" "$rdir/out.jsonl" "$watchdog_minutes" "$watchdog_interval" </dev/null >/dev/null 2>&1 &
elif command -v perl >/dev/null 2>&1; then
  perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV or exit 127' -- sh -c "$watcher" sh "$pid" "$rdir/in.jsonl" "$rdir/out.jsonl" "$watchdog_minutes" "$watchdog_interval" </dev/null >/dev/null 2>&1 &
else
  nohup sh -c "$watcher" sh "$pid" "$rdir/in.jsonl" "$rdir/out.jsonl" "$watchdog_minutes" "$watchdog_interval" </dev/null >/dev/null 2>&1 &
fi
release_lock
printf '{"run":"%s","pid":%s,"boot":"%s"}\n' "$run" "$pid" "$boot"
''';

/// Stages a line, checks its byte length and single trailing newline, then
/// appends it to the run journal and copies it into the FIFO under the run
/// lock from a detached writer.
///
/// Arguments: run directory, byte length, `line` or `answer`, request id for
/// answers (empty otherwise). The line arrives on stdin. Exit 2: rejected
/// (nothing written); 3: answer already journaled; 4: run is not alive.
const claudeWriteScript = r'''set -u
umask 077
if [ "$#" -lt 4 ]; then
  exit 64
fi
rdir=$1
len=$2
kind=$3
rid=$4
root="${XDG_STATE_HOME:-$HOME/.local/state}/codewalk/claude"

is_uuid() {
  [ "${#1}" -eq 36 ] || return 1
  case "$1" in
    *[!0-9a-fA-F-]*) return 1 ;;
  esac
  printf '%s\n' "$1" | grep -Eq '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
}

case "$len" in
  ''|*[!0-9]*) exit 64 ;;
esac
case "$kind" in
  line) ;;
  answer)
    case "$rid" in
      ''|*[!A-Za-z0-9._:-]*) exit 64 ;;
    esac
    ;;
  *) exit 64 ;;
esac
case "$rdir" in
  "$root"/*/*) ;;
  *) exit 64 ;;
esac
rest=${rdir#"$root"/}
session=${rest%%/*}
run=${rest#*/}
case "$run" in
  */*) exit 64 ;;
esac
is_uuid "$session" || exit 64
is_uuid "$run" || exit 64
[ "$rdir" = "$root/$session/$run" ] || exit 64
[ -d "$rdir" ] || exit 4
mkdir -p "$rdir/msg" || exit 1

part="$rdir/msg/$$.part"
status="$rdir/msg/$$.status"
rm -f "$part" "$status"
if ! cat > "$part"; then
  rm -f "$part"
  exit 1
fi

size=$(wc -c < "$part" | tr -d ' \t\r\n')
if [ "$size" != "$len" ]; then
  rm -f "$part"
  exit 2
fi
if [ "$size" -le 1 ]; then
  rm -f "$part"
  exit 2
fi
last=$(tail -c 1 "$part" | wc -l | tr -d ' \t\r\n')
before=$(head -c $((size - 1)) "$part" | wc -l | tr -d ' \t\r\n')
if [ "$last" != 1 ] || [ "$before" != 0 ]; then
  rm -f "$part"
  exit 2
fi

writer='rdir=$1; kind=$2; rid=$3; part=$4; status=$5; owned=0; lock=$rdir/lock
boot_id() {
  if [ -r /proc/sys/kernel/random/boot_id ]; then
    tr -cd "A-Za-z0-9_.:-" < /proc/sys/kernel/random/boot_id
  else
    sysctl -n kern.boottime 2>/dev/null | tr -cd "A-Za-z0-9_.:,={}-"
  fi
}
release_lock() {
  if [ "$owned" = 1 ]; then
    rm -f "$lock/pid" "$lock/boot"
    rmdir "$lock" 2>/dev/null || rm -rf "$lock"
  fi
}
finish() {
  code=$1
  release_lock
  rm -f "$part"
  printf "%s\n" "$code" > "$status.tmp" && mv "$status.tmp" "$status"
  exit "$code"
}
boot=$(boot_id)
n=0
missing=0
while [ "$n" -lt 200 ]; do
  if mkdir "$lock" 2>/dev/null; then
    printf "%s\n" "$$" > "$lock/pid"
    printf "%s\n" "$boot" > "$lock/boot"
    owned=1
    break
  fi
  lp=$(cat "$lock/pid" 2>/dev/null || true)
  lb=$(cat "$lock/boot" 2>/dev/null || true)
  if [ -z "$lp" ]; then
    missing=$((missing + 1))
    if [ "$missing" -lt 20 ]; then
      sleep 0.05
      n=$((n + 1))
      continue
    fi
  elif kill -0 "$lp" 2>/dev/null && { [ -z "$lb" ] || [ "$lb" = "$boot" ]; }; then
    missing=0
    sleep 0.05
    n=$((n + 1))
    continue
  fi
  if mkdir "$lock.reap" 2>/dev/null; then
    printf "%s\n" "$$" > "$lock.reap/pid"
    printf "%s\n" "$boot" > "$lock.reap/boot"
    np=$(cat "$lock/pid" 2>/dev/null || true)
    nb=$(cat "$lock/boot" 2>/dev/null || true)
    if [ "$np" = "$lp" ] && [ "$nb" = "$lb" ]; then
      rm -rf "$lock" 2>/dev/null || true
    fi
    rm -f "$lock.reap/pid" "$lock.reap/boot"
    rmdir "$lock.reap" 2>/dev/null || rm -rf "$lock.reap" 2>/dev/null || true
  else
    rp=$(cat "$lock.reap/pid" 2>/dev/null || true)
    rb=$(cat "$lock.reap/boot" 2>/dev/null || true)
    reap_dead=0
    case "$rp" in
      ""|*[!0-9]*) reap_dead=1 ;;
      *)
        if ! kill -0 "$rp" 2>/dev/null || { [ -n "$rb" ] && [ "$rb" != "$boot" ]; }; then
          reap_dead=1
        fi
        ;;
    esac
    if [ "$reap_dead" = 1 ] || [ -n "$(find "$lock.reap" -prune -mmin +0.5 2>/dev/null)" ]; then
      rm -rf "$lock.reap" 2>/dev/null || true
    fi
  fi
  missing=0
  sleep 0.01
  n=$((n + 1))
done
if [ "$owned" != 1 ]; then
  finish 6
fi
if [ "$kind" = answer ]; then
  if [ -f "$rdir/in.jsonl" ] && grep -F -e "\"type\":\"control_response\"" "$rdir/in.jsonl" 2>/dev/null | grep -F -e "\"request_id\":\"$rid\"" >/dev/null 2>&1; then
    if grep -F -x -f "$part" "$rdir/in.jsonl" >/dev/null 2>&1; then
      finish 0
    fi
    finish 3
  fi
fi
meta="$rdir/meta"
m_pid=""
m_boot=""
m_session=""
m_run=""
if [ -f "$meta" ]; then
  m_pid=$(sed -n "s/^pid=//p" "$meta" | head -n 1 | tr -d "\r")
  m_boot=$(sed -n "s/^boot=//p" "$meta" | head -n 1 | tr -d "\r")
  m_session=$(sed -n "s/^session=//p" "$meta" | head -n 1 | tr -d "\r")
  m_run=$(sed -n "s/^run=//p" "$meta" | head -n 1 | tr -d "\r")
fi
psession=$(basename "$(dirname "$rdir")")
prun=$(basename "$rdir")
case "$m_pid" in
  ""|*[!0-9]*) finish 4 ;;
esac
if ! kill -0 "$m_pid" 2>/dev/null || [ "$m_boot" != "$boot" ] || [ "$m_session" != "$psession" ] || [ "$m_run" != "$prun" ]; then
  finish 4
fi
if [ ! -p "$rdir/in" ]; then
  finish 4
fi
if ! cat "$part" >> "$rdir/in.jsonl"; then
  finish 1
fi
cat "$part" > "$rdir/in" &
copier=$!
while kill -0 "$copier" 2>/dev/null; do
  if ! kill -0 "$m_pid" 2>/dev/null || [ "$(boot_id)" != "$boot" ]; then
    kill -TERM "$copier" 2>/dev/null || true
    wait "$copier" 2>/dev/null || true
    finish 4
  fi
  sleep 0.02
done
wait "$copier"
copier_code=$?
if [ "$copier_code" -ne 0 ]; then
  finish 1
fi
finish 0'

wkillup=unknown
wlinger=no
if command -v loginctl >/dev/null 2>&1; then
  wuser=$(id -un 2>/dev/null || printf '%s' "${USER:-}")
  if [ -n "$wuser" ]; then
    wl=$(loginctl show-user "$wuser" -p Linger 2>/dev/null | sed -n 's/^Linger=//p' | head -n 1 | tr -d '\r ')
    case "$wl" in yes|true|1) wlinger=yes ;; esac
  fi
fi
if command -v busctl >/dev/null 2>&1; then
  wout=$(busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager KillUserProcesses 2>/dev/null || true)
  wk=$(printf '%s\n' "$wout" | sed -n 's/^b[[:space:]]*//p' | head -n 1 | tr -d '\r ')
  case "$wk" in true) wkillup=yes ;; false) wkillup=no ;; esac
fi
if [ "$wkillup" = yes ]; then
  if [ "$wlinger" = yes ] && command -v systemd-run >/dev/null 2>&1; then
    systemd-run --user --collect --quiet --unit="codewalk-claude-write-$(basename "$rdir")-$$" sh -c "$writer" sh "$rdir" "$kind" "$rid" "$part" "$status" </dev/null >/dev/null 2>&1 &
  else
    rm -f "$part"
    exit 1
  fi
elif [ "$wkillup" = unknown ] && [ "$wlinger" = yes ] && command -v systemd-run >/dev/null 2>&1; then
  systemd-run --user --collect --quiet --unit="codewalk-claude-write-$(basename "$rdir")-$$" sh -c "$writer" sh "$rdir" "$kind" "$rid" "$part" "$status" </dev/null >/dev/null 2>&1 &
elif command -v setsid >/dev/null 2>&1; then
  setsid sh -c "$writer" sh "$rdir" "$kind" "$rid" "$part" "$status" </dev/null >/dev/null 2>&1 &
elif command -v perl >/dev/null 2>&1; then
  perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV or exit 127' -- sh -c "$writer" sh "$rdir" "$kind" "$rid" "$part" "$status" </dev/null >/dev/null 2>&1 &
else
  nohup sh -c "$writer" sh "$rdir" "$kind" "$rid" "$part" "$status" </dev/null >/dev/null 2>&1 &
fi

i=0
while [ ! -f "$status" ] && [ "$i" -lt 1200 ]; do
  sleep 0.05
  i=$((i + 1))
done
if [ ! -f "$status" ]; then
  rm -f "$part"
  exit 1
fi
code=$(cat "$status" | tr -d ' \t\r\n')
rm -f "$status"
case "$code" in
  ''|*[!0-9]*) exit 1 ;;
esac
exit "$code"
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
root="${XDG_STATE_HOME:-$HOME/.local/state}/codewalk/claude"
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

/// Lists every run directory with its meta and liveness.
const claudeRunsScript = r'''set -u
root="${XDG_STATE_HOME:-$HOME/.local/state}/codewalk/claude"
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
printf '{"runs":['
first=1
for meta in "$root"/*/*/meta; do
  [ -f "$meta" ] || continue
  dir=${meta%/meta}
  session=$(basename "$(dirname "$dir")")
  run=$(basename "$dir")
  pid=$(meta_get "$meta" pid)
  boot=$(meta_get "$meta" boot)
  m_session=$(meta_get "$meta" session)
  m_run=$(meta_get "$meta" run)
  started=$(meta_get "$meta" started)
  mode=$(meta_get "$meta" mode)
  alive=false
  case "$pid" in
    ''|*[!0-9]*) ;;
    *)
      if kill -0 "$pid" 2>/dev/null && [ "$boot" = "$current" ] && [ "$m_session" = "$session" ] && [ "$m_run" = "$run" ]; then
        alive=true
      fi
      ;;
  esac
  pid_json=null
  case "$pid" in
    ''|*[!0-9]*) ;;
    *) pid_json=$pid ;;
  esac
  outsize=0
  if [ -f "$dir/out.jsonl" ]; then
    outsize=$(wc -c < "$dir/out.jsonl" | tr -d ' \t\r\n')
  fi
  if [ "$first" = 1 ]; then
    first=0
  else
    printf ','
  fi
  printf '{"dir":"%s","session":"%s","run":"%s","meta":{"pid":%s,"boot":"%s","session":"%s","run":"%s","started":"%s","mode":"%s"},"alive":%s,"outSize":%s}' \
    "$(json_escape "$dir")" "$(json_escape "$session")" "$(json_escape "$run")" \
    "$pid_json" "$(json_escape "$boot")" "$(json_escape "$m_session")" "$(json_escape "$m_run")" \
    "$(json_escape "$started")" "$(json_escape "$mode")" "$alive" "$outsize"
done
printf ']}\n'
''';

/// Deletes dead run directories with no entry modified in the last 7 days.
const claudePruneScript = r'''set -u
root="${XDG_STATE_HOME:-$HOME/.local/state}/codewalk/claude"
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

/// Lists every transcript under the config root in one pass: a JSON header
/// line per file with its relative path, size, mtime and head/tail byte
/// lengths, followed by exactly those raw bytes.
///
/// Arguments: config root (absolute).
const claudeSessionsScript = r'''set -u
umask 077
if [ "$#" -lt 1 ]; then
  exit 64
fi
root=$1
case "$root" in
  /*) ;;
  *) exit 64 ;;
esac
root=${root%/}
[ -n "$root" ] || root=/
buf=65536
stage=
base="${XDG_STATE_HOME:-$HOME/.local/state}/codewalk/claude"
for d in "$base"/sessions.*; do
  [ -d "$d" ] || continue
  if [ -n "$(find "$d" -prune -mmin +10 2>/dev/null)" ]; then
    rm -rf "$d" 2>/dev/null || true
  fi
done
cleanup() {
  if [ -n "$stage" ]; then
    rm -rf "$stage" 2>/dev/null || true
    rmdir "$(dirname "$stage")" 2>/dev/null || true
    stage=
  fi
}
trap cleanup 0 1 2 15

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

ensure_stage() {
  if [ -n "$stage" ]; then
    return 0
  fi
  if [ ! -d "$base" ]; then
    mkdir -p "$base" 2>/dev/null || return 1
  fi
  if [ -w "$base" ]; then
    chmod 700 "$base" 2>/dev/null || true
  fi
  stage="$base/sessions.$$"
  rm -rf "$stage" 2>/dev/null || true
  mkdir "$stage" 2>/dev/null || {
    stage=
    return 1
  }
  return 0
}

emit() {
  f=$1
  [ -f "$f" ] || return 0
  [ -L "$f" ] && return 0
  rel=${f#"$root"/}
  case "$rel" in
    projects/*) ;;
    *) return 0 ;;
  esac
  size=$(stat -c %s "$f" 2>/dev/null || stat -f %z "$f" 2>/dev/null || wc -c < "$f" 2>/dev/null)
  size=$(printf '%s' "$size" | tr -d ' \t\r\n')
  case "$size" in
    ''|*[!0-9]*) return 0 ;;
  esac
  mtime=$(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f" 2>/dev/null || printf 0)
  case "$mtime" in
    ''|*[!0-9]*) mtime=0 ;;
  esac
  case "$mtime" in
    -*|*[!0-9]*) mtime=0 ;;
  esac
  ms=$((mtime * 1000))
  if ! ensure_stage; then
    echo 'cannot create transcript stage directory' >&2
    exit 1
  fi
  hf="$stage/head"
  tf="$stage/tail"
  rm -f "$hf" "$tf"
  if [ "$size" -le "$buf" ]; then
    if [ "$size" -gt 0 ]; then
      head -c "$size" "$f" > "$hf" 2>/dev/null || {
        rm -f "$hf"
        return 0
      }
    else
      : > "$hf" || return 0
    fi
    hsize=$(wc -c < "$hf" 2>/dev/null | tr -d ' \t\r\n')
    case "$hsize" in
      ''|*[!0-9]*)
        rm -f "$hf"
        return 0
        ;;
    esac
    if [ "$size" -gt 0 ] && [ "$hsize" -eq 0 ]; then
      rm -f "$hf"
      return 0
    fi
    printf '{"path":"%s","size":%s,"mtimeMs":%s,"head":%s,"tail":0}\n' \
      "$(json_escape "$rel")" "$size" "$ms" "$hsize"
    if [ "$hsize" -gt 0 ]; then
      cat "$hf" 2>/dev/null || true
    fi
    rm -f "$hf"
  else
    head -c "$buf" "$f" > "$hf" 2>/dev/null || {
      rm -f "$hf"
      return 0
    }
    tail -c "$buf" "$f" > "$tf" 2>/dev/null || {
      rm -f "$hf" "$tf"
      return 0
    }
    hsize=$(wc -c < "$hf" 2>/dev/null | tr -d ' \t\r\n')
    tsize=$(wc -c < "$tf" 2>/dev/null | tr -d ' \t\r\n')
    case "$hsize" in
      ''|*[!0-9]*)
        rm -f "$hf" "$tf"
        return 0
        ;;
    esac
    case "$tsize" in
      ''|*[!0-9]*)
        rm -f "$hf" "$tf"
        return 0
        ;;
    esac
    printf '{"path":"%s","size":%s,"mtimeMs":%s,"head":%s,"tail":%s}\n' \
      "$(json_escape "$rel")" "$size" "$ms" "$hsize" "$tsize"
    cat "$hf" 2>/dev/null || true
    cat "$tf" 2>/dev/null || true
    rm -f "$hf" "$tf"
  fi
}

for f in \
  "$root"/projects/*/*.jsonl \
  "$root"/projects/*/*/subagents/agent-*.jsonl \
  "$root"/projects/*/*/subagents/*/agent-*.jsonl \
  "$root"/projects/*/*/subagents/*/*/agent-*.jsonl; do
  emit "$f"
done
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
root_real=$(cd "$root" 2>/dev/null && pwd -P) || exit 64
projects="$root_real/projects"
target="$root_real/$rel"
parent=$(dirname "$target")
base=$(basename "$target")
pdir=$(cd "$parent" 2>/dev/null && pwd -P) || exit 4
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
bool isClaudeToken(String value) => _tokenPattern.hasMatch(value);

final _launchTokenPattern = RegExp(r'^[A-Za-z0-9._:@/\[\]-]{1,200}$');

/// Whether [value] is a safe model id or agent name for the launch script.
bool isClaudeLaunchToken(String value) =>
    !value.startsWith('-') && _launchTokenPattern.hasMatch(value);

/// Quotes [value] for a POSIX shell: single quotes, with `'\''` for a quote.
String claudeShellQuote(String value) {
  if (value.contains('\u0000')) {
    throw ArgumentError.value(value, 'value', 'NUL cannot cross a shell');
  }
  return "'${value.replaceAll("'", r"'\''")}'";
}

/// Builds the remote command string:
/// `sh -c <script> sh <args...>` with every part single-quoted.
String claudeShellCommand(String script, Iterable<String> args) {
  final buffer = StringBuffer('sh -c ')
    ..write(claudeShellQuote(script))
    ..write(' sh');
  for (final argument in args) {
    buffer
      ..write(' ')
      ..write(claudeShellQuote(argument));
  }
  return buffer.toString();
}
