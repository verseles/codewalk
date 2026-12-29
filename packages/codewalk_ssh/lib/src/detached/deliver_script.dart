/// Shell fragments that write one record to a run's input exactly once.
library;

/// Waits for the detached writer. One that outlives the limit removes its own
/// stage; either side may be the last to look.
const runShCollect = r'''
collect() {
  end=$(($(date +%s)+$1))
  while [ ! -s "$stage/status" ]; do
    if [ -f "$stage/exchange" ] && ! running "$stage/exchange" && [ ! -s "$stage/status" ]; then
      rm -rf "$stage"
      exit 1
    fi
    if [ "$(date +%s)" -ge "$end" ]; then
      : > "$stage/abandoned"
      [ ! -s "$stage/status" ] || rm -rf "$stage"
      exit 1
    fi
    sleep 0.05
  done
  code=$(cat "$stage/status")
  rm -rf "$stage"
}
''';

/// Runs detached, so a record is never cut when SSH disconnects. Call deliver
/// only while holding the writer lock.
const runShDeliver = r'''
run_dir "$1" "$2"
stage=$3
finish() {
  code=$?
  if [ "${writing:-0}" = 1 ] && alive; then kill -TERM "$pid" || :; fi
  if [ -n "${owner:-}" ]; then unlock; fi
  # These mean that nothing was written, so not after an earlier call.
  case "${n:-1}:$code" in 1:*) ;; *:4|*:6|*:8) code=1 ;; esac
  printf '%s\n' "$code" > "$stage/status"
  if [ -e "$stage/abandoned" ]; then rm -rf "$stage"; fi
}
trap finish EXIT
trap 'exit 143' TERM
trap 'exit 129' HUP
trap 'exit 130' INT
deliver() {
  alive && [ -p "$rd/in" ] && [ ! -L "$rd/in" ] || exit 4
  [ -f "$sd/owned" ] && [ ! -L "$sd/owned" ] || exit 8
  # A killed copier may have left half a record in the FIFO. Fail closed.
  [ ! -e "$rd/.writing" ] || exit 4
  if [ -f "$stage/id" ]; then
    if grep -Fx -f "$stage/id" "$rd/answers.log" >/dev/null; then exit 3
    else [ "$?" = 1 ] || exit 1; fi
  fi
  : > "$rd/.writing"
  writing=1
  if [ -f "$stage/id" ]; then cat "$stage/id" >> "$rd/answers.log"; fi
  # The boundary places steering and answers between the correct output lines.
  wc -c < "$rd/out.jsonl" >> "$rd/offsets"
  cat "$1" >> "$rd/in.jsonl"
  # The run may have read it, also if it ended meanwhile.
  timeout -k 1 30 sh -c 'cat "$1" > "$2"' sh "$1" "$rd/in" || exit 1
  rm "$rd/.writing"
  writing=0
}
''';
