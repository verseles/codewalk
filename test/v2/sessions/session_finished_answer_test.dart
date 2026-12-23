import 'package:codewalk/features/sessions/session_finished_answer.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_fakes.dart';

const _ref = SessionRef(HostId('h'), HarnessInstanceId('h'), 'ses_1');

UserInput _prompt(String id, {bool waits = false}) => UserInput(
  meta: liveMeta(_ref, id),
  text: id,
  confirmed: !waits,
  delivery: OpenValue.known(
    waits ? DeliveryState.queued : DeliveryState.delivered,
  ),
);

AssistantText _text(String id, {bool complete = true, bool cut = false}) =>
    AssistantText(
      meta: liveMeta(_ref, id),
      text: 'says $id',
      complete: complete,
      prefixMissing: cut,
    );

ToolCall _tool(String id, [ToolKind kind = ToolKind.read]) => ToolCall(
  meta: liveMeta(_ref, id),
  kind: OpenValue.known(kind),
  rawName: kind.name,
);

TurnOutcome _end(String id, [OutcomeKind kind = OutcomeKind.succeeded]) =>
    TurnOutcome(meta: liveMeta(_ref, id), kind: OpenValue.known(kind));

// #667: which text is a turn's final answer, for a reading nobody asks for.
void main() {
  String? read(
    List<TimelineItem> items, {
    ExecutionKind kind = ExecutionKind.idle,
    ExecutionOutcomeKind? outcome,
    List<PendingInput> pending = const [],
    Set<String> queued = const {},
  }) => finishedAnswer(
    liveState(
      _ref,
      items: items,
      pending: pending,
      execution: ExecutionState(
        kind: OpenValue.known(kind),
        lastOutcome: outcome == null
            ? null
            : ExecutionOutcome(OpenValue.known(outcome)),
      ),
    ),
    queued: {
      for (final item in items)
        if (queued.contains(item.id.value) ||
            item is UserInput && queued.contains(item.text))
          item.id,
    },
  )?.text;

  test('the last text of a session at rest', () {
    expect(read([_prompt('u'), _text('a')]), 'says a');
    expect(read([_prompt('u'), _text('a')], kind: ExecutionKind.running), null);
    expect(read([]), null);
  });

  test('only what follows the last tool, joined, plans aside', () {
    expect(
      read([
        _prompt('u'),
        _text('looking'),
        _tool('t'),
        _text('a'),
        _tool('p', ToolKind.plan),
        _text('b'),
      ]),
      'says a\n\nsays b',
    );
    expect(read([_prompt('u'), _text('a'), _tool('t')]), null);
  });

  test('a turn outcome ends it while the next turn already runs', () {
    final turn = [_prompt('u'), _text('a'), _end('e'), _prompt('next')];
    expect(read(turn, kind: ExecutionKind.running, queued: {'next'}), 'says a');
    // A prompt sent after the answer took its place.
    expect(read(turn, kind: ExecutionKind.running), null);
    // What the next turn says so far is not an answer, and hides none.
    expect(
      read(
        [...turn, _text('so far')],
        kind: ExecutionKind.running,
        queued: {'next'},
      ),
      'says a',
    );
  });

  test('a queued prompt delivered ends it where no outcome is told', () {
    expect(
      read(
        [_prompt('u'), _text('a'), _prompt('next')],
        kind: ExecutionKind.running,
        queued: {'next'},
      ),
      'says a',
    );
  });

  test('a prompt still waiting hides nothing', () {
    expect(
      read([_prompt('u'), _text('a'), _end('e'), _prompt('w', waits: true)]),
      'says a',
    );
  });

  test('a turn that failed or was stopped has no answer', () {
    for (final kind in [OutcomeKind.failed, OutcomeKind.interrupted]) {
      expect(read([_prompt('u'), _text('a'), _end('e', kind)]), null);
    }
    for (final kind in [
      ExecutionOutcomeKind.failed,
      ExecutionOutcomeKind.interrupted,
    ]) {
      expect(read([_prompt('u'), _text('a')], outcome: kind), null);
    }
  });

  test('a text that is not whole is not read', () {
    expect(read([_prompt('u'), _text('a', complete: false)]), null);
    expect(read([_prompt('u'), _text('a', cut: true)]), null);
  });
}
