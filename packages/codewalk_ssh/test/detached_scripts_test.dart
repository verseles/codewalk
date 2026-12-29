@TestOn('linux')
library;

import 'dart:io';

import 'package:codewalk_ssh/detached.dart';
import 'package:test/test.dart';

const _state = 'harness=testing\n$runShState';
const _start =
    _state +
    runShLiveness +
    r'''
run_dir "$1" "$2"
mkdir -p "$rd"
: > "$sd/owned"
mkfifo "$rd/in"
for f in in.jsonl answers.log out.jsonl offsets; do : > "$rd/$f"; done
printf '0\n' > "$rd/base"
exec 3<>"$rd/in"
setsid sh -c '
  pid=$$
  t=$(sed "s/^.*) //" "/proc/$pid/stat" 2>/dev/null | awk "\$1!=\"Z\" && \$1!=\"X\" && NF>=20 {print \$20}")
  printf "pid=%s\nboot=%s\nticks=%s\nsession=%s\nrun=%s\n" "$pid" "$1" "$t" "$2" "$3" > "$4/meta.tmp" &&
    mv "$4/meta.tmp" "$4/meta"
  exec cat <&3 >> "$4/out.jsonl" 2>/dev/null
' sh "$boot" "$1" "$2" "$rd" </dev/null >/dev/null 2>&1 &
while [ ! -s "$rd/meta" ]; do sleep 0.02; done
''';
const _reply =
    _state +
    runShLiveness +
    runShLock +
    r'''
session_dir "$1"
stage=$(mktemp -d "$sd/$2/.write.XXXXXX")
printf '%s\n' "$3" > "$stage/id"
printf '%s\n' "$4" > "$stage/line"
set -- "$1" "$2" "$stage"
''' +
    runShDeliver +
    r'''
acquire
deliver "$stage/line"
''';

void main() {
  late Directory home;
  late LocalHostShell shell;
  setUp(() {
    home = Directory.systemTemp.createTempSync('cw-detached');
    shell = LocalHostShell(environment: {'CODEWALK_STATE_HOME': home.path});
  });
  tearDown(() async {
    await shell.run('$_state$runShLiveness$runShLock$runShStop', ['s', 'r']);
    home.deleteSync(recursive: true);
  });
  String file(String name) =>
      File('${home.path}/codewalk/testing/s/r/$name').readAsStringSync();
  Future<int?> run(String script, List<String> args) async => (await shell.run(
    script,
    args,
    timeout: const Duration(seconds: 40),
  )).exitCode;

  test('keeps the state of a harness in a folder of its own', () async {
    expect(await run('${_state}session_dir "\$1"; mkdir -p "\$sd"', ['s']), 0);
    expect(Directory('${home.path}/codewalk/testing/s').existsSync(), isTrue);
    expect(await run('${_state}session_dir "\$1"', ['../s']), 64);
  });

  test('one of two answers to a request reaches the run', () async {
    expect(await run(_start, ['s', 'r']), 0);
    final codes = await Future.wait([
      run(_reply, ['s', 'r', '"q"', '{"answer":1}']),
      run(_reply, ['s', 'r', '"q"', '{"answer":2}']),
    ]);
    expect(codes..sort((a, b) => a!.compareTo(b!)), [0, 3]);
    expect(file('in.jsonl').trim().split('\n'), hasLength(1));
    expect(await run(_reply, ['s', 'r', '"other"', '{"answer":3}']), 0);
    final journal = await shell.run(
      '$_state$runShLiveness$runShLock$runShJournal',
      ['s', 'r', '0', '0', '0'],
    );
    final lines = decodeRunJournal(journal.stdout).lines;
    expect(lines.where((l) => l.sent), hasLength(2));
  });

  test('a lock of a dead process gives way', () async {
    expect(await run(_start, ['s', 'r']), 0);
    final lock = Directory('${home.path}/codewalk/testing/s/lock')
      ..createSync();
    File('${lock.path}/owner').writeAsStringSync('other-boot 2 3\n');
    expect(await run(_reply, ['s', 'r', '"q"', '{"answer":1}']), 0);
    expect(lock.existsSync(), isFalse);
  });

  test('stops a run only while it is as it was read', () async {
    expect(await run(_start, ['s', 'r']), 0);
    const stop = '$_state$runShLiveness$runShLock$runShStop';
    expect(await run(stop, ['s', 'r', '9', '9']), 6);
    expect(await run(stop, ['s', 'r', '0', '0']), 0);
    expect(await run(stop, ['s', 'r']), 4);
    expect(await run(_reply, ['s', 'r', '"q"', '{"answer":1}']), 4);
  });

  test('hands a unit the names of variables, never their values', () async {
    final bin = Directory('${home.path}/bin')..createSync();
    void fake(String name, String body) {
      final f = File('${bin.path}/$name')
        ..writeAsStringSync('#!/bin/sh\n$body');
      Process.runSync('chmod', ['+x', f.path]);
    }

    fake('loginctl', 'echo Linger=yes\n');
    fake('busctl', "echo 'b true'\n");
    fake('systemd-run', '''
[ "\$1" != --help ] || { echo --expand-environment; exit 0; }
printf '%s\\n' "\$@" > "${home.path}/args"
''');
    final unit = LocalHostShell(
      environment: {
        'PATH': '${bin.path}:${Platform.environment['PATH']}',
        'SSH_CONNECTION': 'here',
        'GIVEN_KEY': 'secret-value',
        'OTHER_KEY': 'other-value',
      },
    );
    const script =
        'set -eu\nforwards() { [ "\$1" = GIVEN_KEY ]; }\n'
        '$runShDetach\ndetach true';
    expect((await unit.run(script, const [])).exitCode, 0);
    final args = File('${home.path}/args').readAsStringSync();
    expect(args, contains('--setenv=GIVEN_KEY\n'));
    expect(args, contains('--setenv=PATH\n'));
    expect(args, isNot(contains('OTHER_KEY')));
    expect(args, isNot(contains('secret-value')));
  });
}
