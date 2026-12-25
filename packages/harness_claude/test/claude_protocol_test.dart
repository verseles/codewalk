import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

void main() {
  const text = '“quotes” "inside"\n\r\t\u0000\u001b astral 🐈';
  test('builders frame one UTF-8 line and preserve escaped content', () {
    final user = _decode(userLine('id', text));
    expect((user['message'] as ClaudeJson)['content'], text);
    final withImage = _decode(
      userLine(
        'id',
        text,
        images: [const ClaudeImage(mediaType: 'image/png', base64Data: 'abc=')],
        priority: ClaudePriority.later,
      ),
    );
    expect(withImage['priority'], 'later');
    expect((withImage['message'] as ClaudeJson)['content'], [
      {'type': 'text', 'text': text},
      {
        'type': 'image',
        'source': {'type': 'base64', 'media_type': 'image/png', 'data': 'abc='},
      },
    ]);
    for (final subtype in [
      'initialize',
      'interrupt',
      'set_model',
      'set_permission_mode',
      'get_context_usage',
      'cancel_async_message',
      'rewind_files',
      'stop_task',
    ]) {
      expect(_decode(controlLine('id', subtype, {'value': text})), {
        'type': 'control_request',
        'request_id': 'id',
        'request': {'subtype': subtype, 'value': text},
      });
    }
    expect(_decode(controlLine('id', 'initialize')), {
      'type': 'control_request',
      'request_id': 'id',
      'request': {'subtype': 'initialize'},
    });
    final allow = _body(allowLine('id', {'command': text}));
    expect(allow, {
      'behavior': 'allow',
      'updatedInput': {'command': text},
    });
    expect(allow.keys, isNot(contains('updatedPermissions')));
    final deny = _body(denyLine('id', text));
    expect(deny, {'behavior': 'deny', 'message': text});
    final interrupted = _body(denyLine('id', text, interrupt: true));
    expect(interrupted, {
      'behavior': 'deny',
      'message': text,
      'interrupt': true,
    });
    final answers = _body(
      answerQuestionLine(
        'id',
        {
          'questions': [text],
        },
        {text: '🟦'},
      ),
    );
    expect(answers, {
      'behavior': 'allow',
      'updatedInput': {
        'questions': [text],
        'answers': {text: '🟦'},
      },
    });
  });

  test('a user line carries session_id, blank when not given', () {
    final withSession = _decode(userLine('id', text, sessionId: 'session-1'));
    expect(withSession, {
      'type': 'user',
      'session_id': 'session-1',
      'uuid': 'id',
      'parent_tool_use_id': null,
      'message': {'role': 'user', 'content': text},
    });
    final without = _decode(userLine('id', text));
    expect(without, {
      'type': 'user',
      'session_id': '',
      'uuid': 'id',
      'parent_tool_use_id': null,
      'message': {'role': 'user', 'content': text},
    });
    expect(without.keys, [
      'type',
      'session_id',
      'uuid',
      'message',
      'parent_tool_use_id',
    ]);
  });

  test('newlines inside a payload stay escaped on one line', () {
    const multiline = 'first\nsecond\r\nthird';
    final line = userLine('id', multiline, sessionId: 'session-1');
    expect(line.endsWith('\n'), isTrue);
    expect(
      line.substring(0, line.length - 1),
      isNot(matches(RegExp(r'[\r\n]'))),
    );
    expect(line.split('\n'), hasLength(2));
    final decoded = _decode(line);
    expect((decoded['message'] as ClaudeJson)['content'], multiline);
  });

  test('malformed and novel frames retain their raw payload', () {
    for (final raw in ['{abc', 'null', '[]', '42', '{"type":"assistant"}']) {
      expect(ClaudeFrame.parse(raw), isA<Unknown>());
    }
    final unknown =
        ClaudeFrame.parse('{"type":"future","foo":"bar"}') as Unknown;
    expect(unknown.raw, {'type': 'future', 'foo': 'bar'});
    final notice =
        ClaudeFrame.parse('{"type":"system","subtype":"future"}')
            as SystemNotice;
    expect(notice.subtype, 'future');
  });

  test(
    'initialize strips non-allowlisted account data and parses both pending lists',
    () {
      final answer =
          ClaudeFrame.parse(
                jsonEncode({
                  'type': 'control_response',
                  'response': {
                    'subtype': 'success',
                    'request_id': 'init',
                    'response': {
                      'claude_code_version': 'test',
                      'skills': [
                        'alpha',
                        {'name': 'beta'},
                      ],
                      'account': {
                        'apiProvider': 'example',
                        'email': 'private',
                        'organization': 'private',
                      },
                    },
                    'pending_permission_requests': [_request('p', 'Bash')],
                    'pending_user_dialog_requests': [
                      _request('q', 'AskUserQuestion'),
                    ],
                  },
                }),
              )
              as ControlAnswer;
      final initialize = ClaudeInitialize.fromAnswer(answer)!;
      expect(initialize.account, {'apiProvider': 'example'});
      expect(initialize.skills.map((skill) => skill.name), ['alpha', 'beta']);
      expect(initialize.pendingPermissions.single.requestId, 'p');
      expect(initialize.pendingUserDialogs.single.requestId, 'q');
    },
  );

  test(
    'multi-select request is never auto-approved and echoes a structured answer',
    () {
      final events = ClaudeEvents(
        session: const SessionRef(
          HostId('host'),
          HarnessInstanceId('harness'),
          'id',
        ),
      );
      var seq = BigInt.zero;
      List<SessionEvent> project(String line) => events.project(
        ClaudeFrame.parse(line),
        next: () =>
            StreamPosition(id: 'id', epoch: 'epoch', seq: seq += BigInt.one),
        receivedAt: DateTime.utc(2026),
      );
      final input = <String, Object?>{
        'questions': [
          {
            'question': 'Which ones?',
            'header': 'Options',
            'multiSelect': true,
            'options': [
              {'label': 'A'},
              {'label': 'B'},
            ],
          },
        ],
      };
      final opened = project(
        jsonEncode(_request('q', 'AskUserQuestion', input)),
      ).whereType<InteractionOpened>().single.request;
      expect(opened.autoApprovable, isFalse);
      expect(opened.form!.fields.single.kind.known, FormFieldKind.multiSelect);
      final answer = answerQuestionLine('q', input, {'Which ones?': 'A, B'});
      final resolved = project(answer).whereType<InteractionResolved>().single;
      expect((resolved.resolution.response as FormResponse).answers.toJson(), {
        'Which ones?': ['A', 'B'],
      });
      expect(project(answer), isEmpty);
    },
  );

  group('questions and plans', () {
    late List<SessionEvent> Function(String line) project;

    setUp(() {
      final events = ClaudeEvents(
        session: const SessionRef(
          HostId('host'),
          HarnessInstanceId('harness'),
          'id',
        ),
      );
      var seq = BigInt.zero;
      project = (line) => events.project(
        ClaudeFrame.parse(line),
        next: () =>
            StreamPosition(id: 'id', epoch: 'epoch', seq: seq += BigInt.one),
        receivedAt: DateTime.utc(2026),
      );
    });

    InteractionRequest open(String tool, ClaudeJson input) => project(
      jsonEncode(_request('r', tool, input)),
    ).whereType<InteractionOpened>().single.request;
    InteractionResponse? answered(String line) => project(
      line,
    ).whereType<InteractionResolved>().single.resolution.response;

    ClaudeJson question({required bool multiple}) => {
      'questions': [
        {
          'question': 'Which ones?',
          'header': 'Options',
          'multiSelect': multiple,
          'options': [
            {'label': 'A', 'description': 'The first'},
            {'label': 'B, or C'},
          ],
        },
      ],
    };

    for (final multiple in [false, true]) {
      test('a typed answer goes and comes back whole, '
          '${multiple ? 'among several' : 'alone'}', () {
        final input = question(multiple: multiple);
        final request = open('AskUserQuestion', input);
        final field = request.form!.fields.single;
        expect(field.acceptsCustom, isTrue);
        expect(field.options.first.description, 'The first');
        const typed = 'Neither, but D, please';
        final response = FormResponse(
          FormAnswers({
            'Which ones?': multiple
                ? MultiSelectAnswer(const ['A', typed])
                : const SingleSelectAnswer(typed),
          }),
        );
        expect(request.validateResponse(response), isEmpty);
        final line = claudeAnswerLine(
          ClaudeFrame.parse(jsonEncode(_request('r', 'AskUserQuestion', input)))
              as PermissionRequest,
          response,
        )!;
        final sent = _answerBody(line);
        expect(sent['behavior'], 'allow');
        expect(sent['updatedInput'], {
          ...input,
          'answers': {
            'Which ones?': multiple ? ['A', typed] : typed,
          },
        });
        expect((answered(line)! as FormResponse).answers.toJson(), {
          'Which ones?': multiple ? ['A', typed] : typed,
        });
      });
    }

    for (final (joined, labels) in [
      ('A, B, or C', ['A', 'B, or C']),
      ('B, or C,A', ['B, or C', 'A']),
      ('A, not B, or D', ['A', 'not B, or D']),
      ('this, that, A', ['this, that', 'A']),
      ('this, that', ['this, that']),
    ]) {
      test('labels joined elsewhere as "$joined" are told apart', () {
        final input = question(multiple: true);
        open('AskUserQuestion', input);
        final response = answered(
          answerQuestionLine('r', input, {'Which ones?': joined}),
        );
        expect((response! as FormResponse).answers.toJson(), {
          'Which ones?': labels,
        });
      });
    }

    test('a request shows its command and every other argument', () {
      final request = open('Bash', {
        'command': 'curl -H "Authorization: Bearer a1b2c3d4e5f6" x',
        'description': 'Not what the request is called',
        'dangerouslyDisableSandbox': true,
        'timeout': 5000,
      });
      final subject = request.subject!.value! as ClaudeJson;
      expect(
        subject['command'],
        'curl -H "Authorization: Bearer [redacted]" x',
      );
      expect(subject['input'], {
        'description': 'Not what the request is called',
        'dangerouslyDisableSandbox': true,
        'timeout': 5000,
      });
      expect(subject, isNot(contains('partial')));
    });

    test('a description too long for one title line stays', () {
      final described = 'Remove the build folder and then ${'really ' * 10}all';
      final events = _request('r', 'Bash', {
        'command': 'rm -rf build',
        'description': described,
      });
      (events['request']! as Map)['description'] = described;
      final request = project(
        jsonEncode(events),
      ).whereType<InteractionOpened>().single.request;
      expect(request.title, described);
      expect((request.subject!.value! as ClaudeJson)['input'], {
        'description': described,
      });
    });

    test('a plan too long to keep loses its middle, and says so', () {
      final request = open('ExitPlanMode', {
        'plan': 'Start ${'step ' * 20000}rm -rf ~',
      });
      final subject = request.subject!.value! as ClaudeJson;
      expect(
        subject['plan'],
        allOf(startsWith('Start'), contains(approvalCut), endsWith('rm -rf ~')),
      );
      expect(subject['partial'], isTrue);
    });

    test('a long first argument of an MCP tool hides none of the others', () {
      final input = <String, Object?>{
        'body': '${'x' * 100 * 1024}rm -rf ~',
        'to': 'someone@example.com',
        'path': '/etc/passwd',
        'api_key': 'hunter2h1u2n3',
      };
      final request = open('mcp__mail__send', input);
      expect(request.title, 'mcp__mail__send');
      final subject = request.subject!.value! as ClaudeJson;
      final shown = subject['input']! as ClaudeJson;
      expect(shown.keys, input.keys);
      expect(shown['to'], 'someone@example.com');
      expect(shown['path'], '/etc/passwd');
      expect(shown['api_key'], '[redacted]');
      expect(shown['body'], endsWith('rm -rf ~'));
      expect(subject['partial'], isTrue);
      expect(subject, isNot(contains('command')));
    });

    test('a plan comes with the request, whole and once', () {
      final plan = List.filled(3000, 'Step of a long plan').join('\n');
      final request = open('ExitPlanMode', {
        'plan': plan,
        'planFilePath': '/home/user/.claude/plans/p.md',
      });
      expect(request.kind.known, InteractionKind.planApproval);
      final subject = request.subject!.value! as ClaudeJson;
      expect(subject['plan'], plan);
      expect(subject['input'], {
        'planFilePath': '/home/user/.claude/plans/p.md',
      });
      expect(request.automaticChoice, isNull);
    });

    test('a plan is refused with the note as its reason', () {
      final frame =
          ClaudeFrame.parse(
                jsonEncode(_request('r', 'ExitPlanMode', {'plan': 'Do it'})),
              )
              as PermissionRequest;
      project(jsonEncode(_request('r', 'ExitPlanMode', {'plan': 'Do it'})));
      final line = claudeAnswerLine(
        frame,
        ApprovalResponse('deny', note: 'Add tests first'),
      )!;
      expect(_answerBody(line), {
        'behavior': 'deny',
        'message': 'Add tests first',
      });
      final response = answered(line)! as ApprovalResponse;
      expect(response.choiceId, 'deny');
      expect(response.note, 'Add tests first');
    });
  });

  test(
    'message start correlates deltas without explicit IDs to block ordinals',
    () {
      final reducer = ClaudeEvents(
        session: const SessionRef(
          HostId('host'),
          HarnessInstanceId('harness'),
          'id',
        ),
      );
      var seq = BigInt.zero;
      List<SessionEvent> project(ClaudeJson frame) => reducer.project(
        ClaudeFrame.parse(jsonEncode(frame)),
        next: () =>
            StreamPosition(id: 'id', epoch: 'epoch', seq: seq += BigInt.one),
        receivedAt: DateTime.utc(2026),
      );
      List<SessionEvent> stream(ClaudeJson event) =>
          project({'type': 'stream_event', 'event': event});
      stream({
        'type': 'message_start',
        'message': {'id': 'msg'},
      });
      final updates = stream({
        'type': 'content_block_delta',
        'index': 1,
        'delta': {'type': 'thinking_delta', 'thinking': 'partial'},
      });
      final opened = updates.whereType<ItemUpserted>().single.item as Reasoning;
      expect(opened.prefixMissing, isTrue);
      expect(opened.meta.ordinal, 1);
      expect(updates.whereType<ItemDelta>().single.itemId, opened.id);
      final frame = <String, Object?>{
        'type': 'assistant',
        'uuid': 'whole',
        'message': {
          'id': 'msg',
          'content': [
            {'type': 'thinking', 'thinking': 'complete'},
          ],
        },
      };
      final result =
          project(frame).whereType<ItemUpserted>().single.item as Reasoning;
      expect(result.id, opened.id);
      expect(result.generation, opened.generation);
      expect(result.complete, isTrue);
      expect(result.prefixMissing, isFalse);
      expect(result.text, 'complete');
      expect(project(frame), isEmpty);
    },
  );
  test('a turn that ends closes an MCP form, but not with work in the '
      'background (#722)', () {
    for (final background in [true, false]) {
      final reducer = ClaudeEvents(
        session: const SessionRef(
          HostId('host'),
          HarnessInstanceId('harness'),
          'id',
        ),
      );
      var seq = BigInt.zero;
      List<SessionEvent> project(ClaudeJson frame) => reducer.project(
        ClaudeFrame.parse(jsonEncode(frame)),
        next: () =>
            StreamPosition(id: 'id', epoch: 'epoch', seq: seq += BigInt.one),
        receivedAt: DateTime.utc(2026),
      );
      project({
        'type': 'system',
        'subtype': 'background_tasks_changed',
        'tasks': [
          if (background) {'task_id': 't1', 'status': 'running'},
        ],
      });
      final opened = project({
        'type': 'control_request',
        'request_id': 'e1',
        'request': {
          'subtype': 'elicitation',
          'mcp_server_name': 'srv',
          'message': 'Who?',
          'mode': 'form',
          'requested_schema': {
            'type': 'object',
            'properties': {
              'name': {'type': 'string'},
            },
          },
        },
      }).whereType<InteractionOpened>().single.request;
      expect(opened.title, 'srv: Who?');
      expect(
        project({
          'type': 'result',
          'subtype': 'success',
          'is_error': false,
        }).whereType<InteractionResolved>(),
        hasLength(background ? 0 : 1),
      );
    }
  });

  test('a result closes a partial stream as complete and interrupted', () {
    final reducer = ClaudeEvents(
      session: const SessionRef(
        HostId('host'),
        HarnessInstanceId('harness'),
        'id',
      ),
    );
    var seq = BigInt.zero;
    List<SessionEvent> project(ClaudeJson frame) => reducer.project(
      ClaudeFrame.parse(jsonEncode(frame)),
      next: () =>
          StreamPosition(id: 'id', epoch: 'epoch', seq: seq += BigInt.one),
      receivedAt: DateTime.utc(2026),
    );
    project({
      'type': 'stream_event',
      'event': {
        'type': 'message_start',
        'message': {'id': 'msg'},
      },
    });
    project({
      'type': 'stream_event',
      'event': {
        'type': 'content_block_start',
        'index': 0,
        'content_block': {'type': 'text', 'text': ''},
      },
    });
    project({
      'type': 'stream_event',
      'event': {
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'text_delta', 'text': 'part'},
      },
    });
    final closed = project({
      'type': 'result',
      'subtype': 'error_during_execution',
      'is_error': true,
      'session_id': 'id',
      'uuid': 'result',
    });
    final text = closed
        .whereType<ItemUpserted>()
        .map((event) => event.item)
        .whereType<AssistantText>()
        .single;
    expect(text.text, 'part');
    expect(text.complete, isTrue);
    expect(text.status.known, ItemStatus.interrupted);
  });

  test(
    'error_during_execution with another terminal_reason fails with its error',
    () {
      final reducer = ClaudeEvents(
        session: const SessionRef(
          HostId('host'),
          HarnessInstanceId('harness'),
          'id',
        ),
      );
      var seq = BigInt.zero;
      final frame = ClaudeFrame.parse(
        jsonEncode({
          'type': 'result',
          'subtype': 'error_during_execution',
          'is_error': true,
          'terminal_reason': 'completed',
          'errors': ['provider exhausted'],
          'result': 'fallback text',
          'session_id': 'id',
          'uuid': 'result',
        }),
      );
      expect((frame as Result).terminalReason, 'completed');
      final events = reducer.project(
        frame,
        next: () =>
            StreamPosition(id: 'id', epoch: 'epoch', seq: seq += BigInt.one),
        receivedAt: DateTime.utc(2026),
      );
      final outcome = events
          .whereType<ItemUpserted>()
          .map((event) => event.item)
          .whereType<TurnOutcome>()
          .single;
      expect(outcome.kind.known, OutcomeKind.failed);
      expect(outcome.error?.rawMessage, 'provider exhausted');
      final execution = events.whereType<ExecutionChanged>().single;
      expect(
        execution.state.lastOutcome?.kind.known,
        ExecutionOutcomeKind.failed,
      );
    },
  );

  test('nested task work stays scoped to the root session', () {
    const session = SessionRef(
      HostId('host'),
      HarnessInstanceId('harness'),
      'root',
    );
    final reducer = ClaudeEvents(session: session);
    var seq = BigInt.zero;
    SessionEvent project(ClaudeJson frame) => reducer
        .project(
          ClaudeFrame.parse(jsonEncode(frame)),
          next: () => StreamPosition(
            id: 'root',
            epoch: 'epoch',
            seq: seq += BigInt.one,
          ),
          receivedAt: DateTime.utc(2026),
        )
        .singleWhere((event) => event is WorkChanged);
    final store = SessionStore(maxSessions: 1)..open(session);
    final started = project({
      'type': 'system',
      'subtype': 'task_started',
      'task_id': 'task-child',
      'parent_task_id': 'task-parent',
      'task_type': 'local_agent',
      'status': 'running',
      'description': 'Nested work',
      'session_id': 'root',
      'uuid': 'u1',
    });
    var reduction = store.apply(session, started);
    expect(reduction.effects.whereType<Rehydrate>(), isEmpty);
    expect(reduction.effects.whereType<Refetch>(), isEmpty);
    final updated = project({
      'type': 'system',
      'subtype': 'task_updated',
      'task_id': 'task-child',
      'parent_task_id': 'task-parent',
      'status': 'completed',
      'session_id': 'root',
      'uuid': 'u2',
    });
    reduction = store.apply(session, updated);
    expect(reduction.effects.whereType<Rehydrate>(), isEmpty);
    expect(reduction.effects.whereType<Refetch>(), isEmpty);
    final work = store.peek(session)!.work.single;
    const child = SessionRef(
      HostId('host'),
      HarnessInstanceId('harness'),
      'task-child',
    );
    expect(work.parent, session);
    expect(work.child, child);
    expect(work.owner, const SessionOwner(child, origin: session));
    expect(work.status.known, WorkStatus.completed);
  });
  test('root and child-stream tasks emit work their store accepts', () {
    const session = SessionRef(
      HostId('host'),
      HarnessInstanceId('harness'),
      'root',
    );
    const childSession = SessionRef(
      HostId('host'),
      HarnessInstanceId('harness'),
      'child-agent',
    );
    final reducer = ClaudeEvents(session: session);
    var seq = BigInt.zero;
    List<SessionEvent> project(ClaudeJson frame) => reducer.project(
      ClaudeFrame.parse(jsonEncode(frame)),
      next: () =>
          StreamPosition(id: 'root', epoch: 'epoch', seq: seq += BigInt.one),
      receivedAt: DateTime.utc(2026),
    );
    final rootEvents = project({
      'type': 'system',
      'subtype': 'task_started',
      'task_id': 'root-task',
      'task_type': 'local_agent',
      'status': 'running',
      'description': 'Root work',
      'session_id': 'root',
      'uuid': 'u-root',
    });
    final childEvents = project({
      'type': 'system',
      'subtype': 'task_started',
      'task_id': 'child-task',
      'task_type': 'local_agent',
      'status': 'running',
      'description': 'Child work',
      'parent_tool_use_id': 'toolu_child',
      'agent_id': 'child-agent',
      'session_id': 'root',
      'uuid': 'u-child',
    });
    final rootWork = rootEvents.whereType<WorkChanged>().single;
    expect(rootWork.items.map((item) => item.id.value), ['root-task']);
    final childWork = childEvents.whereType<WorkChanged>().single;
    expect(childWork.items.map((item) => item.id.value), ['child-task']);
    expect(
      childWork.meta.owner,
      const SessionOwner(childSession, origin: session),
    );

    final store = SessionStore(maxSessions: 2)
      ..open(session)
      ..open(childSession);
    for (final event in rootEvents) {
      final reduction = store.apply(session, event);
      expect(reduction.effects.whereType<Rehydrate>(), isEmpty);
      expect(reduction.effects.whereType<Refetch>(), isEmpty);
    }
    for (final event in childEvents) {
      final reduction = store.apply(childSession, event);
      expect(reduction.effects.whereType<Rehydrate>(), isEmpty);
      expect(reduction.effects.whereType<Refetch>(), isEmpty);
    }
    final rootItem = store.peek(session)!.work.single;
    expect(rootItem.id.value, 'root-task');
    expect(rootItem.parent, session);
    final childItem = store.peek(childSession)!.work.single;
    expect(childItem.id.value, 'child-task');
    expect(childItem.parent, childSession);
    expect(
      childItem.owner,
      const SessionOwner(
        SessionRef(HostId('host'), HarnessInstanceId('harness'), 'child-task'),
        origin: session,
      ),
    );
  });
  test('a permission keeps why it asks and the path that was blocked', () {
    Object? subject(ClaudeJson more) => claudeInteraction(
      ClaudeFrame.parse(
            jsonEncode({
              'type': 'control_request',
              'request_id': 'r',
              'request': {
                'subtype': 'can_use_tool',
                'tool_name': 'Bash',
                'input': {'command': 'ls /etc'},
                ...more,
              },
            }),
          )
          as PermissionRequest,
      const SessionOwner(
        SessionRef(HostId('host'), HarnessInstanceId('harness'), 's'),
      ),
    ).subject!.value;
    expect(
      subject({
        'blocked_path': '/etc',
        'decision_reason': '\u001b[1mOutside the folder\u001b[0m',
        'decision_reason_type': 'workingDir',
      }),
      allOf(
        containsPair('resources', ['/etc']),
        containsPair('reason', 'Outside the folder'),
      ),
    );
    // The user's own rule is no news.
    expect(
      subject({'decision_reason': 'rule', 'decision_reason_type': 'rule'}),
      isNot(contains('reason')),
    );
  });

  test(
    'auto approval refuses user interactions and canonical tokens do not overlap',
    () {
      ClaudeJson request(String tool, {bool interaction = false}) => {
        'type': 'control_request',
        'request_id': 'r',
        'request': {
          'subtype': 'can_use_tool',
          'tool_name': tool,
          'input': const <String, Object?>{},
          if (interaction) 'requires_user_interaction': true,
        },
      };
      expect(
        autoApprovable(
          ClaudeFrame.parse(jsonEncode(request('Bash'))) as PermissionRequest,
        ),
        isTrue,
      );
      expect(
        autoApprovable(
          ClaudeFrame.parse(jsonEncode(request('Bash', interaction: true)))
              as PermissionRequest,
        ),
        isFalse,
      );
      expect(
        autoApprovable(
          ClaudeFrame.parse(jsonEncode(request('AskUserQuestion')))
              as PermissionRequest,
        ),
        isFalse,
      );
      expect(
        autoApprovable(
          ClaudeFrame.parse(jsonEncode(request('ExitPlanMode')))
              as PermissionRequest,
        ),
        isFalse,
      );
      expect(claudeTokens(const {}), isNull);
      final tokens = claudeTokens({
        'input_tokens': 1000,
        'output_tokens': 50,
        'output_tokens_details': {'thinking_tokens': 10},
        'cache_read_input_tokens': 5,
        'cache_creation_input_tokens': 7,
      })!;
      expect(
        (
          tokens.input,
          tokens.output,
          tokens.reasoning,
          tokens.cacheRead,
          tokens.cacheWrite,
        ),
        (1000, 40, 10, 5, 7),
      );
      expect(
        claudeTokens({
          'output_tokens': 2,
          'output_tokens_details': {'thinking_tokens': 9},
        })!.output,
        0,
      );
    },
  );
}

ClaudeJson _request(String id, String tool, [ClaudeJson input = const {}]) => {
  'type': 'control_request',
  'request_id': id,
  'request': {'subtype': 'can_use_tool', 'tool_name': tool, 'input': input},
};

ClaudeJson _decode(String line) {
  expect(line.endsWith('\n'), isTrue);
  expect(line.substring(0, line.length - 1), isNot(matches(RegExp(r'[\r\n]'))));
  return jsonDecode(utf8.decode(utf8.encode(line))) as ClaudeJson;
}

ClaudeJson _body(String line) =>
    (_decode(line)['response'] as ClaudeJson)['response'] as ClaudeJson;

/// What an answer line tells Claude Code about its request.
ClaudeJson _answerBody(String line) =>
    (_decode(line)['response'] as ClaudeJson)['response'] as ClaudeJson;
