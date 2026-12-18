import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

void main() {
  for (final shell in availableShells()) {
    group('[${shell.name}] transcript fork', () {
      late TestHarness rig;
      late File agents;
      late File invocations;
      late ClaudeRuns runs;
      late ClaudeTranscripts transcripts;
      late ClaudeSessions sessions;

      setUp(() {
        rig = makeSessionsHarness(shell, extraEnv: const {});
        agents = File('${rig.temp.path}/agents.json')..writeAsStringSync('[]');
        invocations = File('${rig.temp.path}/invocations.log');
        runs = rig.runs(
          environment: {
            'FAKE_CLAUDE_AGENTS_FILE': agents.path,
            'FAKE_CLAUDE_INVOCATIONS': invocations.path,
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
        await killAllRuns(rig);
        await rig.dispose();
      });

      File sourceFile(String id) {
        final slug = rig.project.path.replaceAll('/', '-');
        final file = File('${rig.config.path}/projects/$slug/$id.jsonl');
        file.parent.createSync(recursive: true);
        return file;
      }

      List<Map<String, Object?>> transcriptEntries(String id) {
        final u1 = claudeUuid();
        final a1 = claudeUuid();
        final u2 = claudeUuid();
        final a2 = claudeUuid();
        return [
          {
            'type': 'user',
            'uuid': u1,
            'sessionId': id,
            'cwd': rig.project.path,
            'timestamp': '2026-01-01T00:00:00.000Z',
            'isSidechain': false,
            'message': {'role': 'user', 'content': 'FIRST_PROMPT'},
          },
          {
            'type': 'assistant',
            'uuid': a1,
            'parentUuid': u1,
            'sessionId': id,
            'timestamp': '2026-01-01T00:00:01.000Z',
            'isSidechain': false,
            'message': {
              'id': 'msg_1',
              'type': 'message',
              'role': 'assistant',
              'model': 'claude-sonnet-5-5',
              'content': [
                {'type': 'text', 'text': 'FIRST_ANSWER'},
              ],
              'stop_reason': 'end_turn',
              'usage': <String, Object?>{},
            },
          },
          {
            'type': 'user',
            'uuid': u2,
            'parentUuid': a1,
            'sessionId': id,
            'timestamp': '2026-01-01T00:00:02.000Z',
            'isSidechain': false,
            'message': {'role': 'user', 'content': 'SECOND_PROMPT'},
          },
          {
            'type': 'assistant',
            'uuid': a2,
            'parentUuid': u2,
            'sessionId': id,
            'timestamp': '2026-01-01T00:00:03.000Z',
            'isSidechain': false,
            'message': {
              'id': 'msg_2',
              'type': 'message',
              'role': 'assistant',
              'model': 'claude-sonnet-5-5',
              'content': [
                {'type': 'text', 'text': 'SECOND_ANSWER'},
              ],
              'stop_reason': 'end_turn',
              'usage': <String, Object?>{},
            },
          },
        ];
      }

      void writeEntries(File file, List<Map<String, Object?>> entries) {
        file.writeAsStringSync(
          '${entries.map((entry) => jsonEncode(entry)).join('\n')}\n',
        );
      }

      List<String> invocationLines() => invocations.existsSync()
          ? invocations
                .readAsLinesSync()
                .where((line) => line.trim().isNotEmpty)
                .toList()
          : const [];

      test(
        'foreign-held source forks with no process and resumes copy',
        () async {
          final id = claudeUuid();
          final file = sourceFile(id);
          final entries = transcriptEntries(id);
          writeEntries(file, entries);
          final before = file.readAsBytesSync();
          agents.writeAsStringSync(
            jsonEncode([
              {
                'sessionId': id,
                'kind': 'interactive',
                'pid': pid,
                'cwd': rig.project.path,
              },
            ]),
          );
          const chosen = Selection(
            permissionMode: 'acceptEdits',
            modelId: 'sonnet',
            effort: 'high',
            agentId: 'Explore',
          );
          final copy = await sessions.fork(
            sessionRef(id),
            title: '  Cópia\nlocal  ',
            selection: chosen,
          );
          expect(
            copy.receipt.state.known,
            ReceiptState.accepted,
            reason: '${copy.receipt.error}',
          );
          expect(copy.ref.nativeId, isNot(id));
          expect(invocationLines(), isEmpty);
          expect(sessions.liveRun(copy.ref), isNull);
          expect(
            (await runs.listRuns()).any(
              (info) => info.sessionId == copy.ref.nativeId,
            ),
            isFalse,
          );
          expect(file.readAsBytesSync(), before);
          final copyFile = File(
            '${file.parent.path}/${copy.ref.nativeId}.jsonl',
          );
          expect(copyFile.existsSync(), isTrue);
          expect(copyFile.parent.path, file.parent.path);
          final summaries = await transcripts.summaries();
          expect(
            summaries
                .singleWhere((summary) => summary.info.ref == copy.ref)
                .info
                .title,
            'Cópia local',
          );
          expect(sessions.store.peek(copy.ref)!.info?.title, 'Cópia local');
          final copyHistory = await transcripts.newest(copy.ref.nativeId);
          expect(
            copyHistory!.items.whereType<UserInput>().map(
              (input) => input.text,
            ),
            ['FIRST_PROMPT', 'SECOND_PROMPT'],
          );
          final stored = sessions.selection(copy.ref);
          expect(stored.permissionMode, chosen.permissionMode);
          expect(stored.modelId, chosen.modelId);
          expect(stored.effort, chosen.effort);
          expect(stored.agentId, chosen.agentId);
          expect(
            sessions.store
                .peek(copy.ref)!
                .timeline
                .whereType<AssistantText>()
                .map((text) => text.text),
            ['FIRST_ANSWER', 'SECOND_ANSWER'],
          );

          final command = CommandId(claudeNewId());
          final receipt = await sessions.send(
            copy.ref,
            command,
            text: 'SCRIPT:text copy',
          );
          expect(receipt.state.known, ReceiptState.accepted);
          await waitForStore(
            sessions,
            copy.ref,
            (state) =>
                state.execution?.kind.known == ExecutionKind.idle &&
                state.timeline.whereType<UserInput>().any(
                  (input) =>
                      input.text == 'SCRIPT:text copy' && input.confirmed,
                ) &&
                state.timeline.whereType<AssistantText>().any(
                  (text) => text.complete && text.text.contains('391'),
                ),
            reason: 'continued copy answer',
          );
          expect(file.readAsBytesSync(), before);
          final calls = invocationLines()
              .map((line) => List<String>.from(jsonDecode(line) as List))
              .toList();
          final resumed = calls.where(
            (args) =>
                args.contains('--resume') &&
                args.contains(copy.ref.nativeId) &&
                args.contains('-p'),
          );
          expect(resumed, hasLength(1));
          final argv = resumed.single;
          expect(argv, containsAll(['--model', 'sonnet']));
          expect(argv, containsAll(['--effort', 'high']));
          expect(argv, containsAll(['--agent', 'Explore']));
          expect(argv, containsAll(['--permission-mode', 'acceptEdits']));
        },
      );

      test('own live run on the source does not block fork', () async {
        final id = claudeUuid();
        final file = sourceFile(id);
        writeEntries(file, [
          {
            'type': 'user',
            'uuid': claudeUuid(),
            'sessionId': id,
            'cwd': rig.project.path,
            'timestamp': '2026-01-01T00:00:00.000Z',
            'isSidechain': false,
            'message': {'role': 'user', 'content': 'HELD_PROMPT'},
          },
        ]);
        final before = file.readAsBytesSync();
        final run = await rig.launch(
          manager: runs,
          sessionId: id,
          resume: true,
        );
        await waitFor(
          () => invocationLines().length == 1,
          reason: 'source run invocation logged',
        );
        final copy = await sessions.fork(sessionRef(id), title: 'Copy');
        expect(
          copy.receipt.state.known,
          ReceiptState.accepted,
          reason: '${copy.receipt.error}',
        );
        expect(invocationLines(), hasLength(1));
        expect(file.readAsBytesSync(), before);
        await run.stop();
        expect(await transcripts.newest(copy.ref.nativeId), isNotNull);
      });

      test(
        'upTo cuts at a canonical history item and rejects missing ones',
        () async {
          final id = claudeUuid();
          final file = sourceFile(id);
          writeEntries(file, transcriptEntries(id));
          final sourceKey = sessionRef(id);
          final newest = await transcripts.newest(id);
          final inputs = newest!.items.whereType<UserInput>().toList();
          final assistant = newest.items.whereType<AssistantText>().toList();
          expect(inputs, hasLength(2));
          expect(assistant, hasLength(2));
          final sourceEntries = (await transcripts.list()).singleWhere(
            (lite) => lite.path.endsWith('/$id.jsonl'),
          );
          expect(sourceEntries.size, file.lengthSync());
          final allFiles = Directory(
            '${rig.config.path}/projects',
          ).listSync(recursive: true);
          final beforeFiles = allFiles
              .whereType<File>()
              .map((entry) => entry.path)
              .toSet();

          final partial = await sessions.fork(
            sourceKey,
            title: 'Partial',
            upTo: assistant.first.meta.id,
          );
          expect(
            partial.receipt.state.known,
            ReceiptState.accepted,
            reason: '${partial.receipt.error}',
          );
          expect(invocationLines(), isEmpty);
          final partialHistory = await transcripts.newest(partial.ref.nativeId);
          expect(
            partialHistory!.items.whereType<UserInput>().map((i) => i.text),
            ['FIRST_PROMPT'],
          );
          expect(
            partialHistory.items.whereType<AssistantText>().map((t) => t.text),
            ['FIRST_ANSWER'],
          );
          final raw = File(
            '${file.parent.path}/${partial.ref.nativeId}.jsonl',
          ).readAsLinesSync().map((line) => jsonDecode(line) as Map).toList();
          expect(raw.last['type'], 'custom-title');
          expect(raw.last['customTitle'], 'Partial');
          expect(raw.any((entry) => entry['type'] == 'user'), isTrue);
          expect(
            raw
                .where((entry) => entry['type'] == 'user')
                .map((entry) => jsonEncode(entry['message'])),
            contains(contains('FIRST_PROMPT')),
          );
          expect(
            raw.map((entry) => jsonEncode(entry)).join(),
            isNot(contains('SECOND_PROMPT')),
          );

          final missing = await sessions.fork(
            sourceKey,
            title: 'Missing',
            upTo: const ItemId('does-not-exist'),
          );
          expect(missing.receipt.state.known, ReceiptState.rejected);
          expect(missing.receipt.error?.rawType, 'notFound');
          final emptyTitle = await sessions.fork(sourceKey, title: ' \n\t ');
          expect(emptyTitle.receipt.state.known, ReceiptState.rejected);
          expect(emptyTitle.receipt.error?.rawType, 'invalidTitle');
          final badSelection = await sessions.fork(
            sourceKey,
            title: 'Bad selection',
            selection: const Selection(permissionMode: 'bypassPermissions'),
          );
          expect(badSelection.receipt.state.known, ReceiptState.rejected);
          expect(badSelection.receipt.error?.rawType, 'invalidSelection');
          expect(invocationLines(), isEmpty);
          final afterFiles = Directory('${rig.config.path}/projects')
              .listSync(recursive: true)
              .whereType<File>()
              .map((entry) => entry.path)
              .toSet();
          expect(afterFiles.difference(beforeFiles), hasLength(1));
        },
      );

      test('fork refuses a missing project directory without a copy', () async {
        final id = claudeUuid();
        final file = sourceFile(id);
        final entries = [
          for (final entry in transcriptEntries(id)) {...entry}..remove('cwd'),
        ];
        writeEntries(file, entries);
        final copy = await sessions.fork(sessionRef(id), title: 'No dir');
        expect(copy.receipt.state.known, ReceiptState.unavailable);
        expect(copy.receipt.reason, 'sourceUnavailable');
        expect(
          Directory(
            file.parent.path,
          ).listSync().whereType<File>().map((entry) => entry.path).toList(),
          [file.path],
        );
      });

      test('a fork closed mid-way leaves no copy or watch', () async {
        final id = claudeUuid();
        final file = sourceFile(id);
        writeEntries(file, transcriptEntries(id));
        final before = Directory(
          file.parent.path,
        ).listSync().whereType<File>().map((entry) => entry.path).toSet();
        final entered = Completer<void>();
        final release = Completer<void>();
        final blocking = _BlockingHistory(
          transcripts,
          onNewest: () {
            if (!entered.isCompleted) entered.complete();
            return release.future;
          },
        );
        final forkSessions = makeSessions(
          rig,
          blocking,
          runs: runs,
          startTimers: false,
        );
        addTearDown(forkSessions.close);
        final future = forkSessions.fork(sessionRef(id), title: 'Closed');
        await entered.future.timeout(const Duration(seconds: 10));
        await forkSessions.close();
        release.complete();
        final result = await future;
        expect(result.receipt.state.known, ReceiptState.unavailable);
        expect(result.receipt.reason, 'closed');
        expect(
          Directory(
            file.parent.path,
          ).listSync().whereType<File>().map((entry) => entry.path).toSet(),
          before,
        );
      });

      test('scripts confine paths and refuse existing targets', () async {
        final id = claudeUuid();
        final file = sourceFile(id);
        final data = utf8.encode('{"type":"user","uuid":"x"}\n');
        file.writeAsBytesSync(data);
        final read = await runs.shell.run(claudeForkReadScript, [id]);
        expect(read.exitCode, 0);
        expect(read.stdout, data);
        expect(
          (await runs.shell.run(claudeForkReadScript, ['not-a-uuid'])).exitCode,
          64,
        );
        expect(
          (await runs.shell.run(claudeForkReadScript, [claudeUuid()])).exitCode,
          4,
        );

        final targetId = claudeUuid();
        final target = File('${file.parent.path}/$targetId.jsonl')
          ..writeAsStringSync('keep');
        final existingWrite = await runs.shell.run(claudeForkWriteScript, [
          id,
          targetId,
          '4',
        ], stdin: utf8.encode('data'));
        expect(existingWrite.exitCode, 64);
        expect(target.readAsStringSync(), 'keep');

        final unrelated = File('${rig.temp.path}/unrelated')
          ..writeAsStringSync('safe');
        final linkTarget = File('${file.parent.path}/$targetId.jsonl');
        linkTarget.deleteSync();
        Link(linkTarget.path).createSync(unrelated.path);
        final linkWrite = await runs.shell.run(claudeForkWriteScript, [
          id,
          targetId,
          '4',
        ], stdin: utf8.encode('data'));
        expect(linkWrite.exitCode, 64);
        expect(unrelated.readAsStringSync(), 'safe');
        expect(Link(linkTarget.path).existsSync(), isTrue);
        linkTarget.deleteSync();

        final newTarget = claudeUuid();
        final wrongSize = await runs.shell.run(claudeForkWriteScript, [
          id,
          newTarget,
          '99',
        ], stdin: utf8.encode('data'));
        expect(wrongSize.exitCode, 1);
        expect(
          File('${file.parent.path}/$newTarget.jsonl').existsSync(),
          isFalse,
        );
        expect(
          Directory(
            file.parent.path,
          ).listSync().where((entry) => entry.path.contains('.codewalk-fork-')),
          isEmpty,
        );
        final ok = await runs.shell.run(claudeForkWriteScript, [
          id,
          newTarget,
          '${data.length}',
        ], stdin: data);
        expect(ok.exitCode, 0);
        final written = File('${file.parent.path}/$newTarget.jsonl');
        expect(written.readAsBytesSync(), data);
        expect(written.statSync().mode & 0x077, 0);

        // A symlinked source is refused by both scripts.
        final outside = File('${rig.temp.path}/outside.jsonl')
          ..writeAsBytesSync(data);
        file.deleteSync();
        Link(file.path).createSync(outside.path);
        expect((await runs.shell.run(claudeForkReadScript, [id])).exitCode, 64);
        expect(
          (await runs.shell.run(claudeForkWriteScript, [
            id,
            claudeUuid(),
            '${data.length}',
          ], stdin: data)).exitCode,
          64,
        );
        expect(outside.readAsBytesSync(), data);
        file.deleteSync();
        // A symlinked project directory is refused as well.
        final outsideDir = Directory('${rig.temp.path}/outside')..createSync();
        File('${outsideDir.path}/$id.jsonl').writeAsBytesSync(data);
        final slugDir = file.parent;
        slugDir.deleteSync(recursive: true);
        Link(slugDir.path).createSync(outsideDir.path);
        expect((await runs.shell.run(claudeForkReadScript, [id])).exitCode, 64);
      });
    });
  }
}

final class _BlockingHistory implements ClaudeHistoryPages {
  _BlockingHistory(this._inner, {required this.onNewest});

  final ClaudeHistoryPages _inner;
  final Future<void> Function() onNewest;

  @override
  Future<ClaudeHistoryPage?> newest(String sessionId) async {
    await onNewest();
    return _inner.newest(sessionId);
  }

  @override
  Future<ClaudeHistoryPage> older(String sessionId, HistoryCursor cursor) =>
      _inner.older(sessionId, cursor);
}
