@TestOn('windows')
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/local.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

/// The scripts in the shell that CodeWalk carries to Windows, with a stand-in
/// for Claude Code (#763).
///
/// `CODEWALK_BUSYBOX` names the shell; without it, the one of the repository.
void main() {
  final shellPath =
      Platform.environment['CODEWALK_BUSYBOX'] ??
      File(
        '../../third_party/busybox-w32/busybox64u.exe',
      ).absolute.uri.normalizePath().toFilePath();
  late Directory built, temp;
  late String project;
  late WindowsShellConnection connection;
  final connections = <WindowsShellConnection>[];
  final started = <int>{};

  setUpAll(() {
    expect(File(shellPath).existsSync(), isTrue, reason: shellPath);
    built = Directory.systemTemp.createTempSync('cw-fake-claude-');
    final result = Process.runSync(Platform.resolvedExecutable, [
      'compile',
      'exe',
      'test/support/fake_claude_windows.dart',
      '-o',
      '${built.path}\\claude.exe',
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  });
  tearDownAll(() => built.deleteSync(recursive: true));

  WindowsShellConnection open([Map<String, String> more = const {}]) {
    final opened = WindowsShellConnection(
      shell: shellPath,
      host: WindowsHost(
        environment: {
          for (final MapEntry(:key, :value) in Platform.environment.entries)
            if (!const {
              'HOME',
              'XDG_STATE_HOME',
              'CLAUDE_CONFIG_DIR',
            }.contains(key.toUpperCase()))
              key: value,
          'USERPROFILE': '${temp.path}\\home',
          'FAKE_DIR': temp.path,
          'FAKE_PATHS': r'C:\a b\c;D:\x',
          for (final MapEntry(:key, :value) in more.entries)
            if (!key.startsWith('CODEWALK_')) key: value,
        },
      ),
      more: {
        ...claudeWindowsVariables(program: '${temp.path}\\bin é\\claude.exe'),
        // The watchdog works in the user's folder, and leaves at its turn.
        'CODEWALK_CLAUDE_WATCHDOG_INTERVAL':
            more['CODEWALK_CLAUDE_WATCHDOG_INTERVAL'] ?? '1',
      },
    );
    connections.add(opened);
    return opened;
  }

  setUp(() {
    temp = Directory.systemTemp.createTempSync("cw José é's ");
    for (final folder in const ['home', 'bin é', 'projeto ação 1']) {
      Directory('${temp.path}\\$folder').createSync();
    }
    File(
      '${built.path}\\claude.exe',
    ).copySync('${temp.path}\\bin é\\claude.exe');
    project = '${temp.path}\\projeto ação 1'.replaceAll(r'\', '/');
    connection = open();
  });

  List<Map<String, Object?>> log() {
    final file = File('${temp.path}\\fake.log');
    return [
      if (file.existsSync())
        for (final line in file.readAsLinesSync())
          jsonDecode(line) as Map<String, Object?>,
    ];
  }

  bool running(int pid) => WindowsHost.process(pid).image != null;

  tearDown(() async {
    for (final connection in connections) {
      await connection.close();
    }
    connections.clear();
    // Only what this test started, and only while it is still that.
    for (final pid in {
      ...started,
      for (final row in log()) row['pid']! as int,
    }) {
      final image = WindowsHost.process(pid).image?.toLowerCase() ?? '';
      if (image.endsWith(r'\claude.exe') || image == shellPath.toLowerCase()) {
        WindowsHost.endTree(pid);
      }
    }
    started.clear();
    for (var tries = 0; ; tries++) {
      try {
        return temp.deleteSync(recursive: true);
      } on FileSystemException {
        if (tries == 360) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
  });

  Future<void> until(bool Function() done, String what) async {
    for (var tries = 0; !done(); tries++) {
      if (tries == 200) fail('never: $what\n${log()}');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  String root() => '${temp.path}\\home'.replaceAll(r'\', '/');
  ClaudeRuns runs([WindowsShellConnection? on]) => ClaudeRuns(
    shell: SshClaudeShell(on ?? connection),
    stateRoot: '${root()}/.local/state/codewalk/claude',
  );

  Future<ClaudeShellResult> launchOf(
    String session,
    String run, [
    WindowsShellConnection? on,
  ]) => SshClaudeShell(on ?? connection).run(claudeLaunchScript, [
    '${temp.path}\\bin é\\claude.exe'.replaceAll(r'\', '/'),
    session,
    run,
    'session-id',
    'default',
    'opus[1m]',
    'high',
    '',
    project,
    '',
    '',
    '{"uuid":"first"}',
  ]);

  Future<ClaudeRun> launch([Map<String, String> more = const {}]) async {
    final session = claudeNewId(), id = claudeNewId();
    final result = await launchOf(
      session,
      id,
      more.isEmpty ? null : open(more),
    );
    expect(result.exitCode, 0, reason: result.stderrText);
    started.add((jsonDecode(result.stdoutText) as Map)['pid'] as int);
    return runs().open(sessionId: session, runId: id);
  }

  /// The process around Claude Code, which a stop and `lives` go by.
  int shellOf(ClaudeRun run) => int.parse(
    File(
      '${run.runDir}/meta',
    ).readAsLinesSync().firstWhere((l) => l.startsWith('pid=')).substring(4),
  );

  List<Object?> read() => [
    for (final row in log())
      if (row.containsKey('read')) row['uuid'],
  ];
  String line(String uuid, [String text = '']) =>
      '${jsonEncode({'uuid': uuid, 'text': text})}\n';

  test('the probe finds the program it was told of', () async {
    final result = await connection.runScript(
      claudeWindowsScript(claudeProbeScript),
      const [],
    );
    final probe = jsonDecode(utf8.decode(result.stdout)) as Map;
    expect(probe['claude'], endsWith('/bin é/claude.exe'));
    expect(probe['version'], startsWith('2.1.356'));
    expect((probe['auth'] as Map)['loggedIn'], isTrue);
    expect(probe['stateRoot'], '${root()}/.local/state/codewalk/claude');
  });

  test('the probe takes no other program for Claude Code', () async {
    // In the path before it: a `bash`, which may be the one of WSL, the script
    // of a package manager and the desktop app. Each would tell it in the log.
    final decoys = '${temp.path}\\AnthropicClaude';
    Directory(decoys).createSync();
    for (final name in const ['bash.exe', 'claude.exe']) {
      File('${built.path}\\claude.exe').copySync('$decoys\\$name');
    }
    File('$decoys\\claude.cmd').writeAsStringSync(
      '@echo off\r\necho run > "${temp.path}\\script ran"\r\n',
    );
    Future<EndpointAssessment> look(List<String> path) async {
      final host = WindowsHost(
        environment: {
          ...Platform.environment,
          'USERPROFILE': '${temp.path}\\home',
          'FAKE_DIR': temp.path,
        },
        searchPath: path,
      );
      return ClaudeEndpointProber(
        connector: (_, _) async => WindowsShellConnection(
          shell: shellPath,
          host: host,
          more: claudeWindowsVariables(
            program: await findWindowsClaude(host.find),
          ),
        ),
      ).start(EndpointProfile.localEndpoint, 'local').result;
    }

    final found = await look([decoys, '${temp.path}\\bin é']);
    expect(found.status, EndpointStatus.compatible);
    expect(found.version, '2.1.356');
    expect((await look([decoys])).status, EndpointStatus.harnessMissing);
    expect(log(), isEmpty);
    expect(File('${temp.path}\\script ran').existsSync(), isFalse);
  });

  test('a live run is followed, and its file is free after', () async {
    final run = await launch();
    final attachment = await run.attach(initialize: false);
    final lines = <String>[];
    attachment.events.listen((event) {
      if (event is ClaudeLogLineEvent) lines.add(event.line);
    });
    await until(() => lines.isNotEmpty, 'the first answer');
    expect(await run.send(line('ção')), ClaudeSendOutcome.written);
    await until(() => lines.length == 2, 'the next answer');
    expect(lines.last, contains('ção'));
    final cursor = attachment.cursor;
    await attachment.close();
    expect(await run.send(line('unseen')), ClaudeSendOutcome.written);
    final next = await run.attach(cursor: cursor, initialize: false);
    final event = await next.events.first as ClaudeLogLineEvent;
    expect(event.line, contains('unseen'));
    await next.close();
    expect((await run.stop()).stopped, isTrue);
    File('${run.runDir}/out.jsonl').deleteSync();
  });

  test('a run takes lines, outlives its app and is found again', () async {
    final run = await launch({'HOME': r'D:\of the user'});
    await until(() => read().isNotEmpty, 'the first line');
    final start = log().firstWhere((row) => row.containsKey('start'));
    expect(
      (start['cwd']! as String).replaceAll(r'\', '/').toLowerCase(),
      project.toLowerCase(),
    );
    expect(start['start'], containsAllInOrder(['--model', 'opus[1m]']));
    expect(start['FAKE_PATHS'], r'C:\a b\c;D:\x');
    expect(start['HOME'], r'D:\of the user');
    expect(start['CLAUDE_CODE_ENABLE_TODO_TOOLS'], '1');
    for (final own in const [
      'CODEWALK_LOCAL',
      'CODEWALK_STATE_HOME',
      'CODEWALK_CLAUDE',
      'CODEWALK_USER_HOME',
    ]) {
      expect(start[own], isNull, reason: own);
    }

    expect(
      await run.send(line('two', 'ção "x" C:\\y 😀')),
      ClaudeSendOutcome.written,
    );
    expect(
      await run.send(line('long', 'é' * 600000)),
      ClaudeSendOutcome.written,
    );
    expect(await run.send('a\nb\n'), ClaudeSendOutcome.rejected);
    const answer = '{"type":"control_response","request_id":"r-1"}\n';
    expect(await run.sendAnswer('r-1', answer), ClaudeSendOutcome.written);
    expect(await run.sendAnswer('r-1', answer), ClaudeSendOutcome.written);
    expect(
      await run.sendAnswer('r-1', answer.replaceFirst('}', ',"x":1}')),
      ClaudeSendOutcome.alreadyAnswered,
    );
    final four = ['a', 'b', 'c', 'd'];
    expect(
      await Future.wait([for (final uuid in four) run.send(line(uuid))]),
      everyElement(ClaudeSendOutcome.written),
    );
    await until(() => read().length >= 8, 'every line');
    expect(read().take(3), ['first', 'two', 'long']);
    expect(read().skip(4), unorderedEquals(four));

    await connection.close();
    connection = open();
    final again = (await runs().listRuns()).single;
    expect((again.runId, again.alive), (run.runId, true));
    expect(again.outSize, greaterThan(0));
    expect((await launchOf(run.sessionId, claudeNewId())).exitCode, 4);
    final other = await runs().open(sessionId: run.sessionId, runId: run.runId);
    expect(await other.send(line('later')), ClaudeSendOutcome.written);
    await until(() => read().last == 'later', 'the line of the next app');
  });

  test('a run is our own by what Claude Code tells of itself', () async {
    final session = claudeNewId(), id = claudeNewId();
    final result = await launchOf(session, id);
    expect(result.exitCode, 0, reason: result.stderrText);
    final told = (jsonDecode(result.stdoutText) as Map)['pid'] as int;
    started.add(told);
    await until(() => read().isNotEmpty, 'the first line');
    expect(log().firstWhere((row) => row.containsKey('start'))['pid'], told);
    expect(WindowsHost.process(told).image, endsWith(r'\claude.exe'));
    final run = await runs().open(sessionId: session, runId: id);
    expect((await run.state()).meta!.pid, told);

    final listed = await SshClaudeShell(connection).run(claudeAgentsScript, [
      '${temp.path}\\bin é\\claude.exe'.replaceAll(r'\', '/'),
    ]);
    final agents = claudeParseAgents(listed.stdoutText);
    expect(agents.single.pid, told);
    final ref = SessionRef(
      HostId('here'),
      HarnessInstanceId('claude'),
      session,
    );
    final own = claudeOwnPids(ref, await runs().listRuns());
    expect(claudeExternalOwner(ref, agents, own), isNull);
    expect(claudeExternalOwner(ref, agents, const {}), isNotNull);
    expect((await run.stop()).stopped, isTrue);
  });

  test('a list of 300 conversations', () async {
    final projects = '${temp.path}\\home\\.claude\\projects';
    for (var i = 0; i < 300; i++) {
      File('$projects\\C--p${i % 6}\\${claudeNewId()}.jsonl')
        ..createSync(recursive: true)
        ..writeAsStringSync('{"cwd":"C:\\\\p"}\n');
    }
    final args = ['${root()}/.claude', '40'];
    Future<(int, String)> take(String script) async {
      final watch = Stopwatch()..start();
      final result = await connection.runScript(script, args);
      expect(result.exitCode, 0, reason: utf8.decode(result.stderr));
      final said = utf8.decode(result.stdout);
      return (watch.elapsedMilliseconds, said);
    }

    // With another text it gets no form of its own: as it was before.
    final (before, one) = await take(
      claudeWindowsScript('$claudeSessionsScript\n'),
    );
    final (after, other) = await take(
      claudeWindowsScript(claudeSessionsScript),
    );
    print('300 conversations: $before ms before, $after ms now');
    expect('"path"'.allMatches(other).length, greaterThanOrEqualTo(40));
    expect(other.length, one.length);
  });

  test('a stop ends the input, and Claude Code leaves by itself', () async {
    final run = await launch();
    await until(() => read().isNotEmpty, 'the first line');
    expect((await run.stop(expectedInSize: 1)).reason, 'input-grown');
    expect((await run.state()).alive, isTrue);
    expect((await run.stop()).stopped, isTrue);
    expect(log().last['end'], isTrue);
    expect(running(log().last['pid']! as int), isFalse);
    expect((await run.state()).alive, isFalse);
    expect(await run.send(line('x')), ClaudeSendOutcome.dead);
  });

  test('a stop ends all that a deaf run started, and nothing else', () async {
    final beside = await Process.start(
      '${temp.path}\\bin é\\claude.exe',
      ['--child', '0'],
      environment: {'FAKE_DIR': temp.path},
    );
    started.add(beside.pid);
    final run = await launch({'FAKE_DEAF': '1', 'FAKE_KIDS': '1'});
    await until(() => log().any((row) => row['child'] == '2'), 'the family');
    final family = {
      for (final row in log())
        if (row['child'] != '0') row['pid']! as int,
    };
    expect(family, hasLength(3));
    expect(family.every(running), isTrue);
    expect((await run.stop()).stopped, isTrue);
    await until(() => !family.any(running), 'the end of the family');
    expect(running(beside.pid), isTrue);
  });

  test('a run that ended by itself leaves nothing behind', () async {
    final run = await launch();
    await until(() => read().isNotEmpty, 'the first line');
    final pid = log().last['pid']! as int;
    Process.killPid(pid, ProcessSignal.sigkill);
    await until(() => !running(pid), 'the end');
    await Future<void>.delayed(const Duration(seconds: 1));
    final state = await run.state();
    expect(state.alive, isFalse);
    expect(running(shellOf(run)), isFalse);
  });

  test('the number of an ended run proves nothing once reused', () async {
    final other = await Process.start(
      '${temp.path}\\bin é\\claude.exe',
      ['--child', '0'],
      environment: {'FAKE_DIR': temp.path},
    );
    started.add(other.pid);
    final session = claudeNewId(), id = claudeNewId();
    final run = await runs().open(sessionId: session, runId: id);
    final meta = File('${run.runDir}/meta')..createSync(recursive: true);
    meta.writeAsStringSync(
      'pid=${other.pid}\nboot=windows\nsession=$session\nrun=$id\n',
    );
    expect((await run.state()).alive, isTrue);

    meta.setLastModifiedSync(
      DateTime.now().subtract(const Duration(minutes: 1)),
    );
    expect((await run.state()).alive, isFalse);
    expect((await runs().listRuns()).single.alive, isFalse);
    expect(await run.send(line('x')), ClaudeSendOutcome.dead);
    expect((await run.stop()).reason, 'not-running');
    expect(running(other.pid), isTrue);

    // A lock that it seems to hold is taken over at once.
    final lock = Directory('${run.runDir}/../.launch.lock')..createSync();
    File('${lock.path}/boot').writeAsStringSync('windows\n');
    File('${lock.path}/pid')
      ..writeAsStringSync('${other.pid}\n')
      ..setLastModifiedSync(
        DateTime.now().subtract(const Duration(minutes: 1)),
      );
    final waited = Stopwatch()..start();
    final result = await launchOf(session, claudeNewId());
    expect(result.exitCode, 0, reason: result.stderrText);
    started.add((jsonDecode(result.stdoutText) as Map)['pid'] as int);
    expect(waited.elapsed, lessThan(const Duration(seconds: 9)));
  });

  test('closing ends a started script with its program', () async {
    final process = await SshClaudeShell(connection).start(claudeMcpScript, [
      '${temp.path}\\bin é\\claude.exe'.replaceAll(r'\', '/'),
      project,
    ]);
    process.stdin.add(utf8.encode(line('mcp')));
    expect(
      await process.stdout.transform(utf8.decoder).first,
      contains('"mcp"'),
    );
    final pid = log().last['pid']! as int;
    await connection.close();
    await until(() => !running(pid), 'the end of the program');
  });

  test('what it costs', () async {
    final watch = Stopwatch()..start();
    final deaf = await launch({'FAKE_DEAF': '1', 'FAKE_KIDS': '1'});
    print('launch: ${watch.elapsedMilliseconds} ms');
    await until(() => log().any((row) => row['child'] == '2'), 'the family');
    watch.reset();
    expect((await deaf.stop()).stopped, isTrue);
    print('stop of a deaf one: ${watch.elapsedMilliseconds} ms');
    final run = await launch({'CODEWALK_CLAUDE_WATCHDOG_INTERVAL': '60'});
    await until(() => read().isNotEmpty, 'the first line');
    Future<String> time(Future<void> Function() call) async {
      final taken = <int>[];
      for (var i = 0; i < 15; i++) {
        final watch = Stopwatch()..start();
        await call();
        taken.add(watch.elapsedMilliseconds);
      }
      taken.sort();
      return 'median ${taken[7]} ms, worst ${taken.last} ms';
    }

    print('shell: ${await time(() => connection.runScript('true', const []))}');
    print('write: ${await time(() => run.send(line('w')))}');
    print('state: ${await time(run.state)}');
    print('runs: ${await time(runs().listRuns)}');
    final delays = <int>[];
    final journal = File('${run.runDir}/in.jsonl');
    for (var i = 0; i < 20; i++) {
      final sent = DateTime.now().millisecondsSinceEpoch;
      journal.writeAsStringSync(
        line('d$i'),
        mode: FileMode.append,
        flush: true,
      );
      File('${run.runDir}/go').writeAsStringSync('');
      await until(() => read().last == 'd$i', 'line $i');
      delays.add((log().last['at']! as int) - sent);
    }
    delays.sort();
    print('journal to program: median ${delays[10]}, worst ${delays.last} ms');

    // At rest: what the processes of the run use, and whether there are others.
    final pid = shellOf(run);
    final result = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      '''
\$root = $pid
function Family { \$all = Get-CimInstance Win32_Process; \$ids = @(\$root); do { \$n = \$ids.Count; \$ids += @(\$all | ? { \$ids -contains \$_.ParentProcessId -and \$ids -notcontains \$_.ProcessId } | % { \$_.ProcessId }) } while (\$ids.Count -gt \$n); \$ids }
function Used(\$ids) { (\$ids | % { (Get-Process -Id \$_).TotalProcessorTime.TotalMilliseconds } | Measure-Object -Sum).Sum }
\$ids = Family
\$new = 0
\$from = Used \$ids
\$clock = [Diagnostics.Stopwatch]::StartNew()
while (\$clock.ElapsedMilliseconds -lt 20000) { \$new += @(Get-Process busybox64u -ErrorAction SilentlyContinue | ? { \$_.StartTime -gt (Get-Date).AddMilliseconds(-500) }).Count; Start-Sleep -Milliseconds 50 }
"at rest: \$((Used \$ids) - \$from) ms of processor in \$(\$clock.ElapsedMilliseconds) ms, \$(\$ids.Count) processes, \$new new ones seen"
''',
    ]);
    print('${result.stdout}${result.stderr}'.trim());
    watch.reset();
    expect((await run.stop()).stopped, isTrue);
    print('stop: ${watch.elapsedMilliseconds} ms');
  }, skip: Platform.environment['CODEWALK_MEASURE'] == null ? 'by hand' : false);
}
