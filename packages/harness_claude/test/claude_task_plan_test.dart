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
}
