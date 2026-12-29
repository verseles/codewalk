@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:codewalk_ssh/detached.dart';
import 'package:harness_omp/harness_omp.dart';
import 'package:test/test.dart';

void main() {
  late Directory home;
  setUp(() => home = Directory.systemTemp.createTempSync('cw-omp'));
  tearDown(() => home.deleteSync(recursive: true));
  LocalHostShell shell([Map<String, String> extra = const {}]) =>
      LocalHostShell(
        includeParentEnvironment: false,
        environment: {'HOME': home.path, 'PATH': '/usr/bin:/bin', ...extra},
      );
  File save(String root, String text) =>
      File('${home.path}/$root/-p/2026_id-1.jsonl')
        ..createSync(recursive: true)
        ..writeAsStringSync(text);

  const head =
      '{"type":"custom","customType":"committed-head","data":{"systemPrompt":'
      '["secret, \\"id\\":\\"x\\""]},"id":"h","parentId":"a","timestamp":"t"}';

  test('reads a session without the system prompt that omp keeps', () async {
    final file = save(
      '.omp/agent/sessions',
      '{"type":"message","id":"a","parentId":null}\n$head\n'
          '{"type":"message","id":"b","parentId":"h"}\n',
    );
    final before = file.lastModifiedSync();
    final read = await shell().run(ompReadScript, ['id-1', '100000']);
    expect(read.exitCode, 0);
    final lines = const LineSplitter().convert(read.stdoutText);
    expect(lines.take(2), ['${file.lengthSync()} 0', file.path]);
    expect(read.stdoutText, isNot(contains('secret')));
    final parsed = OmpSessionFile.parse(lines.skip(2).join('\n'));
    expect(parsed.entries.map((e) => e['id']), ['a', 'h', 'b']);
    expect(file.lastModifiedSync(), before);
  });

  test('reads the end of a file over the limit from a whole line', () async {
    save('.omp/agent/sessions', '{"id":"${'a' * 50}"}\n{"id":"b"}\n');
    final read = await shell().run(ompReadScript, ['id-1', '20']);
    final lines = const LineSplitter().convert(read.stdoutText);
    expect(lines.first, endsWith(' 1'));
    expect(lines.skip(2), ['{"id":"b"}']);
  });

  test('finds sessions of a profile and of a moved folder only', () async {
    save('.omp/profiles/work/agent/sessions', '{"id":"p"}\n');
    Future<int?> code(Map<String, String> env, [String id = 'id-1']) async =>
        (await shell(env).run(ompReadScript, [id, '100'])).exitCode;
    expect(await code({'OMP_PROFILE': 'work'}), 0);
    expect(await code({}), 5);
    expect(await code({'OMP_PROFILE': '../work'}), 5);
    save('moved/sessions', '{"id":"m"}\n');
    expect(await code({'PI_CODING_AGENT_DIR': '${home.path}/moved'}), 0);
    expect(await code({}, '*'), 5);
  });

  test('the probe finds omp and reads its version', () async {
    final bin = File('${home.path}/.local/bin/omp')
      ..createSync(recursive: true)
      ..writeAsStringSync('#!/bin/sh\necho omp/19.8.15\n');
    Process.runSync('chmod', ['700', bin.path]);
    final result = await shell().run(ompProbeScript, const []);
    final probe = OmpProbe.fromJson(
      jsonDecode(result.stdoutText) as Map<String, Object?>,
    );
    expect(probe.ompPath, bin.path);
    expect(probe.version, '19.8.15');
    expect(probe.stateRoot, endsWith('/codewalk/omp'));
    expect((probe.compatible, probe.untested), (true, false));
    OmpProbe of(String v) => OmpProbe.fromJson({'version': v});
    expect(of('omp/19.9.0').untested, isTrue);
    expect(of('omp/19.8.14').compatible, isFalse);
    expect(of('something').version, isNull);
  });
}
