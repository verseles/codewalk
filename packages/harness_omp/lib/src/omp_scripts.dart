/// Fixed POSIX shell programs for Linux. Paths and ids travel as arguments;
/// what goes to omp travels only over stdin.
library;

import 'package:codewalk_ssh/detached.dart';

const ompShState = 'harness=omp\n$runShState';

/// `session_file id` sets `found` to the saved file of a session, in any of
/// the folders omp may keep sessions in. Fails when there is none.
const ompShFind = r'''
session_roots() {
  config="$HOME/${PI_CONFIG_DIR:-.omp}"
  profile=${OMP_PROFILE-${PI_PROFILE:-}}
  case "$profile" in
    ''|default)
      [ -z "${PI_CODING_AGENT_DIR:-}" ] || printf '%s\n' "$PI_CODING_AGENT_DIR/sessions"
      [ -z "${XDG_DATA_HOME:-}" ] || printf '%s\n' "$XDG_DATA_HOME/omp/sessions"
      printf '%s\n' "$config/agent/sessions" ;;
    *[!A-Za-z0-9._-]*|.*) ;;
    *)
      [ -z "${XDG_DATA_HOME:-}" ] || printf '%s\n' "$XDG_DATA_HOME/omp/profiles/$profile/sessions"
      printf '%s\n' "$config/profiles/$profile/agent/sessions" ;;
  esac
}
session_file() {
  valid "$1" || return 1
  found=
  while IFS= read -r root_dir; do
    case "$root_dir" in /*) ;; *) continue ;; esac
    for f in "$root_dir"/*/*_"$1".jsonl; do
      if [ -f "$f" ]; then found=$f; fi
    done
    [ -z "$found" ] || return 0
  done <<END
$(session_roots)
END
  return 1
}
''';

/// Arguments: session, the most bytes to read. A line with the size and 1 when
/// the start was left out, a line with the path, then the entries. The system
/// prompt that omp saves is replaced by a stub that keeps its place. Starts no
/// omp and changes nothing. Exit 5 when there is no such file.
const ompReadScript =
    ompShState +
    ompShFind +
    r'''
[ "$#" = 2 ] || exit 64
case "$2" in ''|0*|*[!0-9]*) exit 64 ;; esac
session_file "$1" || exit 5
size=$(wc -c < "$found")
cut=0
[ "$size" -le "$2" ] || cut=1
printf '%s %s\n%s\n' "$size" "$cut" "$found"
if [ "$cut" = 1 ]; then tail -c "$2" "$found" | sed 1d; else head -c "$size" "$found"; fi |
  LC_ALL=C sed 's/^{"type":"custom","customType":"committed-head",.*,\("id":"[^"]*","parentId":\("[^"]*"\|null\)\),.*$/{"type":"custom",\1}/'
''';

/// Arguments: absolute omp path, session id. omp's own answer, as JSON. Takes
/// no lease and starts no session.
const ompLeaseScript = r'''
[ "$#" = 2 ] || exit 64
case "$1" in /*) [ -x "$1" ] || exit 127 ;; *) exit 64 ;; esac
cd /
exec timeout -k 1 15 "$1" session lease --json -- "$2" </dev/null
''';

/// Argument: session. Prints the tail (up to 64 KiB) of the saved session file
/// so Dart can refresh `lastEntryId` without reading up to 32 MiB.
/// Exit 5 when there is no such file.
const ompLastEntryScript =
    ompShState +
    ompShFind +
    r'''
[ "$#" = 1 ] || exit 64
session_file "$1" || exit 5
size=$(wc -c < "$found")
if [ "$size" -le 65536 ]; then
  cat "$found"
else
  tail -c 65536 "$found" | sed 1d
fi
''';

const ompFollowScript = ompShState + runShLiveness + runShFollow;
const ompJournalScript = ompShState + runShLiveness + runShLock + runShJournal;
const ompStopScript = ompShState + runShLiveness + runShLock + runShStop;
const ompPruneScript = ompShState + runShLiveness + runShLock + runShPrune;
