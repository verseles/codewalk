import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';
import 'package:test/test.dart';

import 'support/recordings.dart';
import 'support/replay.dart';

List<String> live(Replay replay) => replay.state.timeline.map(rowText).toList();

/// The same conversation as `thread/turns/list` returned it, oldest first.
List<TimelineItem> history(Replay replay) {
  final items = CodexItems(session: replay.state.ref, version: '0.173.0');
  final page = replay.answers['thread/turns/list']!.last['data']! as List;
  return [
    for (final turn in page.reversed)
      ...items.turnItems(turn as Map<String, Object?>),
  ];
}

void main() {
  test('a conversation reads the same live and from history', () {
    for (final name in ['text', 'command', 'patch', 'error', 'compact']) {
      final replay = Replay(name);
      final past = history(replay);
      expect(live(replay), past.map(rowText).toList(), reason: name);
      expect(
        replay.state.timeline.map((row) => row.id).toList(),
        past.map((row) => row.id).toList(),
        reason: name,
      );
    }
  });

  test('text, thoughts and the end of the turn', () {
    final replay = Replay('text');
    expect(live(replay), [
      'user: SCRIPT:text',
      'thought: Multiplying 17 by 23.',
      'text: 17*23 is **391**. Done.',
      'end: succeeded',
    ]);
    final [user, thought, answer, _] = replay.state.timeline;
    expect((user as UserInput).confirmed, isTrue);
    expect(codexClientIdOf(user.id), 'client-1');
    expect(codexClientIdOf(answer.id), isNull);
    expect((thought as Reasoning).duration, isNotNull);
    expect(answer.meta.message?.modelId, 'gpt-6-luna');
    expect(answer.meta.message?.completed, isNotNull);
    // Its own time, not when the turn began, and the same from history.
    final written = answer.meta.writtenAt!;
    expect(written.isBefore(answer.meta.message!.created!), isFalse);
    expect(
      history(replay).whereType<AssistantText>().single.meta.writtenAt,
      written,
    );
    expect(replay.state.execution?.kind.known, ExecutionKind.idle);
    final usage = replay.state.usage.single;
    expect(
      (usage.tokens!.input, usage.tokens!.cacheRead, usage.tokens!.output),
      (600, 400, 40),
    );
    expect((usage.context!.used, usage.context!.limit), (1050, 258400));
    // After two requests the totals are of both, the context of the last.
    final two = Replay('patch').state.usage.single;
    expect((two.tokens!.input, two.context!.tokens!.input), (1200, 600));
    expect(two.context!.tokens!.cacheReadPercent, 40);
    // It grew word by word, never backwards.
    final texts = [
      for (final state in replay.states)
        for (final row in state.timeline.whereType<AssistantText>()) row.text,
    ];
    for (var i = 1; i < texts.length; i++) {
      expect(texts[i], startsWith(texts[i - 1]));
    }
  });

  test('commands show what the agent wrote, and how they ended', () {
    final [made, failed] = Replay(
      'command',
    ).state.timeline.whereType<ToolCall>().toList();
    expect(made.kind.known, ToolKind.shell);
    expect(made.input!.value, {'command': 'touch made.txt && echo made'});
    expect(made.runFacts!.exitCode, 0);
    expect(failed.status.known, ItemStatus.failed);
    expect(failed.runFacts!.exitCode, 2);
    expect(
      codexCommand({'command': r"/usr/bin/zsh -lc 'echo '\''hi'\'''"}),
      "echo 'hi'",
    );
    expect(codexCommand({'command': 'git status'}), 'git status');
  });

  test('an edit carries its file and its diff', () {
    final edit = Replay('patch').state.timeline.whereType<ToolCall>().single;
    expect(edit.kind.known, ToolKind.edit);
    expect(edit.input!.value, {'path': '/recording/project/a.txt'});
    expect('${edit.output!.value}', contains('+hello world'));
  });

  test('a failed turn says why, in the provider\'s words', () {
    final end = Replay('error').state.timeline.whereType<TurnOutcome>().single;
    expect(end.kind.known, OutcomeKind.failed);
    expect(end.error!.rawMessage, 'scripted failure');
    ErrorKind? kind(Object info) =>
        codexError({'codexErrorInfo': info, 'message': 'x'})!.kind.known;
    expect(kind('usageLimitExceeded'), ErrorKind.quota);
    expect(kind('contextWindowExceeded'), ErrorKind.contextOverflow);
    expect(kind('unauthorized'), ErrorKind.auth);
    expect(
      kind({
        'httpConnectionFailed': {'httpStatusCode': 502},
      }),
      ErrorKind.network,
    );
    expect(kind('somethingNew'), ErrorKind.provider);
  });

  test('an interrupted answer keeps its words and is over', () {
    final replay = Replay('interrupt');
    final answer = replay.state.timeline.whereType<AssistantText>().single;
    expect(answer.complete, isTrue);
    expect(live(replay).last, 'end: interrupted');
    expect(replay.events.runningTurn, isNull);
    // Codex keeps none of it: after a new read, only the end is there.
    expect(history(replay).map(rowText), [
      'user: SCRIPT:slow',
      'end: interrupted',
    ]);
  });

  test('joining in the middle of an answer says its start is missing, until '
      'it ends', () {
    final replay = Replay('join-mid-message', client: 'b');
    final seen = [
      for (final state in replay.states)
        ...state.timeline.whereType<AssistantText>(),
    ];
    expect(seen.first.prefixMissing, isTrue);
    expect(seen.first.text, isNot(startsWith('word0 ')));
    expect(seen.last.prefixMissing, isFalse);
    expect(seen.last.text, startsWith('word0 '));
    expect(seen.last.complete, isTrue);
  });

  test('a steer and a queued message keep the ids they were sent under', () {
    final replay = Replay('steer-and-queue');
    final users = replay.state.timeline.whereType<UserInput>().toList();
    expect(users.map((row) => codexClientIdOf(row.id)), [
      null,
      null,
      'steer-1',
      'queue-1',
    ]);
    // The steer belongs to the turn it steered.
    expect(users[2].turnId, users[1].turnId);
    expect(users[3].turnId, isNot(users[1].turnId));
    final queued = codexQueue(
      Replay(
        'steer-and-queue',
        client: 'b',
      ).answers['thread/queue/list']!.first['data'],
    );
    expect(queued.map((entry) => entry.text), [
      'SCRIPT:text queued 1',
      'SCRIPT:text queued 2',
    ]);
    expect(queued.map((entry) => codexClientIdOf(entry.id)), [
      'queue-1',
      'queue-2',
    ]);
  });

  test('the plan is a level-set, newer than a steer before it', () {
    final replay = Replay('plan');
    final plan = replay.state.plan!;
    expect(
      [for (final entry in plan.entries) (entry.title, entry.status.known)],
      [('Read', PlanStatus.inProgress), ('Write', PlanStatus.pending)],
    );
    final user = replay.state.timeline.whereType<UserInput>().single;
    expect(plan.anchor!.compareTo(user.meta.anchor!), greaterThan(0));
  });

  test('a goal of Codex is the same canonical goal', () {
    final replay = Replay('goal', client: 'b');
    final seen = <SessionGoal?>[];
    for (final state in replay.states) {
      final goal = state.goal?.goal;
      if (state.goal != null &&
          (seen.isEmpty || seen.last?.status != goal?.status)) {
        seen.add(goal);
      }
    }
    expect(seen.map((goal) => goal?.status.known), [
      null,
      GoalStatus.paused,
      GoalStatus.active,
      GoalStatus.paused,
      null,
    ]);
    expect(seen[1]!.objective, 'Say the words');
    expect(seen[1]!.rounds, isNull);
    expect(seen.map((goal) => goal?.id).nonNulls.toSet(), hasLength(1));
    GoalStatus? status(String name) => codexGoal({
      'threadId': 't',
      'objective': '',
      'status': name,
    })!.status.known;
    expect(status('usageLimited'), GoalStatus.limited);
    expect(status('budgetLimited'), GoalStatus.limited);
    expect(status('blocked'), GoalStatus.blocked);
    expect(status('dreaming'), isNull);
  });

  test('a sub-agent opens as a conversation of its own', () {
    final rows = Replay('child').state.timeline;
    final call = rows.whereType<ToolCall>().single;
    expect(call.kind.known, ToolKind.subagent);
    expect(call.label, 'kid');
    // A report may come after the turn it belongs to; nothing is lost.
    expect(
      rows.map((row) => row.id).toSet(),
      history(Replay('child')).map((row) => row.id).toSet(),
    );
    expect(call.child, isNotNull);
    expect(call.childEvidenceValid, isTrue);
    final report = rows.whereType<Notice>().single;
    expect(report.kind.known, NoticeKind.workCompletion);
    expect(report.relatedSession, call.child);
    expect(report.report!.outcome, OutcomeKind.succeeded);
  });

  group('requests', () {
    test('a command approval offers what Codex offers, in its terms', () {
      final request = Replay('approvals', client: 'b').requests.first;
      expect(request.request.subject!.value, {
        'command': 'echo hi',
        // The replay does not say which folder is the conversation's.
        'resources': ['in: /recording/project'],
        'reason': 'recording',
      });
      expect(
        [for (final c in request.request.choices) (c.id, c.allows)],
        [
          ('accept', true),
          ('acceptWithExecpolicyAmendment', true),
          ('cancel', false),
        ],
      );
      // Allow all only ever takes the single, one-time permission.
      expect(request.request.automaticChoice!.id, 'accept');
      expect(request.answer(ApprovalResponse('accept')), {
        'decision': 'accept',
      });
      expect(
        request.answer(ApprovalResponse('acceptWithExecpolicyAmendment')),
        {
          'decision': {
            'acceptWithExecpolicyAmendment': {
              'execpolicy_amendment': ['echo', 'hi'],
            },
          },
        },
      );
      expect(request.answer(ApprovalResponse('always')), isNull);
      expect(request.answer(null), isNull);
    });

    CodexInteraction? read(String method, Map<String, Object?> params) =>
        codexInteraction(
          method,
          params,
          id: const InteractionId('1'),
          session: const SessionRef(
            HostId('desk'),
            HarnessInstanceId('desk'),
            't',
          ),
        );

    Map<String, Object?> subjectOf(
      String method,
      Map<String, Object?> params,
    ) => read(method, params)!.request.subject!.value! as Map<String, Object?>;

    test('a command that runs elsewhere says where', () {
      const method = 'item/commandExecution/requestApproval';
      Object? resources(String? directory) =>
          (codexInteraction(
                method,
                const {'command': 'npm install', 'cwd': '/other'},
                id: const InteractionId('1'),
                session: const SessionRef(
                  HostId('desk'),
                  HarnessInstanceId('desk'),
                  't',
                ),
                directory: directory,
              )!.request.subject!.value!
              as Map<String, Object?>)['resources'];
      expect(resources('/work'), ['in: /other']);
      expect(resources(null), ['in: /other']);
      expect(resources('/other'), isEmpty);
    });

    test('a command shows the whole line, not what Codex read of it', () {
      const method = 'item/commandExecution/requestApproval';
      Map<String, Object?> command(String line) => subjectOf(method, {
        'command': line,
        'commandActions': [
          {'type': 'listFiles', 'command': 'ls'},
        ],
      });
      expect(command("/bin/bash -lc 'ls | tee x'"), {
        'command': 'ls | tee x',
        'resources': <Object?>[],
      });
      expect(
        command(r"bash -lc 'cd /x && echo '\''a'\'''")['command'],
        "cd /x && echo 'a'",
      );
      // A program that is not the system's shell, and words after the quoted
      // text, are part of what runs.
      for (final line in [
        "/tmp/x/bash -lc 'ls'",
        "bash -lc 'ls'; rm 'x'",
        "bash -lc 'ls' x",
        r'bash -lc "ls $(reboot)"',
        "bash -lc 'ls",
        'bash -lc ',
      ]) {
        expect(command(line)['command'], line);
      }
      // As Codex quotes them: in one, two or no kinds of quotes.
      for (final (line, inner) in [
        ('/usr/bin/bash -lc "grep \'foo\' a"', "grep 'foo' a"),
        (r'bash -lc "echo \"a\" \\ \n"', r'echo "a" \ \n'),
        ('''bash -lc "it's"' "x" \$y\'''', '''it's "x" \$y'''),
        ('bash -lc ls', 'ls'),
      ]) {
        expect(command(line)['command'], inner);
      }
    });

    test('a command without its line says it may not be whole', () {
      const method = 'item/commandExecution/requestApproval';
      final subject = subjectOf(method, {
        'commandActions': [
          {'type': 'listFiles', 'command': 'ls'},
          {'type': 'read', 'command': 'cat a'},
        ],
      });
      expect(subject['command'], 'ls\ncat a');
      expect(subject['partial'], isTrue);
      expect(subjectOf(method, {}), {
        'resources': <Object?>[],
        'partial': true,
      });
      expect(
        subjectOf(method, {'command': 'echo ${'x' * 70000}; rm -rf ~'}),
        allOf(
          containsPair('command', endsWith('; rm -rf ~')),
          containsPair('partial', true),
        ),
      );
    });

    test('a moved file shows where it goes', () {
      Object? edit(Object? changes) => codexInteraction(
        'item/fileChange/requestApproval',
        const {},
        id: const InteractionId('1'),
        session: const SessionRef(HostId('d'), HarnessInstanceId('d'), 't'),
        item: {'changes': changes},
      )!.request.subject!.value;
      expect(
        edit([
          {
            'path': '/project/a',
            'kind': {'type': 'update', 'move_path': '/etc/cron.d/a'},
          },
          {
            'path': '/project/b',
            'kind': {'type': 'update', 'move_path': null},
          },
        ]),
        {
          'resources': ['/project/a → /etc/cron.d/a', '/project/b'],
        },
      );
      expect(
        edit([
          {
            'path': '/project/a',
            'kind': {'type': 'delete'},
          },
          {
            'path': '/project/b',
            'kind': {'type': 'add'},
          },
        ]),
        {
          'resources': ['delete: /project/a', 'add: /project/b'],
        },
      );
      expect(edit(['odd']), containsPair('partial', true));
    });

    test('access this version does not read says it may not be whole', () {
      for (final permissions in <Object?>[
        {
          'network': {'enabled': true, 'host': 'example.com'},
        },
        {'network': 'all'},
        {'fileSystem': 'all'},
        {
          'fileSystem': {'write': '/etc'},
        },
        {
          'fileSystem': {
            'write': [1],
          },
        },
        {
          'fileSystem': {
            'entries': ['/etc'],
          },
        },
      ]) {
        expect(
          subjectOf('item/commandExecution/requestApproval', {
            'command': 'ls',
            'additionalPermissions': permissions,
          }),
          containsPair('partial', true),
          reason: '$permissions',
        );
      }
      expect(
        subjectOf('item/commandExecution/requestApproval', {
          'command': 'ls',
          'networkApprovalContext': {'host': 'example.com'},
        }),
        containsPair('partial', true),
      );
      expect(
        subjectOf('item/commandExecution/requestApproval', {
          'command': 'ls',
          'additionalPermissions': {
            'network': {'enabled': true},
            'fileSystem': {
              'write': ['/a'],
              'read': null,
              'globScanMaxDepth': 3,
            },
          },
        }),
        isNot(contains('partial')),
      );
    });

    test('a rule that holds a credential is not offered', () {
      List<String> offered(List<String> words) => [
        for (final choice in read('item/commandExecution/requestApproval', {
          'command': words.join(' '),
          'availableDecisions': [
            'accept',
            {
              'acceptWithExecpolicyAmendment': {'execpolicy_amendment': words},
            },
            'cancel',
          ],
        })!.request.choices)
          choice.id,
      ];
      expect(offered(['curl', '-H', 'x']), [
        'accept',
        'acceptWithExecpolicyAmendment',
        'cancel',
      ]);
      expect(offered(['curl', '--token', 'hunter2h1u2n3']), [
        'accept',
        'cancel',
      ]);
    });

    test('a message too long to keep says so', () {
      final request = read('mcpServer/elicitation/request', {
        'mode': 'form',
        'message': 'Allow ${'x' * 5000} to run send?',
        'requestedSchema': {'properties': <String, Object?>{}},
      })!.request;
      expect(request.title, endsWith('to run send?'));
      expect(request.subject!.value, {'partial': true});
    });

    test('wider access names the places only the newer list holds', () {
      final subject = subjectOf('item/permissions/requestApproval', {
        'permissions': {
          'fileSystem': {
            'read': null,
            'write': ['/a'],
            'entries': [
              {
                'path': {'type': 'path', 'path': '/a'},
                'access': 'write',
              },
              {
                'path': {
                  'type': 'special',
                  'value': {'kind': 'root'},
                },
                'access': 'write',
              },
              {
                'path': {'type': 'glob_pattern', 'pattern': '**/.env'},
                'access': 'read',
              },
            ],
          },
        },
      });
      expect(subject, {
        'resources': ['write: /a', 'write: {"kind":"root"}', 'read: **/.env'],
      });
      expect(
        subjectOf('item/permissions/requestApproval', {
          'permissions': {
            'camera': {'enabled': true},
          },
        }),
        containsPair('partial', true),
      );
      expect(subjectOf('item/fileChange/requestApproval', {'grantRoot': '/'}), {
        'resources': ['write: /'],
        'partial': true,
      });
    });

    test('an MCP tool shows its arguments and is never waved through', () {
      Map<String, Object?> ask(Object? meta) => {
        'mode': 'form',
        'message': 'Allow mail to run send?',
        'requestedSchema': {
          'type': 'object',
          'properties': <String, Object?>{},
        },
        '_meta': meta,
      };
      final request = read(
        'mcpServer/elicitation/request',
        ask({
          'codex_approval_kind': 'mcp_tool_call',
          'tool_params': {
            'body': 'x' * 100000,
            'to': 'a@example.com',
            'token': 'hunter2h1u2n3',
          },
        }),
      )!.request;
      expect(request.automaticChoice, isNull);
      expect(request.kind.known, InteractionKind.form);
      final subject = request.subject!.value! as Map<String, Object?>;
      expect(subject['partial'], isTrue);
      expect((subject['input']! as Map)['to'], 'a@example.com');
      expect((subject['input']! as Map)['token'], '[redacted]');
      for (final meta in [
        null,
        {'codex_approval_kind': 'mcp_tool_call'},
        {
          'codex_approval_kind': 'browser_auth',
          'tool_params': {'a': 1},
        },
      ]) {
        expect(
          read('mcpServer/elicitation/request', ask(meta))!.request.subject,
          isNull,
        );
      }
    });

    test('a file change can be allowed, refused or stopped', () {
      final request = Replay('patch').requests.single.request;
      expect(request.choices.map((c) => c.id), [
        'accept',
        'acceptForSession',
        'decline',
        'cancel',
      ]);
      expect(request.automaticChoice!.id, 'accept');
    });

    test('wider access, typed input and a new root are never waved '
        'through', () {
      for (final (method, params) in [
        (
          'item/permissions/requestApproval',
          {
            'permissions': {
              'fileSystem': {
                'write': ['/etc'],
              },
            },
          },
        ),
        (
          'item/commandExecution/requestApproval',
          {'kind': 'stdin', 'command': 'python3'},
        ),
        ('item/fileChange/requestApproval', {'grantRoot': '/'}),
        (
          'item/commandExecution/requestApproval',
          {
            'kind': 'command',
            'command': 'ls',
            'additionalPermissions': {
              'network': null,
              'fileSystem': {
                'write': ['/etc'],
              },
            },
          },
        ),
      ]) {
        final request = read(method, params)!.request;
        expect(request.automaticChoice, isNull, reason: method);
        expect(request.choices.any((c) => !c.allows), isTrue);
      }
    });

    test('a question is answered by its option or in other words', () {
      final question = Replay('question').requests.single;
      final field = question.request.form!.fields.single;
      expect(field.title, 'Which color?');
      expect(field.options.map((o) => o.value), ['Red (Recommended)', 'Blue']);
      expect(field.acceptsCustom, isTrue);
      expect(question.request.automaticChoice, isNull);
      expect(
        question.answer(
          FormResponse(FormAnswers({'q1': const SingleSelectAnswer('Blue')})),
        ),
        {
          'answers': {
            'q1': {
              'answers': ['Blue'],
            },
          },
        },
      );
      expect(question.answer(null), {'answers': <String, Object?>{}});
    });

    test('an MCP form keeps its types; an unknown one is left alone', () {
      final form = read('mcpServer/elicitation/request', {
        'mode': 'form',
        'message': 'Who?',
        'requestedSchema': {
          'type': 'object',
          'required': ['name'],
          'properties': {
            'name': {'type': 'string'},
            'age': {'type': 'integer'},
            'pet': {
              'type': 'string',
              'enum': ['cat', 'dog'],
            },
          },
        },
      })!;
      expect(
        form.answer(
          FormResponse(
            FormAnswers({
              'name': const StringAnswer('Ann'),
              'age': const IntegerAnswer(3),
            }),
          ),
        ),
        {
          'action': 'accept',
          'content': {'name': 'Ann', 'age': 3},
        },
      );
      expect(form.answer(null), {'action': 'decline'});
      expect(
        read('mcpServer/elicitation/request', {
          'mode': 'form',
          'message': 'Who?',
          'requestedSchema': {
            'properties': {
              'deep': {'type': 'object'},
            },
          },
        }),
        isNull,
      );
      expect(read('item/tool/call', const {}), isNull);
      expect(read('attestation/generate', const {}), isNull);
    });
  });

  test('a thread record becomes a row of the list', () {
    final answer = Replay('child').answers['thread/list']!.single;
    final record = (answer['data']! as List).single as Map<String, Object?>;
    final summary = codexSummary(
      harnessRef,
      record,
      version: '0.173.0',
      readAt: DateTime.utc(2026),
      readState:
          (answer['readStates']! as Map)[record['id']] as Map<String, Object?>?,
    );
    expect(summary.info.title, 'SCRIPT:child');
    expect(summary.info.project!.canonicalDirectory, '/recording/project');
    expect(summary.info.lineage.parent, isNull);
    expect(summary.execution!.kind.known, ExecutionKind.idle);
    expect(summary.view!.unread, isTrue);
    final fork = Replay('thread-actions').answers['thread/fork']!.single;
    final forked = codexInfo(
      harnessRef,
      fork['thread']! as Map<String, Object?>,
      version: '0.173.0',
      readAt: DateTime.utc(2026),
    );
    expect(forked.title, 'Renamed');
    expect(forked.lineage.fork, isNotNull);
  });

  test('Plan and Default are modes, not agents', () {
    final modes = [
      for (final line in recording('modes'))
        if (line.frame['method'] == 'thread/settings/updated')
          codexSelection(
            (line.frame['params']! as Map)['threadSettings']!
                as Map<String, Object?>,
          ),
    ];
    expect(modes.map((s) => s.modeId).toSet(), {'plan', 'default'});
    expect(modes.every((s) => s.agentId == null), isTrue);
    expect(modes.first.modelVariant, 'low');
  });

  test('a credential never survives, not even across a cut', () {
    const key = 'sk-ant-api03-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
    expect(safeText('${'a ' * 20}$key', 52), isNot(contains('sk-ant-api03-A')));
    expect(
      '${safeValue({
        'password': 'hunter2',
        'list': ['Authorization: Bearer $key'],
      })!.value}',
      allOf(isNot(contains('hunter2')), isNot(contains(key))),
    );
  });

  group('pictures', () {
    // Shaped as codex-rs 0.173.0's items; no real one is recorded.
    const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAAB';
    const jpeg = '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBD';
    final ref = Replay('text').state.ref;
    ToolCall read(Map<String, Object?> item, CodexMedia? media) =>
        CodexItems(
              session: ref,
              version: '0.173.0',
              media: media,
            ).item({'id': 'x', ...item}, const CodexTurn('t'), settled: true)!
            as ToolCall;
    ToolCall made(Map<String, Object?> item, CodexMedia? media) =>
        read({'type': 'imageGeneration', ...item}, media);

    test('a generated one shows, from its bytes or its file', () {
      final media = CodexMedia();
      final inline = made({'result': jpeg, 'savedPath': '/s/a.png'}, media);
      expect(inline.generatedMedia, isTrue);
      expect(inline.media.single.mimeType, 'image/jpeg');
      expect(
        media.dataUrlOf(inline.media.single.content.id),
        'data:image/jpeg;base64,$jpeg',
      );
      final saved = made({'savedPath': '/s/a.webp'}, media);
      expect(saved.media.single.name, 'a.webp');
      expect(saved.media.single.mimeType, 'image/webp');
      expect(media.pathOf(saved.media.single.content.id), '/s/a.webp');
    });

    test('one that failed or is out of reach is a plain row', () {
      final media = CodexMedia();
      for (final (call, status) in [
        (made({'fileId': 'file_1'}, media), ItemStatus.completed),
        (made({'result': 'not an image, really'}, media), ItemStatus.completed),
        (made({'result': png}, null), ItemStatus.completed),
        (made({'status': 'failed', 'result': png}, media), ItemStatus.failed),
      ]) {
        expect(call.media, isEmpty);
        expect(call.generatedMedia, isFalse);
        expect(call.status.known, status);
      }
      final refused = made({
        'failure': {'message': 'No quota'},
      }, media);
      expect(refused.status.known, ItemStatus.failed);
      expect(refused.error?.rawMessage, 'No quota');
    });

    test('those a tool returned stand beside its text', () {
      final media = CodexMedia();
      final mcp = read({
        'type': 'mcpToolCall',
        'tool': 'shot',
        'result': {
          'content': [
            {'type': 'text', 'text': 'done'},
            for (var i = 0; i < 10; i++)
              {'type': 'image', 'data': png, 'mimeType': 'image/png'},
          ],
        },
      }, media);
      expect(mcp.output!.value, 'done');
      expect(mcp.media, hasLength(codexToolImageLimit));
      expect(mcp.generatedMedia, isFalse);
      final dynamic = read({
        'type': 'dynamicToolCall',
        'tool': 'shot',
        'contentItems': [
          {'type': 'inputImage', 'imageUrl': 'https://example.com/a.png'},
          {'type': 'inputImage', 'imageUrl': 'data:image/png;base64,$png'},
        ],
      }, media);
      expect(dynamic.media, hasLength(1));
    });

    test('never push out what the person sent', () {
      final media = CodexMedia(maxChars: 40)..keep('mine', dataUrl: 'x' * 30);
      for (var i = 0; i < 5; i++) {
        media.keepOutput('tool$i', dataUrl: 'y' * 30);
      }
      expect(media.has('mine'), isTrue);
      expect((media.has('tool3'), media.has('tool4')), (false, true));
    });
  });
}
