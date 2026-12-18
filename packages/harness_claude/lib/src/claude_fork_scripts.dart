/// POSIX `sh` scripts used by the transcript-only fork.
///
/// They locate a session transcript under the Claude config projects
/// directory, validate UUID arguments, refuse symlinks and stay confined to
/// that directory. The read script is read-only; the write script writes a
/// sibling transcript with umask 077 and noclobber.
library;

/// Prints the raw bytes of a session transcript.
///
/// Arguments: source session UUID. Exit codes: 0 read, 4 missing/empty,
/// 64 invalid or refused path, other on read failure.
const claudeForkReadScript = r'''set -u
if [ "$#" -lt 1 ]; then
  exit 64
fi
session=$1
config="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
case "$config" in /*) ;; *) exit 64 ;; esac
case "$session" in *[!0-9a-fA-F-]*) exit 64 ;; esac
printf '%s\n' "$session" |
  grep -Eq '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' ||
  exit 64
config=$(cd "$config" 2>/dev/null && pwd -P) || exit 4
projects="$config/projects"
[ ! -L "$projects" ] || exit 64
[ -d "$projects" ] || exit 4
file=
for candidate in "$projects"/*/"$session.jsonl"; do
  [ -e "$candidate" ] || [ -L "$candidate" ] || continue
  [ ! -L "$candidate" ] || exit 64
  parent=${candidate%/*}
  [ ! -L "$parent" ] || exit 64
  [ -f "$candidate" ] || exit 64
  pdir=$(cd "$parent" 2>/dev/null && pwd -P) || exit 64
  case "$pdir" in "$projects"/*) ;; *) exit 64 ;; esac
  [ ! -L "$pdir/$session.jsonl" ] && [ -f "$pdir/$session.jsonl" ] || exit 64
  [ -s "$pdir/$session.jsonl" ] || continue
  if [ -n "$file" ]; then
    exit 64
  fi
  file="$pdir/$session.jsonl"
done
[ -n "$file" ] || exit 4
cat "$file"
''';

/// Writes stdin to `<source project dir>/<target UUID>.jsonl`.
///
/// Arguments: source session UUID, target session UUID, expected byte length.
/// Exit codes: 0 written and verified, 4 source missing/empty, 64 invalid or
/// refused path/target, 1 write or size verification failure.
const claudeForkWriteScript = r'''set -u
umask 077
if [ "$#" -lt 3 ]; then
  exit 64
fi
source=$1
target=$2
length=$3
config="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
case "$config" in /*) ;; *) exit 64 ;; esac
is_uuid() {
  printf '%s\n' "$1" |
    grep -Eq '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
}
is_uuid "$source" || exit 64
is_uuid "$target" || exit 64
[ "$source" != "$target" ] || exit 64
case "$length" in
  ''|*[!0-9]*) exit 64 ;;
esac
config=$(cd "$config" 2>/dev/null && pwd -P) || exit 4
projects="$config/projects"
[ ! -L "$projects" ] || exit 64
[ -d "$projects" ] || exit 4
dir=
for candidate in "$projects"/*/"$source.jsonl"; do
  [ -e "$candidate" ] || [ -L "$candidate" ] || continue
  [ ! -L "$candidate" ] || exit 64
  parent=${candidate%/*}
  [ ! -L "$parent" ] || exit 64
  [ -f "$candidate" ] || exit 64
  pdir=$(cd "$parent" 2>/dev/null && pwd -P) || exit 64
  case "$pdir" in "$projects"/*) ;; *) exit 64 ;; esac
  [ ! -L "$pdir/$source.jsonl" ] && [ -f "$pdir/$source.jsonl" ] || exit 64
  [ -s "$pdir/$source.jsonl" ] || continue
  if [ -n "$dir" ]; then
    exit 64
  fi
  dir=$pdir
done
[ -n "$dir" ] || exit 4
out="$dir/$target.jsonl"
if [ -L "$out" ] || [ -e "$out" ]; then
  exit 64
fi
tmp="$dir/.codewalk-fork-$target.$$"
if [ -L "$tmp" ] || [ -e "$tmp" ]; then
  exit 64
fi
cleanup() {
  if [ -n "$tmp" ]; then
    rm -f "$tmp" 2>/dev/null || true
    tmp=
  fi
}
trap cleanup 0
trap 'cleanup; exit 1' 1 2 15
set -C
if ! cat > "$tmp"; then
  exit 1
fi
if [ -L "$tmp" ] || [ ! -f "$tmp" ]; then
  exit 64
fi
size=$(wc -c < "$tmp" | tr -d ' \t\r\n')
if [ "$size" != "$length" ]; then
  exit 1
fi
if [ -L "$out" ] || [ -e "$out" ]; then
  exit 64
fi
if ! ln "$tmp" "$out" 2>/dev/null; then
  exit 64
fi
rm -f "$tmp" 2>/dev/null || true
tmp=
if [ -L "$out" ] || [ ! -f "$out" ]; then
  exit 64
fi
''';

/// Removes a copy transcript a failed fork already wrote.
///
/// Arguments: target session UUID. Exit codes: 0 removed, 4 missing,
/// 64 invalid or refused path, 1 removal failure.
const claudeForkRemoveScript = r'''set -u
if [ "$#" -lt 1 ]; then
  exit 64
fi
target=$1
config="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
case "$config" in /*) ;; *) exit 64 ;; esac
is_uuid() {
  printf '%s\n' "$1" |
    grep -Eq '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
}
is_uuid "$target" || exit 64
config=$(cd "$config" 2>/dev/null && pwd -P) || exit 4
projects="$config/projects"
[ ! -L "$projects" ] || exit 64
[ -d "$projects" ] || exit 4
removed=0
for candidate in "$projects"/*/"$target.jsonl"; do
  [ -e "$candidate" ] || [ -L "$candidate" ] || continue
  [ ! -L "$candidate" ] || exit 64
  parent=${candidate%/*}
  [ ! -L "$parent" ] || exit 64
  [ -f "$candidate" ] || exit 64
  pdir=$(cd "$parent" 2>/dev/null && pwd -P) || exit 64
  case "$pdir" in "$projects"/*) ;; *) exit 64 ;; esac
  [ "$removed" = 0 ] || exit 64
  rm -f "$pdir/$target.jsonl" || exit 1
  removed=1
done
[ "$removed" = 1 ] || exit 4
''';
