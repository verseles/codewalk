import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:harness_claude/src/claude_task_plan.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

const _sessionId = '4f24b48e-90cc-4952-9a45-288bbc85e01a';
final _ref = SessionRef(
  const HostId('host'),
  const HarnessInstanceId('claude'),
  _sessionId,
);
final _owner = SessionOwner(_ref);

ToolCall _tool(String name, Map<String, Object?> input, {required int seq}) =>
    ToolCall(
      meta: ItemMeta(
        id: ItemId('tool:$seq'),
        generation: 'g',
        status: const OpenValue.known(ItemStatus.streaming),
        source: SourceProvenance(
          harness: sessionHarnessRef,
          version: '2.1.350',
          nativeType: 'assistant',
        ),
        anchor: MessageAnchor(
          message: MessageRef('msg_$seq'),
          orderKey: '$seq'.padLeft(16, '0'),
        ),
      ),
      kind: const OpenValue.known(ToolKind.plan),
      rawName: name,
      input: CanonicalValue(input),
    );

void main() {
  test('history projection rebuilds the task plan from tool results', () {
    final file = File(
      '${repoRoot().path}/test/contract/fixtures/claude/2.1.350/'
      'transcripts-linux-work/todo-tools/projects/-recording-project/'
      '$_sessionId.jsonl',
    );
    final bytes = file.readAsBytesSync();
    final parsed = parseClaudeTranscriptLines(bytes);
    final chain = buildClaudeTranscriptChain(parsed.entries);
    PlanSnapshot? plan;
    final records = claudeTranscriptHistoryRecords(
      chain,
      harness: sessionHarnessRef,
      version: '2.1.350',
      planOwner: _owner,
      onPlan: (snapshot) => plan = snapshot,
    );
    expect(records, isNotEmpty);
    expect(plan, isNotNull);
    final entry = plan!.entries.single;
    expect(entry.id, '1');
    expect(entry.title, 'Record a task');
    expect(entry.status.known, PlanStatus.completed);
    expect(plan!.owner, _owner);
  });

  test('an unseen TaskUpdate keeps its id and status', () {
    final plan = ClaudeTaskPlan();
    final observed = plan.observe(
      _tool('TaskUpdate', {
        'taskId': '9',
        'subject': 'Late task',
        'status': 'in_progress',
      }, seq: 1),
      {
        'success': true,
        'taskId': '9',
        'updatedFields': ['subject', 'status'],
        'statusChange': {'from': 'pending', 'to': 'in_progress'},
      },
      _owner,
    );
    expect(observed, isNotNull);
    final entry = observed!.entries.single;
    expect(entry.id, '9');
    expect(entry.title, 'Late task');
    expect(entry.status.known, PlanStatus.inProgress);
  });

  test('a restored two-task plan survives an update to one task', () {
    final snapshot = PlanSnapshot(
      owner: _owner,
      entries: [
        PlanEntry(
          id: '1',
          title: 'First',
          status: const OpenValue.known(PlanStatus.pending),
        ),
        PlanEntry(
          id: '2',
          title: 'Second',
          status: const OpenValue.known(PlanStatus.inProgress),
        ),
      ],
    );
    final plan = ClaudeTaskPlan(snapshot);
    final observed = plan.observe(
      _tool('TaskUpdate', {'taskId': '1', 'status': 'completed'}, seq: 1),
      {
        'success': true,
        'taskId': '1',
        'updatedFields': ['status'],
        'statusChange': {'from': 'pending', 'to': 'completed'},
      },
      _owner,
    )!;
    expect(observed.entries.map((entry) => entry.id), ['1', '2']);
    expect(observed.entries.first.title, 'First');
    expect(observed.entries.first.status.known, PlanStatus.completed);
    expect(observed.entries.last.title, 'Second');
    expect(observed.entries.last.status.known, PlanStatus.inProgress);
  });

  test('events seed the task plan and emit both tasks on a live update', () {
    final snapshot = PlanSnapshot(
      owner: _owner,
      entries: [
        PlanEntry(
          id: '1',
          title: 'First',
          status: const OpenValue.known(PlanStatus.pending),
        ),
        PlanEntry(
          id: '2',
          title: 'Second',
          status: const OpenValue.known(PlanStatus.inProgress),
        ),
      ],
    );
    final events = ClaudeEvents(session: _ref, plan: snapshot);
    var seq = BigInt.zero;
    List<SessionEvent> project(Map<String, Object?> frame) => events.project(
      ClaudeFrame.parse(jsonEncode(frame)),
      next: () =>
          StreamPosition(id: 'id', epoch: 'epoch', seq: seq += BigInt.one),
      receivedAt: DateTime.utc(2026),
    );
    project({
      'type': 'assistant',
      'uuid': 'task-a',
      'sessionId': _sessionId,
      'message': {
        'id': 'msg_task',
        'role': 'assistant',
        'content': [
          {
            'type': 'tool_use',
            'id': 'toolu_task',
            'name': 'TaskUpdate',
            'input': {'taskId': '1', 'status': 'completed'},
          },
        ],
      },
    });
    final changed = project({
      'type': 'user',
      'uuid': 'task-u',
      'parentUuid': 'task-a',
      'sessionId': _sessionId,
      'message': {
        'role': 'user',
        'content': [
          {'type': 'tool_result', 'tool_use_id': 'toolu_task', 'content': 'ok'},
        ],
      },
      'tool_use_result': {
        'success': true,
        'taskId': '1',
        'updatedFields': ['status'],
        'statusChange': {'from': 'pending', 'to': 'completed'},
      },
    }).whereType<PlanChanged>().toList();
    expect(changed, hasLength(1));
    final plan = changed.single.plan;
    expect(plan.entries.map((entry) => entry.id), ['1', '2']);
    expect(plan.entries.first.title, 'First');
    expect(plan.entries.first.status.known, PlanStatus.completed);
    expect(plan.entries.last.title, 'Second');
    expect(plan.entries.last.status.known, PlanStatus.inProgress);
  });

  test('deleted removes the task and unknown status keeps the old one', () {
    final plan = ClaudeTaskPlan();
    final created = plan.observe(
      _tool('TaskCreate', {'subject': 'Record'}, seq: 1),
      {
        'task': {'id': '1', 'subject': 'Record'},
      },
      _owner,
    )!;
    expect(created.entries.single.status.known, PlanStatus.pending);

    final unknown = plan.observe(
      _tool('TaskUpdate', {'taskId': '1', 'status': 'mystery'}, seq: 2),
      {
        'success': true,
        'taskId': '1',
        'updatedFields': ['status'],
        'statusChange': {'from': 'pending', 'to': 'mystery'},
      },
      _owner,
    )!;
    expect(unknown.entries.single.status.known, PlanStatus.pending);

    final deleted = plan.observe(
      _tool('TaskUpdate', {'taskId': '1', 'status': 'deleted'}, seq: 3),
      {
        'success': true,
        'taskId': '1',
        'updatedFields': ['status'],
        'statusChange': {'from': 'pending', 'to': 'deleted'},
      },
      _owner,
    );
    expect(deleted, isNotNull);
    expect(deleted!.entries, isEmpty);
    expect(planHasOpenTasks(deleted.entries), isFalse);
  });

  test('live events read task payloads in batched tool results', () {
    final events = ClaudeEvents(session: _ref);
    var seq = BigInt.zero;
    List<SessionEvent> project(Map<String, Object?> frame) => events.project(
      ClaudeFrame.parse(jsonEncode(frame)),
      next: () =>
          StreamPosition(id: 'id', epoch: 'epoch', seq: seq += BigInt.one),
      receivedAt: DateTime.utc(2026),
    );
    project({
      'type': 'assistant',
      'uuid': 'batch-a1',
      'sessionId': _sessionId,
      'message': {
        'id': 'msg_batch_1',
        'role': 'assistant',
        'content': [
          {
            'type': 'tool_use',
            'id': 'toolu_batch_create',
            'name': 'TaskCreate',
            'input': {'subject': 'Batched task'},
          },
          {
            'type': 'tool_use',
            'id': 'toolu_batch_bash',
            'name': 'Bash',
            'input': {'command': 'true'},
          },
        ],
      },
    });
    final created = project({
      'type': 'user',
      'uuid': 'batch-u1',
      'parentUuid': 'batch-a1',
      'sessionId': _sessionId,
      'message': {
        'role': 'user',
        'content': [
          {
            'type': 'tool_result',
            'tool_use_id': 'toolu_batch_create',
            'content': 'Task #1 created successfully: Batched task',
          },
          {
            'type': 'tool_result',
            'tool_use_id': 'toolu_batch_bash',
            'content': 'ok',
          },
        ],
      },
    }).whereType<PlanChanged>().toList();
    expect(created, hasLength(1));
    expect(created.single.plan.entries.single.title, 'Batched task');
    expect(created.single.plan.entries.single.status.known, PlanStatus.pending);

    project({
      'type': 'assistant',
      'uuid': 'batch-a2',
      'parentUuid': 'batch-u1',
      'sessionId': _sessionId,
      'message': {
        'id': 'msg_batch_2',
        'role': 'assistant',
        'content': [
          {
            'type': 'tool_use',
            'id': 'toolu_batch_update',
            'name': 'TaskUpdate',
            'input': {'taskId': '1', 'status': 'completed'},
          },
          {
            'type': 'tool_use',
            'id': 'toolu_batch_bash2',
            'name': 'Bash',
            'input': {'command': 'true'},
          },
        ],
      },
    });
    final updated = project({
      'type': 'user',
      'uuid': 'batch-u2',
      'parentUuid': 'batch-a2',
      'sessionId': _sessionId,
      'message': {
        'role': 'user',
        'content': [
          {
            'type': 'tool_result',
            'tool_use_id': 'toolu_batch_update',
            'content': 'Updated task #1 status',
          },
          {
            'type': 'tool_result',
            'tool_use_id': 'toolu_batch_bash2',
            'content': 'ok',
          },
        ],
      },
    }).whereType<PlanChanged>().toList();
    expect(updated, hasLength(1));
    final entry = updated.single.plan.entries.single;
    expect(entry.title, 'Batched task');
    expect(entry.status.known, PlanStatus.completed);
  });

  test('history projection reads task payloads in batched tool results', () {
    Map<String, Object?> user(String uuid, String? parent, Object content) => {
      'type': 'user',
      'uuid': uuid,
      'parentUuid': parent,
      'sessionId': _sessionId,
      'timestamp': '2026-12-18T00:00:00.000Z',
      'message': {'role': 'user', 'content': content},
    };
    Map<String, Object?> assistant(
      String uuid,
      String? parent,
      String messageId,
      List<Object?> content,
    ) => {
      'type': 'assistant',
      'uuid': uuid,
      'parentUuid': parent,
      'sessionId': _sessionId,
      'timestamp': '2026-12-18T00:00:01.000Z',
      'message': {
        'id': messageId,
        'type': 'message',
        'role': 'assistant',
        'model': 'claude-sonnet-5-5',
        'content': content,
        'usage': <String, Object?>{},
      },
    };
    final entries = [
      user('u1', null, 'start'),
      assistant('a1', 'u1', 'msg_1', [
        {
          'type': 'tool_use',
          'id': 'toolu_tc',
          'name': 'TaskCreate',
          'input': {'subject': 'Batched history task'},
        },
        {
          'type': 'tool_use',
          'id': 'toolu_b1',
          'name': 'Bash',
          'input': {'command': 'true'},
        },
      ]),
      user('u2', 'a1', [
        {
          'type': 'tool_result',
          'tool_use_id': 'toolu_tc',
          'content': 'Task #1 created successfully: Batched history task',
        },
        {'type': 'tool_result', 'tool_use_id': 'toolu_b1', 'content': 'ok'},
      ]),
      assistant('a2', 'u2', 'msg_2', [
        {
          'type': 'tool_use',
          'id': 'toolu_tu',
          'name': 'TaskUpdate',
          'input': {'taskId': '1', 'status': 'completed'},
        },
        {
          'type': 'tool_use',
          'id': 'toolu_b2',
          'name': 'Bash',
          'input': {'command': 'true'},
        },
      ]),
      user('u3', 'a2', [
        {
          'type': 'tool_result',
          'tool_use_id': 'toolu_tu',
          'content': 'Updated task #1 status',
        },
        {'type': 'tool_result', 'tool_use_id': 'toolu_b2', 'content': 'ok'},
      ]),
    ];
    final bytes = utf8.encode('${entries.map(jsonEncode).join('\n')}\n');
    final parsed = parseClaudeTranscriptLines(bytes);
    final chain = buildClaudeTranscriptChain(parsed.entries);
    PlanSnapshot? plan;
    claudeTranscriptHistoryRecords(
      chain,
      harness: sessionHarnessRef,
      version: '2.1.350',
      planOwner: _owner,
      onPlan: (snapshot) => plan = snapshot,
    );
    expect(plan, isNotNull);
    final entry = plan!.entries.single;
    expect(entry.id, '1');
    expect(entry.title, 'Batched history task');
    expect(entry.status.known, PlanStatus.completed);
  });
}
