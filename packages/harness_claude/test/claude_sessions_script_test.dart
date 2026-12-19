import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';

const _harness = HarnessRef(HostId('host'), HarnessInstanceId('harness'));

LocalClaudeShell _localShell(TestHarness harness) =>
    LocalClaudeShell(sh: harness.shellInfo.path, environment: harness.env);

String _uuidFromInt(int value) =>
    '00000000-0000-4000-8000-${value.toRadixString(16).padLeft(12, '0')}';

Map<String, Object?> _userLine(String uuid, String parent, String text) => {
  'parentUuid': parent,
  'isSidechain': false,
  'type': 'user',
  'message': {'role': 'user', 'content': text},
  'uuid': uuid,
  'timestamp': '2026-12-18T00:00:00.000Z',
  'sessionId': '00000000-0000-4000-8000-000000000001',
  'version': '2.1.350',
  'cwd': '/recording/project',
  'gitBranch': 'HEAD',
};

void main() {
  for (final shellInfo in availableShells()) {
    group('[${shellInfo.name}] sessions script', () {
      test(
        '[${shellInfo.name}] GNU find and the fallback metadata loop emit the '
        'same rows',
        () async {
          final harness = TestHarness.create(shellInfo, installClaude: false);
          addTearDown(harness.dispose);
          final config = harness.config.path;
          const slugs = ['-recording-project', '-recording-other'];
          for (var i = 0; i < 4; i++) {
            final id = _uuidFromInt(200 + i);
            final file = File(
              '$config/projects/${slugs[i % slugs.length]}/$id.jsonl',
            );
            file.parent.createSync(recursive: true);
            file.writeAsStringSync(
              '${jsonEncode(_userLine(id, '', 'prompt $i'))}\n',
            );
            file.setLastModifiedSync(DateTime.utc(2026, 1, 1, 0, 0, i * 3));
          }
          final local = _localShell(harness);
          final gnu = await local.run(claudeSessionsScript, [config]);
          expect(gnu.exitCode, 0, reason: gnu.stderrText);

          final temp = Directory('/tmp/opencode').createTempSync('cc-find-');
          addTearDown(() => temp.deleteSync(recursive: true));
          final fakeFind = File('${temp.path}/find')
            ..writeAsStringSync('#!/bin/sh\nexit 1\n');
          Process.runSync('chmod', ['755', fakeFind.path]);
          final fallback = LocalClaudeShell(
            sh: shellInfo.path,
            environment: {
              ...harness.env,
              'PATH': '${temp.path}:${harness.env['PATH']}',
            },
          );
          final loop = await fallback.run(claudeSessionsScript, [config]);
          expect(loop.exitCode, 0, reason: loop.stderrText);

          String rows(ClaudeShellResult result) => [
            for (final lite in parseClaudeTranscriptsListing(result.stdout))
              '${lite.path}|${lite.size}|${lite.modifiedAt.toIso8601String()}'
                  '|${lite.head}|${lite.tail}',
          ].join('\n');
          expect(parseClaudeTranscriptsListing(gnu.stdout), hasLength(4));
          expect(rows(loop), rows(gnu));
        },
      );

      test(
        '[${shellInfo.name}] sessions listing frames paths with newlines and '
        'backslashes',
        () async {
          final harness = TestHarness.create(shellInfo, installClaude: false);
          addTearDown(harness.dispose);
          final config = harness.config.path;
          final slug = '-recording\nline\\slash';
          const weirdId = '00000000-0000-4000-8000-000000000222';
          const goodId = '00000000-0000-4000-8000-000000000223';
          final weird = File('$config/projects/$slug/$weirdId.jsonl');
          weird.parent.createSync(recursive: true);
          weird.writeAsStringSync(
            '${jsonEncode(_userLine(weirdId, '', 'weird prompt'))}\n',
          );
          weird.setLastModifiedSync(DateTime.utc(2026, 1, 1, 0, 0, 10));
          final good = File('$config/projects/-recording-project/$goodId.jsonl')
            ..parent.createSync(recursive: true);
          good.writeAsStringSync(
            '${jsonEncode(_userLine(goodId, '', 'good prompt'))}\n',
          );
          good.setLastModifiedSync(DateTime.utc(2026, 1, 1, 0, 0, 20));

          final temp = Directory('/tmp/opencode').createTempSync('cc-find-');
          addTearDown(() => temp.deleteSync(recursive: true));
          final fakeFind = File('${temp.path}/find')
            ..writeAsStringSync('#!/bin/sh\nexit 1\n');
          Process.runSync('chmod', ['755', fakeFind.path]);
          for (final env in [
            harness.env,
            {...harness.env, 'PATH': '${temp.path}:${harness.env['PATH']}'},
          ]) {
            final result = await LocalClaudeShell(
              sh: shellInfo.path,
              environment: env,
            ).run(claudeSessionsScript, [config]);
            expect(result.exitCode, 0, reason: result.stderrText);
            final lites = parseClaudeTranscriptsListing(result.stdout);
            expect(lites, hasLength(2));
            final byPath = {for (final lite in lites) lite.path: lite};
            expect(
              byPath['projects/$slug/$weirdId.jsonl']?.head,
              contains('weird prompt'),
            );
            expect(
              byPath['projects/-recording-project/$goodId.jsonl']?.head,
              contains('good prompt'),
            );
          }
        },
      );

      test(
        '[${shellInfo.name}] projects mode reads a small head and no tail',
        () async {
          final harness = TestHarness.create(shellInfo, installClaude: false);
          addTearDown(harness.dispose);
          final config = harness.config.path;
          const id = '00000000-0000-4000-8000-000000000230';
          final file = File('$config/projects/-recording-project/$id.jsonl');
          file.parent.createSync(recursive: true);
          final line = jsonEncode(_userLine(id, '', 'projects prompt'));
          file.writeAsStringSync(
            '$line\n${List<String>.filled(3000, line).join('\n')}\n',
          );
          expect(file.lengthSync(), greaterThan(65536));
          final result = await _localShell(
            harness,
          ).run(claudeSessionsScript, [config, '0', '', 'projects']);
          expect(result.exitCode, 0, reason: result.stderrText);
          final newline = result.stdout.indexOf(0x0a);
          final header =
              jsonDecode(utf8.decode(result.stdout.sublist(0, newline))) as Map;
          expect(header['tail'], 0);
          expect(header['head'], 8192);
          expect(header['size'], file.lengthSync());
          expect(result.stdout.length, newline + 1 + 8192);
          final lite = parseClaudeTranscriptsListing(result.stdout).single;
          expect(lite.path, 'projects/-recording-project/$id.jsonl');
          expect(lite.head.length, 8192);

          final bad = await _localShell(
            harness,
          ).run(claudeSessionsScript, [config, '0', '', 'bogus']);
          expect(bad.exitCode, 64);
        },
      );

      test(
        '[${shellInfo.name}] a transcript truncated between metadata and read '
        'is retried once',
        () async {
          final harness = TestHarness.create(shellInfo, installClaude: false);
          addTearDown(harness.dispose);
          final config = harness.config.path;
          const goodId = '00000000-0000-4000-8000-000000000240';
          const victimId = '00000000-0000-4000-8000-000000000241';
          final good = File(
            '$config/projects/-recording-project/$goodId.jsonl',
          );
          good.parent.createSync(recursive: true);
          final goodLine = _userLine(goodId, '', 'good prompt');
          good.writeAsStringSync('${jsonEncode(goodLine)}\n');
          good.setLastModifiedSync(DateTime.utc(2026, 1, 1, 0, 0, 20));
          final victim = File(
            '$config/projects/-recording-project/$victimId.jsonl',
          );
          final longLine = _userLine(victimId, '', 'victim prompt ' * 200);
          victim.writeAsStringSync('${jsonEncode(longLine)}\n');
          victim.setLastModifiedSync(DateTime.utc(2026, 1, 1, 0, 0, 10));

          final temp = Directory('/tmp/opencode').createTempSync('cc-cut-');
          addTearDown(() => temp.deleteSync(recursive: true));
          final realSort =
              (Process.runSync('/bin/sh', ['-c', 'command -v sort']).stdout
                      as String)
                  .trim();
          final shim = File('${temp.path}/sort')
            ..writeAsStringSync('''#!/bin/sh
rows="\$SHIM_DIR/rows.\$\$" || exit 1
cat > "\$rows"
: > "\$VICTIM"
"\$REAL_SORT" "\$@" < "\$rows"
status=\$?
rm -f "\$rows"
exit \$status
''');
          Process.runSync('chmod', ['755', shim.path]);
          final local = LocalClaudeShell(
            sh: shellInfo.path,
            environment: {
              ...harness.env,
              'PATH': '${temp.path}:${harness.env['PATH']}',
              'VICTIM': victim.path,
              'REAL_SORT': realSort,
              'SHIM_DIR': temp.path,
            },
          );
          final transcripts = ClaudeTranscripts(
            shell: local,
            harness: _harness,
            configRoot: config,
            version: '2.1.350',
            now: () => DateTime.utc(2026, 12, 18),
          );
          final page = await transcripts.summaryPage(limit: 0);
          expect(
            page.rows.map((row) => row.info.ref.nativeId),
            contains(goodId),
          );
          expect(
            page.rows.map((row) => row.info.ref.nativeId),
            isNot(contains(victimId)),
          );
        },
      );

      test('[${shellInfo.name}] listing follows symlinked projects and project '
          'directories without listing symlink files', () async {
        final harness = TestHarness.create(shellInfo, installClaude: false);
        addTearDown(harness.dispose);
        final config = harness.config.path;
        final realProjects = Directory('${harness.temp.path}/real-projects')
          ..createSync(recursive: true);
        Link('$config/projects').createSync(realProjects.path);
        final direct = Directory('${realProjects.path}/-direct')
          ..createSync(recursive: true);
        final directId = _uuidFromInt(260);
        final directFile = File('${direct.path}/$directId.jsonl')
          ..writeAsStringSync(
            '${jsonEncode(_userLine(directId, '', 'direct prompt'))}\n',
          );
        directFile.setLastModifiedSync(DateTime.utc(2026, 1, 1, 0, 0, 10));
        final external = Directory('${harness.temp.path}/external/-linked')
          ..createSync(recursive: true);
        final linkedId = _uuidFromInt(261);
        final linkedFile = File('${external.path}/$linkedId.jsonl')
          ..writeAsStringSync(
            '${jsonEncode(_userLine(linkedId, '', 'linked prompt'))}\n',
          );
        linkedFile.setLastModifiedSync(DateTime.utc(2026, 1, 1, 0, 0, 20));
        Link('${realProjects.path}/-linked').createSync(external.path);
        final linkId = _uuidFromInt(262);
        Link('${direct.path}/$linkId.jsonl').createSync(directFile.path);
        Link('${realProjects.path}/-loop').createSync(realProjects.path);

        final temp = Directory('/tmp/opencode').createTempSync('cc-link-');
        addTearDown(() => temp.deleteSync(recursive: true));
        final fakeFind = File('${temp.path}/find')
          ..writeAsStringSync('#!/bin/sh\nexit 1\n');
        Process.runSync('chmod', ['755', fakeFind.path]);
        for (final env in [
          harness.env,
          {...harness.env, 'PATH': '${temp.path}:${harness.env['PATH']}'},
        ]) {
          final result = await LocalClaudeShell(
            sh: shellInfo.path,
            environment: env,
          ).run(claudeSessionsScript, [config]);
          expect(result.exitCode, 0, reason: result.stderrText);
          final lites = parseClaudeTranscriptsListing(result.stdout);
          expect(lites.map((lite) => lite.path).toList(), [
            'projects/-linked/$linkedId.jsonl',
            'projects/-direct/$directId.jsonl',
          ]);
          expect(lites.first.head, contains('linked prompt'));
          expect(lites.last.head, contains('direct prompt'));
        }
      });

      test('[${shellInfo.name}] projects mode retries once when a transcript '
          'truncated between metadata and read', () async {
        final harness = TestHarness.create(shellInfo, installClaude: false);
        addTearDown(harness.dispose);
        final config = harness.config.path;
        const goodId = '00000000-0000-4000-8000-000000000270';
        const victimId = '00000000-0000-4000-8000-000000000271';
        final good = File('$config/projects/-recording-project/$goodId.jsonl');
        good.parent.createSync(recursive: true);
        good.writeAsStringSync(
          '${jsonEncode(_userLine(goodId, '', 'good prompt'))}\n',
        );
        good.setLastModifiedSync(DateTime.utc(2026, 1, 1, 0, 0, 20));
        final victim = File(
          '$config/projects/-recording-project/$victimId.jsonl',
        );
        final longLine = _userLine(victimId, '', 'victim prompt ' * 1000);
        victim.writeAsStringSync('${jsonEncode(longLine)}\n');
        victim.setLastModifiedSync(DateTime.utc(2026, 1, 1, 0, 0, 10));
        expect(victim.lengthSync(), greaterThan(8192));

        final temp = Directory('/tmp/opencode').createTempSync('cc-cut-');
        addTearDown(() => temp.deleteSync(recursive: true));
        final realSort =
            (Process.runSync('/bin/sh', ['-c', 'command -v sort']).stdout
                    as String)
                .trim();
        final shim = File('${temp.path}/sort')
          ..writeAsStringSync('''#!/bin/sh
rows="\$SHIM_DIR/rows.\$\$" || exit 1
cat > "\$rows"
if [ ! -f "\$SHIM_DIR/cut" ]; then
  head -c 1024 "\$VICTIM" > "\$SHIM_DIR/v.\$\$"
  mv "\$SHIM_DIR/v.\$\$" "\$VICTIM"
  : > "\$SHIM_DIR/cut"
fi
printf 'sort\\n' >> "\$SHIM_DIR/sorts"
"\$REAL_SORT" "\$@" < "\$rows"
status=\$?
rm -f "\$rows"
exit \$status
''');
        Process.runSync('chmod', ['755', shim.path]);
        final local = LocalClaudeShell(
          sh: shellInfo.path,
          environment: {
            ...harness.env,
            'PATH': '${temp.path}:${harness.env['PATH']}',
            'VICTIM': victim.path,
            'REAL_SORT': realSort,
            'SHIM_DIR': temp.path,
          },
        );
        final transcripts = ClaudeTranscripts(
          shell: local,
          harness: _harness,
          configRoot: config,
          version: '2.1.350',
          now: () => DateTime.utc(2026, 12, 18),
        );
        final projects = await transcripts.projects();
        expect(projects.map((entry) => entry.directory).toList(), [
          '/recording/project',
        ]);
        expect(File('${temp.path}/cut').existsSync(), isTrue);
        expect(File('${temp.path}/sorts').readAsLinesSync(), hasLength(2));
      });

      test(
        '[${shellInfo.name}] plain names are escaped inline and quoted names '
        'through awk',
        () async {
          final harness = TestHarness.create(shellInfo, installClaude: false);
          addTearDown(harness.dispose);
          final config = harness.config.path;
          final plainId = _uuidFromInt(280);
          final plain = File('$config/projects/-plain/$plainId.jsonl')
            ..parent.createSync(recursive: true);
          plain.writeAsStringSync(
            '${jsonEncode(_userLine(plainId, '', 'plain prompt'))}\n',
          );
          plain.setLastModifiedSync(DateTime.utc(2026, 1, 1, 0, 0, 10));

          final temp = Directory('/tmp/opencode').createTempSync('cc-awk-');
          addTearDown(() => temp.deleteSync(recursive: true));
          final realAwk =
              (Process.runSync('/bin/sh', ['-c', 'command -v awk']).stdout
                      as String)
                  .trim();
          final awkLog = File('${temp.path}/awk.log');
          final awkShim = File('${temp.path}/awk')
            ..writeAsStringSync('''#!/bin/sh
printf 'awk\\n' >> "\$AWK_LOG"
exec "\$REAL_AWK" "\$@"
''');
          Process.runSync('chmod', ['755', awkShim.path]);
          final fakeFind = File('${temp.path}/find')
            ..writeAsStringSync('#!/bin/sh\nexit 1\n');
          Process.runSync('chmod', ['755', fakeFind.path]);
          final local = LocalClaudeShell(
            sh: shellInfo.path,
            environment: {
              ...harness.env,
              'PATH': '${temp.path}:${harness.env['PATH']}',
              'REAL_AWK': realAwk,
              'AWK_LOG': awkLog.path,
            },
          );
          final plainResult = await local.run(claudeSessionsScript, [config]);
          expect(plainResult.exitCode, 0, reason: plainResult.stderrText);
          expect(
            parseClaudeTranscriptsListing(plainResult.stdout).single.path,
            'projects/-plain/$plainId.jsonl',
          );
          expect(awkLog.existsSync(), isFalse);

          final quotedId = _uuidFromInt(281);
          final quoted = File('$config/projects/-with"quote/$quotedId.jsonl')
            ..parent.createSync(recursive: true);
          quoted.writeAsStringSync(
            '${jsonEncode(_userLine(quotedId, '', 'quoted prompt'))}\n',
          );
          quoted.setLastModifiedSync(DateTime.utc(2026, 1, 1, 0, 0, 20));
          final quotedResult = await local.run(claudeSessionsScript, [config]);
          expect(quotedResult.exitCode, 0, reason: quotedResult.stderrText);
          final lites = parseClaudeTranscriptsListing(quotedResult.stdout);
          expect(
            lites.map((lite) => lite.path),
            contains('projects/-with"quote/$quotedId.jsonl'),
          );
          expect(awkLog.existsSync(), isTrue);
          expect(awkLog.readAsLinesSync(), isNotEmpty);
        },
      );
    });
  }
}
