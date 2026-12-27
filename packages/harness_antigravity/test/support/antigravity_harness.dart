import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:harness_antigravity/harness_antigravity.dart';

/// An isolated account. Both login-shell lookups are shims so the tests
/// cannot accidentally discover the developer's installed agy.
final class AgyHarness {
  AgyHarness({bool systemd = false, Map<String, String> extra = const {}}) {
    Directory(project).createSync();
    void executable(String name, String source) {
      File('$home/$name').writeAsStringSync('#!/bin/sh\n$source\n');
      if (Process.runSync('chmod', ['700', '$home/$name']).exitCode != 0) {
        throw StateError('chmod failed');
      }
    }

    executable('agy', _fake);
    executable('bash', r'echo "$HOME/agy"');
    executable('busctl', 'echo b $systemd');
    executable('loginctl', 'echo Linger=yes');
    executable('systemd-run', r'''
if [ "$1" = --help ]; then echo --expand-environment; exit; fi
while [ "${1#--}" != "$1" ]; do
  printf '%s\n' "$1" >> "$HOME/flags"
  shift
done
setsid "$@" </dev/null >/dev/null 2>&1 &
''');
    shell = LocalAntigravityShell(
      includeParentEnvironment: false,
      workingDirectory: home,
      environment: {
        'HOME': home,
        'PATH': '$home:/usr/bin:/bin',
        'SHELL': '$home/bash',
        'XDG_STATE_HOME': '$home/state',
        'SSH_CONNECTION': '127.0.0.1 20 127.0.0.1 22',
        'CODEWALK_AGY_WATCHDOG_INTERVAL': '1',
        ...extra,
      },
    );
  }

  final home = Directory.systemTemp.createTempSync('cw-agy-').path;
  String get project => "$home/a 'project' \\\$";
  String get agy => '$home/agy';
  String get session => '$home/state/codewalk/antigravity/s1';
  String get run => '$session/r1';
  late final LocalAntigravityShell shell;

  Future<AntigravityShellResult> execute(
    String script,
    List<String> args, {
    String? input,
  }) => shell.run(
    script,
    args,
    stdin: input == null ? null : utf8.encode(input),
    timeout: const Duration(seconds: 20),
  );

  Future<AntigravityProbe> probe() async => AntigravityProbe.fromJson(
    jsonDecode((await execute(antigravityProbeScript, [])).stdoutText)
        as AcpJson,
  );

  Future<AntigravityShellResult> launch([String id = 'r1']) =>
      execute(antigravityLaunchScript, [agy, 's1', id, project]);

  /// What the fake does on a config call, given `$line` and `$id`.
  void hook(String body) => File('$home/hook').writeAsStringSync(body);

  /// The fake waits for [go] before it replies to [value].
  void slow(String value) {
    for (final name in ['go', 'reached']) {
      final file = File('$home/$name');
      if (file.existsSync()) file.deleteSync();
    }
    hook('''
case "\$line" in *'"value":"$value"'*)
  : > "\$HOME/reached"
  while [ ! -e "\$HOME/go" ]; do sleep 0.02; done ;;
esac
''');
  }

  void go() => File('$home/go').writeAsStringSync('');

  Future<void> reached() =>
      eventually(() => File('$home/reached').existsSync(), 'slow call');

  /// The values and methods agy read, in order.
  List<String> delivered() {
    final file = File('$home/calls');
    return [
      if (file.existsSync())
        for (final line in file.readAsLinesSync())
          if (AcpMessage.parse(line) case final AcpRequest call)
            '${call.params['value'] ?? call.method}'
          else if (AcpMessage.parse(line) case final AcpNotification note)
            note.method,
    ];
  }

  Future<void> dispose() async {
    go();
    final status = await execute(antigravityStatusScript, []);
    for (final line in const LineSplitter().convert(status.stdoutText)) {
      final run = jsonDecode(line) as AcpJson;
      if (run['alive'] == true) {
        await execute(antigravityStopScript, [
          run['session'] as String,
          run['run'] as String,
        ]);
      }
    }
    Directory(home).deleteSync(recursive: true);
  }
}

Future<void> eventually(FutureOr<bool> Function() test, String what) async {
  final clock = Stopwatch()..start();
  while (!await test()) {
    if (clock.elapsed > const Duration(seconds: 12)) {
      throw StateError('No $what');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

const _fake = r'''
if [ "$1" = --version ]; then echo "${VERSION:-1.6.1}"; exit; fi
[ "$1" = acp ] || exit 64
case "$*" in
  *--dangerously-skip-permissions*)
    printf 'skip\n' >> "$HOME/started"
    [ ! -e "$HOME/noskip" ] || exit 1 ;;
  *) printf 'ask\n' >> "$HOME/started" ;;
esac
sid=s1
reply() { printf '{"jsonrpc":"2.0","result":%s,"id":%s}\n' "$1" "$id"; }
update() {
  printf '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"%s","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"hello"}}}}\n' "$sid"
}
take_sid() {
  sid=$(printf '%s\n' "$line" | sed -n 's/.*"sessionId":"\([^"]*\)".*/\1/p')
}
caps='"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{},"fork":{},"resume":{},"close":{}},"promptCapabilities":{"image":true,"embeddedContext":true}}'
config='"configOptions":[{"type":"select","id":"model","currentValue":"gem","options":[{"value":"gem"},{"value":"other"}]},{"type":"select","id":"thought_level","currentValue":"high","options":[{"value":"high"},{"value":"low"}]},{"type":"select","id":"mode","currentValue":"default","options":[{"value":"default"},{"value":"accept-edits"},{"value":"plan"},{"value":"auto"}]}],"models":{"availableModels":[{"modelId":"other-high"},{"modelId":"other-low"}]}'
while IFS= read -r line; do
  printf '%s\n' "$line" >> "$HOME/calls"
  id=$(printf '%s\n' "$line" | sed -n 's/^{"jsonrpc":"2.0","id":\([^,]*\),.*/\1/p')
  case "$line" in
    *'"method":"initialize"'*) reply "{\"protocolVersion\":${PROTOCOL:-1},$caps}" ;;
    *'"method":"session/list"'*)
      case "$line" in *'"cwd":'*) ;; *) exit 2 ;; esac
      case "${LOGIN:-}" in
        out) printf '{"jsonrpc":"2.0","id":%s,"error":{"code":-32000,"message":"Authentication required"}}\n' "$id" ;;
        hang) continue ;;
        *) if [ -f "$HOME/list" ]; then reply "$(cat "$HOME/list")"; else reply '{"sessions":[]}'; fi ;;
      esac ;;
    *'"method":"session/new"'*)
      sid=s1
      if [ -n "${FULL:-}" ]; then reply "{\"sessionId\":\"$sid\",$config}"; else reply '{"sessionId":"s1"}'; fi ;;
    *'"method":"session/fork"'*)
      sid=copy
      reply '{"sessionId":"copy"}' ;;
    *'"method":"session/load"'*)
      case "$line" in
        *'"sessionId":"missing"'*) printf '{"jsonrpc":"2.0","id":%s,"error":{"code":-32002,"message":"not found"}}\n' "$id"; continue ;;
      esac
      take_sid
      if [ -z "${FULL:-}" ]; then update; reply '{}'; continue; fi
      printf '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"%s","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"history"}}}}\n' "$sid"
      printf '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"%s","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"saved"}}}}\n' "$sid"
      reply "{\"sessionId\":\"$sid\",$config}"
      printf '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"%s","update":{"sessionUpdate":"available_commands_update","availableCommands":[{"name":"compact"}]}}}\n' "$sid"
      printf '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"%s","update":{"sessionUpdate":"session_info_update","title":"Saved title"}}}\n' "$sid"
      printf '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"%s","update":{"sessionUpdate":"usage_update","used":120,"size":1000}}}\n' "$sid" ;;
    *'"method":"session/resume"'*)
      take_sid
      reply "{$config}" ;;
    *'"method":"session/set_config_option"'*)
      # A test's own behavior, given $line and $id; it may set handled.
      handled=
      if [ -f "$HOME/hook" ]; then . "$HOME/hook"; fi
      [ -z "$handled" ] || continue
      if [ -n "${REFUSE:-}" ]; then
        case "$line" in *"\"value\":\"$REFUSE\""*)
          printf '{"jsonrpc":"2.0","id":%s,"error":{"code":-32602,"message":"Invalid params"}}\n' "$id"
          continue ;;
        esac
      fi
      reply '{}' ;;
    *'"method":"session/prompt"'*)
      # The test answers for it.
      [ ! -e "$HOME/silent" ] || continue
      take_sid
      if [ -n "$pending" ]; then
        next=$id
        id=$pending
        reply '{"stopReason":"end_turn"}'
        id=$next
        pending=$id
        update
        continue
      fi
      pending=$id
      update
      printf '{"jsonrpc":"2.0","method":"session/request_permission","params":{"sessionId":"%s","toolCall":{"title":"Run"},"options":[{"optionId":"yes","kind":"allow_once"},{"optionId":"no","kind":"reject_once"}]},"id":"1"}\n' "$sid" ;;
    *'"method":"session/cancel"'*)
      if [ -n "$pending" ]; then id=$pending; pending=; reply '{"stopReason":"cancelled"}'; fi ;;
    *'"id":"1","result"'*)
      printf '{"jsonrpc":"2.0","method":"elicitation/create","params":{"sessionId":"%s","mode":"form","message":"Choose","requestedSchema":{"type":"object","properties":{"q1":{"type":"string","oneOf":[{"const":"1","title":"One"}]}}}},"id":"2"}\n' "$sid" ;;
    *'"id":"2","result"'*)
      if [ -n "$pending" ]; then id=$pending; pending=; reply '{"stopReason":"end_turn"}'; fi ;;
  esac
done
''';
