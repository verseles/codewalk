import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_sessions_support.dart';

void main() {
  final env = Platform.environment;
  final cli = env['CODEWALK_CLAUDE_LIVE_CLI'];
  final project = env['CODEWALK_CLAUDE_LIVE_PROJECT'];
  final config = env['CLAUDE_CONFIG_DIR'];
  final state = env['XDG_STATE_HOME'];
  final base = Uri.tryParse(env['ANTHROPIC_BASE_URL'] ?? '');
  if (cli == null ||
      project == null ||
      config == null ||
      state == null ||
      !config.startsWith('/tmp/opencode/c9-live-') ||
      base?.host != '127.0.0.1' ||
      env['ANTHROPIC_API_KEY'] != 'sk-ant-fake') {
    test(
      'live tests need the isolated mock',
      () {},
      skip: 'Run tool/claude/check_work_lifecycle.py',
    );
    return;
  }
  final runs = ClaudeRuns(
    shell: LocalClaudeShell(),
    stateRoot: '$state/codewalk/claude',
  );
  final history = ClaudeTranscripts(
    shell: runs.shell,
    harness: sessionHarnessRef,
    configRoot: config,
    version: '2.1.350',
  );
  final sessions = ClaudeSessions(
    runs: runs,
    history: history,
    harness: sessionHarnessRef,
    claudePath: cli,
    authorizeLaunch: (directory) async => directory,
    startTimers: false,
  );

  Future<UserInput> turn(SessionRef ref, String text) async {
    final id = CommandId(claudeNewId());
    expect(
      (await sessions.send(ref, id, text: text)).state.known,
      ReceiptState.accepted,
    );
    final expected = claudeMessageUuid(id);
    return _wait(() {
      final state = sessions.store.peek(ref);
      final inputs = state?.timeline.whereType<UserInput>() ?? [];
      if (state?.execution?.kind.known != ExecutionKind.idle) return null;
      for (final input in inputs) {
        if (input.id.value == expected && input.confirmed) return input;
      }
      return null;
    });
  }

  Future<SessionRef> create() async {
    final created = await sessions.create(
      project: ProjectRef(sessionHost, project),
      selection: const Selection(permissionMode: 'acceptEdits'),
    );
    expect(created.receipt.state.known, ReceiptState.accepted);
    return created.ref;
  }

  tearDownAll(() async {
    await sessions.close();
    for (final info in await runs.listRuns()) {
      if (!info.alive) continue;
      final run = await runs.open(sessionId: info.sessionId, runId: info.runId);
      await run.stop();
    }
  });

  File transcriptFile(String sessionId) => Directory('$config/projects')
      .listSync(recursive: true)
      .whereType<File>()
      .firstWhere((file) => file.path.endsWith('/$sessionId.jsonl'));

  test(
    'transcript fork copies history, keeps source and resumes the copy',
    () async {
      final source = await create();
      await turn(source, 'SCRIPT:text source one');
      await turn(source, 'SCRIPT:text source two');
      final sourceFile = transcriptFile(source.nativeId);
      final sourceBytes = sourceFile.readAsBytesSync();
      final sourceItems = (await history.newest(source.nativeId))!.items;
      final sourceInputs = sourceItems.whereType<UserInput>().toList();
      expect(sourceInputs.map((input) => input.text), [
        'SCRIPT:text source one',
        'SCRIPT:text source two',
      ]);

      const title = 'Cópia de trabalho';
      const chosen = Selection(
        permissionMode: 'acceptEdits',
        modelId: 'sonnet',
      );
      final copy = await sessions.fork(
        source,
        title: '  Cópia\tde\ntrabalho  ',
        directory: project,
        selection: chosen,
      );
      expect(
        copy.receipt.state.known,
        ReceiptState.accepted,
        reason: '${copy.receipt.error}',
      );
      expect(copy.ref.nativeId, isNot(source.nativeId));
      expect(sessions.liveRun(copy.ref), isNull);
      expect(
        (await runs.listRuns()).where(
          (info) => info.sessionId == copy.ref.nativeId,
        ),
        isEmpty,
      );
      expect(sourceFile.readAsBytesSync(), sourceBytes);
      expect(
        (await history.summaries())
            .singleWhere((summary) => summary.info.ref == copy.ref)
            .info
            .title,
        title,
      );
      expect(
        (await history.newest(
          copy.ref.nativeId,
        ))!.items.whereType<UserInput>().map((input) => input.text),
        ['SCRIPT:text source one', 'SCRIPT:text source two'],
      );
      final stored = sessions.selection(copy.ref);
      expect(stored.modelId, 'sonnet');
      expect(stored.permissionMode, 'acceptEdits');

      await turn(copy.ref, 'SCRIPT:text copy');
      final copyState = sessions.store.peek(copy.ref)!;
      expect(
        copyState.timeline.whereType<UserInput>().map((input) => input.text),
        contains('SCRIPT:text copy'),
      );
      expect(
        copyState.timeline.whereType<AssistantText>().any(
          (text) => text.complete && text.text.contains('391'),
        ),
        isTrue,
      );
      expect(sourceFile.readAsBytesSync(), sourceBytes);
      await _wait(() async {
        final rows = claudeParseAgents(await runs.agents(cli));
        for (final row in rows) {
          if (row.sessionId == copy.ref.nativeId && row.name == title) {
            return row;
          }
        }
        return null;
      });

      final partial = await sessions.fork(
        source,
        title: 'Cópia parcial',
        directory: project,
        upTo: sourceInputs.first.id,
      );
      expect(
        partial.receipt.state.known,
        ReceiptState.accepted,
        reason: '${partial.receipt.error}',
      );
      expect(sessions.liveRun(partial.ref), isNull);
      final partialHistory = await history.newest(partial.ref.nativeId);
      expect(
        partialHistory!.items.whereType<UserInput>().map((input) => input.text),
        ['SCRIPT:text source one'],
      );
      final partialRaw = transcriptFile(
        partial.ref.nativeId,
      ).readAsLinesSync().map((line) => jsonDecode(line) as Map).toList();
      expect(partialRaw.last['type'], 'custom-title');
      expect(partialRaw.last['customTitle'], 'Cópia parcial');
      expect(
        partialRaw.map((entry) => jsonEncode(entry)).join(),
        isNot(contains('SCRIPT:text source two')),
      );
      expect(sourceFile.readAsBytesSync(), sourceBytes);

      final missing = await sessions.fork(
        source,
        title: 'Missing',
        directory: project,
        upTo: const ItemId('missing-item'),
      );
      expect(missing.receipt.state.known, ReceiptState.rejected);
      expect(missing.receipt.error?.rawType, 'notFound');
      final empty = await sessions.fork(
        source,
        title: ' \n\t ',
        directory: project,
      );
      expect(empty.receipt.state.known, ReceiptState.rejected);
      expect(empty.receipt.error?.rawType, 'invalidTitle');
      expect(
        (await sessions.stopRun(
          copy.ref,
          CommandId(claudeNewId()),
        )).state.known,
        ReceiptState.accepted,
      );
      expect(
        (await sessions.stopRun(source, CommandId(claudeNewId()))).state.known,
        ReceiptState.accepted,
      );
    },
  );

  test('rename and delete use the real CLI transcript', () async {
    final source = await create();
    await turn(source, 'SCRIPT:text source');
    expect(
      await sessions.rename(source, 'Denied title'),
      ClaudeMutationOutcome.inUse,
    );
    expect(
      (await sessions.stopRun(source, CommandId(claudeNewId()))).state.known,
      ReceiptState.accepted,
    );
    const title = 'Recorded lifecycle title';
    expect(await sessions.rename(source, title), ClaudeMutationOutcome.applied);
    expect(
      (await history.summaries())
          .singleWhere((summary) => summary.info.ref == source)
          .info
          .title,
      title,
    );
    await turn(source, 'SCRIPT:text renamed');
    await _wait(() async {
      final rows = claudeParseAgents(await runs.agents(cli));
      for (final row in rows) {
        if (row.sessionId == source.nativeId && row.name == title) return row;
      }
      return null;
    });
    expect(
      (await sessions.stopRun(source, CommandId(claudeNewId()))).state.known,
      ReceiptState.accepted,
    );
    expect(await sessions.delete(source), ClaudeMutationOutcome.applied);
    expect(await history.newest(source.nativeId), isNull);
  });

  test(
    'stop a background task and rewind an Edit through ClaudeSessions',
    () async {
      final ref = await create();
      await turn(ref, 'SCRIPT:write');
      final checkpoint = await turn(ref, 'SCRIPT:edit');
      final file = File('$project/sample.txt');
      expect(file.readAsStringSync(), 'after\n');
      final rewind = await sessions.rewindFiles(
        ref,
        CommandId(claudeNewId()),
        checkpoint.id,
      );
      expect(
        rewind.state.known,
        ReceiptState.accepted,
        reason: '${rewind.error}',
      );
      expect(file.readAsStringSync(), 'before\n');
      expect(
        sessions.store
            .peek(ref)!
            .timeline
            .whereType<UserInput>()
            .map((item) => item.id),
        contains(checkpoint.id),
      );
      final sent = await sessions.send(
        ref,
        CommandId(claudeNewId()),
        text: 'SCRIPT:background',
      );
      expect(sent.state.known, ReceiptState.accepted);
      final task = await _wait(() {
        for (final item in sessions.store.peek(ref)!.work) {
          if (item.canStop == true) return item;
        }
        return null;
      });
      final stopped = await sessions.stopTask(
        ref,
        CommandId(claudeNewId()),
        task.id,
      );
      expect(
        stopped.state.known,
        ReceiptState.accepted,
        reason: '${stopped.error}',
      );
      await _wait(
        () =>
            sessions.store
                .peek(ref)!
                .work
                .any(
                  (item) =>
                      item.id == task.id &&
                      item.status.known == WorkStatus.cancelled,
                )
            ? true
            : null,
      );
    },
  );
}

Future<T> _wait<T>(FutureOr<T?> Function() read) async {
  final deadline = DateTime.now().add(const Duration(seconds: 8));
  while (DateTime.now().isBefore(deadline)) {
    final result = await read();
    if (result != null) return result;
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  throw StateError('Timed out waiting for a Claude observation');
}
