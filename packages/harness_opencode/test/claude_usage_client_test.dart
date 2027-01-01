import 'dart:convert';
import 'dart:io';

import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

/// The fixed command of the Claude quota, run by a real `sh` over a `claude`
/// that notes what it gets (#779).
void main() {
  late Directory temp;
  setUp(
    () => temp = (Directory(
      '/tmp/opencode',
    )..createSync(recursive: true)).createTempSync('cw-claude-usage-'),
  );
  tearDown(() => temp.deleteSync(recursive: true));

  // A real Claude Code, where the system has one, is never found.
  Future<ProcessResult> run({String system = ''}) => Process.run(
    '/bin/sh',
    ['-c', OpenCodeClaudeUsageClient.command],
    environment: {'PATH': '${temp.path}$system'},
    includeParentEnvironment: false,
  );

  test('it asks for the limits alone, in one request', () async {
    final claude = File('${temp.path}/claude')
      ..writeAsStringSync(
        '#!/bin/sh\n'
        'echo "\$*" > "${temp.path}/args"\n'
        'cat > "${temp.path}/input"\n'
        'echo answered\n'
        'exit 3\n',
      );
    await Process.run('chmod', ['+x', claude.path]);
    final result = await run(system: ':/usr/bin:/bin');
    expect(result.stdout, 'answered\n');
    expect(result.exitCode, 3);
    final input = File('${temp.path}/input').readAsLinesSync();
    expect(jsonDecode(input.single), {
      'type': 'control_request',
      'request_id': 'codewalk',
      'request': {'subtype': 'get_usage', 'skip_behaviors': true},
    });
    final args = File('${temp.path}/args').readAsStringSync();
    expect(args, contains('--input-format stream-json'));
    expect(args, contains('--no-session-persistence --strict-mcp-config'));
    // `/usage` reads a week of transcripts first.
    expect(args, isNot(contains('/usage')));
  });

  test('without Claude Code it exits 127', () async {
    expect((await run()).exitCode, 127);
  });
}
