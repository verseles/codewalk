// Arguments: CLI path, session UUID, operation, serialized title entry.
const claudeMutateTranscriptScript = r'''set -u
umask 077
[ "$#" -eq 4 ] || exit 64
claude=$1
session=$2
operation=$3
entry=$4
root="${CODEWALK_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}}/codewalk/claude"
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
agents=$(printf '%s' "$agents" | tr -d '\n\r') || exit 6
printf '%s' "$agents" | awk '
BEGIN { bad = 0; input = "" }
{ input = input $0 }
function ws(   c) {
  while (pos <= n) {
    c = substr(s, pos, 1)
    if (c == " " || c == "\t") pos++
    else break
  }
}
function expect_word(word,   got) {
  got = substr(s, pos, length(word))
  if (got != word) { bad = 1; return }
  pos += length(word)
}
function parse_string(noesc,   c, out, h) {
  if (substr(s, pos, 1) != "\"") { bad = 1; return "" }
  pos++
  out = ""
  while (pos <= n) {
    c = substr(s, pos, 1)
    if (c == "\"") { pos++; return out }
    if (c == "\\") {
      if (noesc) { bad = 1; return "" }
      pos++
      if (pos > n) { bad = 1; return "" }
      c = substr(s, pos, 1)
      if (c == "\"" || c == "\\" || c == "/") out = out c
      else if (c == "b") out = out "b"
      else if (c == "f") out = out "f"
      else if (c == "n") out = out "n"
      else if (c == "r") out = out "r"
      else if (c == "t") out = out "t"
      else if (c == "u") {
        h = substr(s, pos + 1, 4)
        if (h !~ /^[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]$/) { bad = 1; return "" }
        out = out "u"
        pos += 4
      } else { bad = 1; return "" }
      pos++
      continue
    }
    if (c < " ") { bad = 1; return "" }
    out = out c
    pos++
  }
  bad = 1
  return ""
}
function parse_number(   start, c) {
  start = pos
  if (substr(s, pos, 1) == "-") pos++
  if (pos > n) { bad = 1; return "" }
  c = substr(s, pos, 1)
  if (c == "0") { pos++ }
  else if (c ~ /[1-9]/) {
    while (pos <= n && substr(s, pos, 1) ~ /[0-9]/) pos++
  } else { bad = 1; return "" }
  if (substr(s, pos, 1) == ".") {
    pos++
    if (substr(s, pos, 1) !~ /[0-9]/) { bad = 1; return "" }
    while (pos <= n && substr(s, pos, 1) ~ /[0-9]/) pos++
  }
  if (substr(s, pos, 1) == "e" || substr(s, pos, 1) == "E") {
    pos++
    if (substr(s, pos, 1) == "+" || substr(s, pos, 1) == "-") pos++
    if (substr(s, pos, 1) !~ /[0-9]/) { bad = 1; return "" }
    while (pos <= n && substr(s, pos, 1) ~ /[0-9]/) pos++
  }
  return substr(s, start, pos - start)
}
function parse_value(depth,   c) {
  if (bad) return
  if (depth > 64) { bad = 1; return }
  ws()
  c = substr(s, pos, 1)
  if (c == "\"") { parse_string(); return }
  if (c == "{") { parse_object(depth + 1, 0); return }
  if (c == "[") { parse_array(depth + 1, 0); return }
  if (c == "t") { expect_word("true"); return }
  if (c == "f") { expect_word("false"); return }
  if (c == "n") { expect_word("null"); return }
  if (c == "-" || c ~ /[0-9]/) { parse_number(); return }
  bad = 1
}
function parse_object(depth, top,   key, c, raw) {
  pos++
  ws()
  if (substr(s, pos, 1) == "}") {
    pos++
    if (top && !sidOk) bad = 1
    return
  }
  while (pos <= n && !bad) {
    ws()
    key = parse_string(1)
    if (bad) return
    ws()
    if (substr(s, pos, 1) != ":") { bad = 1; return }
    pos++
    ws()
    if (top && (key == "sessionId" || key == "session_id")) {
      if (substr(s, pos, 1) != "\"") { bad = 1; return }
      # The ownership check greps the raw JSON, so an escaped id could evade it.
      if (parse_string(1) != "") sidOk = 1
      if (bad) return
    } else if (top && key == "pid") {
      # Background agents omit pid; when present it must be a positive int.
      c = substr(s, pos, 1)
      if (!(c == "-" || c ~ /[0-9]/)) { bad = 1; return }
      raw = parse_number()
      if (bad) return
      if (raw !~ /^[1-9][0-9]*$/) { bad = 1; return }
    } else {
      parse_value(depth + 1)
      if (bad) return
    }
    ws()
    c = substr(s, pos, 1)
    if (c == ",") {
      pos++
      ws()
      if (substr(s, pos, 1) == "}") { bad = 1; return }
      continue
    }
    if (c == "}") { pos++; break }
    bad = 1
    return
  }
  if (bad) return
  if (top && !sidOk) bad = 1
}
function parse_array(depth, top,   c) {
  pos++
  ws()
  if (substr(s, pos, 1) == "]") { pos++; return }
  while (pos <= n && !bad) {
    ws()
    if (top) {
      if (substr(s, pos, 1) != "{") { bad = 1; return }
      sidOk = 0
      parse_object(depth + 1, 1)
      if (bad) return
    } else {
      parse_value(depth + 1)
      if (bad) return
    }
    ws()
    c = substr(s, pos, 1)
    if (c == ",") {
      pos++
      ws()
      if (substr(s, pos, 1) == "]") { bad = 1; return }
      continue
    }
    if (c == "]") { pos++; break }
    bad = 1
    return
  }
}
END {
  if (bad) exit 1
  s = input
  n = length(s)
  pos = 1
  ws()
  if (substr(s, pos, 1) != "[") exit 1
  parse_array(0, 1)
  if (bad) exit 1
  ws()
  if (pos <= n) exit 1
  exit 0
}
' || exit 6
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
        rm -rf "$entry" 2>/dev/null ||
          printf '%s\n' "codewalk: state cleanup incomplete: $entry" >&2
      done
      release_lock
      rmdir "$sdir" 2>/dev/null || true
    fi
    ;;
esac
''';
