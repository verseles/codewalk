/// Shell fragments for runs that outlive the connection which started them:
/// their state on the machine, liveness, writer lock, journal and stop.
///
/// Released apps attach to live runs, so paths, file names and exit codes
/// here never change without a migration. A script starts with
/// `harness=<name>` and [runShState]; ids and paths travel as arguments.
library;

/// Requires `$harness`, which names the folder of the state.
const runShState = r'''set -eu
umask 077
root="${CODEWALK_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}}/codewalk/$harness"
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

/// Boot and /proc start ticks both matter: a pid can be reused on one boot.
const runShLiveness = r'''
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

/// Use one lock for admission, journaling and stopping. A competing reaper
/// must recheck ownership after obtaining the right to remove a stale lock.
///
/// An exchange of control calls keeps the lock until its last reply. Whoever
/// waits for it leaves a .yield marker, at once when urgent (Stop, Interrupt)
/// and 5 seconds before giving up otherwise; the exchange then gives up its
/// remaining calls and releases the lock, so no waiter times out on it. One
/// that is not worth that is quiet: it leaves none.
const runShLock = r'''
urgent=false
force=false
quiet=false
deadline=
unlock() {
  [ "$(cat "$lock/owner" 2>/dev/null)" = "$owner" ] || return 0
  rm -f "$lock/owner"
  # It stays when the next holder is already in, see claim.
  rmdir "$lock" 2>/dev/null || :
}
# The folder alone proves nothing: when several processes create it at once,
# the mkdir of uutils (Ubuntu since 25.10) tells more than one that it did.
# Only one can create the file, which the shell does itself.
claim() {
  mkdir "$lock" 2>/dev/null &&
    (set -C; printf '%s\n' "$owner" > "$lock/owner") 2>/dev/null
}
# Whether the process recorded in a file, as "boot pid ticks", still runs.
running() {
  read -r b p t 2>/dev/null < "$1" || return 1
  [ "$b" = "$boot" ] && [ -n "$t" ] && [ "$(ticks "$p")" = "$t" ]
}
wanted() {
  for f in "$sd"/.yield.*; do
    [ -f "$f" ] || continue
    if running "$f"; then return 0; fi
    rm -f "$f"
  done
  return 1
}
# An exchange that was started and has not finished, though it may still be
# waiting for the lock.
exchanging() {
  for f in "$rd"/.write.*/exchange; do
    [ -f "$f" ] && [ ! -e "${f%/*}/status" ] || continue
    if running "$f"; then return 0; fi
  done
  return 1
}
# Leave the marker if it is due. It appears whole: an empty one would be
# taken for that of a dead process.
ask() {
  [ "$quiet" = false ] && [ ! -e "$want" ] || return 0
  if [ "$urgent" = true ] || [ "$((limit-$(date +%s)))" -le 5 ]; then
    printf '%s\n' "$owner" > "$sd/.ask.$$"
    mv "$sd/.ask.$$" "$want"
  fi
}
# Take the lock with every started exchange finished, in 15 seconds in all.
# The marker stays between tries, so an exchange that gets the lock first
# finds it before its first call.
acquire_settled() {
  deadline=$(($(date +%s)+15))
  acquire
  while exchanging; do
    ask
    unlock
    if [ "$(date +%s)" -ge "$deadline" ]; then rm -f "$want"; exit 6; fi
    sleep 0.05
    acquire
  done
  deadline=
  rm -f "$want"
}
# Exits 6 without the lock after 15 seconds, or by the caller's $deadline.
# With $force it returns without the lock instead, after 5 seconds.
acquire() {
  lock="$sd/lock"
  owner="$boot $$ $(ticks "$$")"
  want="$sd/.yield.$$"
  patience=15
  [ "$force" = false ] || patience=5
  limit=${deadline:-$(($(date +%s)+patience))}
  while ! claim; do
    if [ "$(date +%s)" -ge "$limit" ]; then
      rm -f "$want"
      [ "$force" = false ] || return 0
      exit 6
    fi
    ask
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
        # Up to v2.45.0 the owner was written to a temporary file first.
        rm -f "$lock/owner" "$lock/owner.tmp"
        rmdir "$lock" 2>/dev/null || :
      fi
    ) 9<"$sd"
    sleep 0.05
  done
  [ -n "$deadline" ] || rm -f "$want"
}
''';

/// Whether this machine ends the processes of a user who left.
const runShPolicy = r'''
killup=null
linger=null
case "$(loginctl show-user "$(id -un)" -p Linger 2>/dev/null)" in
  Linger=yes|Linger=true|Linger=1) linger=true ;;
  Linger=no|Linger=false|Linger=0) linger=false ;;
esac
case "$(busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager KillUserProcesses 2>/dev/null)" in
  'b true') killup=true ;;
  'b false') killup=false ;;
esac
''';

/// Pass variable names, never secret values on the command line. systemd
/// must leave shell program text and paths containing dollar signs intact.
///
/// Requires `forwards`, which tells whether the variable named by its argument
/// must reach a run started as a systemd unit.
const runShDetach =
    runShPolicy +
    r'''
detach() {
  # On this computer the scope takes the place of a unit.
  scope=${CODEWALK_SCOPE:-}
  [ -z "${CODEWALK_LOCAL:-}" ] || killup=false
  if [ "$killup" = true ] || {
    [ "$killup" = null ] && [ "$linger" = true ] && command -v systemd-run >/dev/null;
  }; then
    [ "$linger" = true ] && [ -n "${SSH_CONNECTION:-}" ] || exit 1
    systemd-run --help 2>&1 | grep -q -- '--expand-environment' || exit 1
    names=$(env | sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' | sort -u)
    for name in $names; do
      case "$name" in
        PATH|HOME|XDG_*) ;;
        *) [ "${writer_only:-false}" = false ] && forwards "$name" || continue ;;
      esac
      printenv "$name" >/dev/null && set -- "--setenv=$name" "$@"
    done
    systemd-run --user --collect --quiet --expand-environment=no "$@" </dev/null >/dev/null
  elif command -v setsid >/dev/null; then
    $scope setsid nohup "$@" </dev/null >/dev/null 2>&1 &
  elif command -v perl >/dev/null; then
    $scope perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV or exit 127' -- "$@" </dev/null >/dev/null 2>&1 &
  else
    exit 1
  fi
}
''';

/// Arguments: session, run and the sizes of input, output and offsets that
/// were read before. A consistent input suffix and the output that was already
/// visible, before releasing the writer lock. The output may end in a partial
/// line. Requires [runShLiveness] and [runShLock].
const runShJournal = r'''
[ "$#" = 5 ] || exit 64
run_dir "$1" "$2"
for n in "$3" "$4" "$5"; do case "$n" in ''|*[!0-9]*) exit 64 ;; esac; done
[ -d "$sd" ] || exit 5
acquire_settled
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

/// Arguments: session, run, byte offset. Resync on exit 5.
const runShFollow = r'''
[ "$#" = 3 ] || exit 64
run_dir "$1" "$2"
case "$3" in ''|*[!0-9]*|0?*) exit 64 ;; esac
resync() { printf '{"codewalk":"resync"}\n'; exit 5; }
matches || resync
out="$rd/out.jsonl"
[ -f "$out" ] && [ ! -L "$out" ] && [ "$(wc -c < "$out")" -ge "$3" ] || resync
exec tail -s 0.1 -c "+$(($3+1))" -f "$out"
''';

/// Arguments: session, run and optionally the sizes of both journals, to stop
/// it only if they are unchanged. Never signal a recycled pid. Exit 4 if it
/// had already ended, 6 if it changed or, with sizes, on lock timeout.
///
/// A run that does not read its input keeps its writer, and so the lock, for
/// up to 30 seconds. Stopping needs only its verified pid, so after 5 seconds
/// it goes ahead without the lock, which also frees that writer.
const runShStop = r'''
[ "$#" = 2 ] || [ "$#" = 4 ] || exit 64
run_dir "$1" "$2"
[ -d "$rd" ] || exit 4
if [ "$#" = 2 ]; then
  urgent=true
  force=true
fi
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

/// Arguments: session, run. Asks an exchange in progress to give up between
/// calls, and returns once it released the lock.
const runShYield = r'''
[ "$#" = 2 ] || exit 64
run_dir "$1" "$2"
[ -d "$rd" ] || exit 4
urgent=true
acquire_settled
unlock
''';

/// Argument: retention in days. Preserve ownership and all live runs.
const runShPrune = r'''
[ "$#" = 1 ] || exit 64
case "$1" in ''|*[!0-9]*) exit 64 ;; esac
for stage in "$root"/*/.start.*; do
  [ -d "$stage" ] && [ ! -L "$stage" ] || continue
  [ -n "$(find "$stage" -prune -mmin +10 -print)" ] || continue
  rm -rf "$stage"
done
for stage in "$root"/*/*/.write.*; do
  [ -d "$stage" ] && [ ! -L "$stage" ] || continue
  parent=${stage%/*}
  run_dir "$(basename "${parent%/*}")" "${parent##*/}"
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
