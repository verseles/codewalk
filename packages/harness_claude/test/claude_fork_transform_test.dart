import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

void main() {
  final base = '${repoRoot().path}/test/contract/fixtures/claude';
  final harness = HarnessRef(const HostId('host'), sessionHarness);

  String fixture(String version, String kind, String scenario) {
    final root = Directory('$base/$version/transcripts-$kind/$scenario');
    final file = root
        .listSync(recursive: true)
        .whereType<File>()
        .singleWhere(
          (file) =>
              file.path.endsWith('.jsonl') &&
              (kind != 'linux' || !file.path.contains('/subagents/')),
        );
    return file.readAsStringSync();
  }

  String sidechainFixture(String version, String scenario) {
    final root = Directory('$base/$version/transcripts-linux/$scenario');
    return root
        .listSync(recursive: true)
        .whereType<File>()
        .singleWhere(
          (file) =>
              file.path.endsWith('.jsonl') && file.path.contains('/subagents/'),
        )
        .readAsStringSync();
  }

  group('title normalization', () {
    test('trims, replaces line breaks and control characters and caps', () {
      expect(claudeForkNormalizeTitle('   \n\t '), isNull);
      expect(claudeForkNormalizeTitle('\u0001\u0002'), isNull);
      expect(claudeForkNormalizeTitle('  Hello  '), 'Hello');
      expect(claudeForkNormalizeTitle('  a\nb\tc\u0001d  '), 'a b c d');
      expect(claudeForkNormalizeTitle('a\r\nb'), 'a  b');
      final long = 'x' * 205;
      expect(claudeForkNormalizeTitle(long), 'x' * 200);
      expect(claudeForkNormalizeTitle('😀' * 205)!.runes.length, 200);
    });
  });

  for (final version in ['2.1.322', '2.1.350']) {
    group(version, () {
      test('whole recorded transcript gets fresh ids and title', () {
        final source = utf8.encode(fixture(version, 'linux-work', 'usage'));
        final sourceEntries = _entries(source);
        final sourceId = _sessionId(sourceEntries);
        final now = DateTime.utc(2026, 12, 18, 12, 0, 0, 123, 456);
        final nowIso = now.toIso8601String();
        var counter = 0;
        String nextId() =>
            '00000000-0000-4000-8000-${(++counter).toString().padLeft(12, '0')}';
        final original = List<int>.from(source);
        final forked = claudeForkTranscript(
          source,
          sourceSessionId: sourceId,
          title: '  Forked\ttitle  ',
          now: now,
          newUuid: nextId,
        );
        expect(source, original);
        expect(forked.sessionId, matches(RegExp(r'^[0-9a-f-]{36}$')));
        final out = _entries(forked.bytes);
        final title = out.removeLast();
        expect(title['type'], 'custom-title');
        expect(title['sessionId'], forked.sessionId);
        expect(title['customTitle'], 'Forked title');
        expect(title['timestamp'], nowIso);
        expect(out, isNotEmpty);
        final allowed = {
          'user',
          'assistant',
          'attachment',
          'system',
          'progress',
        };
        final writable = [
          for (final entry in sourceEntries)
            if (!_truthy(entry['isSidechain']) &&
                allowed.contains(entry['type']) &&
                entry['uuid'] is String &&
                entry['type'] != 'progress')
              entry,
        ];
        expect(out, hasLength(writable.length));
        final writableByUuid = {
          for (final entry in writable) entry['uuid'] as String: entry,
        };
        final newUuids = <String>{};
        for (final entry in out) {
          expect(entry['type'], isNot('progress'));
          expect(entry['sessionId'], forked.sessionId);
          expect(entry['isSidechain'], isFalse);
          final from = entry['forkedFrom'] as Map<String, Object?>;
          expect(from['sessionId'], sourceId);
          final oldUuid = from['messageUuid'] as String;
          expect(writableByUuid.containsKey(oldUuid), isTrue);
          expect(entry['uuid'], isNot(oldUuid));
          expect(newUuids.add(entry['uuid'] as String), isTrue);
          for (final key in [
            'teamName',
            'agentName',
            'slug',
            'sourceToolAssistantUUID',
          ]) {
            expect(entry.containsKey(key), isFalse);
          }
        }
        for (final entry in out) {
          final parent = entry['parentUuid'];
          if (parent != null) expect(newUuids.contains(parent), isTrue);
        }
        expect(out.last['timestamp'], nowIso);
        for (var i = 0; i < out.length - 1; i++) {
          final from = out[i]['forkedFrom'] as Map<String, Object?>;
          final originalEntry = writableByUuid[from['messageUuid']]!;
          expect(out[i]['timestamp'], originalEntry['timestamp']);
        }
      });

      test('compacted transcript keeps metadata and remaps pointers', () {
        final source = utf8.encode(fixture(version, 'linux', 'compact'));
        final entries = _entries(source);
        final sourceId = _sessionId(entries);
        final boundary = entries.singleWhere(
          (entry) =>
              entry['type'] == 'system' &&
              entry['subtype'] == 'compact_boundary',
        );
        final now = DateTime.utc(2026, 12, 18);
        var counter = 0;
        final forked = claudeForkTranscript(
          source,
          sourceSessionId: sourceId,
          title: 'Compact copy',
          now: now,
          newUuid: () => _uuid(++counter),
        );
        final out = _entries(forked.bytes);
        final mapped = {
          for (final entry in out)
            if (entry['type'] != 'custom-title')
              (entry['forkedFrom'] as Map)['messageUuid']: entry,
        };
        final copied = mapped[boundary['uuid']] as Map<String, Object?>;
        expect(copied['subtype'], 'compact_boundary');
        expect(copied['compactMetadata'], boundary['compactMetadata']);
        expect(copied.containsKey('slug'), isFalse);
        if (boundary['logicalParentUuid'] is String) {
          expect(copied['logicalParentUuid'], isA<String>());
          expect(
            copied['logicalParentUuid'],
            isNot(boundary['logicalParentUuid']),
          );
        }
        // Synthetic compaction metadata lists remap unless cut at their anchor.
        final m1 = _uuid(900);
        final m2 = _uuid(901);
        final m3 = _uuid(902);
        final compactMeta = {
          'trigger': 'auto',
          'preservedMessages': {
            'anchorUuid': m2,
            'uuids': [m1, m2, m3],
            'count': 3,
          },
          'preservedSegment': {
            'anchorUuid': m1,
            'segment': [m2, m3],
          },
        };
        final compactSource = utf8.encode(
          [
            jsonEncode({
              'type': 'user',
              'uuid': m1,
              'sessionId': 'src',
              'timestamp': 't1',
              'message': {'role': 'user', 'content': 'hi'},
            }),
            jsonEncode({
              'type': 'assistant',
              'uuid': m2,
              'sessionId': 'src',
              'timestamp': 't2',
              'compactMetadata': compactMeta,
              'message': {
                'id': 'msg_1',
                'role': 'assistant',
                'content': [
                  {'type': 'text', 'text': 'ok'},
                ],
              },
            }),
            jsonEncode({
              'type': 'system',
              'subtype': 'compact_boundary',
              'uuid': m3,
              'sessionId': 'src',
              'timestamp': 't3',
              'logicalParentUuid': m1,
              'compactMetadata': {'trigger': 'manual', 'postTokens': 1},
            }),
          ].join('\n'),
        );
        var seq = 0;
        final wholeGenerated = <String>[];
        final whole = claudeForkTranscript(
          compactSource,
          sourceSessionId: 'src',
          title: 'Whole',
          now: now,
          newUuid: () {
            final id = _uuid(2000 + (++seq));
            wholeGenerated.add(id);
            return id;
          },
        );
        final wholeMapping = {
          m1: wholeGenerated[0],
          m2: wholeGenerated[1],
          m3: wholeGenerated[2],
        };
        final wholeOut = _entries(whole.bytes);
        final wholeMetaEntry = wholeOut.firstWhere(
          (entry) =>
              entry['type'] == 'assistant' &&
              entry['forkedFrom'] is Map &&
              (entry['forkedFrom'] as Map)['messageUuid'] == m2,
        );
        final wholeMeta = (wholeMetaEntry['compactMetadata'] as Map)
            .cast<String, Object?>();
        final wholePreserved = (wholeMeta['preservedMessages'] as Map)
            .cast<String, Object?>();
        final wholeSegment = (wholeMeta['preservedSegment'] as Map)
            .cast<String, Object?>();
        expect(wholePreserved['anchorUuid'], wholeMapping[m2]);
        expect(wholePreserved['uuids'], [
          wholeMapping[m1],
          wholeMapping[m2],
          wholeMapping[m3],
        ]);
        expect(wholePreserved['count'], 3);
        expect(wholeSegment['anchorUuid'], wholeMapping[m1]);
        expect(wholeSegment['segment'], [wholeMapping[m2], wholeMapping[m3]]);
        final wholeBoundary = wholeOut.firstWhere(
          (entry) => entry['subtype'] == 'compact_boundary',
        );
        expect(wholeBoundary['logicalParentUuid'], wholeMapping[m1]);
        // Cut at the anchor: that preserved list is left unchanged.
        var seqCut = 0;
        final cutGenerated = <String>[];
        final cut = claudeForkTranscript(
          compactSource,
          sourceSessionId: 'src',
          title: 'Cut',
          upToUuid: m2,
          now: now,
          newUuid: () {
            final id = _uuid(3000 + (++seqCut));
            cutGenerated.add(id);
            return id;
          },
        );
        final cutMapping = {m1: cutGenerated[0], m2: cutGenerated[1]};
        final cutOut = _entries(cut.bytes);
        final cutMetaEntry = cutOut.firstWhere(
          (entry) =>
              entry['type'] == 'assistant' &&
              entry['forkedFrom'] is Map &&
              (entry['forkedFrom'] as Map)['messageUuid'] == m2,
        );
        final cutMeta = (cutMetaEntry['compactMetadata'] as Map)
            .cast<String, Object?>();
        final cutPreserved = (cutMeta['preservedMessages'] as Map)
            .cast<String, Object?>();
        final cutSegment = (cutMeta['preservedSegment'] as Map)
            .cast<String, Object?>();
        expect(cutPreserved['anchorUuid'], m2);
        expect(cutPreserved['uuids'], [m1, m2, m3]);
        expect(cutSegment['anchorUuid'], cutMapping[m1]);
        expect(cutSegment['segment'], [cutMapping[m2], m3]);
      });

      test(
        'subagent sidechain entries are dropped and source fields removed',
        () {
          final main = utf8.encode(fixture(version, 'linux', 'task'));
          final side = utf8.encode(sidechainFixture(version, 'task'));
          final mainEntries = _entries(main);
          final sideEntries = parseClaudeTranscriptLines(side).entries;
          final sourceId = _sessionId(mainEntries);
          expect(
            sideEntries.every((entry) => entry.json['isSidechain'] == true),
            isTrue,
          );
          expect(
            () => claudeForkTranscript(
              side,
              sourceSessionId: sourceId,
              title: 'No main',
            ),
            throwsA(
              isA<ClaudeForkException>().having(
                (error) => error.code,
                'code',
                'empty',
              ),
            ),
          );
          final combined = utf8.encode(
            '${fixture(version, 'linux', 'task')}'
            '${sidechainFixture(version, 'task')}',
          );
          final combinedOut = _entries(
            claudeForkTranscript(
              combined,
              sourceSessionId: sourceId,
              title: 'Task copy',
            ).bytes,
          );
          final froms = {
            for (final entry in combinedOut)
              if (entry['type'] != 'custom-title')
                (entry['forkedFrom'] as Map)['messageUuid'],
          };
          expect(
            froms.any((uuid) => sideEntries.any((entry) => entry.uuid == uuid)),
            isFalse,
          );
          expect(
            combinedOut
                .where((entry) => entry['type'] != 'custom-title')
                .any((entry) => entry.containsKey('sourceToolAssistantUUID')),
            isFalse,
          );
          final mainForked = claudeForkTranscript(
            main,
            sourceSessionId: sourceId,
            title: 'Task main',
          );
          expect(
            _entries(mainForked.bytes)
                .where((entry) => entry['type'] != 'custom-title')
                .any((entry) => entry.containsKey('sourceToolAssistantUUID')),
            isFalse,
          );
        },
      );

      test('upTo maps canonical item ids and cuts inclusive', () {
        final source = utf8.encode(fixture(version, 'linux-work', 'usage'));
        final parsed = parseClaudeTranscriptLines(source);
        final chain = buildClaudeTranscriptChain(parsed.entries);
        final records = claudeTranscriptHistoryRecords(
          chain,
          harness: harness,
          version: version,
        );
        final assistantRecord = records.firstWhere(
          (record) => record.item is AssistantText,
        );
        final entry = chain.firstWhere(
          (entry) => entry.offset == assistantRecord.offset,
        );
        expect(
          claudeForkEntryUuid(
            source,
            itemId: assistantRecord.item.meta.id,
            harness: harness,
            version: version,
          ),
          entry.uuid,
        );
        expect(entry.uuid, isNot(assistantRecord.item.meta.id.value));
        expect(
          claudeForkEntryUuid(
            source,
            itemId: const ItemId('missing-item'),
            harness: harness,
            version: version,
          ),
          isNull,
        );
        final forked = claudeForkTranscript(
          source,
          sourceSessionId: _sessionId(_entries(source)),
          title: 'Partial',
          upToUuid: entry.uuid,
          now: DateTime.utc(2026, 12, 18),
          newUuid: () {
            return _uuid(_counter++);
          },
        );
        final out = _entries(forked.bytes);
        final sentinel = out.lastWhere((e) => e['type'] != 'custom-title');
        expect(
          (sentinel['forkedFrom'] as Map<String, Object?>)['messageUuid'],
          entry.uuid,
        );
        final allOld = _entries(source)
            .where(
              (e) =>
                  [
                    'user',
                    'assistant',
                    'attachment',
                    'system',
                    'progress',
                  ].contains(e['type']) &&
                  e['uuid'] is String &&
                  !_truthy(e['isSidechain']),
            )
            .map((e) => e['uuid'])
            .toList();
        final cutoff = allOld.indexOf(entry.uuid);
        final writableUntil = allOld
            .sublist(0, cutoff + 1)
            .where(
              (uuid) => _entries(
                source,
              ).any((e) => e['uuid'] == uuid && e['type'] != 'progress'),
            )
            .length;
        expect(out.length, writableUntil + 1);
      });

      test('cwd helper reads the first recorded working directory', () {
        final source = utf8.encode(fixture(version, 'linux-work', 'usage'));
        expect(claudeForkTranscriptCwd(source), startsWith('/'));
        expect(claudeForkTranscriptCwd(utf8.encode('')), isNull);
      });
    });
  }

  test('progress, junk and content replacements follow the SDK transform', () {
    const sourceId = 'src-session';
    const u1 = '11111111-1111-4111-8111-111111111111';
    const p1 = '22222222-2222-4222-8222-222222222222';
    const u2 = '33333333-3333-4333-8333-333333333333';
    const source =
        '''
{"type":"user","uuid":"$u1","sessionId":"$sourceId","timestamp":"t1","message":{"role":"user","content":"go"}}
{"type":"progress","uuid":"$p1","parentUuid":"$u1","sessionId":"$sourceId","timestamp":"t2"}
not json
{"type":"assistant","uuid":"$u2","parentUuid":"$p1","sessionId":"$sourceId","timestamp":"t3","slug":"old","teamName":"t","agentName":"a","sourceToolAssistantUUID":"x","message":{"id":"msg_1","role":"assistant","content":[{"type":"text","text":"done"}]}}
{"type":"content-replacement","sessionId":"other","replacements":["ignore"]}
{"type":"content-replacement","sessionId":"$sourceId","replacements":["r1",{"x":2}]}
{"type":"user","content":"no uuid"}
''';
    final now = DateTime.utc(2026, 1, 2, 3, 4, 5);
    var seq = 0;
    final forked = claudeForkTranscript(
      utf8.encode(source),
      sourceSessionId: sourceId,
      title: 'Copy',
      now: now,
      newUuid: () => _uuid(++seq),
    );
    final out = _entries(forked.bytes);
    expect(out.map((e) => e['type']), [
      'user',
      'assistant',
      'content-replacement',
      'custom-title',
    ]);
    final user = out[0];
    final assistant = out[1];
    expect(user['parentUuid'], isNull);
    expect(assistant['parentUuid'], user['uuid']);
    expect(assistant['timestamp'], now.toIso8601String());
    expect(assistant.containsKey('slug'), isFalse);
    expect(assistant.containsKey('teamName'), isFalse);
    expect(assistant.containsKey('agentName'), isFalse);
    expect(assistant.containsKey('sourceToolAssistantUUID'), isFalse);
    final replacement = out[2];
    expect(replacement['sessionId'], forked.sessionId);
    expect(replacement['replacements'], [
      'r1',
      {'x': 2},
    ]);
    expect(replacement['timestamp'], now.toIso8601String());
    expect(replacement['uuid'], isNot(anyOf(u1, p1, u2)));
    expect(out[3]['customTitle'], 'Copy');

    expect(
      () => claudeForkTranscript(
        utf8.encode('{"type":"progress","uuid":"$p1"}'),
        sourceSessionId: sourceId,
        title: 'X',
      ),
      throwsA(
        isA<ClaudeForkException>().having((e) => e.code, 'code', 'empty'),
      ),
    );
    expect(
      () => claudeForkTranscript(
        utf8.encode(source),
        sourceSessionId: sourceId,
        title: 'X',
        upToUuid: 'missing',
      ),
      throwsA(
        isA<ClaudeForkException>().having((e) => e.code, 'code', 'notFound'),
      ),
    );
    expect(
      () => claudeForkTranscript(
        utf8.encode(source),
        sourceSessionId: sourceId,
        title: '   ',
      ),
      throwsA(
        isA<ClaudeForkException>().having(
          (e) => e.code,
          'code',
          'invalidTitle',
        ),
      ),
    );
  });

  test('cuts keep tool_use and tool_result pairs whole', () {
    const sessionId = '11111111-1111-4111-8111-111111111111';
    const u0 = '22222222-2222-4222-8222-222222222222';
    const a1 = '33333333-3333-4333-8333-333333333333';
    const r1 = '44444444-4444-4444-8444-444444444444';
    const u2 = '55555555-5555-4555-8555-555555555555';
    Map<String, Object?> user(String uuid, String? parent, Object content) => {
      'type': 'user',
      'uuid': uuid,
      'parentUuid': parent,
      'sessionId': sessionId,
      'cwd': '/project',
      'timestamp': '2026-01-01T00:00:00.000Z',
      'message': {'role': 'user', 'content': content},
    };
    Map<String, Object?> assistant(String uuid, String parent) => {
      'type': 'assistant',
      'uuid': uuid,
      'parentUuid': parent,
      'sessionId': sessionId,
      'cwd': '/project',
      'timestamp': '2026-01-01T00:00:01.000Z',
      'message': {
        'id': 'msg_$uuid',
        'type': 'message',
        'role': 'assistant',
        'model': 'claude-sonnet-5-5',
        'content': [
          {
            'type': 'tool_use',
            'id': 'toolu_1',
            'name': 'Read',
            'input': {'file_path': '/project/a'},
          },
        ],
        'usage': <String, Object?>{},
      },
    };
    final source = utf8.encode(
      '${[
        user(u0, null, 'FIRST'),
        assistant(a1, u0),
        user(r1, a1, [
          {'type': 'tool_result', 'tool_use_id': 'toolu_1', 'content': 'file body'},
        ]),
        user(u2, r1, 'SECOND'),
      ].map(jsonEncode).join('\n')}\n',
    );
    final forked = claudeForkTranscript(
      source,
      sourceSessionId: sessionId,
      title: 'Pair',
      upToUuid: a1,
      now: DateTime.utc(2026, 1, 2),
    );
    final out = _entries(forked.bytes);
    expect(
      out.any(
        (entry) =>
            entry['uuid'] == r1 ||
            (entry['type'] == 'user' && jsonEncode(entry).contains('toolu_1')),
      ),
      isTrue,
    );
    expect(jsonEncode(out), contains('toolu_1'));
    expect(jsonEncode(out), isNot(contains('SECOND')));

    final missingResult = utf8.encode(
      '${[user(u0, null, 'FIRST'), assistant(a1, u0), user(r1, a1, 'SECOND')].map(jsonEncode).join('\n')}\n',
    );
    final safe = claudeForkTranscript(
      missingResult,
      sourceSessionId: sessionId,
      title: 'No dangling call',
      upToUuid: a1,
      now: DateTime.utc(2026, 1, 2),
    );
    final safeOut = _entries(safe.bytes);
    expect(jsonEncode(safeOut), isNot(contains('toolu_1')));
    expect(jsonEncode(safeOut), contains('FIRST'));
    expect(jsonEncode(safeOut), isNot(contains('SECOND')));
  });

  test('cuts keep a tool result across progress entries', () {
    const sessionId = '11111111-1111-4111-8111-111111111111';
    const u0 = '22222222-2222-4222-8222-222222222222';
    const a1 = '33333333-3333-4333-8333-333333333333';
    const p1 = '44444444-4444-4444-8444-444444444444';
    const r1 = '55555555-5555-4555-8555-555555555555';
    const u2 = '66666666-6666-4666-8666-666666666666';
    Map<String, Object?> user(String uuid, String? parent, Object content) => {
      'type': 'user',
      'uuid': uuid,
      'parentUuid': parent,
      'sessionId': sessionId,
      'cwd': '/project',
      'timestamp': '2026-01-01T00:00:00.000Z',
      'message': {'role': 'user', 'content': content},
    };
    final source = utf8.encode(
      '${[
        user(u0, null, 'FIRST'),
        {
          'type': 'assistant',
          'uuid': a1,
          'parentUuid': u0,
          'sessionId': sessionId,
          'cwd': '/project',
          'timestamp': '2026-01-01T00:00:01.000Z',
          'message': {
            'id': 'msg_a1',
            'type': 'message',
            'role': 'assistant',
            'model': 'claude-sonnet-5-5',
            'content': [
              {
                'type': 'tool_use',
                'id': 'toolu_progress',
                'name': 'Read',
                'input': {'file_path': '/project/a'},
              },
            ],
            'usage': <String, Object?>{},
          },
        },
        {
          'type': 'progress',
          'uuid': p1,
          'parentUuid': a1,
          'sessionId': sessionId,
          'cwd': '/project',
          'timestamp': '2026-01-01T00:00:02.000Z',
          'data': {'type': 'agent_progress'},
        },
        user(r1, p1, [
          {'type': 'tool_result', 'tool_use_id': 'toolu_progress', 'content': 'file body'},
        ]),
        user(u2, r1, 'SECOND'),
      ].map(jsonEncode).join('\n')}\n',
    );
    final forked = claudeForkTranscript(
      source,
      sourceSessionId: sessionId,
      title: 'Progress pair',
      upToUuid: a1,
      now: DateTime.utc(2026, 1, 2),
    );
    final out = _entries(forked.bytes);
    expect(jsonEncode(out), contains('toolu_progress'));
    expect(jsonEncode(out), isNot(contains('SECOND')));
    expect(out.where((entry) => entry['type'] == 'progress'), isEmpty);
    final assistant = out.singleWhere(
      (entry) =>
          entry['type'] == 'assistant' &&
          (entry['forkedFrom'] as Map?)?['messageUuid'] == a1,
    );
    final result = out.singleWhere(
      (entry) =>
          entry['type'] == 'user' &&
          jsonEncode(entry).contains('toolu_progress'),
    );
    expect(result['parentUuid'], assistant['uuid']);
  });

  test('empty input is rejected', () {
    expect(
      () => claudeForkTranscript(
        utf8.encode(''),
        sourceSessionId: 'src',
        title: 'Copy',
      ),
      throwsA(
        isA<ClaudeForkException>().having((e) => e.code, 'code', 'empty'),
      ),
    );
  });
}

int _counter = 400;

String _uuid(int value) =>
    '00000000-0000-4000-8000-${value.toRadixString(16).padLeft(12, '0')}';

List<Map<String, Object?>> _entries(List<int> bytes) => [
  for (final line in utf8.decode(bytes).split('\n'))
    if (line.trim().isNotEmpty)
      Map<String, Object?>.from(jsonDecode(line) as Map),
];

String _sessionId(List<Map<String, Object?>> entries) {
  for (final entry in entries) {
    final id = entry['sessionId'];
    if (id is String && id.isNotEmpty) return id;
  }
  throw StateError('no session id');
}

bool _truthy(Object? value) => switch (value) {
  true => true,
  final num number => number != 0,
  final String text => text.isNotEmpty,
  _ => false,
};
