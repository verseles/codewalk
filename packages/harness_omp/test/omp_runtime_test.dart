@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/detached.dart';
import 'package:harness_omp/harness_omp.dart';
import 'package:test/test.dart';

void main() {
  test('OmpModels parses models, context windows and launch args', () {
    final models = OmpModels.fromData({
      'models': [
        {
          'id': 'gpt/5-mini',
          'provider': 'openrouter',
          'name': 'GPT 5 Mini',
          'reasoning': true,
          'thinking': {
            'efforts': ['low', 'high'],
          },
          'input': ['text', 'image'],
          'contextWindow': 128000,
        },
        {
          'id': 'plain',
          'provider': 'local',
          'name': 'Plain',
          'reasoning': false,
        },
      ],
    });
    expect(OmpModels.parseModelKey('openrouter/gpt/5-mini'), (
      provider: 'openrouter',
      id: 'gpt/5-mini',
    ));
    expect(OmpModels.parseModelKey('badkey'), isNull);
    expect(models.models, hasLength(2));
    expect(models.models.first.variants, ['low', 'high']);
    expect(models.models.first.inputModalities, {'text': true, 'image': true});
    const pick = Selection(
      modelProviderId: 'openrouter',
      modelId: 'gpt/5-mini',
      effort: 'high',
    );
    expect(models.contextWindowFor(pick), 128000);
    expect(models.launchArgs(pick), [
      '--model',
      'openrouter/gpt/5-mini',
      '--thinking',
      'high',
    ]);
    expect(
      () => models.validate(
        const Selection(modelProviderId: 'openrouter', modelId: 'nope'),
      ),
      throwsArgumentError,
    );
  });

  test('ompAssessment checks missing, version, system and detachability', () {
    OmpProbe p({
      String? path = '/usr/local/bin/omp',
      String? version = 'omp/19.8.15',
      String system = 'Linux',
      bool detach = true,
    }) => OmpProbe.fromJson({
      'omp': path,
      'version': version,
      'os': system,
      'local': true,
      'helpers': {
        'setsid': detach,
        'tail': true,
        'mkfifo': true,
        'timeout': true,
        'flock': true,
      },
      'stateRoot': '/home/u/.local/state/codewalk/omp',
    });

    expect(ompAssessment(p(path: null)).status, EndpointStatus.harnessMissing);
    expect(
      ompAssessment(p(version: 'bad')).status,
      EndpointStatus.unrecognized,
    );
    expect(
      ompAssessment(p(version: '19.8.14')).status,
      EndpointStatus.belowMinimum,
    );
    expect(
      ompAssessment(p(system: 'Darwin')).detail,
      EndpointDetail.unsupportedSystem,
    );
    expect(
      ompAssessment(p(detach: false)).detail,
      EndpointDetail.cannotKeepRunning,
    );
    expect(ompAssessment(p()).status, EndpointStatus.compatible);
  });

  test('ompNewSessionId mints UUID v4', () {
    final id = ompNewSessionId();
    expect(
      RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      ).hasMatch(id),
      isTrue,
    );
    expect(isOmpId(id), isTrue);
    expect(isOmpId('../bad'), isFalse);
  });

  group('session scanning and scripts', () {
    late Directory home;
    late File fakeOmp;

    setUp(() {
      home = Directory.systemTemp.createTempSync('cw-omp-rt');
      fakeOmp = File('${home.path}/omp')
        ..writeAsStringSync('''#!/bin/sh
if [ "\$1" = "session" ] && [ "\$2" = "lease" ]; then
  if [ -f "${home.path}/held" ]; then
    printf '{"held":["%s"],"unknown":[]}\n' "\$5"
  else
    printf '{"held":[],"unknown":[]}\n'
  fi
  exit 0
fi
if [ "\$1" = "--version" ]; then echo omp/19.8.15; exit 0; fi
exit 1
''');
      Process.runSync('chmod', ['700', fakeOmp.path]);
    });

    tearDown(() => home.deleteSync(recursive: true));

    LocalHostShell shell() => LocalHostShell(
      includeParentEnvironment: false,
      environment: {
        'HOME': home.path,
        'PATH': '/usr/bin:/bin',
        'XDG_STATE_HOME': '${home.path}/state',
      },
    );

    test('ompListScript scans without mutation and skips subagents', () async {
      final dir = Directory('${home.path}/.omp/agent/sessions/-p')
        ..createSync(recursive: true);
      final main = File('${dir.path}/2026_s1.jsonl')
        ..writeAsStringSync(
          '{"type":"session","version":3,"id":"s1","cwd":"/work/a"}\n'
          '{"type":"title","v":1,"title":"Named session"}\n',
        );
      File('${dir.path}/2026_s2.jsonl').writeAsStringSync(
        '{"type":"session","version":3,"id":"s2","cwd":"/work/b"}\n'
        '{"type":"message","id":"m1","message":{"role":"user","text":"Hello world"}}\n',
      );
      File('${dir.path}/2026_sub.jsonl').writeAsStringSync(
        '{"type":"session","version":3,"id":"sub","cwd":"/work/a","parentSession":"/tmp/parent.jsonl"}\n',
      );
      final before = main.lastModifiedSync();
      final runs = OmpRuns(shell: shell());
      final all = await runs.listSessions();
      expect(all.map((s) => s.id).toSet(), {'s1', 's2'});
      expect(all.firstWhere((s) => s.id == 's1').displayTitle, 'Named session');
      expect(all.firstWhere((s) => s.id == 's2').displayTitle, 'Hello world');
      expect((await runs.listSessions(directory: '/work/a')).map((s) => s.id), [
        's1',
      ]);
      expect(main.lastModifiedSync(), before);
    });

    test('own, selection, approval and sessionState work end-to-end', () async {
      final runs = OmpRuns(shell: shell());
      final id = ompNewSessionId();
      await runs.own(fakeOmp.path, id, home.path, sourceSession: 'src-1');
      await runs.saveSelection(id, '{"provider":"p","modelId":"m"}');
      await runs.setApproval(id, yolo: true);
      final state = await runs.sessionState(fakeOmp.path, id);
      expect(state.owned, isTrue);
      expect(state.held, isFalse);
      expect(state.approvalYolo, isTrue);
      expect(state.directory, home.path);
      expect(state.sourceSession, 'src-1');
      expect(state.selection?.trim(), '{"provider":"p","modelId":"m"}');

      await runs.clearSelection(id);
      File('${home.path}/held').writeAsStringSync('1');
      final heldState = await runs.sessionState(fakeOmp.path, id);
      expect(heldState.held, isTrue);
      await expectLater(
        runs.own(fakeOmp.path, ompNewSessionId(), home.path),
        throwsA(isA<OmpHeldExternallyException>()),
      );
    });

    test(
      'empty select HTML returns null and commands capability is absent',
      () {
        expect(
          OmpForm.parse('<form><select name="pick"></select></form>'),
          isNull,
        );
        final caps = ompCapabilities(
          HarnessRef(const HostId('h'), const HarnessInstanceId('i')),
          '19.8.15',
        );
        expect(caps[ComposerCapabilities.commands], isNull);
      },
    );

    test(
      'ompListScript decodes unicode and reads title_change past line 120',
      () async {
        final dir = Directory('${home.path}/.omp/agent/sessions/proj')
          ..createSync(recursive: true);
        final lines = <String>[
          jsonEncode({'type': 'session', 'id': 'late-1', 'cwd': '/proj'}),
          for (var i = 0; i < 125; i++)
            jsonEncode({'type': 'noop', 'id': 'n$i'}),
          r'{"type":"title_change","title":"Caf\u00e9 late"}',
        ];
        File('${dir.path}/t_late-1.jsonl').writeAsStringSync(lines.join('\n'));
        final items = await OmpRuns(shell: shell()).listSessions();
        expect(items.single.id, 'late-1');
        expect(items.single.displayTitle, 'Café late');
      },
    );

    test(
      'ompWriteScript blocks unready run and rejects bad checkSinceId',
      () async {
        final runs = OmpRuns(shell: shell());
        final id = ompNewSessionId();
        await runs.own(fakeOmp.path, id, home.path);
        final rd = Directory('${home.path}/state/codewalk/omp/$id/r1')
          ..createSync(recursive: true);
        final sleeper = await Process.start('sleep', ['15']);
        addTearDown(sleeper.kill);
        final stat = File('/proc/${sleeper.pid}/stat').readAsStringSync();
        final after = stat.substring(stat.lastIndexOf(') ') + 2).split(' ');
        final boot = File(
          '/proc/sys/kernel/random/boot_id',
        ).readAsStringSync().trim();
        File('${rd.path}/meta').writeAsStringSync(
          'pid=${sleeper.pid}\nboot=$boot\nticks=${after[19]}\nsession=$id\nrun=r1\n',
        );
        for (final f in ['in.jsonl', 'out.jsonl', 'answers.log', 'offsets']) {
          File('${rd.path}/$f').writeAsStringSync('');
        }
        final unready = await shell().run(ompWriteScript, [
          id,
          'r1',
          '2',
          '',
          '',
          '',
        ], stdin: utf8.encode('{}'));
        expect(unready.exitCode, 8);
        File('${rd.path}/ready').writeAsStringSync('');
        final badCheck = await shell().run(ompWriteScript, [
          id,
          'r1',
          '2',
          'check',
          '',
          'bad"id\n',
        ], stdin: utf8.encode('{}'));
        expect(badCheck.exitCode, 64);
        File('${rd.path}/ever_yolo').writeAsStringSync('');
        final mismatch = await shell().run(ompWriteScript, [
          id,
          'r1',
          '2',
          '',
          '',
          '',
          'always-ask',
        ], stdin: utf8.encode('{}'));
        expect(mismatch.exitCode, 11);
      },
    );

    test(
      'unsafe regex patterns are rejected and list filters decoded cwd',
      () async {
        expect(isSafeFormPattern(r'^[a-z0-9_-]+$'), isTrue);
        expect(isSafeFormPattern(r'^\d{4}-\d{2}-\d{2}$'), isTrue);
        expect(isSafeFormPattern(r'^\d+-\d+$'), isTrue);
        expect(isSafeFormPattern(r'^\d+\.\d+$'), isTrue);
        expect(isSafeFormPattern(r'^\w+-\w+$'), isTrue);
        expect(isSafeFormPattern(r'^https?://[^\s]+$'), isTrue);
        expect(isSafeFormPattern(r'^[^@]+@[^@.]+\.[^@]+$'), isTrue);
        expect(isSafeFormPattern(r'^[^@]+@[^@]+\.[^@]+$'), isFalse);
        expect(isSafeFormPattern(r'a?a?a?a?a?aaaa'), isFalse);
        expect(
          isSafeFormPattern(r'a{1,16}a{1,16}a{1,16}a{1,16}a{1,16}'),
          isFalse,
        );
        expect(isSafeFormPattern('${'(a|aa)' * 30}b'), isFalse);
        expect(isSafeFormPattern(r'^\d+.\d+.\d+.\d+z$'), isFalse);
        expect(isSafeFormPattern(r'\d+\b\d+'), isFalse);
        expect(isSafeFormPattern(r'\d+\x30\d+'), isFalse);
        expect(isSafeFormPattern(r'(a+)(a+)(a+)(a+)b'), isFalse);
        expect(isSafeFormPattern(r'^(a+|b+)$'), isTrue);
        expect(isSafeFormPattern(r'\\1'), isTrue);
        expect(isSafeFormPattern(r'[(?=]'), isTrue);
        expect(isSafeFormPattern(r'(a|aa)+b'), isFalse);
        expect(isSafeFormPattern(r'((a+))+'), isFalse);
        expect(isSafeFormPattern(r'(a?a?)+b'), isFalse);
        expect(isSafeFormPattern(r'.*.*b'), isFalse);
        expect(isSafeFormPattern(r'(.*|x)(.*|x)b'), isFalse);
        expect(isSafeFormPattern(r'\\.*\\.*b'), isFalse);
        expect(isSafeFormPattern(r'[a]*[a]*[a]*[a]*[a]*b'), isFalse);
        expect(isSafeFormPattern(r'a\k<name>'), isFalse);
        expect(isSafeFormPattern(r'(a)\1'), isFalse);
        expect(
          OmpForm.parse('<form><input name="x" pattern="(a|aa)+b"></form>'),
          isNull,
        );
        final dir = Directory('${home.path}/.omp/agent/sessions/quoted')
          ..createSync(recursive: true);
        File('${dir.path}/t_q1.jsonl').writeAsStringSync(
          [
            jsonEncode({'type': 'session', 'id': 'q1', 'cwd': '/tmp/a"b'}),
            jsonEncode({
              'type': 'message',
              'role': 'tool',
              'text': '{"type":"title","title":"Spoofed"}',
            }),
            jsonEncode({'type': 'title_change', 'title': 'Real Title'}),
          ].join('\n'),
        );
        final matched = await OmpRuns(
          shell: shell(),
        ).listSessions(directory: '/tmp/a"b');
        expect(matched.single.id, 'q1');
        expect(matched.single.displayTitle, 'Real Title');
      },
    );

    test('ompApprovalScript refuses live always-ask to yolo relaxation and '
        'ompWrite rejects invalid nonempty cursor in Dart', () async {
      final runs = OmpRuns(shell: shell());
      final id = ompNewSessionId();
      await runs.own(fakeOmp.path, id, home.path);
      final rd = Directory('${home.path}/state/codewalk/omp/$id/r2')
        ..createSync(recursive: true);
      File(
        '${rd.path}/approval.yml',
      ).writeAsStringSync('tools:\n  approvalMode: always-ask\n');
      await runs.setApproval(id, yolo: true, runId: 'r2');
      expect(
        File('${rd.path}/approval.yml').readAsStringSync(),
        contains('always-ask'),
      );
      expect(File('${rd.path}/ever_yolo').existsSync(), isFalse);
      expect(
        File(
          '${home.path}/state/codewalk/omp/$id/approval.yml',
        ).readAsStringSync(),
        contains('yolo'),
      );

      await runs.setApproval(id, yolo: false, runId: 'r2');
      expect(
        File('${rd.path}/approval.yml').readAsStringSync(),
        contains('always-ask'),
      );

      // Tighten must succeed immediately even while the real session writer
      // lock ($sd/lock/owner = "$boot $pid $ticks") is held.
      File(
        '${rd.path}/approval.yml',
      ).writeAsStringSync('tools:\n  approvalMode: yolo\n');
      final lockDir = Directory('${home.path}/state/codewalk/omp/$id/lock')
        ..createSync(recursive: true);
      final holder = await Process.start('sleep', ['15']);
      addTearDown(holder.kill);
      final hStat = File('/proc/${holder.pid}/stat').readAsStringSync();
      final hAfter = hStat.substring(hStat.lastIndexOf(') ') + 2).split(' ');
      final hBoot = File(
        '/proc/sys/kernel/random/boot_id',
      ).readAsStringSync().trim();
      File(
        '${lockDir.path}/owner',
      ).writeAsStringSync('$hBoot ${holder.pid} ${hAfter[19]}\n');
      await runs.setApproval(id, yolo: false, runId: 'r2');
      expect(
        File('${rd.path}/approval.yml').readAsStringSync(),
        contains('always-ask'),
      );
      expect(lockDir.existsSync(), isTrue);
      lockDir.deleteSync(recursive: true);

      // Verify ompStatusScript reports live approval.yml (always-ask) even
      // when launch meta said yolo, while keeping everYolo true.
      final sleeper = await Process.start('sleep', ['15']);
      addTearDown(sleeper.kill);
      final stat = File('/proc/${sleeper.pid}/stat').readAsStringSync();
      final after = stat.substring(stat.lastIndexOf(') ') + 2).split(' ');
      final boot = File(
        '/proc/sys/kernel/random/boot_id',
      ).readAsStringSync().trim();
      File('${rd.path}/meta').writeAsStringSync(
        'pid=${sleeper.pid}\nboot=$boot\nticks=${after[19]}\nsession=$id\n'
        'run=r2\nstarted=2026-12-29T00:00:00Z\napproval=yolo\n',
      );
      final reported = (await runs.status(id, 'r2')).single;
      expect(reported.approvalYolo, isFalse);
      expect(reported.everYolo, isTrue);

      final bad = await ompWrite(
        shell(),
        id,
        'r2',
        '{}',
        checkSinceId: 'bad"cursor',
      );
      expect(bad.exitCode, 12);
    });

    test('ompWriteScript prints written bytes and verifies chunked check', () async {
      final runs = OmpRuns(shell: shell());
      final id = ompNewSessionId();
      await runs.own(fakeOmp.path, id, home.path);
      final rd = Directory('${home.path}/state/codewalk/omp/$id/r3')
        ..createSync(recursive: true);
      final sleeper = await Process.start('sleep', ['15']);
      addTearDown(sleeper.kill);
      final stat = File('/proc/${sleeper.pid}/stat').readAsStringSync();
      final after = stat.substring(stat.lastIndexOf(') ') + 2).split(' ');
      final boot = File(
        '/proc/sys/kernel/random/boot_id',
      ).readAsStringSync().trim();
      File('${rd.path}/meta').writeAsStringSync(
        'pid=${sleeper.pid}\nboot=$boot\nticks=${after[19]}\nsession=$id\nrun=r3\n',
      );
      File('${rd.path}/ready').writeAsStringSync('');
      for (final f in ['in.jsonl', 'out.jsonl', 'answers.log', 'offsets']) {
        File('${rd.path}/$f').writeAsStringSync('');
      }
      await Process.run('mkfifo', ['${rd.path}/in']);
      final drain = await Process.start('sh', [
        '-c',
        'exec 3<>"${rd.path}/in"; '
            'while IFS= read -r l <&3; do '
            'cid=\$(printf "%s" "\$l" | sed -n \'s/.*"id":"\\([^"]*\\)".*/\\1/p\'); '
            'case "\$cid" in cw.chk.*) '
            'p=\$(printf \'{"id":"%s","type":"response","command":"get_entries","success":true,"data":{}}\' "\$cid" | base64 | tr -d "\\n"); '
            'printf \'{"type":"rpc_chunk","chunkId":"c1","index":0,"count":1,"byteLength":100,"data":"%s"}\\n\' "\$p" >> "${rd.path}/out.jsonl"; '
            ';; esac; '
            'done',
      ]);
      addTearDown(drain.kill);

      final res = await runs.writeTracked(
        id,
        'r3',
        '{"id":"cw.p.1","type":"prompt","message":"hi"}',
        checkSinceId: 'e1',
      );
      expect(res.outcome, OmpSendOutcome.written);
      final inBytes = File('${rd.path}/in.jsonl').lengthSync();
      expect(res.writtenBytes, inBytes);
    });

    test('ompModelsScript finishes on chunked m2 response', () async {
      final chunkedOmp = File('${home.path}/chunked-omp')
        ..writeAsStringSync(r'''#!/bin/sh
payload='{"id":"m2","type":"response","command":"get_available_models","success":true,"data":{"models":[{"id":"m1","provider":"p1","name":"M1","reasoning":false,"input":["text"]}]}}'
b64=$(printf '%s' "$payload" | base64 | tr -d '\n')
len=$(printf '%s' "$payload" | wc -c)
while IFS= read -r l; do
  case "$l" in
    *get_available_models*)
      printf '{"type":"rpc_chunk","chunkId":"u1","index":0,"count":1,"byteLength":2,"data":"e30="}\n'
      printf '{"type":"rpc_chunk","chunkId":"m2c","index":0,"count":1,"byteLength":%s,"data":"%s"}\n' "$len" "$b64"
      sleep 5
      ;;
  esac
done
''');
      await Process.run('chmod', ['+x', chunkedOmp.path]);
      final models = await OmpRuns(
        shell: shell(),
      ).discoverModels(chunkedOmp.path);
      expect(models, isNotNull);
      expect(models!.models.single.id, 'm1');
    });
  });
}
