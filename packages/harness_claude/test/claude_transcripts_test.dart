import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';

const _harness = HarnessRef(HostId('host'), HarnessInstanceId('harness'));
const _versions = ['2.1.322', '2.1.350'];

const _titles = {
  'approval-allow': 'SCRIPT:sh',
  'approval-deny': 'SCRIPT:deny',
  'compact': 'SCRIPT:text',
  'error': 'SCRIPT:error',
  'goal': '/goal',
  'initialize-pending': 'SCRIPT:sh',
  'interrupt': 'SCRIPT:slow',
  'interrupt-pending': 'SCRIPT:sh',
  'plan': 'SCRIPT:plan',
  'question': 'SCRIPT:ask',
  'queue': 'SCRIPT:slow',
  'resume': 'SCRIPT:text',
  'task': 'SCRIPT:task',
  'text': 'SCRIPT:text',
  'todo': 'SCRIPT:todo',
  'write-edit': 'SCRIPT:write',
};

Directory _fixtureRoot() =>
    Directory('${repoRoot().path}/test/contract/fixtures/claude');

String _scenarioDir(String version, String scenario) =>
    '${_fixtureRoot().path}/$version/transcripts-linux/$scenario';

String _streamFile(String version, String scenario) =>
    '${_fixtureRoot().path}/$version/scenarios-linux/$scenario.jsonl';

LocalClaudeShell _localShell(TestHarness harness) =>
    LocalClaudeShell(sh: harness.shellInfo.path, environment: harness.env);

ClaudeTranscripts _transcripts(
  TestHarness harness,
  String configRoot,
  String version, {
  int pageSize = claudeHistoryPageEntries,
}) => ClaudeTranscripts(
  shell: _localShell(harness),
  harness: _harness,
  configRoot: configRoot,
  version: version,
  now: () => DateTime.utc(2026, 12, 18),
  pageSize: pageSize,
);

List<File> _transcriptJsonl(String version) {
  final base = '${_fixtureRoot().path}/$version/transcripts-linux';
  return Directory(base)
      .listSync(recursive: true)
      .whereType<File>()
      .where(
        (file) =>
            file.path.endsWith('.jsonl') || file.path.endsWith('.jsonl.record'),
      )
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
}

String? _mainSessionId(String version, String scenario) {
  final dir = Directory(_scenarioDir(version, scenario));
  if (!dir.existsSync()) return null;
  for (final file in dir.listSync(recursive: true).whereType<File>()) {
    if (!file.path.endsWith('.jsonl')) continue;
    final id = claudeTranscriptSessionId(
      file.path.substring(_scenarioDir(version, scenario).length + 1),
    );
    if (id != null) return id;
  }
  return null;
}

String _firstTimestamp(File file) {
  for (final line in file.readAsLinesSync()) {
    final decoded = jsonDecode(line);
    if (decoded is Map && decoded['timestamp'] is String) {
      return decoded['timestamp']! as String;
    }
  }
  throw StateError('No timestamp in ${file.path}');
}

String _uuidFromInt(int value) =>
    '00000000-0000-4000-8000-${value.toRadixString(16).padLeft(12, '0')}';

Map<String, Object?> _userLine(
  String uuid,
  String parent,
  String text, {
  String timestamp = '2026-12-18T00:00:00.000Z',
}) => {
  'parentUuid': parent,
  'isSidechain': false,
  'type': 'user',
  'message': {'role': 'user', 'content': text},
  'uuid': uuid,
  'timestamp': timestamp,
  'sessionId': '00000000-0000-4000-8000-000000000001',
  'version': '2.1.350',
  'cwd': '/recording/project',
  'gitBranch': 'HEAD',
};

Map<String, Object?> _assistantLine(
  String uuid,
  String? parent,
  String messageId,
  String text, {
  String timestamp = '2026-12-18T00:00:01.000Z',
}) => {
  'parentUuid': parent,
  'isSidechain': false,
  'type': 'assistant',
  'message': {
    'id': messageId,
    'type': 'message',
    'role': 'assistant',
    'model': 'claude-sonnet-5-5',
    'content': [
      {'type': 'text', 'text': text},
    ],
  },
  'uuid': uuid,
  'timestamp': timestamp,
  'sessionId': '00000000-0000-4000-8000-000000000001',
  'version': '2.1.350',
  'cwd': '/recording/project',
  'gitBranch': 'HEAD',
};

void _writeLine(File file, Object? line, {bool newline = true}) {
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(
    '${line is String ? line : jsonEncode(line)}${newline ? '\n' : ''}',
    mode: FileMode.append,
    flush: true,
  );
}

Map<ItemId, TimelineItem> _liveItems(String version, String scenario) {
  final rows = File(_streamFile(version, scenario)).readAsLinesSync().map((
    line,
  ) {
    final row = jsonDecode(line) as ClaudeJson;
    return (
      connection: row['c']! as String,
      sent: row['d'] == '>',
      raw: row['m']! as ClaudeJson,
    );
  }).toList();
  final sessionId = rows
      .map((row) => row.raw['session_id'])
      .whereType<String>()
      .firstWhere((id) => id.isNotEmpty);
  final session = SessionRef(_harness.host, _harness.harness, sessionId);
  final reducers = <String, ClaudeEvents>{};
  final items = <ItemId, TimelineItem>{};
  var seq = BigInt.zero;
  for (final row in rows) {
    final reducer = reducers.putIfAbsent(
      row.connection,
      () => ClaudeEvents(session: session),
    );
    if (row.sent && row.raw['type'] != 'user') continue;
    final frame = ClaudeFrame.parse(jsonEncode(row.raw));
    if (row.sent) {
      reducer.rememberInput(frame as UserMessage);
      continue;
    }
    final events = reducer.project(
      frame,
      next: () => StreamPosition(
        id: sessionId,
        epoch: row.connection,
        seq: seq += BigInt.one,
      ),
      receivedAt: frame.writtenAt ?? DateTime.utc(2026),
    );
    for (final event in events) {
      if (event is! ItemUpserted) continue;
      final owner = event.meta.owner;
      if (owner is SessionOwner && owner.session != session) continue;
      items[event.item.id] = event.item;
    }
  }
  return items;
}

bool _comparable(TimelineItem item) =>
    item is UserInput ||
    item is AssistantText ||
    item is Reasoning ||
    item is ToolCall ||
    item is Notice;

void _expectSameItem(TimelineItem live, TimelineItem history) {
  expect(history.runtimeType, live.runtimeType);
  switch (live) {
    case UserInput():
      final other = history as UserInput;
      expect(other.text, live.text);
      expect(other.delivery.known, live.delivery.known);
      expect(other.confirmed, isTrue);
    case AssistantText():
      final other = history as AssistantText;
      expect(other.text, live.text);
      expect(other.complete, live.complete);
      expect(live.meta.writtenAt, isNotNull);
      expect(other.meta.writtenAt, live.meta.writtenAt);
    case Reasoning():
      final other = history as Reasoning;
      expect(other.text, live.text);
      expect(other.complete, live.complete);
    case ToolCall():
      final other = history as ToolCall;
      expect(other.kind.known, live.kind.known);
      expect(other.rawName, live.rawName);
      expect(other.status.known, live.status.known);
      expect(other.output?.toJson(), live.output?.toJson());
      expect(other.error?.rawMessage, live.error?.rawMessage);
      expect(other.child?.nativeId, live.child?.nativeId);
      expect(other.childEvidenceValid, isTrue);
    case Notice():
      final other = history as Notice;
      expect(other.kind.known, live.kind.known);
      expect(other.text, live.text);
      expect(other.compaction?.trigger, live.compaction?.trigger);
    default:
      fail('Unexpected item $live');
  }
}

void main() {
  group('recorded transcripts', () {
    test('every recorded transcript parses and builds a chain', () {
      for (final version in _versions) {
        final files = _transcriptJsonl(version);
        expect(files, isNotEmpty);
        for (final file in files) {
          final parsed = parseClaudeTranscriptLines(file.readAsBytesSync());
          expect(parsed.skippedLines, 0, reason: file.path);
          if (file.path.endsWith('.jsonl.record')) continue;
          final chain = buildClaudeTranscriptChain(parsed.entries);
          expect(chain, isNotEmpty, reason: file.path);
          final records = claudeTranscriptHistoryRecords(
            chain,
            harness: _harness,
            version: version,
          );
          expect(records, isNotEmpty, reason: file.path);
        }
      }
    });

    test('an interruption is no prompt of the user (#676)', () {
      for (final version in _versions) {
        for (final scenario in ['interrupt', 'interrupt-pending']) {
          final file = Directory(_scenarioDir(version, scenario))
              .listSync(recursive: true)
              .whereType<File>()
              .singleWhere((file) => file.path.endsWith('.jsonl'));
          expect(file.readAsStringSync(), contains('interrupted by user'));
          final items = claudeTranscriptHistoryRecords(
            buildClaudeTranscriptChain(
              parseClaudeTranscriptLines(file.readAsBytesSync()).entries,
            ),
            harness: _harness,
            version: version,
          ).map((record) => record.item);
          expect(
            items.whereType<UserInput>().single.text,
            _titles[scenario],
            reason: '$version $scenario',
          );
        }
      }
      // Only the whole line is the harness's; quoted, it is the user's.
      const quoted = 'Why does it say [Request interrupted by user]?';
      final records = claudeTranscriptHistoryRecords(
        buildClaudeTranscriptChain(
          parseClaudeTranscriptLines(
            utf8.encode(
              [
                _userLine(_uuidFromInt(1), '', '[Request interrupted by user]')
                  ..['parentUuid'] = null,
                _userLine(_uuidFromInt(2), _uuidFromInt(1), quoted),
              ].map(jsonEncode).join('\n'),
            ),
          ).entries,
        ),
        harness: _harness,
        version: '2.1.350',
      );
      expect(
        records.map((record) => record.item).whereType<UserInput>().single.text,
        quoted,
      );
    });

    test('sessions framing yields each scenario summary', () async {
      for (final version in _versions) {
        final shellInfo = availableShells().first;
        final harness = TestHarness.create(shellInfo, installClaude: false);
        addTearDown(harness.dispose);
        for (final entry in _titles.entries) {
          final scenario = entry.key;
          final dir = _scenarioDir(version, scenario);
          final result = await _localShell(
            harness,
          ).run(claudeSessionsScript, [dir]);
          expect(result.exitCode, 0, reason: result.stderrText);
          final lites = parseClaudeTranscriptsListing(result.stdout);
          final mains = lites
              .where((lite) => claudeTranscriptSessionId(lite.path) != null)
              .toList();
          expect(mains, hasLength(1), reason: '$version $scenario');
          final lite = mains.single;
          final summary = claudeTranscriptSummary(
            lite,
            harness: _harness,
            version: version,
            readAt: DateTime.utc(2026, 12, 18),
          );
          expect(summary, isNotNull, reason: '$version $scenario');
          expect(summary!.info.title, entry.value);
          expect(
            summary.info.project?.canonicalDirectory,
            '/recording/project',
          );
          expect((summary.info.metadata?.toJson() as Map?)?['branch'], 'HEAD');
          final file = File('$dir/${lite.path}');
          final stat = file.statSync();
          expect(
            summary.updatedAt,
            DateTime.fromMillisecondsSinceEpoch(
              (stat.modified.millisecondsSinceEpoch ~/ 1000) * 1000,
              isUtc: true,
            ),
          );
          expect(
            summary.createdAt,
            DateTime.parse(_firstTimestamp(file)).toUtc(),
          );
        }
        expect(_mainSessionId(version, 'controls'), isNull);
      }
    });

    test('a title stays the same as messages follow (#716)', () {
      String user(String text) => jsonEncode({
        'type': 'user',
        'cwd': '/project',
        'message': {'role': 'user', 'content': text},
      });
      String? title(List<String> lines) {
        final text = '${lines.join('\n')}\n';
        return claudeTranscriptSummary(
          ClaudeTranscriptLite(
            path: 'projects/p/00000000-0000-4000-8000-000000000001.jsonl',
            size: text.length,
            modifiedAt: DateTime.utc(2026),
            head: text,
            tail: text,
          ),
          harness: _harness,
          version: '2.1.350',
          readAt: DateTime.utc(2026),
        )?.info.title;
      }

      String last(String text) => '{"type":"last-prompt","lastPrompt":"$text"}';
      final lines = [user('fix the login'), last('fix the login')];
      expect(title(lines), 'fix the login');
      lines.addAll([
        user('now the tests'),
        '{"type":"user","toolUseResult":{"summary":"3 files read"}}',
        last('now the tests'),
      ]);
      expect(title(lines), 'fix the login');
      lines.add('{"type":"summary","summary":"Login repair"}');
      expect(title(lines), 'Login repair');
      lines.add('{"type":"ai-title","aiTitle":"Repair the login"}');
      expect(title(lines), 'Repair the login');
      lines.add('{"type":"custom-title","customTitle":"Login"}');
      expect(title([...lines, last('and the docs')]), 'Login');
      // An image takes the first message past the part that is read.
      final long = jsonEncode({
        'type': 'user',
        'message': {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': 'what is "this"?'},
            {
              'type': 'image',
              'source': {'type': 'base64', 'data': 'A' * 500},
            },
          ],
        },
      });
      expect(
        title([long.substring(0, 300), last('and the docs')]),
        'what is "this"?',
      );
      final wordy = jsonEncode({
        'type': 'user',
        'message': {'role': 'user', 'content': 'say "é\n" ${'\\' * 300}'},
      });
      for (var cut = 80; cut < 200; cut++) {
        expect(
          title([wordy.substring(0, cut), last('and the docs')]),
          startsWith('say "é'),
        );
      }
      // Nothing but the last message is known.
      expect(title([last('and the docs')]), 'and the docs');
    });

    test('history matches the stream recording of the same run', () async {
      const scenarios = [
        'text',
        'approval-allow',
        'write-edit',
        'task',
        'compact',
        'resume',
        'question',
      ];
      final shellInfo = availableShells().first;
      final harness = TestHarness.create(shellInfo, installClaude: false);
      addTearDown(harness.dispose);
      for (final version in _versions) {
        for (final scenario in scenarios) {
          final sessionId = _mainSessionId(version, scenario)!;
          final transcripts = _transcripts(
            harness,
            _scenarioDir(version, scenario),
            version,
          );
          final page = await transcripts.newest(sessionId);
          expect(page, isNotNull, reason: '$version $scenario');
          final items = page!.items;
          expect(
            items.map((item) => item.id).toSet().length,
            items.length,
            reason: '$version $scenario duplicate ids',
          );
          final history = {
            for (final item in items.where(_comparable)) item.id: item,
          };
          final live = {
            for (final entry in _liveItems(version, scenario).entries)
              if (_comparable(entry.value)) entry.key: entry.value,
          };
          expect(
            history.keys.toSet(),
            live.keys.toSet(),
            reason: '$version $scenario',
          );
          for (final id in live.keys) {
            _expectSameItem(live[id]!, history[id]!);
          }
          if (scenario == 'resume') {
            expect(items.whereType<UserInput>(), hasLength(1));
            expect(items.whereType<AssistantText>(), hasLength(1));
          }
          if (scenario == 'compact') {
            final notice = items.whereType<Notice>().single;
            expect(notice.kind.known, NoticeKind.compaction);
            expect(
              notice.compaction?.trigger?.known,
              CompactionTrigger.requested,
            );
            expect(
              items.whereType<UserInput>().map((item) => item.text).last,
              '/compact',
            );
          }
          if (scenario == 'task') {
            final tool = items.whereType<ToolCall>().singleWhere(
              (tool) => tool.kind.known == ToolKind.subagent,
            );
            expect(tool.child, isNotNull);
            expect(tool.childEvidenceValid, isTrue);
          }
        }
      }
    });

    test('subagent transcript is attributed to its Task call', () async {
      final shellInfo = availableShells().first;
      final harness = TestHarness.create(shellInfo, installClaude: false);
      addTearDown(harness.dispose);
      for (final version in _versions) {
        final scenario = _scenarioDir(version, 'task');
        final agentFiles = Directory(scenario)
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.contains('/subagents/agent-'))
            .toList();
        final transcript = agentFiles.singleWhere(
          (file) => file.path.endsWith('.jsonl'),
        );
        final agentId = transcript.uri.pathSegments.last
            .replaceFirst('agent-', '')
            .replaceFirst('.jsonl', '');
        final meta =
            jsonDecode(
                  File(
                    transcript.path.replaceFirst('.jsonl', '.meta.json'),
                  ).readAsStringSync(),
                )
                as Map;
        final transcripts = _transcripts(harness, scenario, version);
        final child = await transcripts.newest(agentId);
        expect(child, isNotNull);
        expect(
          child!.items.whereType<UserInput>().single.text,
          'SCRIPT:text sub',
        );
        expect(
          child.items.whereType<AssistantText>().single.text,
          '17*23 is **391**.',
        );
        final main = await transcripts.newest(_mainSessionId(version, 'task')!);
        final task = main!.items.whereType<ToolCall>().singleWhere(
          (tool) => tool.rawName == 'Task',
        );
        expect(task.child?.nativeId, agentId);
        expect(meta['toolUseId'], isA<String>());
      }
    });

    test('paging returns every item once, oldest to newest', () async {
      final shellInfo = availableShells().first;
      final harness = TestHarness.create(shellInfo, installClaude: false);
      addTearDown(harness.dispose);
      for (final version in _versions) {
        for (final scenario in ['write-edit', 'compact']) {
          final config = _scenarioDir(version, scenario);
          final sessionId = _mainSessionId(version, scenario)!;
          final paged = _transcripts(harness, config, version, pageSize: 2);
          final pages = <ClaudeHistoryPage>[];
          var page = await paged.newest(sessionId);
          expect(page, isNotNull);
          pages.add(page!);
          while (page!.olderCursor != null) {
            page = await paged.older(sessionId, page.olderCursor!);
            pages.add(page);
          }
          final combined = [
            for (final item in pages.reversed.expand((page) => page.items))
              item,
          ];
          expect(
            combined.map((item) => item.id).toSet().length,
            combined.length,
            reason: '$version $scenario duplicate across pages',
          );
          final full = await _transcripts(
            harness,
            config,
            version,
            pageSize: 1000,
          ).newest(sessionId);
          expect(
            combined.map((item) => item.id).toList(),
            full!.items.map((item) => item.id).toList(),
          );
          expect(
            combined.map((item) => item.id).toSet(),
            full.items.map((item) => item.id).toSet(),
          );
          expect(page.olderCursor, isNull);
          for (final page in pages) {
            expect(page.skippedLines, 0);
          }
        }
      }
    });

    test('a cursor stays valid when the transcript grows', () async {
      final shellInfo = availableShells().first;
      final harness = TestHarness.create(shellInfo, installClaude: false);
      addTearDown(harness.dispose);
      const version = '2.1.350';
      const scenario = 'write-edit';
      final source = File(
        '${_scenarioDir(version, scenario)}/projects/-recording-project/'
        '${_mainSessionId(version, scenario)}.jsonl',
      );
      final id = _mainSessionId(version, scenario)!;
      final target = File(
        '${harness.config.path}/projects/-recording-project/$id.jsonl',
      )..parent.createSync(recursive: true);
      target.writeAsBytesSync(source.readAsBytesSync());
      final transcripts = _transcripts(
        harness,
        harness.config.path,
        version,
        pageSize: 2,
      );
      final newest = await transcripts.newest(id);
      expect(newest?.olderCursor, isNotNull);
      final cursor = newest!.olderCursor!;
      final before = await transcripts.older(id, cursor);
      final parsed = parseClaudeTranscriptLines(target.readAsBytesSync());
      final leaf = buildClaudeTranscriptChain(parsed.entries).last.uuid;
      final user = _uuidFromInt(9001);
      final assistant = _uuidFromInt(9002);
      _writeLine(
        target,
        _userLine(
          user,
          leaf,
          'appended prompt',
          timestamp: '2026-12-18T01:00:00.000Z',
        ),
      );
      _writeLine(
        target,
        _assistantLine(
          assistant,
          user,
          'msg_appended',
          'appended answer',
          timestamp: '2026-12-18T01:00:01.000Z',
        ),
      );
      final after = await transcripts.older(id, cursor);
      expect(
        after.items.map((item) => item.id).toList(),
        before.items.map((item) => item.id).toList(),
      );
      final grown = await transcripts.newest(id);
      final texts = grown!.items
          .whereType<AssistantText>()
          .map((item) => item.text)
          .toList();
      expect(texts.last, 'appended answer');
      expect(grown.items.whereType<UserInput>().last.text, 'appended prompt');
    });

    test('partial, invalid and unknown lines never throw', () async {
      final shellInfo = availableShells().first;
      final harness = TestHarness.create(shellInfo, installClaude: false);
      addTearDown(harness.dispose);
      const id = '00000000-0000-4000-8000-000000000001';
      final file = File(
        '${harness.config.path}/projects/-recording-project/$id.jsonl',
      );
      file.parent.createSync(recursive: true);
      final user = _userLine(_uuidFromInt(1), '', 'hello');
      user['parentUuid'] = null;
      final unknown = {
        'parentUuid': _uuidFromInt(1),
        'isSidechain': false,
        'type': 'future-entry',
        'uuid': _uuidFromInt(2),
        'timestamp': '2026-12-18T00:00:01.000Z',
        'sessionId': id,
        'version': '2.1.350',
        'cwd': '/recording/project',
      };
      final assistant = _assistantLine(
        _uuidFromInt(3),
        _uuidFromInt(2),
        'msg_valid',
        'valid text',
      );
      final bytes = <int>[
        ...utf8.encode('${jsonEncode(user)}\n'),
        ...utf8.encode('this is not json\n'),
        ...utf8.encode('${jsonEncode({'type': 'future-metadata'})}\n'),
        ...utf8.encode('${jsonEncode(unknown)}\n'),
        ...utf8.encode('${jsonEncode(assistant)}\n'),
        0xff,
        0xfe,
        0x0a,
        ...utf8.encode('{"type":"user","uuid":"truncated'),
      ];
      file.writeAsBytesSync(bytes);
      final transcripts = _transcripts(harness, harness.config.path, '2.1.350');
      final page = await transcripts.newest(id);
      expect(page, isNotNull);
      expect(page!.skippedLines, 3);
      final items = page.items;
      expect(items.map((item) => item.id.value).toList(), [
        _uuidFromInt(1),
        'entry:${_uuidFromInt(2)}',
        'block:msg_valid:0',
      ]);
      expect(items[0], isA<UserInput>());
      expect((items[1] as UnknownItem).rawType, 'future-entry');
      expect((items[2] as AssistantText).text, 'valid text');
    });

    test('large transcripts are read backwards in bounded chunks', () async {
      final shellInfo = availableShells().first;
      final harness = TestHarness.create(shellInfo, installClaude: false);
      addTearDown(harness.dispose);
      const id = '00000000-0000-4000-8000-000000000002';
      final file = File(
        '${harness.config.path}/projects/-recording-project/$id.jsonl',
      );
      file.parent.createSync(recursive: true);
      final padding = 'A' * (2 * 1024 * 1024 + 1024);
      file.writeAsStringSync(
        '${jsonEncode({'type': 'api-request-blob', 'hash': 'x', 'text': padding})}\n',
      );
      final user = _userLine(_uuidFromInt(21), '', 'first prompt');
      user['parentUuid'] = null;
      final assistant = _assistantLine(
        _uuidFromInt(22),
        _uuidFromInt(21),
        'msg_big',
        'second text',
      );
      _writeLine(file, user);
      _writeLine(file, assistant);
      expect(file.lengthSync(), greaterThan(2 * 1024 * 1024));
      final tracking = _TrackingShell(_localShell(harness));
      final transcripts = ClaudeTranscripts(
        shell: tracking,
        harness: _harness,
        configRoot: harness.config.path,
        version: '2.1.350',
        pageSize: 1,
      );
      final newest = await transcripts.newest(id);
      expect(newest, isNotNull);
      expect(newest!.items.single, isA<AssistantText>());
      expect((newest.items.single as AssistantText).text, 'second text');
      expect(newest.olderCursor, isNotNull);
      final older = await transcripts.older(id, newest.olderCursor!);
      expect(older.items.single, isA<UserInput>());
      expect(older.olderCursor, isNull);
      expect(tracking.readLengths, isNotEmpty);
      expect(
        tracking.readLengths.every((length) => length <= 256 * 1024),
        isTrue,
      );
      expect(
        tracking.readLengths.any((length) => length >= file.lengthSync()),
        isFalse,
      );
    });

    test('chunked history skips an empty tail chunk', () async {
      final shellInfo = availableShells().first;
      final harness = TestHarness.create(shellInfo, installClaude: false);
      addTearDown(harness.dispose);
      const id = '00000000-0000-4000-8000-000000000012';
      final file = File(
        '${harness.config.path}/projects/-recording-project/$id.jsonl',
      );
      file.parent.createSync(recursive: true);
      final user = _userLine(_uuidFromInt(31), '', 'first prompt');
      user['parentUuid'] = null;
      final assistant = _assistantLine(
        _uuidFromInt(32),
        _uuidFromInt(31),
        'msg_tail',
        'first answer',
      );
      _writeLine(file, user);
      _writeLine(file, assistant);
      for (var i = 0; i < 12; i++) {
        _writeLine(file, {
          'type': 'api-request-blob',
          'hash': 'p$i',
          'text': 'B' * (210 * 1024),
        });
      }
      expect(file.lengthSync(), greaterThan(2 * 1024 * 1024));
      final transcripts = ClaudeTranscripts(
        shell: _localShell(harness),
        harness: _harness,
        configRoot: harness.config.path,
        version: '2.1.350',
      );
      final page = await transcripts.newest(id);
      expect(page, isNotNull);
      expect(
        page!.items.whereType<AssistantText>().map((item) => item.text),
        contains('first answer'),
      );
    });

    test('chunked history follows a compact boundary logical parent', () async {
      final shellInfo = availableShells().first;
      final harness = TestHarness.create(shellInfo, installClaude: false);
      addTearDown(harness.dispose);
      const id = '00000000-0000-4000-8000-000000000013';
      final file = File(
        '${harness.config.path}/projects/-recording-project/$id.jsonl',
      );
      file.parent.createSync(recursive: true);
      final root = _userLine(_uuidFromInt(41), '', 'start prompt');
      root['parentUuid'] = null;
      _writeLine(file, root);
      _writeLine(
        file,
        _assistantLine(
          _uuidFromInt(42),
          _uuidFromInt(41),
          'msg_before',
          'before compact',
        ),
      );
      _writeLine(file, {
        'type': 'api-request-blob',
        'hash': 'big',
        'text': 'C' * (2 * 1024 * 1024 + 1024),
      });
      _writeLine(file, {
        'parentUuid': null,
        'logicalParentUuid': _uuidFromInt(42),
        'isSidechain': false,
        'type': 'system',
        'subtype': 'compact_boundary',
        'content': 'Conversation compacted',
        'timestamp': '2026-12-18T03:19:30.226Z',
        'uuid': _uuidFromInt(43),
        'sessionId': id,
        'version': '2.1.350',
        'cwd': '/recording/project',
      });
      _writeLine(
        file,
        _assistantLine(
          _uuidFromInt(44),
          _uuidFromInt(43),
          'msg_after',
          'after compact',
        ),
      );
      expect(file.lengthSync(), greaterThan(2 * 1024 * 1024));
      final transcripts = ClaudeTranscripts(
        shell: _localShell(harness),
        harness: _harness,
        configRoot: harness.config.path,
        version: '2.1.350',
      );
      final page = await transcripts.newest(id);
      expect(page, isNotNull);
      expect(
        page!.items.whereType<AssistantText>().map((item) => item.text),
        containsAll(['before compact', 'after compact']),
      );
    });

    test('chunked history pairs a tool result past the page cut', () async {
      final shellInfo = availableShells().first;
      final harness = TestHarness.create(shellInfo, installClaude: false);
      addTearDown(harness.dispose);
      const id = '00000000-0000-4000-8000-000000000014';
      final file = File(
        '${harness.config.path}/projects/-recording-project/$id.jsonl',
      );
      file.parent.createSync(recursive: true);
      final root = _userLine(_uuidFromInt(51), '', 'run a tool');
      root['parentUuid'] = null;
      _writeLine(file, root);
      _writeLine(file, {
        'type': 'api-request-blob',
        'hash': 'big',
        'text': 'D' * (2 * 1024 * 1024 + 1024),
      });
      final toolUseOffset = file.lengthSync();
      _writeLine(file, {
        'parentUuid': _uuidFromInt(51),
        'isSidechain': false,
        'type': 'assistant',
        'message': {
          'id': 'msg_tool_use',
          'type': 'message',
          'role': 'assistant',
          'model': 'claude-sonnet-5-5',
          'content': [
            {
              'type': 'tool_use',
              'id': 'toolu_split',
              'name': 'Bash',
              'input': {'command': 'echo made'},
            },
          ],
        },
        'uuid': _uuidFromInt(52),
        'timestamp': '2026-12-18T00:00:01.000Z',
        'sessionId': id,
        'version': '2.1.350',
        'cwd': '/recording/project',
      });
      final resultOffset = file.lengthSync();
      _writeLine(file, {
        'parentUuid': _uuidFromInt(52),
        'isSidechain': false,
        'type': 'user',
        'message': {
          'role': 'user',
          'content': [
            {
              'type': 'tool_result',
              'tool_use_id': 'toolu_split',
              'content': 'made',
            },
          ],
        },
        'uuid': _uuidFromInt(53),
        'timestamp': '2026-12-18T00:00:02.000Z',
        'sessionId': id,
        'version': '2.1.350',
        'cwd': '/recording/project',
      });
      _writeLine(
        file,
        _assistantLine(
          _uuidFromInt(54),
          _uuidFromInt(53),
          'msg_final',
          'final answer',
        ),
      );
      expect(file.lengthSync(), greaterThan(2 * 1024 * 1024));
      final transcripts = ClaudeTranscripts(
        shell: _localShell(harness),
        harness: _harness,
        configRoot: harness.config.path,
        version: '2.1.350',
        pageSize: 2,
      );
      final newest = await transcripts.newest(id);
      expect(newest, isNotNull);
      expect(newest!.olderCursor?.value, '$resultOffset');
      final older = await transcripts.older(id, newest.olderCursor!);
      final tool = older.items.whereType<ToolCall>().single;
      expect(tool.meta.status.known, ItemStatus.completed);
      expect(toolUseOffset, lessThan(resultOffset));
    });
  });

  group('scripts', () {
    for (final shellInfo in availableShells()) {
      test(
        '[${shellInfo.name}] sessions and read frame binary bytes',
        () async {
          final harness = TestHarness.create(shellInfo, installClaude: false);
          addTearDown(harness.dispose);
          final local = _localShell(harness);
          final config = harness.config.path;
          const id = '00000000-0000-4000-8000-000000000010';
          final small = File('$config/projects/-recording-project/$id.jsonl');
          small.parent.createSync(recursive: true);
          final smallBytes = <int>[
            ...utf8.encode('{"type":"user","content":"a\\nb"}\n'),
            0xff,
            0xfe,
            0x00,
            0x0a,
            ...utf8.encode('{"type":"user","content":"z"}\n'),
          ];
          small.writeAsBytesSync(smallBytes);
          final big = File('$config/projects/-recording-project/big.jsonl');
          final bigBytes = <int>[
            ...List<int>.filled(65536, 0x48),
            ...utf8.encode('TAIL'),
            ...List<int>.generate(300, (i) => i % 256),
          ];
          big.writeAsBytesSync(bigBytes);
          final child = File(
            '$config/projects/-recording-project/$id/subagents/agent-abc.jsonl',
          );
          child.parent.createSync(recursive: true);
          child.writeAsStringSync('{"type":"user","uuid":"u"}\n');

          final listed = await local.run(claudeSessionsScript, [config]);
          expect(listed.exitCode, 0, reason: listed.stderrText);
          final lites = parseClaudeTranscriptsListing(listed.stdout);
          expect(
            lites.map((lite) => lite.path).toList()..sort(),
            [
              'projects/-recording-project/$id.jsonl',
              'projects/-recording-project/big.jsonl',
            ]..sort(),
          );
          final byPath = {for (final lite in lites) lite.path: lite};
          final smallLite = byPath['projects/-recording-project/$id.jsonl']!;
          expect(smallLite.size, smallBytes.length);
          expect(smallLite.head, utf8.decode(smallBytes, allowMalformed: true));
          expect(smallLite.tail, smallLite.head);
          final bigLite = byPath['projects/-recording-project/big.jsonl']!;
          expect(bigLite.size, bigBytes.length);
          expect(
            bigLite.head,
            utf8.decode(bigBytes.sublist(0, 65536), allowMalformed: true),
          );
          expect(
            bigLite.tail,
            utf8.decode(
              bigBytes.sublist(bigBytes.length - 65536),
              allowMalformed: true,
            ),
          );

          localRead(File file, int offset, int length) async {
            final result = await local.run(claudeReadScript, [
              config,
              file.path.substring(config.length + 1),
              '$offset',
              '$length',
            ]);
            expect(result.exitCode, 0, reason: result.stderrText);
            return result.stdout;
          }

          expect(await localRead(small, 0, smallBytes.length), smallBytes);
          expect(
            await localRead(big, 65530, 20),
            bigBytes.sublist(65530, 65550),
          );
          expect(
            await localRead(big, bigBytes.length - 10, 50),
            bigBytes.sublist(bigBytes.length - 10),
          );
          expect(await localRead(big, bigBytes.length + 5, 10), isEmpty);
          expect(await localRead(big, 0, 0), isEmpty);
        },
      );

      test(
        '[${shellInfo.name}] read refuses outside paths and symlinks',
        () async {
          final harness = TestHarness.create(shellInfo, installClaude: false);
          addTearDown(harness.dispose);
          final local = _localShell(harness);
          final config = harness.config.path;
          const id = '00000000-0000-4000-8000-000000000011';
          final sessionDir = Directory(
            '$config/projects/-recording-project/$id',
          )..createSync(recursive: true);
          final inner = File('${sessionDir.path}/inner.jsonl');
          inner.writeAsStringSync('{}\n');
          final outsideDir = Directory('${harness.temp.path}/outside')
            ..createSync();
          final outside = File('${outsideDir.path}/secret.jsonl')
            ..writeAsStringSync('secret\n');
          Link('${sessionDir.path}/link.jsonl').createSync(outside.path);
          Link('$config/projects/escape').createSync(outsideDir.path);
          Future<ClaudeShellResult> read(String rel) =>
              local.run(claudeReadScript, [config, rel, '0', '10']);
          for (final rel in [
            '../outside/secret.jsonl',
            'projects/../outside/secret.jsonl',
            'projects/-recording-project/../../outside/secret.jsonl',
            '/etc/passwd',
            'projects/-recording-project/$id/link.jsonl',
            'projects/escape/secret.jsonl',
            'projects',
          ]) {
            final result = await read(rel);
            expect(result.exitCode, 64, reason: rel);
            expect(result.stdout, isEmpty, reason: rel);
          }
          final missing = await read(
            'projects/-recording-project/$id/missing.jsonl',
          );
          expect(missing.exitCode, 4);
          expect(missing.stdout, isEmpty);
          for (final args in [
            [config, 'projects/-recording-project/$id/inner.jsonl', '-1', '1'],
            [config, 'projects/-recording-project/$id/inner.jsonl', 'x', '1'],
            [config, 'projects/-recording-project/$id/inner.jsonl', '0', 'y'],
          ]) {
            final result = await local.run(claudeReadScript, args);
            expect(result.exitCode, 64);
          }
        },
      );

      test('[${shellInfo.name}] probe reports the config root', () async {
        final harness = TestHarness.create(shellInfo, installClaude: false);
        addTearDown(harness.dispose);
        final raw = await _localShell(harness).run(claudeProbeScript, const []);
        expect(raw.exitCode, 0, reason: raw.stderrText);
        final decoded = jsonDecode(raw.stdoutText) as Map;
        expect(decoded['configRoot'], harness.config.path);
      });

      test('[${shellInfo.name}] locate finds main and subagent transcripts and '
          'refuses a non-UUID', () async {
        final harness = TestHarness.create(shellInfo, installClaude: false);
        addTearDown(harness.dispose);
        final local = _localShell(harness);
        final config = harness.config.path;
        final id = claudeUuid();
        final main = File('$config/projects/-recording-project/$id.jsonl');
        main.parent.createSync(recursive: true);
        final user = _userLine(_uuidFromInt(61), '', 'located prompt');
        user['parentUuid'] = null;
        main.writeAsStringSync('${jsonEncode(user)}\n');
        final subId = claudeUuid();
        final sub = File(
          '$config/projects/-recording-project/$id/subagents/agent-$subId.jsonl',
        );
        sub.parent.createSync(recursive: true);
        sub.writeAsStringSync('${jsonEncode(user)}\n');

        final mainResult = await local.run(claudeLocateScript, [
          config,
          id,
          'main',
        ]);
        expect(mainResult.exitCode, 0, reason: mainResult.stderrText);
        final mainJson = jsonDecode(mainResult.stdoutText) as Map;
        expect(mainJson['path'], 'projects/-recording-project/$id.jsonl');
        expect(mainJson['size'], main.lengthSync());

        final subResult = await local.run(claudeLocateScript, [
          config,
          subId,
          'subagent',
        ]);
        expect(subResult.exitCode, 0, reason: subResult.stderrText);
        final subJson = jsonDecode(subResult.stdoutText) as Map;
        expect(
          subJson['path'],
          'projects/-recording-project/$id/subagents/agent-$subId.jsonl',
        );
        expect(subJson['size'], sub.lengthSync());

        for (final bad in ['not-a-uuid', '$id\nx', '../$id']) {
          final refused = await local.run(claudeLocateScript, [
            config,
            bad,
            'main',
          ]);
          expect(refused.exitCode, 64, reason: bad);
        }

        final tracking = _TrackingShell(local);
        final transcripts = ClaudeTranscripts(
          shell: tracking,
          harness: _harness,
          configRoot: config,
          version: '2.1.350',
        );
        final page = await transcripts.newest(id);
        expect(page, isNotNull);
        expect(
          page!.items.whereType<UserInput>().single.text,
          'located prompt',
        );
        expect(tracking.scripts, isNot(contains(claudeSessionsScript)));
        expect(await transcripts.newest('not-a-uuid'), isNull);
      });

      test(
        '[${shellInfo.name}] sessions listing sends a small file head once',
        () async {
          final harness = TestHarness.create(shellInfo, installClaude: false);
          addTearDown(harness.dispose);
          final config = harness.config.path;
          const id = '00000000-0000-4000-8000-000000000015';
          final file = File('$config/projects/-recording-project/$id.jsonl');
          file.parent.createSync(recursive: true);
          final user = _userLine(_uuidFromInt(62), '', 'small prompt');
          user['parentUuid'] = null;
          file.writeAsStringSync('${jsonEncode(user)}\n');
          final size = file.lengthSync();
          expect(size, lessThanOrEqualTo(65536));
          final result = await _localShell(
            harness,
          ).run(claudeSessionsScript, [config]);
          expect(result.exitCode, 0, reason: result.stderrText);
          final raw = result.stdout;
          final newline = raw.indexOf(0x0a);
          expect(newline, greaterThan(0));
          final header =
              jsonDecode(utf8.decode(raw.sublist(0, newline))) as Map;
          expect(header['head'], size);
          expect(header['tail'], 0);
          expect(raw.length, newline + 1 + size);
          final lites = parseClaudeTranscriptsListing(raw);
          expect(lites.single.head, lites.single.tail);
          expect(lites.single.size, size);
        },
      );

      test('[${shellInfo.name}] sessions listing keeps framing when a file '
          'is deleted after stat', () async {
        final harness = TestHarness.create(shellInfo, installClaude: false);
        addTearDown(harness.dispose);
        final config = harness.config.path;
        const goodId = '00000000-0000-4000-8000-000000000016';
        const victimId = '00000000-0000-4000-8000-000000000017';
        final good = File('$config/projects/-recording-project/$goodId.jsonl');
        good.parent.createSync(recursive: true);
        final user = _userLine(_uuidFromInt(63), '', 'good prompt');
        user['parentUuid'] = null;
        good.writeAsStringSync('${jsonEncode(user)}\n');
        final victim = File(
          '$config/projects/-recording-project/$victimId.jsonl',
        );
        victim.writeAsStringSync('${jsonEncode(user)}\n');
        final temp = claudeTestTemp('cc-head-');
        addTearDown(() => temp.deleteSync(recursive: true));
        final realSort =
            (Process.runSync('/bin/sh', ['-c', 'command -v sort']).stdout
                    as String)
                .trim();
        final shim = File('${temp.path}/sort');
        shim.writeAsStringSync('''#!/bin/sh
rows="\$SHIM_DIR/rows.\$\$" || exit 1
cat > "\$rows"
rm -f "\$VICTIM"
"\$REAL_SORT" "\$@" < "\$rows"
status=\$?
rm -f "\$rows"
exit \$status
''');
        Process.runSync('chmod', ['755', shim.path]);
        final env = {
          ...harness.env,
          'PATH': '${temp.path}:${harness.env['PATH']}',
          'VICTIM': victim.path,
          'REAL_SORT': realSort,
          'SHIM_DIR': temp.path,
        };
        final local = LocalClaudeShell(sh: shellInfo.path, environment: env);
        final result = await local.run(claudeSessionsScript, [config]);
        expect(result.exitCode, 0, reason: result.stderrText);
        final lites = parseClaudeTranscriptsListing(result.stdout);
        expect(
          lites.singleWhere((lite) => lite.path.endsWith('$goodId.jsonl')).head,
          contains('good prompt'),
        );
        expect(
          lites
              .singleWhere((lite) => lite.path.endsWith('$victimId.jsonl'))
              .head,
          isEmpty,
        );
        final stateRoot = Directory(harness.stateRoot);
        if (stateRoot.existsSync()) {
          final staged = stateRoot
              .listSync()
              .where(
                (entity) => entity.path.split('/').last.startsWith('sessions.'),
              )
              .toList();
          expect(staged, isEmpty);
        }
      });

      test(
        '[${shellInfo.name}] locate finds a subagent by a validated agent token',
        () async {
          final harness = TestHarness.create(shellInfo, installClaude: false);
          addTearDown(harness.dispose);
          final config = harness.config.path;
          final mainId = claudeUuid();
          final agentId = 'ab4a047b39a28f2a6';
          final main = File(
            '$config/projects/-recording-project/$mainId.jsonl',
          );
          main.parent.createSync(recursive: true);
          final mainUser = _userLine(_uuidFromInt(71), '', 'main prompt');
          mainUser['parentUuid'] = null;
          main.writeAsStringSync('${jsonEncode(mainUser)}\n');
          final sub = File(
            '$config/projects/-recording-project/$mainId/subagents/'
            'agent-$agentId.jsonl',
          );
          sub.parent.createSync(recursive: true);
          final user = _userLine(_uuidFromInt(72), '', 'subagent prompt');
          user['parentUuid'] = null;
          sub.writeAsStringSync('${jsonEncode(user)}\n');

          final local = _localShell(harness);
          final located = await local.run(claudeLocateScript, [
            config,
            agentId,
            'subagent',
          ]);
          expect(located.exitCode, 0, reason: located.stderrText);
          expect(
            (jsonDecode(located.stdoutText) as Map)['path'],
            'projects/-recording-project/$mainId/subagents/agent-$agentId.jsonl',
          );
          for (final bad in [
            '../$agentId',
            '.',
            '..',
            '...',
            'bad/id',
            'bad id',
            'a' * 201,
          ]) {
            final refused = await local.run(claudeLocateScript, [
              config,
              bad,
              'subagent',
            ]);
            expect(refused.exitCode, 64, reason: bad);
          }
          final refusedMain = await local.run(claudeLocateScript, [
            config,
            agentId,
            'main',
          ]);
          expect(refusedMain.exitCode, 64);

          final tracking = _TrackingShell(local);
          final transcripts = ClaudeTranscripts(
            shell: tracking,
            harness: _harness,
            configRoot: config,
            version: '2.1.350',
          );
          final page = await transcripts.newest(agentId);
          expect(page, isNotNull);
          expect(
            page!.items.whereType<UserInput>().single.text,
            'subagent prompt',
          );
          expect(tracking.scripts, contains(claudeLocateScript));
          expect(tracking.scripts, isNot(contains(claudeSessionsScript)));
          expect(await transcripts.newest('bad/id'), isNull);
          expect(await transcripts.newest('.'), isNull);
        },
      );

      test('[${shellInfo.name}] sessions list only the requested main '
          'transcripts and need no writable state', () async {
        final harness = TestHarness.create(shellInfo, installClaude: false);
        addTearDown(harness.dispose);
        final config = harness.config.path;
        for (var i = 0; i < 70; i++) {
          final id = _uuidFromInt(100 + i);
          final file = File('$config/projects/-recording-project/$id.jsonl');
          file.parent.createSync(recursive: true);
          file.writeAsStringSync('main $i\n');
          file.setLastModifiedSync(DateTime.utc(2026, 1, 1, 0, 0, i));
          final sub = File(
            '${file.path.substring(0, file.path.length - 6)}'
            '/subagents/agent-$i.jsonl',
          );
          sub.parent.createSync(recursive: true);
          sub.writeAsStringSync('sub $i\n');
        }
        final base = Directory(harness.stateRoot)..createSync(recursive: true);
        Process.runSync('chmod', ['500', base.path]);
        addTearDown(() {
          try {
            Process.runSync('chmod', ['700', base.path]);
          } on Object {
            // Already restored by teardown.
          }
        });
        // Every path the script stats goes through this log: subagent files
        // must never even be looked at, not merely be left out of the output.
        final temp = claudeTestTemp('cc-list-');
        addTearDown(() => temp.deleteSync(recursive: true));
        final realStat =
            (Process.runSync('/bin/sh', ['-c', 'command -v stat']).stdout
                    as String)
                .trim();
        final statLog = File('${temp.path}/stats.log');
        final shim = File('${temp.path}/stat')
          ..writeAsStringSync('''#!/bin/sh
printf '%s\\n' "\$*" >> "\$STAT_LOG"
exec "\$REAL_STAT" "\$@"
''');
        Process.runSync('chmod', ['755', shim.path]);
        final findEnv = {
          ...harness.env,
          'PATH': '${temp.path}:${harness.env['PATH']}',
          'REAL_STAT': realStat,
          'STAT_LOG': statLog.path,
        };
        final local = LocalClaudeShell(
          sh: shellInfo.path,
          environment: findEnv,
        );
        final allFind = await local.run(claudeSessionsScript, [config]);
        expect(allFind.exitCode, 0, reason: allFind.stderrText);
        final findPaths = parseClaudeTranscriptsListing(
          allFind.stdout,
        ).map((lite) => lite.path).toList();
        expect(findPaths, hasLength(70));
        expect(findPaths.where((path) => path.contains('subagents')), isEmpty);
        expect(
          findPaths.every(
            (path) => RegExp(r'^projects/[^/]+/[^/]+\.jsonl$').hasMatch(path),
          ),
          isTrue,
        );

        final findDir = Directory('${temp.path}/find')
          ..createSync(recursive: true);
        final fakeFind = File('${findDir.path}/find')
          ..writeAsStringSync('#!/bin/sh\nexit 1\n');
        Process.runSync('chmod', ['755', fakeFind.path]);
        final fallback = LocalClaudeShell(
          sh: shellInfo.path,
          environment: {
            ...findEnv,
            'PATH': '${findDir.path}:${findEnv['PATH']}',
          },
        );
        final allFallback = await fallback.run(claudeSessionsScript, [config]);
        expect(allFallback.exitCode, 0, reason: allFallback.stderrText);
        final fallbackPaths = parseClaudeTranscriptsListing(
          allFallback.stdout,
        ).map((lite) => lite.path).toList();
        expect(fallbackPaths.toSet(), findPaths.toSet());
        final statted = statLog.readAsLinesSync();
        expect(statted, isNotEmpty);
        expect(statted.where((line) => line.contains('subagents')), isEmpty);

        DateTime? before;
        for (final expected in [
          [69, 68, 67],
          [66, 65, 64],
        ]) {
          final result = await local.run(claudeSessionsScript, [
            config,
            '3',
            if (before != null) '${before.millisecondsSinceEpoch ~/ 1000}',
          ]);
          expect(result.exitCode, 0, reason: result.stderrText);
          final listed = parseClaudeTranscriptsListing(result.stdout);
          expect(
            listed.map((lite) => lite.head),
            expected.map((i) => 'main $i\n'),
          );
          expect(
            listed.where((lite) => lite.path.contains('subagents')),
            isEmpty,
          );
          before = listed.last.modifiedAt;
          // The first transcript disappears between page requests without
          // shifting the mtime cursor past an unchanged conversation.
          final first = File('$config/${listed.first.path}');
          first.deleteSync();
        }
        expect(
          statLog.readAsLinesSync().where((line) => line.contains('subagents')),
          isEmpty,
        );
        expect(base.listSync(), isEmpty);
      });
    }
  });
}

final class _TrackingShell implements ClaudeShell {
  _TrackingShell(this.inner);

  final ClaudeShell inner;
  final List<int> readLengths = [];
  final List<String> scripts = [];

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) {
    scripts.add(script);
    if (script == claudeReadScript && args.length >= 4) {
      readLengths.add(int.parse(args[3]));
    }
    return inner.run(script, args, stdin: stdin, timeout: timeout);
  }

  @override
  Future<ClaudeProcess> start(String script, List<String> args) =>
      inner.start(script, args);
}
