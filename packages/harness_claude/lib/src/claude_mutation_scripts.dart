// Arguments: CLI path, session UUID, operation, serialized title entry.
const claudeMutateTranscriptScript = r'''set -u
umask 077
[ "$#" -eq 4 ] || exit 64
claude=$1
session=$2
operation=$3
entry=$4
root="${XDG_STATE_HOME:-$HOME/.local/state}/codewalk/claude"
config="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
case "$claude" in /*) ;; *) exit 64 ;; esac
case "$config" in /*) ;; *) exit 64 ;; esac
case "$root" in /*) ;; *) exit 64 ;; esac
case "$session" in *[!0-9a-fA-F-]*) exit 64 ;; esac
printf '%s\n' "$session" |
  grep -Eq '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' ||
  exit 64
case "$operation" in
  rename) case "$entry" in ''|*'
'*) exit 64 ;; esac ;;
  delete) [ -z "$entry" ] || exit 64 ;;
  *) exit 64 ;;
esac
boot_id() {
  if [ -r /proc/sys/kernel/random/boot_id ]; then
    tr -cd 'A-Za-z0-9_.:-' < /proc/sys/kernel/random/boot_id
  else
    sysctl -n kern.boottime 2>/dev/null | tr -cd 'A-Za-z0-9_.:,={}-'
  fi
}
boot=$(boot_id)
LOCK_DIR=
lock_aged() {
  [ -n "$(find "$1" -prune -mmin +0.5 2>/dev/null)" ]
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
release_lock() {
  if [ -n "$LOCK_DIR" ]; then
    if [ "$(cat "$LOCK_DIR/pid" 2>/dev/null || true)" = "$$" ] &&
      [ "$(cat "$LOCK_DIR/boot" 2>/dev/null || true)" = "$boot" ]; then
      rm -f "$LOCK_DIR/pid" "$LOCK_DIR/boot"
      rmdir "$LOCK_DIR" 2>/dev/null || rm -rf "$LOCK_DIR"
    fi
    LOCK_DIR=
  fi
}
trap 'release_lock' 0

acquire_lock() {
  l=$1
  cs=0
  while [ "$cs" -lt 3500 ]; do
    if mkdir "$l" 2>/dev/null; then
      printf '%s\n' "$$" > "$l/pid"
      printf '%s\n' "$boot" > "$l/boot"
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
    if mkdir "$l.reap" 2>/dev/null; then
      printf '%s\n' "$$" > "$l.reap/pid"
      printf '%s\n' "$boot" > "$l.reap/boot"
      if reap_owned "$l.reap"; then
        np=$(cat "$l/pid" 2>/dev/null || true)
        nb=$(cat "$l/boot" 2>/dev/null || true)
        if [ "$np" = "$lp" ] && [ "$nb" = "$lb" ] && lock_stale "$l"; then
          rm -rf "$l" 2>/dev/null || true
        fi
        if reap_owned "$l.reap"; then
          rm -f "$l.reap/pid" "$l.reap/boot"
          rmdir "$l.reap" 2>/dev/null || rm -rf "$l.reap" 2>/dev/null || true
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
            rm -rf "$l.reap" 2>/dev/null || true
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

[ -n "$boot" ] || exit 6
sdir="$root/$session"
mkdir -p "$root" || exit 1
[ ! -L "$sdir" ] || exit 64
mkdir -p "$sdir" || exit 1
[ ! -L "$sdir/.launch.lock" ] || exit 64
acquire_lock "$sdir/.launch.lock" || exit 5
for meta in "$sdir"/*/meta; do
  [ -f "$meta" ] || continue
  pid=$(sed -n 's/^pid=//p' "$meta" | head -n 1)
  run_boot=$(sed -n 's/^boot=//p' "$meta" | head -n 1)
  case "$pid" in ''|0|*[!0-9]*) continue ;; esac
  if [ "$run_boot" = "$boot" ] && kill -0 "$pid" 2>/dev/null; then
    exit 5
  fi
done

config=$(cd "$config" 2>/dev/null && pwd -P) || exit 4
projects="$config/projects"
[ ! -L "$projects" ] || exit 64
file=
for candidate in "$projects"/*/"$session.jsonl"; do
  [ ! -L "$candidate" ] || exit 64
  [ -s "$candidate" ] || continue
  parent=${candidate%/*}
  [ -f "$candidate" ] && [ ! -L "$parent" ] && [ -z "$file" ] || exit 64
  file=$candidate
done
[ -n "$file" ] || exit 4

# Claude's own processes do not take CodeWalk's lock. Probe them immediately
# before changing the file, and refuse if the listing is unavailable.
agents=$("$claude" agents --json --all 2>/dev/null) || exit 6
agents=$(printf '%s' "$agents" | tr -d '\n\r')
printf '%s\n' "$agents" | grep -Eq '^[[:space:]]*\[.*\][[:space:]]*$' || exit 6
if printf '%s\n' "$agents" |
    grep -Eiq '"session_?[Ii]d"[[:space:]]*:[[:space:]]*"'"$session"'"'; then
  exit 5
fi

case "$operation" in
  rename)
    links=$(stat -c %h "$file" 2>/dev/null || stat -f %l "$file" 2>/dev/null) || exit 1
    [ "$links" = 1 ] || exit 64
    # Shell append opens with O_CREAT, so check the existing target again.
    [ ! -L "$file" ] && [ -s "$file" ] || exit 4
    # Put the metadata on a separate line even after a truncated final row.
    last=$(tail -c 1 "$file" | od -An -tu1 | tr -d '[:space:]')
    prefix=
    [ "$last" = 10 ] || prefix='\n'
    printf '%b%s\n' "$prefix" "$entry" >> "$file"
    ;;
  delete)
    child=${file%.jsonl}
    [ ! -L "$child" ] || exit 64
    if [ -e "$child" ]; then
      [ -d "$child" ] || exit 64
      rm -rf "$child" || exit 1
    fi
    rm "$file" || exit 1
    # Remove CodeWalk's own state directory (uploads, run journals) while the
    # session lock is held. The lock lives inside it, so release it last and
    # remove the directory only if it is then empty.
    [ ! -L "$sdir" ] || exit 64
    if [ -d "$sdir" ]; then
      for entry in "$sdir"/* "$sdir"/.[!.]* "$sdir"/..?*; do
        [ -e "$entry" ] || [ -L "$entry" ] || continue
        [ "${entry##*/}" = .launch.lock ] && continue
        rm -rf "$entry" 2>/dev/null || exit 1
      done
      release_lock
      rmdir "$sdir" 2>/dev/null || true
    fi
    ;;
esac
''';
