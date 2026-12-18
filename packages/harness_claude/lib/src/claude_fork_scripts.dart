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
set -C
if ! cat > "$out"; then
  exit 1
fi
if [ -L "$out" ] || [ ! -f "$out" ]; then
  rm -f "$out"
  exit 64
fi
size=$(wc -c < "$out" | tr -d ' \t\r\n')
if [ "$size" != "$length" ]; then
  rm -f "$out"
  exit 1
fi
''';
