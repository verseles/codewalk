/// Whether a run still knows its whole conversation.
///
/// `agy acp` reads a conversation when it resumes it and never again. A turn
/// that another program adds later is unknown to the run, whose next turn
/// saves the conversation without it. Every agy process appends its steps to
/// one transcript, so a step newer than the last thing the run did is not its
/// own, unless the run still owes a reply and may be working on it.
///
/// The two times are compared rather than the transcript with an earlier one:
/// the run's own turns add to it too, and end when nobody may be looking. They
/// come from the same clock. What the run did last is recorded, because an
/// idle run also announces commands, a title or usage at any time, which must
/// not make an older turn of another program look like its own.
library;

/// `worked` holds the sizes of both journals and the time, in seconds, when
/// the run last did something. Its watchdog keeps the record up to date also
/// while no client is connected, and so soon that an announcement cannot pass
/// for work after a turn of another program, which takes over 3 seconds to
/// load the conversation and answer.
const antigravityShWork = r'''
last_work() (
  i=$(wc -c < "$rd/in.jsonl")
  set -- $(stat -c '%s %Y' "$rd/out.jsonl")
  # What an idle run may send by itself. Any other line is work.
  idle='"sessionUpdate": *"\(available_commands\|session_info\|usage\|current_mode\|config_option\)_update"'
  if read -r i0 o0 t0 2>/dev/null < "$rd/worked" &&
    [ "$i0" = "$i" ] && [ "$o0" -le "$1" ] && [ -n "$t0" ] &&
    ! tail -c "+$((o0+1))" "$rd/out.jsonl" | LC_ALL=C grep -avq "$idle"; then
    printf '%s %s %s\n' "$i0" "$o0" "$t0"
  else
    printf '%s %s %s\n' "$i" "$1" "$2"
  fi
)
# Forks nothing without news. `looked` is as old as the start of the last look,
# so a line logged during it, or at the same time, is looked at again.
record_work() {
  if [ "$rd/looked" -nt "$rd/in.jsonl" ] && [ "$rd/looked" -nt "$rd/out.jsonl" ]; then
    return 0
  fi
  # Not `:`, as a shell ends when it cannot open the file for that one.
  true > "$rd/looked" &&
    last_work > "$rd/worked.tmp" && mv "$rd/worked.tmp" "$rd/worked"
}
''';

/// Requires `antigravityShLiveness` and `antigravityShJson`.
const antigravityShCurrent =
    antigravityShWork +
    r'''
# When any program last added a step to the conversation, in seconds. Fails
# when that is not known: under the path rules of the presence lock, for an
# oversized transcript, or for a time in the future. Its content is not read.
last_step() (
  case "${HOME:-}" in /*) ;; *) exit 1 ;; esac
  d=$HOME
  for name in .gemini antigravity-cli brain "$session" .system_generated logs; do
    d="$d/$name"
    [ ! -L "$d" ] && [ -d "$d" ] && [ -x "$d" ] || exit 1
  done
  f="$d/transcript.jsonl"
  [ ! -L "$f" ] && [ -f "$f" ] && [ -r "$f" ] || exit 1
  set -- $(stat -c '%s %Y' "$f")
  [ "$#" = 2 ] && [ "$1" -le 268435456 ] && [ "$2" -le "$(($(date +%s)+1))" ] || exit 1
  printf '%s\n' "$2"
)
# Whether one of the last calls of the method $1 still waits for its reply:
# those of steered prompts may come out of order. A reply comes after what the
# run had logged when the call was written, which `offsets` tells for each line.
owes() (
  calls=$(LC_ALL=C grep -ano '^{"jsonrpc":"2.0","id":"[^"]*","method":"'"$1"'"' "$rd/in.jsonl" |
    tail -n 5 | LC_ALL=C sed 's/^\([0-9]*\):{"jsonrpc":"2.0","id":\("[^"]*"\).*/\1 \2/')
  [ -n "$calls" ] || exit 1
  offsets=/dev/null
  [ "$(wc -l < "$rd/in.jsonl")" != "$(wc -l < "$rd/offsets")" ] || offsets=$rd/offsets
  while read -r line call; do
    from=$(sed -n "${line}p" "$offsets")
    # Only whole lines: the last one, cut or empty, goes with the x.
    [ -n "$( (tail -c "+$((${from:-0}+1))" "$rd/out.jsonl"; printf x) |
      LC_ALL=C sed '$d' | reply_to "$call")" ] || exit 0
  done <<END
$calls
END
  exit 1
)
# Whether another program added to the conversation of this live, idle run.
# The run may log its last step just after its last line, hence 2 seconds. A
# request of the agent is only open during a prompt.
behind() (
  alive && step=$(last_step) || exit 1
  set -- $(last_work)
  [ "$#" = 3 ] && [ "$((step-$3))" -gt 2 ] &&
    ! owes session/prompt && ! owes session/set_config_option
)
# Refuses, unwritten, what only a run that knows the whole conversation and
# whose selection is settled may get.
admit() {
  if behind; then exit 10; fi
  if alive && owes session/set_config_option; then exit 11; fi
}
''';
