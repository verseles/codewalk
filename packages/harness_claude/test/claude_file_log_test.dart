import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

/// What is pure Dart of Claude Code on Windows: its output as it grows, and
/// what the probe's answer means (#763).
void main() {
  late Directory temp;
  late File output;
  setUp(() {
    temp = Directory.systemTemp.createTempSync('cw-log-');
    File('${temp.path}/meta').writeAsStringSync('pid=1\nrun=one\n');
    output = File('${temp.path}/out.jsonl')..writeAsStringSync('first\n');
  });
  tearDown(() => temp.deleteSync(recursive: true));

  void grow(String text) =>
      output.writeAsStringSync(text, mode: FileMode.append, flush: true);
  ClaudeFileLog follow({String run = 'one', int from = 0}) => ClaudeFileLog([
    temp.path,
    run,
    '$from',
  ], pace: const Duration(milliseconds: 5));
  Future<void> until(bool Function() done) async {
    for (var tries = 0; !done(); tries++) {
      if (tries == 400) fail('never');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  bool held() => Directory('/proc/self/fd').listSync().any((entry) {
    try {
      return Link(entry.path).targetSync() == output.resolveSymbolicLinksSync();
    } on FileSystemException {
      return false;
    }
  });

  test('tells the output from a byte on, and what comes after', () async {
    final log = follow(from: 2);
    final seen = <int>[];
    log.stdout.listen(seen.addAll);
    await until(() => utf8.decode(seen) == 'rst\n');
    grow('é\n');
    await until(() => utf8.decode(seen) == 'rst\né\n');
    grow('x' * 200000);
    await until(() => seen.length == 200007);
    log.kill();
    expect(await log.exitCode, isNull);
    grow('late\n');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(seen, hasLength(200007));
  });

  test('waits while nobody takes more', () async {
    final log = follow();
    final seen = <int>[];
    final reading = log.stdout.listen(seen.addAll)..pause();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(seen, isEmpty);
    reading.resume();
    await until(() => seen.isNotEmpty);
    reading.pause();
    log.kill();
    expect(await log.exitCode, isNull);
  });

  test('closes the file when it ends', () async {
    for (final paused in [false, true]) {
      final log = follow();
      final reading = log.stdout.listen((_) {});
      await until(held);
      if (paused) reading.pause();
      log.kill();
      await log.exitCode;
      expect(held(), isFalse);
    }
    final log = follow();
    final reading = log.stdout.listen((_) {});
    await until(held);
    await reading.cancel();
    await log.exitCode;
    expect(held(), isFalse);
  }, testOn: 'linux');

  test('asks to start over as the script does', () async {
    Future<void> refused(ClaudeFileLog log) async {
      expect(
        await log.stdout.transform(utf8.decoder).join(),
        '{"codewalk":"resync"}\n',
      );
      expect(await log.exitCode, 5);
    }

    await refused(follow(run: 'two'));
    await refused(follow(from: 7));
    output.deleteSync();
    await refused(follow());
    File('${temp.path}/meta').deleteSync();
    await refused(follow());
  });

  test('takes the place of the script on Windows alone', () async {
    final host = _Windows();
    final shell = SshClaudeShell(host);
    final log = await shell.start(claudeFollowScript, [temp.path, 'one', '0']);
    expect(log, isA<ClaudeFileLog>());
    log.kill();
    await shell.run(claudeReadScript, [r'c:\José é\.claude', 'projects/a']);
    expect(host.arguments, ['C:/José é/.claude', 'projects/a']);
  });

  ClaudeProbe probe(Map<String, Object?> more) => ClaudeProbe.fromJson({
    'os': 'windows_nt',
    'claude': 'C:/b/claude.exe',
    'version': '2.1.356 (Claude Code)',
    'auth': {'loggedIn': true},
    'helpers': {'setsid': false, 'perl': false},
    'local': true,
    ...more,
  });

  test('Windows is taken on this computer, and only there', () {
    for (final (more, status) in [
      (<String, Object?>{}, EndpointStatus.compatible),
      ({'local': false}, EndpointStatus.unsupportedPlatform),
      ({'claude': null}, EndpointStatus.harnessMissing),
      ({'version': '2.1.356'}, EndpointStatus.unrecognized),
      ({'version': '2.0.1 (Claude Code)'}, EndpointStatus.belowMinimum),
      (
        {
          'auth': {'loggedIn': false},
        },
        EndpointStatus.harnessSignedOut,
      ),
      // No session of its own, so a run would end with the app.
      ({'os': 'linux'}, EndpointStatus.unsupportedPlatform),
    ]) {
      expect(claudeAssessment(probe(more)).status, status, reason: '$more');
    }
  });
}

final class _Windows implements ThisComputer, ScriptHost {
  List<String>? arguments;

  @override
  Future<SshRunResult> runScript(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    arguments = args;
    return const SshRunResult(stdout: [], stderr: [], exitCode: 0);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
