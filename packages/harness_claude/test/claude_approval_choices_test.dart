import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

const _rule = {
  'type': 'addRules',
  'rules': [
    {'toolName': 'Bash', 'ruleContent': 'git push:*'},
  ],
  'behavior': 'allow',
  'destination': 'localSettings',
};
const _edits = {
  'type': 'setMode',
  'mode': 'acceptEdits',
  'destination': 'session',
};

ClaudeJson _request(
  String tool,
  ClaudeJson input, {
  List<Object?> suggestions = const [],
  ClaudeJson more = const {},
}) => {
  'type': 'control_request',
  'request_id': 'r',
  'request': {
    'subtype': 'can_use_tool',
    'tool_name': tool,
    'input': input,
    'tool_use_id': 'tool',
    if (suggestions.isNotEmpty) 'permission_suggestions': suggestions,
    ...more,
  },
};

void main() {
  late List<SessionEvent> Function(Object) project;
  void setUpProject() {
    final events = ClaudeEvents(
      session: const SessionRef(
        HostId('host'),
        HarnessInstanceId('harness'),
        'session',
      ),
    );
    var seq = BigInt.zero;
    project = (line) => events.project(
      ClaudeFrame.parse(jsonEncode(line)),
      next: () =>
          StreamPosition(id: 'id', epoch: 'epoch', seq: seq += BigInt.one),
      receivedAt: DateTime.utc(2026),
    );
  }

  setUp(setUpProject);

  InteractionRequest open(ClaudeJson request) =>
      project(request).whereType<InteractionOpened>().single.request;
  Map<String, ApprovalChoice> choices(ClaudeJson request) => {
    for (final choice in open(request).choices) choice.id: choice,
  };
  Object? granted(ClaudeJson request, String choice) {
    final line = claudeAnswerLine(
      ClaudeFrame.parse(jsonEncode(request)) as PermissionRequest,
      ApprovalResponse(choice),
    );
    if (line == null) return 'refused';
    final body =
        ((jsonDecode(line) as ClaudeJson)['response']!
                as ClaudeJson)['response']!
            as ClaudeJson;
    expect(body['behavior'], 'allow');
    return body['updatedPermissions'];
  }

  group('what Claude Code suggests is offered (#723)', () {
    final push = _request(
      'Bash',
      {'command': 'git push'},
      suggestions: [
        _rule,
        {
          'type': 'addDirectories',
          'directories': ['/x'],
          'destination': 'session',
        },
        _edits,
      ],
    );

    test('a rule with its words, and the mode', () {
      final offered = choices(push);
      expect(offered.keys, [
        'allow',
        'allow-always',
        'allow-acceptEdits',
        'deny',
      ]);
      final rule = offered['allow-always']!;
      expect(rule.scope.known, ApprovalScope.persistentProject);
      expect(rule.scopePreview!.value, {
        'patterns': ['Bash(git push:*)'],
      });
      expect(offered['allow-acceptEdits']!.permissionPolicy, 'acceptEdits');
      expect(offered['allow-acceptEdits']!.scope.known, ApprovalScope.session);
    });

    test('each answer grants only what it says', () {
      expect(granted(push, 'allow'), isNull);
      expect(granted(push, 'allow-always'), [_rule]);
      expect(granted(push, 'allow-acceptEdits'), [_edits]);
      expect(granted(push, 'allow-auto'), 'refused');
      expect(granted(push, 'bypass'), 'refused');
    });

    test('an automatic answer still allows once', () {
      final request = open(push);
      expect(request.automaticChoice?.id, 'allow');
      expect(request.oneTimeAllow?.id, 'allow');
    });

    test('nothing is offered without a suggestion', () {
      final request = _request('Bash', {'command': 'ls'});
      expect(choices(request).keys, ['allow', 'deny']);
      expect(granted(request, 'allow-always'), 'refused');
      expect(granted(request, 'allow-acceptEdits'), 'refused');
    });

    test('a rule Claude Code found too wide is not offered', () {
      final request = _request(
        'Bash',
        {'command': 'x'},
        suggestions: [_rule],
        more: {'suppress_always_allow_rule': true},
      );
      expect(choices(request).keys, ['allow', 'deny']);
      expect(granted(request, 'allow-always'), 'refused');
    });

    for (final (why, suggestion) in [
      ('a refusal', {..._rule, 'behavior': 'deny'}),
      ('an unknown destination', {..._rule, 'destination': 'galaxy'}),
      (
        'a rule that holds a secret',
        {
          ..._rule,
          'rules': [
            {
              'toolName': 'Bash',
              'ruleContent':
                  'curl -H "Authorization: Bearer abc123def456ghi789jkl"',
            },
          ],
        },
      ),
      (
        'a rule that is not understood whole',
        {
          ..._rule,
          'rules': [
            {'toolName': 'Bash', 'ruleContent': 'ls'},
            'everything',
          ],
        },
      ),
      (
        'a mode that asks for nothing',
        {..._edits, 'mode': 'bypassPermissions'},
      ),
    ]) {
      test('$why is not offered', () {
        final request = _request(
          'Bash',
          {'command': 'x'},
          suggestions: [suggestion],
        );
        expect(choices(request).keys, ['allow', 'deny']);
        expect(granted(request, 'allow-always'), 'refused');
      });
    }
  });

  group('a plan', () {
    ClaudeJson plan({bool auto = false}) => _request(
      'ExitPlanMode',
      {'plan': 'Do it'},
      more: {'auto_mode_offered': auto, 'requires_user_interaction': true},
    );

    test('may be approved with the mode to go on in (#723)', () {
      final request = open(plan(auto: true));
      expect(request.automaticChoice, isNull);
      expect(request.choices.map((choice) => choice.id), [
        'allow',
        'allow-acceptEdits',
        'allow-auto',
        'deny',
      ]);
      expect(granted(plan(auto: true), 'allow'), isNull);
      expect(granted(plan(auto: true), 'allow-auto'), [
        {..._edits, 'mode': 'auto'},
      ]);
      expect(granted(plan(), 'allow-auto'), 'refused');
    });

    ProposedPlan? decided(
      String content, {
      bool error = false,
      bool told = true,
      ClaudeJson? request,
      Object? details,
    }) {
      project({
        'type': 'assistant',
        'uuid': 'u1',
        'session_id': 'session',
        'message': {
          'id': 'm1',
          'role': 'assistant',
          'content': [
            {
              'type': 'tool_use',
              'id': 'tool',
              'name': 'ExitPlanMode',
              'input': {if (told) 'plan': '1. Do it'},
            },
          ],
        },
      });
      if (request != null) project(request);
      final events = project({
        'type': 'user',
        'uuid': 'u2',
        'tool_use_result': ?details,
        'session_id': 'session',
        'message': {
          'role': 'user',
          'content': [
            {
              'type': 'tool_result',
              'tool_use_id': 'tool',
              'content': content,
              'is_error': error,
            },
          ],
        },
      });
      return events
          .whereType<ItemUpserted>()
          .map((e) => e.item)
          .whereType<ToolCall>()
          .last
          .proposal;
    }

    test('stays in the conversation with what became of it (#657)', () {
      final approved = decided('User has approved your plan. Start coding.')!;
      expect(approved.text, '1. Do it');
      expect(approved.decision, PlanDecision.approved);
      expect(approved.note, isNull);
    });

    test('sent back keeps the note', () {
      final refused = decided('Add tests first', error: true)!;
      expect(refused.decision, PlanDecision.refused);
      expect(refused.note, 'Add tests first');
    });

    test('sent back without a note has none', () {
      final refused = decided('Plan not approved', error: true)!;
      expect(refused.decision, PlanDecision.refused);
      expect(refused.note, isNull);
    });

    test('of an interrupted turn has no answer', () {
      final left = decided(
        "The user doesn't want to proceed with this tool use.",
        error: true,
      )!;
      expect(left.decision, isNull);
      expect(left.note, isNull);
    });

    test('refused in the terminal keeps what was said', () {
      final refused = decided(
        "The user doesn't want to proceed with this tool use. The tool use "
        'was rejected. To tell you how to proceed, the user said:\nTests first',
        error: true,
      )!;
      expect(refused.decision, PlanDecision.refused);
      expect(refused.note, 'Tests first');
    });

    test('Claude Code refused itself was sent back by nobody', () {
      for (final error in [
        '<tool_use_error>Bad input</tool_use_error>',
        'You are not in plan mode. This tool is only for exiting plan mode.',
      ]) {
        setUpProject();
        final left = decided(error, error: true)!;
        expect(left.decision, isNull, reason: error);
        expect(left.note, isNull, reason: error);
      }
    });

    test('told only by the request or the result is kept too', () {
      final refused = decided('No', error: true, told: false, request: plan())!;
      expect(refused.text, 'Do it');
      expect(refused.note, 'No');
      setUpProject();
      final approved = decided(
        'User has approved your plan.',
        told: false,
        details: {'plan': 'From the result'},
      )!;
      expect(approved.text, 'From the result');
      expect(approved.decision, PlanDecision.approved);
    });
  });
}
