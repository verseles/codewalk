/// The same scripts for the small shell that CodeWalk carries to Windows
/// (busybox-w32), made from the POSIX ones, whose text stays as it is.
library;

import 'claude_run_work.dart';
import 'claude_scripts.dart';
import 'claude_task_output.dart';

/// Needed where a script asks whether the process that a file tells of still
/// runs. Windows gives the number of an ended process to another one soon, so
/// the number alone proves nothing: the process is the one meant only when it
/// was born before the file was written, which also holds after a restart or a
/// new sign-in. What cannot be read counts as alive, but with `strict` set, for
/// what is about to end it, as not.
///
/// The age comes from `ps`, as `3:04`, `1h05`, `1d03` or `100d`: the older,
/// the coarser. It keeps the start in 32 bits of milliseconds, so once Windows
/// is up for 49.7 days a new process seems that much older: the rest of the
/// division is its age, as no run lives that long. With `once` set, one `ps`
/// serves the whole script.
///
/// There is no single quote in this text, as it also goes inside of them.
const _lives = r'''
seen=
lives() {
  kill -0 "$1" 2>/dev/null || return 1
  wrote=$(stat -c %Y "$2" 2>/dev/null) || return "$strict"
  if [ -z "${once-}" ] || [ -z "$seen" ]; then
    # Before `ps`, which may take a while: an error leans toward alive.
    seen_at=$EPOCHSECONDS
    seen=$(ps -o pid,etime 2>/dev/null)
  fi
  who=$1
  set -- $seen
  while [ "$#" -gt 1 ] && [ "$1" != "$who" ]; do shift 2; done
  [ "$#" -gt 1 ] || return "$strict"
  case "$2" in
    *:*) age=$((${2%:*} * 60 + 1${2#*:} - 100)) slack=3 ;;
    *h*) age=$((${2%h*} * 3600 + (1${2#*h} - 100) * 60)) slack=63 ;;
    *d?*) age=$((${2%d*} * 86400 + (1${2#*d} - 100) * 3600)) slack=3603 ;;
    *d) age=$((${2%d} * 86400)) slack=86403 ;;
    *) return "$strict" ;;
  esac
  age=$(((age + slack) % 4294967 - slack))
  [ "$((seen_at - age))" -le "$((wrote + slack))" ]
}
''';

/// Ends a run: the end of its input first, which is how Claude Code leaves by
/// itself, and after 3 seconds its whole tree, the parents first.
///
/// The signals of this shell are not used. Its `kill -TERM` starts a thread in
/// the other program, and its `kill` of a tree goes by the parent's number
/// alone: a program whose parent ended long ago keeps that number, and would
/// be ended with the run that got it since. So a child is one only when it is
/// not older than its parent, as far as the ages of `ps` tell, which are undone
/// as in [_lives]; what it does not tell is left alone.
const _endRun = r'''
end_tree() {
  for member in $(ps -o pid,ppid,etime 2>/dev/null | awk -v root="$1" "
    {
      g = 0
      if (split(\$3, t, \":\") == 2) a = t[1] * 60 + t[2]
      else if (split(\$3, t, \"h\") == 2) { a = t[1] * 3600 + t[2] * 60; g = 59 }
      else if (split(\$3, t, \"d\") == 2) {
        a = t[1] * 86400 + t[2] * 3600
        g = t[2] == \"\" ? 86399 : 3599
      } else next
      up[\$1] = \$2
      age[\$1] = (a + g) % 4294967 - g
      most[\$1] = age[\$1] + g
    }
    END {
      for (p in up) {
        q = p
        for (n = 0; q + 0 > 1 && q + 0 != root + 0 && n < 64; n++) {
          if (!(up[q] in age) || age[q] > most[up[q]]) break
          q = up[q]
        }
        if (q in age && q + 0 == root + 0) { at[p] = n; if (n > deep) deep = n }
      }
      for (n = 0; n <= deep; n++) for (p in at) if (at[p] == n) print p
    }"); do
    [ "$member" = "$$" ] || kill -KILL "$member" 2>/dev/null
  done
}
gone_within() {
  turns=$2
  while kill -0 "$1" 2>/dev/null; do
    [ "$turns" -gt 0 ] || return 1
    usleep 50000
    turns=$((turns - 1))
  done
}
end_run() {
  : > "$1/end"
  gone_within "$2" 60 && return 0
  # The number may be of another program since.
  strict=1 seen=
  lives "$2" "$1/meta" || return 0
  end_tree "$2"
  gone_within "$2" 40
}
''';

/// `sleep` is a process here and `usleep` is not.
const _sleep = r'''
sleep() {
  case "$1" in
    0.01) usleep 10000 ;;
    0.05) usleep 50000 ;;
    *) command sleep "$1" ;;
  esac
}
''';

/// What Claude Code itself must not see, and the user's own `HOME`.
const _clean =
    r'unset CODEWALK_LOCAL CODEWALK_STATE_HOME CODEWALK_SCOPE CODEWALK_CLAUDE '
    r'BB_GLOBBING; if [ -n "${CODEWALK_USER_HOME-}" ]; then '
    r'export HOME="$CODEWALK_USER_HOME"; else unset HOME; fi; '
    r'unset CODEWALK_USER_HOME';

/// A native program cannot read a FIFO of a POSIX layer, so the input is the
/// journal itself. Whoever writes appends to it and then creates `go`; this
/// removes `go` and then reads to the end, so nothing is missed. At rest it
/// starts no process. `end` ends the input, and Claude Code's own end ends the
/// loop.
const _runner =
    r"""runner='mask=$1; shift; p=$1; shift; in=$1; shift; out=$1; shift; err=$1; shift; proj=$1; shift; first=$1; shift; echo "$$" > "$p.tmp" && mv "$p.tmp" "$p" || exit 1; cd "$proj" || exit 1; case "$mask" in [0-7][0-7][0-7]|0[0-7][0-7][0-7]) umask "$mask" ;; esac; here=${in%/*}
{
  exec 3<"$in" || exit 1
  cat <&3
  while [ ! -e "$here/end" ]; do
    if [ -e "$here/go" ]; then rm -f "$here/go"; cat <&3; else usleep 100000; fi
  done
  cat <&3
} | {
  """
    '$_clean\n'
    r"""
  "$@" >>"$out" 2>>"$err"
  : > "$here/end"
}'
""";

const _start =
    r'''sh -X -c "$runner" sh "$mask" "$pidfile" "$rdir/in.jsonl" "$rdir/out.jsonl" "$rdir/err.log" "$project" "$first" "$@" </dev/null >/dev/null 2>&1 &

''';

/// Claude Code tells its own number, and the run is known by the one of the
/// shell around it, which `lives` and a stop need. So the run also keeps the
/// first program below that shell, and tells that one.
const _own = r'''child_pid=$pid
own=
i=0
while [ -z "$own" ] && [ "$i" -lt 100 ] && is_alive "$pid"; do
  [ "$i" = 0 ] || usleep 50000
  own=$(ps -o pid,ppid,comm 2>/dev/null | awk -v root="$pid" '
    { up[$1] = $2; name[$1] = tolower($NF) }
    END {
      for (p in up) {
        if (name[p] !~ /[.]exe$/ || name[p] ~ /^(busybox|conhost)/) continue
        q = p
        for (n = 0; q + 0 > 1 && q + 0 != root + 0 && n < 64; n++) q = up[q]
        if (q + 0 == root + 0 && (best == "" || n < least)) { best = p; least = n }
      }
      print best
    }')
  i=$((i + 1))
done
''';

/// One `stat` for the many files of a folder, where each process counts.
const _metadata = r'''metadata_loop() {
  for d in "$root"/projects/*; do
    rel=${d#"$root"/}
    dir_allowed "$d" && cd -- "$d" 2>/dev/null || continue
    format="%Y %s ${rel//%/%%}/%n"
    set --
    for f in *.jsonl; do
      [ -f "$f" ] && [ ! -L "$f" ] || continue
      set -- "$@" "$f"
      # A command line of Windows has 32,767 characters, and a name 255.
      if [ "$#" -ge 100 ]; then
        stat -c "$format" -- "$@" 2>/dev/null
        set --
      fi
    done
    [ "$#" -eq 0 ] || stat -c "$format" -- "$@" 2>/dev/null
  done | awk -v before="$before" '
    { if ($1 < 0) sub(/^-[0-9]+/, "0") }
    before == "" || $1 + 0 < before + 0
  '
}

''';

/// As the list of the runs reads it: no process for an ended run.
const _runMeta = r'''  pid= boot=
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      pid=*) : "${pid:=${line#*=}}" ;;
      boot=*) : "${boot:=${line#*=}}" ;;
    esac
  done < "$meta"
  case "$pid" in ''|*[!0-9]*) continue ;; esac
  [ "$boot" = "$current" ] || continue
''';

const _watch =
    r'''sh -X -c "$watcher" sh "$pid" "$rdir/in.jsonl" "$rdir/out.jsonl" "$watchdog_minutes" "$watchdog_interval" </dev/null >/dev/null 2>&1 &
''';

final _made = <String, String>{};

/// [posix] for the shell on Windows. Every change must find what it changes,
/// or this throws: a later edit of a script is noticed by the tests on any
/// system.
///
/// A shell started inside a script needs `-X` of its own, or it would give
/// Claude Code an environment with `/` in place of each `\`.
String claudeWindowsScript(String posix) => _made[posix] ??= _translate(posix);

String _translate(String posix) {
  final edit = _Edit(posix);
  if (posix == claudeProbeScript) _probe(edit);
  if (posix == claudeLaunchScript) _launch(edit);
  if (posix == claudeWriteScript) _write(edit);
  if (posix == claudeStopScript) {
    edit.swap(
      r'if ! kill -TERM "$pid" 2>/dev/null; then',
      r'if ! end_run "$rdir" "$pid"; then',
    );
  }
  if (posix == claudeStateScript) {
    edit.swap(
      '  *) pid_json=\$pid ;;\nesac\n',
      '  *) pid_json=\$pid ;;\nesac\n'
          r'own=$(meta_get "$meta" claude)'
          '\n'
          r'''case "$own" in ''|*[!0-9]*) ;; *) pid_json=$own ;; esac'''
          '\n',
    );
  }
  if (posix == claudeRunsScript) {
    edit
      ..swap('  pid= boot= ', '  own= pid= boot= ')
      ..swap(
        '      boot=*) ',
        r'      claude=*) : "${own:=${line#*=}}" ;;'
            '\n      boot=*) ',
      )
      ..swap(
        '  quote "\$dir"\n',
        r'''  case "$own" in ''|*[!0-9]*) ;; *) pid=$own ;; esac'''
            '\n  quote "\$dir"\n',
      );
  }
  if (posix == claudeSessionsScript) {
    edit.between('metadata_loop() {\n', 'metadata_find() {\n', _metadata);
  }
  if (posix == claudeRunWorkScript) {
    edit.between(
      r'  pid=$(meta_get "$meta" pid)',
      '  kill -0 "\$pid"',
      _runMeta,
    );
  }
  if (posix == claudeTaskOutputScript) {
    // The user's own name, in the path, may have a space or an accent.
    edit
      ..swap(r'*[!A-Za-z0-9._/@+-]*|*/../*|*/./*)', '*/../*|*/./*)')
      ..swap('/*/tasks/*.output)', '[A-Za-z]:/*/tasks/*.output)');
  }
  edit
    ..each(
      RegExp(r'(?<=^|[ \t])/\*\)', multiLine: true),
      (_) => '/*|[A-Za-z]:/*)',
    )
    // One value, as `lives` tells what the number of a start would.
    ..each(
      RegExp(
        r'if \[ -r /proc/sys/kernel/random/boot_id \]; then\n'
        r'( +)(current=\$\()?tr [^\n]*\n *else\n[^\n]*\n *fi',
      ),
      (match) => match[2] == null ? 'printf windows' : 'current=windows',
    )
    ..each(
      RegExp(r'kill -0 "\$(slp|rp|pid|m_pid)" 2>/dev/null'),
      (match) =>
          'lives "\$${match[1]}" ${switch (match[1]) {
            'slp' => r'"$sl/pid"',
            'rp' => posix == claudeWriteScript ? r'"$lock.reap/pid"' : r'"$l.reap/pid"',
            _ => r'"$meta"',
          }}',
    )
    ..each(
      'unset CODEWALK_LOCAL CODEWALK_STATE_HOME CODEWALK_SCOPE\n',
      (_) => '$_clean\n',
    );
  final text = edit.text;
  if (RegExp(
    r'/proc/sys|sysctl|kill -TERM|mkfifo "|setsid sh|systemd-run -|\$rdir/in"|sh -c "\$',
  ).hasMatch(text)) {
    throw StateError('A part of this script has no form for Windows');
  }
  return '${_helpers(text, listing: RegExp(r'for \w+ in "\$root"/').hasMatch(posix), strict: posix == claudeStopScript)}'
      '$text';
}

String _helpers(String text, {bool listing = false, bool strict = false}) => [
  if (text.contains('lives "')) ...[
    listing ? 'once=1\n' : 'once=\n',
    'strict=${strict ? 1 : 0}\n',
    _lives,
  ],
  if (text.contains('end_run "') || text.contains('end_tree "')) _endRun,
  if (text.contains('sleep 0.0')) _sleep,
].join();

/// The app looked for Claude Code already. The `bash` that is in the path of
/// Windows may be the one of WSL, which is another computer.
void _probe(_Edit edit) =>
    edit.between('find_claude() {\n', 'json_escape() {\n', r'''find_claude() {
  printf '%s\n' "${CODEWALK_CLAUDE-}" | pick_path
}

''');

void _launch(_Edit edit) {
  edit
    ..swap(r'if is_alive "$mp" &&', r'if lives "$mp" "$m" &&')
    ..swap(
      r'kill -TERM "$child_pid" 2>/dev/null || true',
      r'end_tree "$child_pid"',
    )
    ..swap("mkfifo \"\$rdir/in\" || fail_run 'cannot create input fifo'\n", '')
    ..between("runner='", 'pidfile=', _runner)
    ..between('detach=\n', 'i=0\n', _start)
    ..swap('child_pid=\$pid\n', _own)
    ..swap(
      '  printf \'boot=%s\\n\' "\$boot"\n',
      r'''  [ -z "$own" ] || printf 'claude=%s\n' "$own"'''
          '\n  printf \'boot=%s\\n\' "\$boot"\n',
    )
    ..swap(r'"$run" "$pid" "$boot"', r'"$run" "${own:-$pid}" "$boot"')
    ..swap(
      "watcher='pid=\$1;",
      "watcher='once=\nstrict=0\n$_lives$_endRun"
          'pid=\$1;',
    )
    ..swap(
      r'while kill -0 "$pid" 2>/dev/null; do',
      r'while lives "$pid" "${in%/*}/meta"; do',
    )
    ..swap(
      r'kill -TERM "$pid" 2>/dev/null || true',
      r'strict=1; ! lives "$pid" "${in%/*}/meta" || end_run "${in%/*}" "$pid"',
    )
    ..between(
      r'if [ "$detach" = systemd ]; then',
      'release_lock\nprintf',
      _watch,
    );
}

/// The writer works in the same shell: closing the app does not end it here,
/// so it needs no process of its own, and nobody has to wait for its word.
void _write(_Edit edit) => edit
  ..between("writer='", 'boot_id() {', 'owned=0; lock=\$rdir/lock\n')
  ..swap(
    '  printf "%s\\n" "\$code" > "\$status.tmp" && mv "\$status.tmp" "\$status"\n',
    '',
  )
  ..swap('if [ ! -p "\$rdir/in" ]; then\n', 'if [ -e "\$rdir/end" ]; then\n')
  ..between(
    r'cat "$part" > "$rdir/in" &',
    'if [ "\$kind" = answer ]; then\n  if ! mkdir',
    ': > "\$rdir/go" || finish 1\n',
  )
  ..between("finish 0'", null, 'finish 0\n');

final class _Edit {
  _Edit(this.text);
  String text;

  /// Changes [from], which is there once.
  void swap(String from, String to) {
    final at = text.indexOf(from);
    if (at < 0 || text.indexOf(from, at + 1) >= 0) {
      throw StateError('Not there once: $from');
    }
    text = text.replaceRange(at, at + from.length, to);
  }

  /// Changes what goes from [start], which is there once, up to [end].
  void between(String start, String? end, String to) {
    final at = text.indexOf(start);
    final until = end == null ? text.length : text.indexOf(end, at + 1);
    if (at < 0 || until < 0 || text.indexOf(start, at + 1) >= 0) {
      throw StateError('Not there once: $start');
    }
    text = text.replaceRange(at, until, to);
  }

  void each(Pattern from, String Function(Match match) to) =>
      text = text.replaceAllMapped(from, to);
}
