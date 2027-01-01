import 'dart:io';

import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

/// The fixed command of the Gemini quota, run by a real `sh` over an `agy`
/// that notes each call (#782).
void main() {
  late Directory temp;
  setUp(
    () => temp = (Directory(
      '/tmp/opencode',
    )..createSync(recursive: true)).createTempSync('cw-agy-'),
  );
  tearDown(() => temp.deleteSync(recursive: true));

  const marker = 'codewalk:api-key-login';
  const answer = '{"command":{"data":{"groups":[]}}}';

  Future<ProcessResult> run({
    String? agy,
    Map<String, String> environment = const {},
  }) async {
    if (agy != null) {
      final file = File('${temp.path}/agy')
        ..writeAsStringSync(
          '#!/bin/sh\n'
          'echo "\$*|\${SSH_CONNECTION-unset}" >> "${temp.path}/calls"\n'
          '$agy\n',
        );
      await Process.run('chmod', ['+x', file.path]);
    }
    return Process.run(
      '/bin/sh',
      ['-c', OpenCodeAntigravityUsageClient.command],
      environment: {'PATH': '${temp.path}:/usr/bin:/bin', ...environment},
      includeParentEnvironment: false,
    );
  }

  List<String> calls() {
    final file = File('${temp.path}/calls');
    return file.existsSync() ? file.readAsLinesSync() : const [];
  }

  const local = '127.0.0.1 0 127.0.0.1 22';
  const signIn = 'echo "Error: Please sign in to view account usage." >&2';
  const onlyOverSsh =
      '[ -n "\${SSH_CONNECTION:-}" ] || { $signIn; exit 1; }\n'
      "echo '$answer'";

  test(
    'a login found only under SSH_CONNECTION is read the second time',
    () async {
      final result = await run(agy: onlyOverSsh);
      expect(result.exitCode, 0);
      expect(result.stdout, '$answer\n');
      expect(calls(), ['usage --json|unset', 'usage --json|$local']);
    },
  );

  test('one that answers at once is asked once, as the server is', () async {
    final result = await run(agy: "echo '$answer'");
    expect(result.exitCode, 0);
    expect(calls(), ['usage --json|unset']);
  });

  test('any failure is tried again, and its exit status stays', () async {
    final result = await run(
      agy: '[ -n "\${SSH_CONNECTION:-}" ] && exit 9; echo offline >&2; exit 3',
    );
    expect(result.exitCode, 3);
    expect(result.stdout, isEmpty);
    expect(calls(), hasLength(2));
  });

  test('a real SSH_CONNECTION is kept, and nothing is left to try', () async {
    final result = await run(
      agy: '$signIn; exit 1',
      environment: {'SSH_CONNECTION': '1.2.3.4 5 6.7.8.9 22'},
    );
    expect(result.exitCode, 1);
    expect(calls(), ['usage --json|1.2.3.4 5 6.7.8.9 22']);
  });

  test('without the CLI it exits 127', () async {
    final result = await run();
    expect(result.exitCode, 127);
    expect(result.stdout, isEmpty);
  });

  for (final key in [
    'GEMINI_API_KEY',
    'GOOGLE_API_KEY',
    'GOOGLE_GENAI_USE_VERTEXAI',
  ]) {
    test('$key is told when both calls fail', () async {
      final result = await run(
        agy: '$signIn; exit 1',
        environment: {key: 'set'},
      );
      expect(result.exitCode, 1);
      expect(result.stdout, '$marker\n');
      expect(calls(), hasLength(2));
    });
  }

  test('an API key beside a login in a file shows that login', () async {
    final result = await run(
      agy: onlyOverSsh,
      environment: {'GEMINI_API_KEY': 'set'},
    );
    expect(result.exitCode, 0);
    expect(result.stdout, '$answer\n');
  });
}
