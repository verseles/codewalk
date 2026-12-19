import 'dart:convert';
import 'dart:io';

import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

void main() {
  for (final shell in availableShells()) {
    group(shell.name, () {
      late TestHarness rig;
      late File agents;
      late File agentsAll;
      late ClaudeRuns runs;
      late ClaudeTranscripts transcripts;
      late ClaudeSessions sessions;

      setUp(() {
        rig = makeSessionsHarness(shell);
        agents = File('${rig.temp.path}/agents.json')..writeAsStringSync('[]');
        agentsAll = File('${rig.temp.path}/agents-all.json')
          ..writeAsStringSync('[]');
        runs = rig.runs(
          environment: {
            'FAKE_CLAUDE_AGENTS_FILE': agents.path,
            'FAKE_CLAUDE_AGENTS_ALL_FILE': agentsAll.path,
          },
        );
        transcripts = ClaudeTranscripts(
          shell: runs.shell,
          harness: sessionHarnessRef,
          configRoot: rig.config.path,
          version: '2.1.350',
        );
        sessions = makeSessions(
          rig,
          transcripts,
          runs: runs,
          startTimers: false,
        );
      });

      tearDown(() async {
        await sessions.close();
        await rig.dispose();
      });

      File transcript(String id) {
        final slug = rig.project.path.replaceAll('/', '-');
        final file = File('${rig.config.path}/projects/$slug/$id.jsonl');
        file.parent.createSync(recursive: true);
        return file;
      }

      void writeTranscript(File file, String id) {
        file.writeAsStringSync(
          '${jsonEncode({
            'type': 'user',
            'uuid': claudeUuid(),
            'sessionId': id,
            'cwd': rig.project.path,
            'timestamp': '2026-12-18T00:00:00Z',
            'message': {'role': 'user', 'content': 'Original prompt'},
          })}\n',
        );
      }

      void setForeignOwner(String id) {
        final owner = jsonEncode([
          {
            'sessionId': id,
            'kind': 'interactive',
            'pid': pid,
            'cwd': rig.project.path,
          },
        ]);
        agents.writeAsStringSync(owner);
        agentsAll.writeAsStringSync(owner);
      }

      test(
        'append exact JSON title and delete the session and children',
        () async {
          final id = claudeUuid();
          final ref = sessionRef(id);
          final file = transcript(id);
          writeTranscript(file, id);
          final original = file.readAsStringSync();
          final child = Directory('${file.parent.path}/$id/subagents')
            ..createSync(recursive: true);
          File('${child.path}/agent-owned.jsonl').writeAsStringSync('{}\n');
          const title = 'Title with \' " \$HOME\nand a second line';
          expect(
            await sessions.rename(ref, ' $title '),
            ClaudeMutationOutcome.applied,
          );
          expect(file.readAsStringSync(), startsWith(original));
          expect((await transcripts.summaries()).single.info.title, title);
          expect(await sessions.delete(ref), ClaudeMutationOutcome.applied);
          expect(file.existsSync(), isFalse);
          expect(child.existsSync(), isFalse);
          expect(await sessions.delete(ref), ClaudeMutationOutcome.notFound);
        },
      );

      test('mutations are refused for CodeWalk and foreign owners', () async {
        final id = claudeUuid();
        final other = claudeUuid();
        writeTranscript(transcript(id), id);
        writeTranscript(transcript(other), other);
        await rig.launch(manager: runs, sessionId: id, resume: true);
        setForeignOwner(other);
        for (final ref in [sessionRef(id), sessionRef(other)]) {
          expect(
            await sessions.rename(ref, 'New title'),
            ClaudeMutationOutcome.inUse,
          );
          expect(await sessions.delete(ref), ClaudeMutationOutcome.inUse);
          expect(transcript(ref.nativeId).existsSync(), isTrue);
        }
      });

      test(
        'external owners visible only under --all block mutations',
        () async {
          final id = claudeUuid();
          final ref = sessionRef(id);
          final file = transcript(id);
          writeTranscript(file, id);
          agents.writeAsStringSync('[]');
          agentsAll.writeAsStringSync(
            jsonEncode([
              {
                'sessionId': id,
                'kind': 'interactive',
                'pid': pid,
                'cwd': rig.project.path,
              },
            ]),
          );
          expect(
            await sessions.rename(ref, 'No rename'),
            ClaudeMutationOutcome.inUse,
          );
          expect(await sessions.delete(ref), ClaudeMutationOutcome.inUse);
          expect(file.existsSync(), isTrue);
        },
      );

      test(
        'pid-less background records block their own session but not others',
        () async {
          final id = claudeUuid();
          final other = claudeUuid();
          final ref = sessionRef(id);
          final file = transcript(id);
          writeTranscript(file, id);
          writeTranscript(transcript(other), other);
          final background = [
            {
              'id': 'agent-1',
              'cwd': rig.project.path,
              'kind': 'background',
              'startedAt': 1700000000,
              'sessionId': other,
              'name': 'bg',
              'state': 'running',
            },
          ];
          agents.writeAsStringSync(jsonEncode(background));
          agentsAll.writeAsStringSync(jsonEncode(background));
          expect(
            await sessions.rename(ref, 'Other session has a background agent'),
            ClaudeMutationOutcome.applied,
          );
          expect(file.existsSync(), isTrue);

          final target = [
            {
              'id': 'agent-2',
              'cwd': rig.project.path,
              'kind': 'background',
              'startedAt': 1700000000,
              'sessionId': id,
              'name': 'bg',
              'state': 'running',
            },
          ];
          agents.writeAsStringSync(jsonEncode(target));
          agentsAll.writeAsStringSync(jsonEncode(target));
          expect(
            await sessions.rename(ref, 'Blocked'),
            ClaudeMutationOutcome.inUse,
          );
          expect(await sessions.delete(ref), ClaudeMutationOutcome.inUse);
          expect(file.existsSync(), isTrue);
        },
      );

      test('unavailable or malformed agent output fails closed', () async {
        final id = claudeUuid();
        final other = claudeUuid();
        final ref = sessionRef(id);
        final file = transcript(id);
        writeTranscript(file, id);
        final malformed = [
          'not json',
          '[invalid]',
          '[{}]',
          '[{"pid":$pid}]',
          '[{"sessionId":"","pid":$pid}]',
          '[{"sessionId":"$id","pid":null}]',
          '[{"sessionId":"$id","pid":"$pid"}]',
          '[{"sessionId":"$id","pid":0}]',
          '[{"sessionId":"$id","pid":$pid.0}]',
          '[{"sessionId":42,"pid":$pid}]',
          '[{"sessionId":"$id","pid":$pid}, "x"]',
          '[{"sessionId":"$id","pid":$pid}] trailing',
        ];
        for (final output in malformed) {
          agents.writeAsStringSync(output);
          agentsAll.writeAsStringSync(output);
          expect(
            await sessions.rename(ref, 'No rename'),
            ClaudeMutationOutcome.unavailable,
            reason: output,
          );
          expect(file.existsSync(), isTrue, reason: output);
        }
        agents.writeAsStringSync('[{}]');
        agentsAll.writeAsStringSync('[{}]');
        expect(await sessions.delete(ref), ClaudeMutationOutcome.unavailable);
        expect(file.existsSync(), isTrue);
        agents.writeAsStringSync('[{"sessionId":"$other","pid":$pid}]');
        agentsAll.writeAsStringSync('[{"session_id":"$other","pid":$pid}]');
        expect(
          await sessions.rename(ref, 'Renamed'),
          ClaudeMutationOutcome.applied,
        );
        expect(file.existsSync(), isTrue);
        agents.writeAsStringSync('[{"sessionId":"$other"}]');
        agentsAll.writeAsStringSync('[{"session_id":"$other"}]');
        expect(
          await sessions.rename(ref, 'Renamed again'),
          ClaudeMutationOutcome.applied,
        );
      });

      test(
        'escaped session ids in an agent listing fail closed without mutation',
        () async {
          final id = '1${claudeUuid().substring(1)}';
          final ref = sessionRef(id);
          final file = transcript(id);
          writeTranscript(file, id);
          final holder =
              '[{"id":"agent-1","cwd":"${rig.project.path}",'
              '"kind":"background","startedAt":1700000000,'
              '"sessionId":"\\u0031${id.substring(1)}","name":"bg",'
              '"state":"running"}]';
          agents.writeAsStringSync(holder);
          agentsAll.writeAsStringSync(holder);
          expect(
            await sessions.rename(ref, 'Blocked'),
            ClaudeMutationOutcome.unavailable,
          );
          expect(await sessions.delete(ref), ClaudeMutationOutcome.unavailable);
          expect(file.existsSync(), isTrue);
        },
      );

      test(
        'escaped keys in an agent listing fail closed without mutation',
        () async {
          final id = claudeUuid();
          final other = claudeUuid();
          final ref = sessionRef(id);
          final file = transcript(id);
          writeTranscript(file, id);
          final outputs = [
            '[{"sessionId":"$other","sessi\\u006fnId":"$id"}]',
            '[{"sessionId":"$other","p\\u0069d":"not-a-pid"}]',
          ];
          for (final output in outputs) {
            agents.writeAsStringSync(output);
            agentsAll.writeAsStringSync(output);
            expect(
              await sessions.rename(ref, 'Blocked'),
              ClaudeMutationOutcome.unavailable,
              reason: output,
            );
            expect(
              await sessions.delete(ref),
              ClaudeMutationOutcome.unavailable,
              reason: output,
            );
            expect(file.existsSync(), isTrue, reason: output);
          }
        },
      );

      test(
        'stale locks with a stale reap serialize concurrent mutations',
        () async {
          final id = claudeUuid();
          final ref = sessionRef(id);
          final file = transcript(id);
          writeTranscript(file, id);
          final sdir = Directory('${rig.stateRoot}/$id')
            ..createSync(recursive: true);
          addTearDown(() {
            if (sdir.existsSync()) sdir.deleteSync(recursive: true);
          });
          final lock = Directory('${sdir.path}/.launch.lock')..createSync();
          File('${lock.path}/pid').writeAsStringSync('999999\n');
          File('${lock.path}/boot').writeAsStringSync('old-boot\n');
          final reap = Directory('${sdir.path}/.launch.lock.reap')
            ..createSync();
          File('${reap.path}/pid').writeAsStringSync('999998\n');
          File('${reap.path}/boot').writeAsStringSync('old-boot\n');
          final outcomes = await Future.wait([
            sessions.rename(ref, 'First'),
            sessions.rename(ref, 'Second'),
          ]);
          expect(outcomes, everyElement(ClaudeMutationOutcome.applied));
          expect(lock.existsSync(), isFalse);
          expect(reap.existsSync(), isFalse);
          expect(file.existsSync(), isTrue);
        },
      );

      test(
        'a fresh empty lock waits for the grace age before reaping',
        () async {
          final id = claudeUuid();
          final ref = sessionRef(id);
          final file = transcript(id);
          writeTranscript(file, id);
          final sdir = Directory('${rig.stateRoot}/$id')
            ..createSync(recursive: true);
          addTearDown(() {
            if (sdir.existsSync()) sdir.deleteSync(recursive: true);
          });
          final lock = Directory('${sdir.path}/.launch.lock')..createSync();
          var completed = false;
          final rename = sessions
              .rename(ref, 'After grace')
              .whenComplete(() => completed = true);
          await Future<void>.delayed(const Duration(milliseconds: 1200));
          expect(completed, isFalse);
          expect(lock.existsSync(), isTrue);
          Process.runSync('touch', ['-d', '2 minutes ago', lock.path]);
          expect(
            await rename.timeout(const Duration(seconds: 8)),
            ClaudeMutationOutcome.applied,
          );
          expect(lock.existsSync(), isFalse);
          expect(file.existsSync(), isTrue);
        },
      );

      test(
        'a fresh empty reap waits for the grace age before removal',
        () async {
          final id = claudeUuid();
          final ref = sessionRef(id);
          final file = transcript(id);
          writeTranscript(file, id);
          final sdir = Directory('${rig.stateRoot}/$id')
            ..createSync(recursive: true);
          addTearDown(() {
            if (sdir.existsSync()) sdir.deleteSync(recursive: true);
          });
          final lock = Directory('${sdir.path}/.launch.lock')..createSync();
          File('${lock.path}/pid').writeAsStringSync('999999\n');
          File('${lock.path}/boot').writeAsStringSync('old-boot\n');
          final reap = Directory('${sdir.path}/.launch.lock.reap')
            ..createSync();
          var completed = false;
          final rename = sessions
              .rename(ref, 'After grace')
              .whenComplete(() => completed = true);
          await Future<void>.delayed(const Duration(milliseconds: 1200));
          expect(completed, isFalse);
          expect(reap.existsSync(), isTrue);
          expect(lock.existsSync(), isTrue);
          Process.runSync('touch', ['-d', '2 minutes ago', reap.path]);
          expect(
            await rename.timeout(const Duration(seconds: 8)),
            ClaudeMutationOutcome.applied,
          );
          expect(lock.existsSync(), isFalse);
          expect(reap.existsSync(), isFalse);
          expect(file.existsSync(), isTrue);
        },
      );

      test('a live lock holder is never reaped', () async {
        final bootFile = File('/proc/sys/kernel/random/boot_id');
        if (!bootFile.existsSync()) return;
        final boot = bootFile.readAsStringSync().trim();
        final id = claudeUuid();
        final ref = sessionRef(id);
        final file = transcript(id);
        writeTranscript(file, id);
        final sdir = Directory('${rig.stateRoot}/$id')
          ..createSync(recursive: true);
        addTearDown(() {
          if (sdir.existsSync()) sdir.deleteSync(recursive: true);
        });
        final lock = Directory('${sdir.path}/.launch.lock')..createSync();
        File('${lock.path}/pid').writeAsStringSync('$pid\n');
        File('${lock.path}/boot').writeAsStringSync('$boot\n');
        expect(
          await sessions.rename(ref, 'Blocked'),
          ClaudeMutationOutcome.inUse,
        );
        expect(lock.existsSync(), isTrue);
        expect(File('${lock.path}/pid').readAsStringSync().trim(), '$pid');
        expect(File('${lock.path}/boot').readAsStringSync().trim(), boot);
        expect(file.existsSync(), isTrue);
      });

      test(
        'delete also removes CodeWalk state without following links',
        () async {
          final id = claudeUuid();
          final ref = sessionRef(id);
          final file = transcript(id);
          writeTranscript(file, id);
          final sdir = Directory('${rig.stateRoot}/$id')
            ..createSync(recursive: true);
          final uploads = Directory('${sdir.path}/uploads')..createSync();
          File('${uploads.path}/secret.txt').writeAsStringSync('private');
          final runDir = Directory('${sdir.path}/${claudeUuid()}')
            ..createSync();
          File('${runDir.path}/in.jsonl').writeAsStringSync('journal\n');
          final outside = File('${rig.temp.path}/outside')
            ..writeAsStringSync('keep');
          Link('${sdir.path}/escape').createSync(outside.path);
          expect(await sessions.delete(ref), ClaudeMutationOutcome.applied);
          expect(file.existsSync(), isFalse);
          expect(sdir.existsSync(), isFalse);
          expect(outside.readAsStringSync(), 'keep');
        },
      );

      test(
        'delete reports committed deletion when state cleanup fails',
        () async {
          final id = claudeUuid();
          final ref = sessionRef(id);
          final file = transcript(id);
          writeTranscript(file, id);
          final sdir = Directory('${rig.stateRoot}/$id')
            ..createSync(recursive: true);
          final blocked = Directory('${sdir.path}/blocked')..createSync();
          File('${blocked.path}/keep').writeAsStringSync('private');
          Process.runSync('chmod', ['500', blocked.path]);
          addTearDown(() {
            if (blocked.existsSync()) {
              Process.runSync('chmod', ['700', blocked.path]);
            }
            if (sdir.existsSync()) sdir.deleteSync(recursive: true);
          });
          expect(await sessions.delete(ref), ClaudeMutationOutcome.applied);
          expect(file.existsSync(), isFalse);
          expect(blocked.existsSync(), isTrue);
        },
      );

      test('mutations refuse unsafe filenames or sibling links', () async {
        final id = claudeUuid();
        final ref = sessionRef(id);
        final file = transcript(id);
        final unrelated = File('${rig.temp.path}/unrelated')
          ..writeAsStringSync('keep');
        Link(file.path).createSync(unrelated.path);
        expect(await sessions.rename(ref, 'No'), ClaudeMutationOutcome.refused);
        expect(await sessions.delete(ref), ClaudeMutationOutcome.refused);
        Link(file.path).deleteSync();
        writeTranscript(file, id);
        Link('${file.parent.path}/$id').createSync(rig.temp.path);
        expect(await sessions.delete(ref), ClaudeMutationOutcome.refused);
        expect(file.existsSync(), isTrue);
        expect(unrelated.readAsStringSync(), 'keep');
        expect(
          await sessions.delete(sessionRef('../$id')),
          ClaudeMutationOutcome.refused,
        );
      });
    });
  }
}
