import 'run_scripts.dart';

/// Shell functions for the probe of a harness. Requires `$harness`.
///
/// `locate name path:list` prints the absolute path of a program, as a login
/// shell of the user finds it or else in the usual folders; `quote text` a
/// JSON string; `facts` the members that [HostFacts] reads. None reads a
/// credential or prints the value of a variable that is not a folder.
const runShFacts =
    'set -u\numask 077\n$runShPolicy'
    r'''
pick() {
  while IFS= read -r p; do
    case "$p" in /*) [ -f "$p" ] && [ -x "$p" ] && { printf %s "$p"; return; } ;; esac
  done
  return 1
}
locate() {
  if [ -x "${SHELL:-}" ]; then
    "$SHELL" -lc "command -v $1" 2>/dev/null | pick && return
  fi
  bash -lc "command -v $1" 2>/dev/null | pick && return
  PATH="$PATH:$2" sh -c "command -v $1" | pick
}
quote() {
  printf '%s\n' "$1" | LC_ALL=C awk '
    BEGIN { printf "\""; for(i=1;i<32;i++) code[sprintf("%c",i)]=i }
    NR>1 {printf "\\n"}
    { for(i=1;i<=length;i++){
      c=substr($0,i,1)
      if(c in code) printf "\\u%04x",code[c]
      else if(c=="\"" || c=="\\") printf "\\%s",c
      else printf "%s",c
    }}
    END {printf "\""}'
}
has() { command -v "$1" >/dev/null 2>&1 && printf true || printf false; }
facts() {
  ssh=false
  [ -z "${SSH_CONNECTION:-}" ] || ssh=true
  printf '"os":%s,"arch":%s,"home":%s,"stateRoot":%s,' \
    "$(quote "$(uname -s)")" "$(quote "$(uname -m)")" "$(quote "$HOME")" \
    "$(quote "${CODEWALK_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}}/codewalk/$harness")"
  [ -z "${CODEWALK_LOCAL:-}" ] || printf '"local":true,'
  printf '"killUserProcesses":%s,"linger":%s,"sshConnectionSet":%s,"helpers":{' "$killup" "$linger" "$ssh"
  for name in setsid perl systemd-run tail timeout flock; do printf '"%s":%s,' "$name" "$(has "$name")"; done
  printf '"mkfifo":%s}' "$(has mkfifo)"
}
''';

String? _text(Object? value) =>
    value is String && value.isNotEmpty ? value : null;
bool? _bool(Object? value) => value is bool ? value : null;

/// What a machine offers to a run that must outlive its connection.
base class HostFacts {
  HostFacts.fromJson(Map<String, Object?> json)
    : os = _text(json['os'])?.toLowerCase(),
      arch = _text(json['arch']),
      home = _text(json['home']),
      stateRoot = _text(json['stateRoot']),
      killUserProcesses = _bool(json['killUserProcesses']),
      linger = _bool(json['linger']),
      local = json['local'] == true,
      sshConnectionSet = json['sshConnectionSet'] == true,
      helpers = Map.unmodifiable({
        if (json['helpers'] case final Map values)
          for (final key in const [
            'setsid',
            'perl',
            'systemd-run',
            'tail',
            'mkfifo',
            'timeout',
            'flock',
          ])
            key: values[key] == true,
      });

  final String? os, arch, home, stateRoot;
  final bool? killUserProcesses, linger;

  /// Whether this is the computer the app is on. There a program finds the
  /// desktop's keyring, as in the user's terminal, and a run leaves the app's
  /// control group by itself.
  final bool local;
  final bool sshConnectionSet;
  final Map<String, bool> helpers;

  bool get supportedSystem => os == 'linux';

  bool get canDetach {
    if (local) return helpers['setsid'] == true || helpers['perl'] == true;
    final systemd = linger == true && helpers['systemd-run'] == true;
    if (killUserProcesses == true) return systemd;
    return helpers['setsid'] == true ||
        helpers['perl'] == true ||
        (killUserProcesses == null && systemd);
  }

  bool get canKeepRunning =>
      supportedSystem &&
      canDetach &&
      (local || sshConnectionSet) &&
      helpers['tail'] == true &&
      helpers['mkfifo'] == true &&
      helpers['timeout'] == true &&
      helpers['flock'] == true;
}

/// Whether [version] is readable and no older than [minimum].
bool versionAtLeast(String? version, String minimum) {
  final match = RegExp(r'^(\d+)\.(\d+)\.(\d+)$').firstMatch(version ?? '');
  if (match == null) return false;
  final parts = minimum.split('.');
  for (var i = 0; i < 3; i++) {
    final diff = (int.tryParse(match[i + 1]!) ?? -1) - int.parse(parts[i]);
    if (diff != 0) return diff > 0;
  }
  return true;
}
