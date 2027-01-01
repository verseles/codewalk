/// Small POSIX `sh` scripts used only by the live session manager to inspect a
/// run's log without reading whole files.
library;

/// Prints the last [bytes] bytes of a run's `out.jsonl`.
///
/// Arguments: run directory, byte count.
const claudeTailScript = r'''set -u
if [ "$#" -lt 2 ]; then
  exit 64
fi
rdir=$1
bytes=$2
root="${CODEWALK_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}}/codewalk/claude"
is_uuid() {
  [ "${#1}" -eq 36 ] || return 1
  case "$1" in
    *[!0-9a-fA-F-]*) return 1 ;;
  esac
  printf '%s\n' "$1" | grep -Eq '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
}
case "$bytes" in
  ''|*[!0-9]*) exit 64 ;;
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
[ -f "$rdir/out.jsonl" ] || exit 0
tail -c "$bytes" "$rdir/out.jsonl"
''';

/// Exits 0 when `out.jsonl` contains [needle] verbatim, 1 when the whole of it
/// does not, and 3 when it is not there.
///
/// Arguments: run directory, needle (a UUID).
const claudeLogHasScript = r'''set -u
if [ "$#" -lt 2 ]; then
  exit 64
fi
rdir=$1
needle=$2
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
session=${rest%%/*}
run=${rest#*/}
case "$run" in
  */*) exit 64 ;;
esac
is_uuid "$session" || exit 64
is_uuid "$run" || exit 64
is_uuid "$needle" || exit 64
[ "$rdir" = "$root/$session/$run" ] || exit 64
[ -f "$rdir/out.jsonl" ] || exit 3
grep -F -q -e "$needle" "$rdir/out.jsonl" 2>/dev/null
''';

/// Prints `{"old":true|false}` for the age of `out.jsonl`.
///
/// Arguments: run directory, minutes. A missing log counts as old.
const claudeOutOlderScript = r'''set -u
if [ "$#" -lt 2 ]; then
  exit 64
fi
rdir=$1
minutes=$2
root="${CODEWALK_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}}/codewalk/claude"
is_uuid() {
  [ "${#1}" -eq 36 ] || return 1
  case "$1" in
    *[!0-9a-fA-F-]*) return 1 ;;
  esac
  printf '%s\n' "$1" | grep -Eq '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
}
case "$minutes" in
  ''|*[!0-9]*) exit 64 ;;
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
out="$rdir/out.jsonl"
if [ ! -f "$out" ]; then
  printf '{"old":true}\n'
  exit 0
fi
if [ -n "$(find "$out" -mmin +"$minutes" 2>/dev/null)" ]; then
  printf '{"old":true}\n'
else
  printf '{"old":false}\n'
fi
''';
