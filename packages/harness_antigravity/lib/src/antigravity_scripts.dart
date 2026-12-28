/// Fixed POSIX shell programs for Linux. Paths and ids travel as arguments;
/// RPC bodies travel only over stdin.
library;

import 'dart:convert';

import 'antigravity_acp.dart';
import 'antigravity_shell.dart';

export 'antigravity_scripts_runs.dart';
export 'antigravity_write_script.dart';

const antigravityMinimumVersion = '1.6.1';
const antigravityMaxLineBytes = 16 * 1024 * 1024;

const antigravityShPolicy = r'''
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

/// No arguments. Never reads authentication files or emits environment values
/// other than the paths required to start a run.
const antigravityProbeScript =
    'set -u\numask 077\n$antigravityShPolicy'
    r'''
pick() {
  while IFS= read -r p; do
    case "$p" in /*) [ -f "$p" ] && [ -x "$p" ] && { printf %s "$p"; return; } ;; esac
  done
  return 1
}
locate() {
  if [ -x "${SHELL:-}" ]; then
    "$SHELL" -lc 'command -v agy' 2>/dev/null | pick && return
  fi
  bash -lc 'command -v agy' 2>/dev/null | pick && return
  PATH="$PATH:$HOME/.local/bin:/usr/local/bin:/opt/homebrew/bin" sh -c 'command -v agy' | pick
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
agy=$(locate)
version=
if [ -n "$agy" ]; then version=$("$agy" --version 2>/dev/null | head -n 1); fi
ssh=false
[ -z "${SSH_CONNECTION:-}" ] || ssh=true
printf '{"os":%s,"arch":%s,"home":%s,"stateRoot":%s,"agy":%s,"version":%s,' \
  "$(quote "$(uname -s)")" "$(quote "$(uname -m)")" "$(quote "$HOME")" \
  "$(quote "${CODEWALK_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}}/codewalk/antigravity")" \
  "$(quote "$agy")" "$(quote "$version")"
[ -z "${CODEWALK_LOCAL:-}" ] || printf '"local":true,'
printf '"killUserProcesses":%s,"linger":%s,"sshConnectionSet":%s,"helpers":{' "$killup" "$linger" "$ssh"
for name in setsid perl systemd-run tail timeout flock; do printf '"%s":%s,' "$name" "$(has "$name")"; done
printf '"mkfifo":%s},"apiKeyEnv":[' "$(has mkfifo)"
sep=
for name in GEMINI_API_KEY GOOGLE_API_KEY GOOGLE_GENAI_USE_VERTEXAI; do
  if printenv "$name" >/dev/null 2>&1; then
    printf '%s"%s"' "$sep" "$name"
    sep=,
  fi
done
printf ']}\n'
''';

// Validate before opening the FIFO. Parse strings as tokens so embedded
// punctuation, nested ids and escaped JSON in tool output cannot end a call.
const antigravityShJson = r'''
inspect() {
  LC_ALL=C awk -v feature="${feature:-}" '
  function fail(){ bad=1; exit 2 }
  function peek( c){
    do { c=substr($0,p++,1) } while(c==" " || c=="\t")
    p--; return c
  }
  function str( start,c){
    start=p
    if(substr($0,p++,1)!="\"") fail()
    while(p<=length){
      c=substr($0,p++,1)
      if(c=="\"") return substr($0,start,p-start)
      if(c~/[[:cntrl:]]/) fail()
      if(c=="\\"){
        c=substr($0,p++,1)
        if(c=="u"){
          if(substr($0,p,4)!~/^[a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9]$/) fail()
          p+=4
        } else if(c!~/^["\\\/bfnrt]$/) fail()
      }
    }
    fail()
  }
  function value(depth,parent, c,endc,key,start){
    if(depth>96) fail()
    c=peek()
    if(c=="\""){ str(); return }
    if(c!="{" && c!="["){
      if(!match(substr($0,p,512),/^(null|false|true|-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?)/)) fail()
      p+=RLENGTH; return
    }
    endc=(c=="{" ? "}" : "]"); p++
    if(peek()==endc){ p++; return }
    while(1){
      if(endc=="}"){
        peek(); key=str()
        if(peek()!=":") fail()
        p++
      }
      peek(); start=p; value(depth+1,key)
      if(depth==0){
        if(key=="\"id\""){ if(id!="") fail(); id=substr($0,start,p-start) }
        if(key=="\"result\"" || key=="\"error\"") reply=1
        if(key=="\"error\"") failed=1
      }
      if(depth==1 && parent=="\"result\"" && key=="\"protocolVersion\"")
        protocol=substr($0,start,p-start)
      if(depth==2 && parent=="\"agentCapabilities\"" && key=="\"loadSession\"" && substr($0,start,p-start)=="true")
        load=1
      if(depth==3 && parent=="\"sessionCapabilities\"" && key=="\"" feature "\"" && substr($0,start,1)=="{")
        supported=1
      c=peek(); p++
      if(c==endc) return
      if(c!=",") fail()
    }
  }
  {
    if(NR!=1 || substr($0,1,1)!="{" || substr($0,length,1)!="}") fail()
    p=1; value(0,"")
    if(p!=length+1) fail()
  }
  END {
    if(bad || NR!=1) exit 2
    if(protocol=="1" && feature!="" && !(feature=="load" ? load : supported)) protocol="unsupported"
    if(reply) print "reply:" (failed ? "error" : protocol) ":" id
    else print "call:" id
  }'
}
# Prints the tag of the reply to the call $1 among the lines of stdin.
reply_to() {
  LC_ALL=C grep -aF -- "$1" |
    while IFS= read -r line; do
      tag=$(printf '%s\n' "$line" | inspect) || continue
      case "$tag" in "reply:"*":$1") printf '%s\n' "$tag"; break ;; esac
    done
}
''';

/// Runs initialize followed by one or more calls, in order, in a fresh ACP
/// process. Each response is emitted along with any preceding replay updates.
Future<AntigravityShellResult> antigravityOneshot(
  AntigravityShell shell,
  String path,
  String cwd,
  List<AcpRequest> requests, {
  int seconds = 10,
}) {
  if (requests.length < 2 ||
      requests.first.method != AcpMethod.initialize ||
      requests.any(
        (r) => r.id is! String || !_clientId.hasMatch(r.id as String),
      ) ||
      requests.map((r) => r.id).toSet().length != requests.length) {
    throw ArgumentError(
      'Expected initialize and calls with unique CodeWalk ids',
    );
  }
  final input = utf8.encode(requests.map((r) => '${r.encode()}\n').join());
  return shell.run(
    antigravityOneshotScript,
    [
      path,
      cwd,
      requests.last.id as String,
      '$seconds',
      '${input.length}',
      switch (requests[1].method) {
        AcpMethod.load => 'load',
        AcpMethod.list => 'list',
        AcpMethod.fork => 'fork',
        _ => '',
      },
    ],
    stdin: input,
    timeout: Duration(seconds: seconds + 3),
  );
}

final _clientId = RegExp(r'^cw\.[a-zA-Z0-9-]+\.[0-9]+$');

/// Arguments: agy, project, final client id, deadline seconds, byte count.
/// Stdin: LF-terminated request lines. Exit 124 on deadline, 7 on wrong ACP.
const antigravityOneshotScript =
    r'''set -eu
umask 077
[ "$#" = 6 ] || exit 64
case "$1" in /*) [ -x "$1" ] || exit 127 ;; *) exit 64 ;; esac
case "$2" in /*) cd "$2" || exit 64 ;; *) exit 64 ;; esac
case "$3" in cw.*) ;; *) exit 64 ;; esac
case "$4" in ''|0*|*[!0-9]*) exit 64 ;; esac
case "$5" in ''|*[!0-9]*) exit 64 ;; esac
case "$6" in ''|load|list|fork) ;; *) exit 64 ;; esac
[ "$5" -le 16777216 ] || exit 2
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
mkfifo "$d/in" "$d/out"
head -c 16777217 > "$d/calls"
[ "$(wc -c < "$d/calls")" = "$5" ] || exit 2
[ "$(tail -c 1 "$d/calls" | wc -l)" = 1 ] || exit 2
cat > "$d/client" <<'AGY_CLIENT'
set -eu
''' +
    antigravityShJson +
    r'''
exec 3<>"$1/in"
"$2" acp <&3 >"$1/out" 2>/dev/null &
agent=$!
trap 'kill -TERM "$agent" 2>/dev/null || :; wait "$agent" || :' EXIT
trap 'exit 124' TERM HUP INT
exec 4<"$1/out"
first=true
feature=$4
while IFS= read -r request; do
  call=$(printf '%s\n' "$request" | inspect) || exit 2
  case "$call" in 'call:"cw.'*'"') ;; *) exit 2 ;; esac
  id=${call#call:}
  printf '%s\n' "$request" >&3
  while :; do
    IFS= read -r line <&4 || exit 4
    printf '%s\n' "$line"
    case "$line" in *"$id"*) ;; *) continue ;; esac
    reply=$(printf '%s\n' "$line" | inspect) || exit 2
    case "$reply" in "reply:"*":$id") break ;; esac
  done
  if [ "$first" = true ]; then
    [ "$reply" = "reply:1:$id" ] || exit 7
    feature=
    first=false
  fi
  if [ "$id" = "\"$3\"" ]; then
    # Load can publish the title, context and slash commands just after its
    # response. Drain only complete records during a short grace period.
    if [ "$4" = load ]; then
      timeout 0.15 cat <&4 > "$1/late" || :
      while IFS= read -r late; do printf '%s\n' "$late"; done < "$1/late"
    fi
    exit 0
  fi
done < "$1/calls"
exit 2
AGY_CLIENT
timeout -k 1 "$4" sh "$d/client" "$d" "$1" "$3" "$6"
''';
