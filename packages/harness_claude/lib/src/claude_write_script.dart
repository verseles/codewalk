/// POSIX `sh` script that stages and writes one line to a run.
library;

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
root="${CODEWALK_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}}/codewalk/claude"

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
    case "$rid" in
      *[!.]*) ;;
      *) exit 64 ;;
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
fail_write() {
  rm -f "$part"
  printf '1\n' > "$status.tmp" && mv "$status.tmp" "$status"
  printf '%s\n' "$1" >&2
  exit 1
}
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
# The find of BusyBox and macOS takes no fraction of a minute.
lock_aged() {
  aged=$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null) || return 1
  case "$aged" in
    ""|*[!0-9]*) return 1 ;;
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
    ""|*[!0-9]*) lock_aged "$sl" ;;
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
  (set -C; printf "%s\n" "$$" > "$1/pid") 2>/dev/null || return 1
  printf "%s\n" "$boot" > "$1/boot"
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
  if [ "$owned" = 1 ]; then
    if [ "$(cat "$lock/pid" 2>/dev/null || true)" = "$$" ] &&
      [ "$(cat "$lock/boot" 2>/dev/null || true)" = "$boot" ]; then
      unclaim "$lock"
    fi
    owned=0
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
cs=0
while [ "$cs" -lt 3500 ]; do
  if claim "$lock"; then
    owned=1
    break
  fi
  lp=$(cat "$lock/pid" 2>/dev/null || true)
  lb=$(cat "$lock/boot" 2>/dev/null || true)
  if ! lock_stale "$lock"; then
    limit=1000
    case "$lp" in
      ""|*[!0-9]*) limit=3500 ;;
    esac
    if [ "$cs" -ge "$limit" ]; then
      break
    fi
    sleep 0.05
    cs=$((cs + 5))
    continue
  fi
  if claim "$lock.reap"; then
    if reap_owned "$lock.reap"; then
      np=$(cat "$lock/pid" 2>/dev/null || true)
      nb=$(cat "$lock/boot" 2>/dev/null || true)
      if [ "$np" = "$lp" ] && [ "$nb" = "$lb" ] &&
        lock_stale "$lock"; then
        unclaim "$lock"
      fi
      if reap_owned "$lock.reap"; then
        unclaim "$lock.reap"
      fi
    fi
  else
    rp=$(cat "$lock.reap/pid" 2>/dev/null || true)
    rb=$(cat "$lock.reap/boot" 2>/dev/null || true)
    reap_gone=0
    case "$rp" in
      ""|*[!0-9]*) ;;
      *)
        if ! kill -0 "$rp" 2>/dev/null || { [ -n "$rb" ] && [ "$rb" != "$boot" ]; }; then
          reap_gone=1
        fi
        ;;
    esac
    if [ "$reap_gone" = 1 ] || lock_aged "$lock.reap"; then
      if [ "$(cat "$lock.reap/pid" 2>/dev/null || true)" = "$rp" ] &&
        [ "$(cat "$lock.reap/boot" 2>/dev/null || true)" = "$rb" ]; then
        if [ "$reap_gone" = 1 ] || lock_aged "$lock.reap"; then
          unclaim "$lock.reap"
        fi
      fi
    else
      limit=1000
      case "$rp" in
        ""|*[!0-9]*) limit=3500 ;;
      esac
      if [ "$cs" -ge "$limit" ]; then
        break
      fi
    fi
  fi
  sleep 0.01
  cs=$((cs + 1))
done
if [ "$owned" != 1 ]; then
  finish 6
fi
reserved=0
if [ "$kind" = answer ]; then
  marker="$rdir/delivered/answer-$rid"
  if [ -f "$rdir/in.jsonl" ] && grep -F -e "\"type\":\"control_response\"" "$rdir/in.jsonl" 2>/dev/null | grep -F -e "\"request_id\":\"$rid\"" >/dev/null 2>&1; then
    if grep -F -x -f "$part" "$rdir/in.jsonl" >/dev/null 2>&1; then
      if [ -f "$marker" ] && cmp -s "$part" "$marker"; then
        finish 0
      fi
      reserved=1
    else
      finish 3
    fi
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
if [ "$reserved" = 0 ]; then
  if ! cat "$part" >> "$rdir/in.jsonl"; then
    finish 1
  fi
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
if [ "$kind" = answer ]; then
  if ! mkdir -p "$rdir/delivered"; then
    finish 1
  fi
  if ! cat "$part" > "$marker.tmp" || ! mv "$marker.tmp" "$marker"; then
    finish 1
  fi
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
scope=${CODEWALK_SCOPE-}
[ -z "${CODEWALK_LOCAL-}" ] || wkillup=no
if [ "$wkillup" = yes ]; then
  if [ "$wlinger" = yes ] && command -v systemd-run >/dev/null 2>&1; then
    if ! systemd-run --help 2>&1 | grep -q -- '--expand-environment'; then
      fail_write 'systemd-run lacks --expand-environment=no'
    fi
    systemd-run --user --collect --quiet --expand-environment=no --unit="codewalk-claude-write-$(basename "$rdir")-$$" sh -c "$writer" sh "$rdir" "$kind" "$rid" "$part" "$status" </dev/null >/dev/null 2>&1 &
  else
    fail_write 'KillUserProcesses=yes requires lingering and systemd-run'
  fi
elif [ "$wkillup" = unknown ] && [ "$wlinger" = yes ] && command -v systemd-run >/dev/null 2>&1; then
  if ! systemd-run --help 2>&1 | grep -q -- '--expand-environment'; then
    fail_write 'systemd-run lacks --expand-environment=no'
  fi
  systemd-run --user --collect --quiet --expand-environment=no --unit="codewalk-claude-write-$(basename "$rdir")-$$" sh -c "$writer" sh "$rdir" "$kind" "$rid" "$part" "$status" </dev/null >/dev/null 2>&1 &
elif command -v setsid >/dev/null 2>&1; then
  $scope setsid sh -c "$writer" sh "$rdir" "$kind" "$rid" "$part" "$status" </dev/null >/dev/null 2>&1 &
elif command -v perl >/dev/null 2>&1; then
  $scope perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV or exit 127' -- sh -c "$writer" sh "$rdir" "$kind" "$rid" "$part" "$status" </dev/null >/dev/null 2>&1 &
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
