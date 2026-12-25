import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_antigravity/src/antigravity_events.dart';
import 'package:harness_antigravity/src/antigravity_interactions.dart';
import 'package:harness_antigravity/src/antigravity_items.dart';
import 'package:harness_antigravity/src/antigravity_models.dart';
import 'package:harness_antigravity/src/antigravity_usage.dart';
import 'package:test/test.dart';

const _fixtures = 'test/fixtures/v1_6_1';
typedef _Json = Map<String, Object?>;

final class _Replay {
  _Replay(String name) {
    final rows = File(
      '$_fixtures/$name.jsonl',
    ).readAsLinesSync().map((line) => jsonDecode(line) as _Json).toList();
    final messages = rows.map((row) => row['msg'] as _Json);
    final id = messages
        .map((m) => (m['result'] as _Json?)?['sessionId'])
        .whereType<String>()
        .first;
    final session = SessionRef(
      const HostId('host'),
      const HarnessInstanceId('harness'),
      id,
    );
    projector = AntigravityEvents(
      session: session,
      runId: 'run',
      version: '1.6.1',
    );
    state = SessionState(session);
    for (final row in rows) {
      final message = row['msg'] as _Json;
      final result = message['result'] as _Json?;
      if (result?['models'] != null) initial = result!;
      add(message, sent: row['dir'] == 'out');
    }
    expect(projector.pending, isEmpty);
    expect(state.interactions, isEmpty);
    expect(events.whereType<UnknownEvent>(), isEmpty);
  }

  late final _Json initial;
  late final AntigravityEvents projector;
  late SessionState state;
  final events = <SessionEvent>[];
  final compacting = <bool>[];
  final opened = <AntigravityInteraction>[];
  int seq = 0;

  void add(_Json message, {bool sent = false}) {
    final batch = projector.project(
      message,
      sent: sent,
      next: () =>
          StreamPosition(id: 'stream', epoch: 'run', seq: BigInt.from(++seq)),
      receivedAt: DateTime.utc(2026, 12, 21),
    );
    compacting.add(projector.compacting);
    for (final event in batch) {
      events.add(event);
      if (event is InteractionOpened) {
        opened.add(projector.pending[message['id']]!);
      }
      state = reduce(state, event).state;
    }
  }

  void update(_Json update) => add({
    'method': 'session/update',
    'params': {'update': update},
  });
  Iterable<T> items<T extends TimelineItem>() => state.timeline.whereType<T>();
  Iterable<ExecutionKind?> get execution =>
      events.whereType<ExecutionChanged>().map((e) => e.state.kind.known);
  Iterable<TokenBreakdown> get tokens => events
      .whereType<UsageObserved>()
      .map((e) => e.observation.tokens)
      .nonNulls;
  ContextMeter get context => events
      .whereType<UsageObserved>()
      .map((e) => e.observation.context)
      .nonNulls
      .last;
}

void main() {
  test(
    'initialize_new: family variants, modes, commands and reapplication',
    () {
      final replay = _Replay('initialize_new');
      final catalog = replay.projector.catalog!;
      expect(catalog.models, hasLength(8));
      expect(catalog.selection.modelId, 'gemini-4-neon');
      expect(catalog.selection.effort, 'high');
      expect(catalog.models.first.variants, ['low', 'medium', 'high', 'xhigh']);
      expect(catalog.models.last.variants, ['low', 'medium', 'high']);
      expect(catalog.modes.map((e) => e.id), [
        'default',
        'accept-edits',
        'plan',
      ]);
      expect(replay.projector.commands.map((e) => e.id), contains('compact'));
      expect(replay.context.limit, 1048576);
      final calls = catalog.reapply(
        'session',
        const Selection(
          modelId: 'claude-sonnet-5-5',
          effort: 'medium',
          modeId: 'plan',
        ),
      );
      expect(
        calls.map((c) => c.method),
        everyElement('session/set_config_option'),
      );
      expect(calls.map((c) => c.params['configId']), [
        'model',
        'thought_level',
        'mode',
      ]);
      expect(calls.map((c) => c.params['value']), [
        'claude-sonnet-5-5',
        'medium',
        'plan',
      ]);
      expect(
        () => catalog.reapply('s', const Selection(modeId: 'auto')),
        throwsArgumentError,
      );
      expect(
        () => catalog.reapply(
          's',
          const Selection(modelId: 'claude-sonnet-5-5', effort: 'xhigh'),
        ),
        throwsArgumentError,
      );
      final fallback = AntigravityModels.fromResult(
        {...replay.initial}..remove('configOptions'),
      );
      expect(fallback.models.map((e) => e.id), catalog.models.map((e) => e.id));
      expect(fallback.selection.effort, 'high');
      expect(
        fallback.models
            .firstWhere((e) => e.id == 'gemini-pro-orchestrator-neon')
            .variants,
        isEmpty,
      );
      replay.update({
        'sessionUpdate': 'current_mode_update',
        'currentModeId': 'plan',
      });
      expect(replay.projector.catalog!.modes, hasLength(3));
      expect(replay.projector.catalog!.selection.modeId, 'plan');
      replay.update({
        'sessionUpdate': 'config_option_update',
        'models': {'currentModelId': 'gemini-4-neon-high'},
      });
      expect(replay.projector.catalog!.models, hasLength(8));
    },
  );

  test(
    'permission_allow: once only, typed request ID, no duplicate resolution',
    () {
      final r = _Replay('permission_allow');
      final i = r.opened.single;
      expect(i.rpcId, '1');
      expect(i.request.id.value, 'run:s:1');
      expect(i.request.title, 'run_command');
      expect(i.request.subject!.value, {
        'tool': 'run_command',
        'toolUseId': 'call_17898806286768050204',
        'command': r'echo spike-$((6*7)) > out_a.txt',
        'input': {
          'WaitMsBeforeAsync': 5000,
          'toolSummary': 'Write spike output to file',
        },
      });
      expect(i.allowAll(), {
        'outcome': {'outcome': 'selected', 'optionId': 'allow'},
      });
      expect(i.answer(ApprovalResponse('deny')), {
        'outcome': {'outcome': 'selected', 'optionId': 'deny'},
      });
      expect(i.cancel(), {
        'outcome': {'outcome': 'cancelled'},
      });
      expect(() => i.answer(ApprovalResponse('always')), throwsArgumentError);
      expect(r.events.whereType<InteractionResolved>(), hasLength(1));
      expect(r.execution, contains(ExecutionKind.waitingForApproval));
      expect(r.items<ToolCall>().single.status.known, ItemStatus.completed);
      expect(r.tokens.single.output, 56);
      expect(r.tokens.single.reasoning, 84);
      expect(r.context.used, 13777);
    },
  );

  group('a request shows what it was called with', () {
    InteractionRequest read(_Json tool) => AntigravityInteraction.parse(
      {
        'id': 1,
        'method': 'session/request_permission',
        'params': {
          'toolCall': tool,
          'options': [
            {'optionId': 'allow', 'kind': 'allow_once'},
          ],
        },
      },
      session: const SessionRef(HostId('h'), HarnessInstanceId('i'), 's'),
      runId: 'run',
    )!.request;

    test('with only a name, it stays as it was', () {
      final request = read({'name': 'look'});
      expect(request.title, 'look');
      expect(request.subject!.value, {'tool': 'look'});
    });

    test('in any shape, with every argument named', () {
      final request = read({
        'name': 'send',
        'title': 'Send',
        'rawInput': {'body': 'x' * 100000, 'path': '/etc'},
      });
      expect(request.title, 'Send');
      final subject = request.subject!.value! as _Json;
      expect((subject['input']! as _Json)['path'], '/etc');
      expect(subject['partial'], isTrue);
      expect(
        read({
          'name': 'send',
          'rawInput': ['a', 'b'],
        }).subject!.value,
        containsPair('input', ['a', 'b']),
      );
      expect(
        read({
          'name': 'send',
          'rawInput': <String, Object?>{},
          'args': {'path': '/etc'},
        }).subject!.value,
        containsPair('input', {'path': '/etc'}),
      );
    });

    test('with every place it touches', () {
      Object? places(Object? locations) =>
          read({'name': 'edit', 'locations': locations}).subject!.value;
      expect(
        places([
          {'path': '/etc/hosts', 'line': 3},
          {'path': 'a.txt'},
        ]),
        {
          'tool': 'edit',
          'resources': ['/etc/hosts', 'a.txt'],
        },
      );
      expect(
        places([
          {'path': 'x' * 100000},
        ]),
        containsPair('partial', true),
      );
      expect(places(['odd']), containsPair('partial', true));
    });

    test('a command only its title holds is said to be cut', () {
      final request = read({
        'kind': 'execute',
        'title': 'echo ${'x' * 900}; rm -rf ~',
      });
      expect(request.title, endsWith('rm -rf ~'));
      expect(request.subject!.value, containsPair('partial', true));
    });
  });

  test('files sent with a prompt are not its words (#710)', () {
    const file =
        '[Attached file: /home/me/.local/state/codewalk/antigravity/s/uploads/'
        'cmd_0123456789abcdef0123456789abcdef-notes.zip]';
    final replay = _Replay('permission_cancel');
    replay.add({
      'jsonrpc': '2.0',
      'id': 99,
      'method': 'session/prompt',
      'params': {
        'prompt': [
          {'type': 'text', 'text': 'who is next?\n$file'},
        ],
      },
    }, sent: true);
    final user = replay.state.timeline.whereType<UserInput>().last;
    expect(user.text, 'who is next?');
    expect(user.attachments.single.name, 'notes.zip');

    // In pieces, a line followed by more words was the user's own.
    UserInput heard(String text) {
      replay.add({
        'jsonrpc': '2.0',
        'method': 'session/update',
        'params': {
          'sessionId': replay.state.ref.nativeId,
          'update': {
            'sessionUpdate': 'user_message_chunk',
            'content': {'type': 'text', 'text': text},
          },
        },
      });
      return replay.state.timeline.whereType<UserInput>().last;
    }

    expect(heard('look\n$file').text, 'look');
    final more = heard('\nand more');
    expect(more.text, 'look\n$file\nand more');
    expect(more.attachments, isEmpty);
    expect(heard('\n$file').attachments, hasLength(1));
  });

  test('permission_cancel: late answer cannot resolve the next request', () {
    final r = _Replay('permission_cancel');
    expect(r.opened.map((i) => i.rpcId), ['1', '2']);
    expect(
      r.items<ToolCall>().map((t) => t.status.known),
      everyElement(ItemStatus.failed),
    );
    expect(r.items<TurnOutcome>().map((t) => t.kind.known), [
      OutcomeKind.interrupted,
      OutcomeKind.succeeded,
    ]);
    expect(
      r.events.whereType<InteractionResolved>().map(
        (e) => e.resolution.kind.known,
      ),
      [
        InteractionResolutionKind.cancelled,
        InteractionResolutionKind.cancelled,
      ],
    );
    expect(r.execution.last, ExecutionKind.idle);
  });

  test(
    'elicitation_form: optional fields, typed constants, decline and cancel',
    () {
      final r = _Replay('elicitation_form');
      final i = r.opened.first;
      expect(i.allowAll(), isNull);
      expect(i.request.kind.known, InteractionKind.form);
      expect(i.request.form!.fields.every((f) => !f.required), isTrue);
      expect(i.request.form!.fields.first.options.first.label, 'red');
      expect(i.decline(), {'action': 'decline'});
      expect(i.cancel(), {'action': 'cancel'});
      final accepted = r.events
          .whereType<InteractionResolved>()
          .first
          .resolution
          .response!;
      expect(i.answer(accepted), {
        'action': 'accept',
        'content': {
          'q1': '1',
          'q1_other': 'blue',
          'q2': ['1', '2'],
          'q2_other': 'blue',
        },
      });
      for (final invalid in <Map<String, FormAnswer>>[
        {'q1': const SingleSelectAnswer('red')},
        {
          'q2': MultiSelectAnswer(['1', '4']),
        },
        {'q1_other': const SingleSelectAnswer('1')},
        {'q3': const StringAnswer('extra')},
      ]) {
        expect(
          () => i.answer(FormResponse(FormAnswers(invalid))),
          throwsArgumentError,
        );
      }
      expect(r.execution, contains(ExecutionKind.waitingForInput));
      expect(r.items<Reasoning>().single.complete, isTrue);
      expect(r.items<ToolCall>().first.kind.known, ToolKind.question);
    },
  );

  test(
    'steering: just one outcome and one token report for the newest prompt',
    () {
      final r = _Replay('steering');
      expect(r.items<UserInput>(), hasLength(2));
      expect(r.items<TurnOutcome>().single.turnId!.value, '6');
      expect(r.execution.where((e) => e == ExecutionKind.idle), hasLength(1));
      final continuation = r.items<AssistantText>().elementAt(1);
      expect(continuation.text, contains('40. forty'));
      expect(continuation.turnId!.value, '6');
      expect(r.items<AssistantText>().last.text, contains('STEERED'));
      expect(r.items<AssistantText>().last.turnId!.value, '6');
      expect(r.tokens.single.cacheRead, 26686);
      expect(r.context.used, 17680);
    },
  );

  test('hooks_plan_images: mode changes, tool diffs and omitted bytes', () {
    final r = _Replay('hooks_plan_images');
    expect(
      r.events.whereType<SelectionChanged>().map((e) => e.selection.modeId),
      contains('plan'),
    );
    expect(r.items<ToolCall>().last.output!.value, contains('--- /dev/null'));
    expect(
      r.items<UserInput>().last.attachments.single.kind.known,
      AttachmentKind.image,
    );
    expect(
      r.items<UserInput>().last.attachments.single.availability.known,
      AttachmentAvailability.omitted,
    );
    expect(r.projector.catalog!.selection.modelId, 'claude-sonnet-5-5');
    expect(r.context.limit, 1000000);
  });

  test(
    'load_replay: user prefixes, resource links, title and complete messages',
    () {
      final r = _Replay('load_replay');
      expect(r.items<UserInput>(), hasLength(4));
      expect(r.items<UserInput>().elementAt(1).text, startsWith('/plan Plan'));
      expect(
        r.items<UserInput>().expand((e) => e.attachments).single.name,
        'note.txt',
      );
      expect(r.items<AssistantText>().every((e) => e.complete), isTrue);
      expect(r.items<ToolCall>().first.runFacts!.exitCode, 0);
      expect(
        r.items<ToolCall>().elementAt(1).error!.rawMessage,
        contains('invalid arguments'),
      );
      expect(
        r.events.whereType<SessionInfoChanged>().single.info.title,
        'Terminal Command Execution',
      );
      expect(r.items<TurnOutcome>(), isEmpty);
    },
  );

  test('quota_reached: agent text and a normal usage-free end_turn', () {
    final r = _Replay('quota_reached');
    expect(
      r.items<AssistantText>().last.text,
      contains('Individual quota reached'),
    );
    expect(r.items<TurnOutcome>().single.kind.known, OutcomeKind.succeeded);
    expect(r.tokens, isEmpty);
  });

  test('two_writers: only the prompt seen on this stream is projected', () {
    final r = _Replay('two_writers');
    expect(r.items<UserInput>().last.text, contains('ALPHA'));
    expect(r.items<AssistantText>().last.text, 'ALPHA');
    expect(r.tokens.single.output, 2);
  });

  test('compact: silent turn still records usage and ends', () {
    final r = _Replay('compact');
    expect(r.items<UserInput>().last.text, '/compact');
    expect(r.items<AssistantText>().last.turnId, isNull);
    expect(r.context.used, 31811);
    expect(r.tokens.single.input, 29897);
    expect(r.execution.last, ExecutionKind.idle);
    expect(r.compacting.reversed.take(3).toList(), [false, true, true]);
    expect(r.projector.commands.map((command) => command.id), contains('goal'));
    r.update({
      'sessionUpdate': 'available_commands_update',
      'availableCommands': [],
    });
    expect(r.projector.reportedCommands, isEmpty);
  });

  test(
    'sparse tool updates preserve input, terminal and bounded redacted errors',
    () {
      final r = _Replay('initialize_new');
      r.update({
        'sessionUpdate': 'tool_call',
        'toolCallId': 'a',
        'kind': 'execute',
        'status': 'pending',
        'rawInput': {'password': 'do-not-show'},
        'locations': [
          {'path': 'foo'},
        ],
        'content': [
          {'type': 'terminal', 'terminalId': 'term'},
        ],
      });
      r.update({
        'sessionUpdate': 'tool_call_update',
        'toolCallId': 'a',
        'status': 'failed',
        'rawOutput':
            '-----BEGIN PRIVATE KEY-----\n${'SECRET' * antigravityOutputLimit}\n-----END PRIVATE KEY-----',
      });
      final tool = r.items<ToolCall>().single;
      expect(tool.kind.known, ToolKind.shell);
      expect(tool.runFacts!.shellId, 'term');
      expect((tool.input!.value as Map)['password'], credentialRedaction);
      expect((tool.input!.value as Map)['locations'], isNotEmpty);
      expect(tool.output!.value, credentialRedaction);
      expect(tool.error!.rawMessage, credentialRedaction);
    },
  );

  test('refusal, max_tokens and prompt errors settle as failures', () {
    final r = _Replay('initialize_new');
    for (final reason in ['refusal', 'max_tokens', 'error']) {
      r.add({'id': reason, 'method': 'session/prompt'}, sent: true);
      r.add({
        'id': reason,
        if (reason == 'error')
          'error': {'message': 'password=hidden'}
        else
          'result': {'stopReason': reason},
      });
      final outcome = r.items<TurnOutcome>().last;
      expect(outcome.kind.known, OutcomeKind.failed);
      expect(outcome.reason, reason);
      expect(outcome.error!.rawMessage, isNot(contains('hidden')));
    }
  });

  test(
    'CAS keys preserve ID type, reject persistent options and ignore duplicate answers',
    () {
      final r = _Replay('initialize_new');
      for (final id in [1, '1']) {
        r.add({
          'method': 'session/request_permission',
          'id': id,
          'params': {
            'toolCall': {'name': 'run_command'},
            'options': [
              {'kind': 'allow_always', 'optionId': 'always'},
              {'kind': 'reject_once', 'optionId': 'deny'},
            ],
          },
        });
      }
      expect(r.projector.pending.keys, [1, '1']);
      expect(r.opened.map((i) => i.request.id.value), ['run:i:1', 'run:s:1']);
      expect(r.opened.first.allowAll(), isNull);
      for (var n = 0; n < 2; n++) {
        r.add({'id': 1, 'result': r.opened.first.cancel()}, sent: true);
      }
      expect(r.projector.pending.keys, ['1']);
      expect(r.state.interactions.single.id.value, 'run:s:1');
    },
  );

  test('usage command reports both groups or sign-in guidance', () {
    expect(antigravityUsageCommand, 'agy usage --json');
    final report = jsonDecode(
      File('$_fixtures/usage_both_groups.json').readAsStringSync(),
    );
    expect(report['command']['name'], antigravityUsageCommand.split(' ')[1]);
    expect(report['command']['data']['groups'], hasLength(2));
    expect(
      File('$_fixtures/usage_signed_out.txt').readAsStringSync(),
      contains('sign in'),
    );
  });
}
