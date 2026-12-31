/// Times what a person waits for with Claude Code over a real SSH link (#760).
///
///     dart run packages/harness_claude/benchmark/ssh_latency.dart \
///         HOST PORT USER PRIVATE_KEY_FILE REMOTE_DIR [DEAD_RUNS]
///
/// Everything it runs and writes there stays under REMOTE_DIR, a new directory
/// it creates and removes: a stand-in for the CLI (tool/claude/fake_claude.py)
/// with its own home, state and transcripts. Run it over a real link: on
/// loopback, even behind a delaying proxy, the kernel acknowledges at once and
/// what small packets wait for one another does not show.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_claude/harness_claude.dart';

const _names = {
  claudeProbeScript: 'probe',
  claudeLaunchScript: 'launch',
  claudeFollowScript: 'follow',
  claudeStateScript: 'state',
  claudeStopScript: 'stop',
  claudeRunsScript: 'runs',
  claudePruneScript: 'prune',
};

/// The scripts as the app runs them, in the stand-in's environment.
final class _Shell implements ClaudeShell {
  _Shell(HostConnection connection, this.environment)
    : inner = SshClaudeShell(connection);

  final String environment;
  final ClaudeShell inner;
  final trips = <String>[];

  String _name(String script) =>
      _names[script] ??
      (script.contains('in.jsonl') && script.contains('answer')
          ? 'write'
          : 'other${script.length}');

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    final watch = Stopwatch()..start();
    try {
      return await inner.run(
        '$environment\n$script',
        args,
        stdin: stdin,
        timeout: timeout,
      );
    } finally {
      trips.add('${_name(script)} ${watch.elapsedMilliseconds}');
    }
  }

  @override
  Future<ClaudeProcess> start(String script, List<String> args) async {
    final watch = Stopwatch()..start();
    final process = await inner.start('$environment\n$script', args);
    trips.add('${_name(script)} ${watch.elapsedMilliseconds}');
    return process;
  }
}

Future<void> main(List<String> args) async {
  final host = args[0], port = int.parse(args[1]), user = args[2];
  final key = File(args[3]).readAsStringSync();
  final root = args[4];
  final dead = args.length > 5 ? int.parse(args[5]) : 20;
  String? identity;
  Future<SshConnection> dial() => SshConnectionPool.shared.connect(
    host: host,
    port: port,
    login: SshAccess.privateKey(
      user: user,
      privateKey: key,
      identity: identity,
    ),
  );
  try {
    await dial();
  } on SshException catch (error) {
    identity = error.hostKey?.toString();
  }
  final times = <String, List<int>>{};
  final trips = <String, List<String>>{};
  _Shell? shell;
  Future<T> timed<T>(String name, Future<T> Function() action) async {
    shell?.trips.clear();
    final watch = Stopwatch()..start();
    final result = await action();
    (times[name] ??= []).add(watch.elapsedMilliseconds);
    trips[name] = [...?shell?.trips];
    return result;
  }

  final connection = await timed('connect', dial);
  final env = [
    'export',
    'HOME=$root/home',
    'XDG_STATE_HOME=$root/state',
    'CLAUDE_CONFIG_DIR=$root/config',
    'FAKE_CLAUDE_VERSION=2.1.350',
    'FAKE_CLAUDE_LOGGED_IN=1',
  ].join(' ');
  await connection.run(
    shellCommand(
      'mkdir -p "\$1" && cd "\$1" && mkdir -p home/.local/bin state config '
      'project && cat > home/.local/bin/claude && '
      'chmod 755 home/.local/bin/claude',
      [root],
    ),
    stdin: File('tool/claude/fake_claude.py').readAsBytesSync(),
  );
  final live = shell = _Shell(connection, env);
  final claude = '$root/home/.local/bin/claude';
  const harness = HarnessRef(HostId('bench'), HarnessInstanceId('claude'));
  final probe = await runClaudeProbe(live);
  ClaudeSessions open() => ClaudeSessions(
    runs: ClaudeRuns(shell: live)..learn(probe),
    harness: harness,
    history: ClaudeTranscripts(
      shell: live,
      harness: harness,
      configRoot: '$root/config',
      version: '2.1.350',
    ),
    claudePath: claude,
    resolveLaunchDirectory: (path) => resolveDirectory(connection, path),
    startTimers: false,
  );
  Future<void> ready(ClaudeSessions sessions, SessionRef ref) async {
    while (sessions.phase(ref) == ClaudeWatchPhase.reading) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  var sent = 0;
  Future<void> send(ClaudeSessions sessions, SessionRef ref) async {
    final receipt = await sessions.send(
      ref,
      CommandId(claudeNewId()),
      text: 'message ${++sent}',
    );
    if (receipt.state.known != ReceiptState.accepted) {
      stderr.writeln('send: ${receipt.state} ${receipt.error}');
    }
  }

  try {
    final project = ProjectRef(harness.host, '$root/project');
    var sessions = open();
    // What a week of use leaves: ended runs, still listed.
    final seed = await sessions.create(project: project);
    await ready(sessions, seed.ref);
    await send(sessions, seed.ref);
    final seedRun = sessions.runs;
    for (final info in await seedRun.listRuns()) {
      final run = await seedRun.open(
        sessionId: info.sessionId,
        runId: info.runId,
      );
      await run.stop();
    }
    await connection.run(
      shellCommand(
        r'cd "$1/state/codewalk/claude/$2" || exit; one=$(ls | head -n 1); '
        r'n=0; while [ $n -lt $3 ]; do n=$((n+1)); '
        r'cp -r "$one" "$(cat /proc/sys/kernel/random/uuid)"; done',
        [root, seed.ref.nativeId, '$dead'],
      ),
    );
    await sessions.close();

    late SessionRef ref;
    for (var round = 0; round < 3; round++) {
      sessions = open();
      await timed('create, accepted', () async {
        ref = (await sessions.create(project: project)).ref;
      });
      await timed('create, ready to send', () => ready(sessions, ref));
      await timed('first message', () => send(sessions, ref));
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await timed('message, live', () => send(sessions, ref));
      }
      await sessions.close();
      sessions = open();
      await timed('open, live', () async {
        sessions.watch(ref);
        await ready(sessions, ref);
      });
      for (final info in await sessions.runs.listRuns()) {
        if (!info.alive) continue;
        final run = await sessions.runs.open(
          sessionId: info.sessionId,
          runId: info.runId,
        );
        await run.stop();
      }
      await sessions.close();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      sessions = open();
      await timed('open, ended', () async {
        sessions.watch(ref);
        await ready(sessions, ref);
      });
      await timed('message, ended', () => send(sessions, ref));
      await timed('reconnect', () => runClaudeProbe(live));
      for (final info in await sessions.runs.listRuns()) {
        if (!info.alive) continue;
        final run = await sessions.runs.open(
          sessionId: info.sessionId,
          runId: info.runId,
        );
        await run.stop();
      }
      await sessions.close();
    }
  } finally {
    await connection.run(shellCommand(r'rm -rf "$1"', [root]));
  }
  for (final MapEntry(key: name, value: all) in times.entries) {
    final sorted = [...all]..sort();
    stdout.writeln(
      '${name.padRight(24)}${'${sorted[sorted.length ~/ 2]}'.padLeft(6)} ms  '
      'best ${sorted.first}  ${jsonEncode(trips[name])}',
    );
  }
  exit(0);
}
