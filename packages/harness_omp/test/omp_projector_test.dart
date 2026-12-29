import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_omp/harness_omp.dart';
import 'package:test/test.dart';

import 'support/fixtures.dart';

const _session = SessionRef(HostId('h'), HarnessInstanceId('i'), 's');

/// A projector and the items its events leave, as the app keeps them.
final class _Live {
  final projector = OmpProjector(session: _session, runId: 'r');
  final items = <String, TimelineItem>{};
  final states = <ExecutionKind>[];
  final events = <SessionEvent>[];
  var _seq = 0;

  void add(Object? frame, {bool sent = false}) {
    if (frame is! Map<String, Object?>) return;
    for (final event in projector.project(
      frame,
      sent: sent,
      receivedAt: DateTime.utc(2027),
      next: () => StreamPosition(id: 'j', epoch: 'r', seq: BigInt.from(++_seq)),
    )) {
      events.add(event);
      switch (event) {
        case ItemUpserted(:final item):
          items[item.id.value] = item;
        case ItemDelta(:final itemId, :final text):
          final old = items[itemId.value]!;
          items[itemId.value] = switch (old) {
            AssistantText(:final text) && final item => AssistantText(
              meta: item.meta,
              text: text + (event.text),
              complete: false,
            ),
            Reasoning(:final text) && final item => Reasoning(
              meta: item.meta,
              text: text + (event.text),
              complete: false,
            ),
            _ => fail('$text cannot follow ${old.runtimeType}'),
          };
        case ExecutionChanged(:final state):
          states.add(state.kind.known!);
        default:
      }
    }
  }

  /// Plays the recording of one connection. A prompt goes under the name
  /// CodeWalk would give it.
  static _Live play(String name, {String? connection, int? until}) {
    final live = _Live();
    final prompts = <Object?>{};
    var line = 0;
    for (final r in recording(name)) {
      if (until != null && ++line > until) break;
      if (r.connection != (connection ?? r.connection)) continue;
      final frame = r.message;
      if (frame is! Map<String, Object?> || r.direction == 'note') continue;
      final sent = r.direction == 'out';
      if (sent && frame['type'] == 'prompt') prompts.add(frame['id']);
      live.add(
        prompts.contains(frame['id'])
            ? {...frame, 'id': 'cw.p.${frame['id']}'}
            : frame,
        sent: sent,
      );
    }
    return live;
  }
}

/// What a person sees of an item.
String _shown(TimelineItem item) => switch (item) {
  UserInput(:final text) => 'user: $text',
  AssistantText(:final text) => 'text: $text',
  Reasoning(:final text) => 'thinking: $text',
  ToolCall(:final rawName, :final output, :final runFacts) =>
    'tool: $rawName ${item.status.known!.name} ${output?.value} '
        '${runFacts?.exitCode}',
  Notice(:final kind, :final text) => '${kind.known!.name}: $text',
  TurnOutcome(:final kind) => 'end: ${kind.known!.name}',
  _ => fail('Unexpected ${item.runtimeType}'),
};

List<Object?>? _entries(String name) => recording(name)
    .map((r) => r.message)
    .whereType<Map<String, Object?>>()
    .where((m) => m['command'] == 'get_entries' && m['success'] == true)
    .map((m) => (m['data']! as Map)['entries'] as List<Object?>)
    .lastOrNull;

void main() {
  for (final name in ['turn_reasoning', 'cancel']) {
    test('the frames of $name and its saved entries give the same items', () {
      final live = _Live.play(name);
      final saved = OmpProjector(
        session: _session,
        runId: 'x',
      ).seed(OmpSessionFile.parse(_entries(name)!.map(jsonEncode).join('\n')));
      expect(saved, isNotEmpty);
      expect(
        {for (final item in saved) item.id.value: _shown(item)},
        {for (final e in live.items.entries) e.key: _shown(e.value)},
      );
      expect(live.projector.settled, isTrue);
      expect(live.states.last, ExecutionKind.idle);
    });
  }

  test('text grows by its pieces alone and ends as the message says', () {
    final live = _Live.play('turn_reasoning');
    expect(live.events.whereType<ItemDelta>(), isNotEmpty);
    expect(live.items.values.map(_shown), [
      'user: script:think',
      'thinking: Two plus two is four. ',
      'text: The answer is 4.',
      'end: succeeded',
    ]);
    final user = live.items.values.first as UserInput;
    expect(user.commandId, const CommandId('a3'));
    expect(live.projector.fates.values, [OmpPromptFate.delivered]);
    final usage = live.projector.usage(DateTime.utc(2027))!;
    expect(usage.tokens!.output, 30);
    expect(usage.tokens!.reasoning, 10);
    expect(usage.context!.used, 1200);
    expect(usage.cost!.amount, 0.001);
  });

  test('tools end once, with their exit code', () {
    expect(_Live.play('tool_ok').items.values.map(_shown), [
      'user: script:bash',
      'text: Running it.',
      'tool: bash completed recorded\nsecond\n 0',
      'text: Done.',
      'end: succeeded',
      'user: script:write',
      'tool: write completed Successfully wrote 9 bytes to note.txt null',
      'text: Written.',
      'end: succeeded',
    ]);
    final failed = _Live.play(
      'tool_fail',
    ).items.values.whereType<ToolCall>().toList();
    expect(failed.map((t) => t.status.known), [
      ItemStatus.failed,
      ItemStatus.failed,
    ]);
    expect(failed.first.runFacts!.exitCode, 3);
  });

  test('a steer is delivered, and a stop gives the next one back', () {
    final live = _Live.play('steer_prompt');
    expect(live.projector.fates, {
      const CommandId('a3'): OmpPromptFate.delivered,
      const CommandId('a4'): OmpPromptFate.delivered,
      const CommandId('a5'): OmpPromptFate.delivered,
      const CommandId('a6'): OmpPromptFate.returned,
      const CommandId('a8'): OmpPromptFate.delivered,
      const CommandId('a9'): OmpPromptFate.delivered,
    });
    final shown = live.items.values.map(_shown).toList();
    expect(shown, isNot(contains('user: script:hello taken back')));
    final command = shown.indexOf('user: /session info');
    expect(shown[command + 1], startsWith('system: Session: '));
    final job = live.items.values.whereType<Notice>().firstWhere(
      (n) => n.kind.known == NoticeKind.workCompletion,
    );
    expect(job.shellReport!.command, 'sleep 6; echo slept');
    expect(job.shellReport!.outcome, OutcomeKind.succeeded);
    expect(job.text, isNot(contains('system-notice')));
    expect(live.projector.settled, isTrue);
  });

  test('the turn goes on while a background job runs', () {
    final live = _Live();
    live.add({'id': 'a', 'type': 'prompt', 'message': 'x'}, sent: true);
    live.add({'type': 'agent_start'});
    live.add({
      'type': 'prompt_result',
      'id': 'a',
      'status': 'completed',
      'agentInvoked': true,
      'sessionSettled': false,
    });
    expect(live.projector.settled, isFalse);
    // The next prompt is not ended by what settles the work before it.
    live.add({'id': 'b', 'type': 'prompt', 'message': 'y'}, sent: true);
    live.add({'type': 'session_settled'});
    expect(live.projector.settled, isFalse);
    live.add({
      'type': 'prompt_result',
      'id': 'b',
      'status': 'completed',
      'agentInvoked': true,
      'sessionSettled': true,
    });
    expect(live.projector.settled, isTrue);
  });

  test('the first refusal of a prompt wins', () {
    final live = _Live.play('queue');
    expect(
      live.projector.fates.values.where((f) => f == OmpPromptFate.refused),
      hasLength(1),
    );
    expect(live.projector.settled, isTrue);
  });

  test('a failure of the model shows once, without the path of a log', () {
    final live = _Live.play('model_error');
    final failed = live.items.values.whereType<TurnOutcome>().first;
    expect(failed.kind.known, OutcomeKind.failed);
    expect(failed.error!.rawMessage, isNot(contains('raw-http-request')));
    expect(live.items.values.whereType<TurnOutcome>(), hasLength(2));
  });

  test('a stop closes what waited for an answer', () {
    final live = _Live.play('approval_two');
    expect(live.states, contains(ExecutionKind.waitingForApproval));
    final opened = live.events.whereType<InteractionOpened>().length;
    expect(opened, greaterThan(2));
    expect(live.events.whereType<InteractionResolved>(), hasLength(opened));
    expect(live.projector.pending, isEmpty);
    final ask = live.events.whereType<InteractionOpened>().first.request;
    expect((ask.subject!.value! as Map)['command'], 'echo first');
  });

  test('a run that dies leaves nothing open', () {
    final live = _Live();
    live.add({'id': 'a', 'type': 'prompt', 'message': 'x'}, sent: true);
    live.add({'type': 'extension_ui_request', 'id': 'd', 'method': 'confirm'});
    final events = live.projector.closed(
      receivedAt: DateTime.utc(2027),
      next: () => StreamPosition(id: 'j', epoch: 'r', seq: BigInt.from(99)),
    );
    expect(events.whereType<InteractionResolved>(), hasLength(1));
    expect(live.projector.settled, isTrue);
    expect(live.projector.fates.values, isEmpty);
  });

  test('a saved session keeps what came before its compaction', () {
    final items = OmpProjector(session: _session, runId: 'x').seed(
      OmpSessionFile.parse(
        recording('session_file').map((r) => jsonEncode(r.message)).join('\n'),
      ),
    );
    expect(items.whereType<UserInput>(), hasLength(2));
    expect(items.whereType<Notice>().map((n) => n.kind.known), [
      NoticeKind.compaction,
    ]);
  });

  test('cumulative usage keeps missing token components null (#762)', () {
    final live = _Live();
    live.add({
      'type': 'message_end',
      'message': {
        'role': 'assistant',
        'timestamp': 1000,
        'content': [],
        'usage': {
          'input': 100,
          'output': 20,
          'cacheRead': 50,
          // cacheWrite intentionally omitted.
        },
      },
    });
    final usage = live.projector.usage(DateTime.utc(2027));
    expect(usage, isNotNull);
    expect(usage!.tokens!.input, 100);
    expect(usage.tokens!.cacheRead, 50);
    expect(usage.tokens!.cacheWrite, isNull);
  });
}
