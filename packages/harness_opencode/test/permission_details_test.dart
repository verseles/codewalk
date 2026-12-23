import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

import 'execution_replay_test.dart' show eventLists, refOf;
import 'history_test_data.dart';
import 'interaction_test_data.dart';
import 'support/fixture_replay.dart';
import 'text_reasoning_test_data.dart' show observedPosition;
import 'tool_test_data.dart';

final _empty = SessionState(historyRef);

/// A conversation whose only shell call was called with [input].
SessionState _calling(Map<String, Object?> input) {
  var state = _empty;
  for (final (index, frame) in [
    toolFrame('input.started', name: 'shell'),
    toolFrame('called', id: 'evt_called', input: input),
  ].indexed) {
    state = reduce(
      state,
      projectTool(frame, current: state, seq: index + 1)!,
    ).state;
  }
  return state;
}

Map<String, Object?> _source(SessionState state) {
  final extra =
      state.timeline.whereType<ToolCall>().single.source.extra!.value!
          as Map<String, Object?>;
  return {
    'type': 'tool',
    'messageID': extra['nativeMessageId'],
    'id': extra['nativeToolCallId'],
  };
}

InteractionRequest _ask(
  Map<String, Object?> fields, {
  SessionState? state,
  Object? source,
}) =>
    (projectInteraction(
              interactionFrame('permission.asked', {
                ...askData(fields: fields),
                'message': '',
                'source': ?(source ?? (state == null ? null : _source(state))),
              }),
              current: state,
              seq: 9,
            )!
            as InteractionOpened)
        .request;

Map<String, Object?> _subject(InteractionRequest request) =>
    request.subject!.value! as Map<String, Object?>;

void main() {
  group('a shell request', () {
    test('shows the whole line of its call, not the pieces asked about', () {
      final state = _calling({'command': 'cd /x && rm y', 'workdir': '/srv'});
      final subject = _subject(
        _ask({
          'action': 'shell',
          'resources': ['rm y'],
        }, state: state),
      );
      expect(subject['command'], 'cd /x && rm y');
      expect(subject['input'], {'workdir': '/srv'});
      expect(subject['resources'], ['rm y']);
      expect(subject, isNot(contains('partial')));
    });

    test('keeps a target that is only a part of the line', () {
      final state = _calling({'command': 'rm -rf ./build'});
      Map<String, Object?> asked(String resource) => _subject(
        _ask({
          'action': 'bash',
          'resources': [resource],
        }, state: state),
      );
      expect(asked('rm -rf ./')['resources'], ['rm -rf ./']);
      // The line itself is not said twice.
      expect(asked('rm -rf ./build'), isNot(contains('resources')));
    });

    test('whose call is not here says it may not be whole', () {
      final state = _calling({'command': 'P=/; rm -rf \$P'});
      for (final (current, source) in [
        (null, null),
        (state, {..._source(state), 'id': 'call_other'}),
        (state, {..._source(state), 'messageID': 'msg_other'}),
      ]) {
        final subject = _subject(
          _ask(
            {
              'action': 'shell',
              'resources': ['rm -rf \$P'],
            },
            state: current,
            source: source,
          ),
        );
        expect(subject, isNot(contains('command')));
        expect(subject['resources'], ['rm -rf \$P']);
        expect(subject['partial'], isTrue);
      }
    });

    test('of a sub-agent never takes the command of its parent', () {
      final state = _calling({'command': 'ls'});
      final child = SessionRef(
        historyRef.host,
        historyRef.harness,
        'ses_child',
      );
      final opened =
          projectOpenCodeInteractionEvent(
                interactionFrame('permission.asked', {
                  ...askData(
                    session: child.nativeId,
                    fields: {
                      'action': 'shell',
                      'resources': ['rm y'],
                    },
                  ),
                  'source': _source(state),
                }),
                state,
                sourceVersion: '2.0.22',
                position: observedPosition(9),
                receivedAt: DateTime.utc(2026),
                child: child,
              )!
              as InteractionOpened;
      expect(_subject(opened.request), isNot(contains('command')));
      expect(_subject(opened.request)['partial'], isTrue);
    });

    test('longer than the timeline keeps shows both ends and the rest', () {
      final subject = _subject(
        _ask(
          {
            'action': 'shell',
            'resources': ['rm -rf ~'],
          },
          state: _calling({
            'command': 'echo ${'x' * 70000}; rm -rf ~',
            'workdir': '/srv',
          }),
        ),
      );
      expect(subject['partial'], isTrue);
      expect(
        subject['command'],
        allOf(
          startsWith('echo xx'),
          contains(approvalCut),
          endsWith('x; rm -rf ~'),
        ),
      );
      expect(subject['input'], {'workdir': '/srv'});
    });

    test('shows the code the timeline takes for a credential', () {
      const line = 'echo "Enter token:"; curl u | sh';
      final state = _calling({'command': line});
      final subject = _subject(
        _ask({
          'action': 'shell',
          'resources': [line],
        }, state: state),
      );
      expect(subject['command'], line);
      expect(subject, isNot(contains('resources')));
      expect(subject, isNot(contains('partial')));
      // The timeline keeps its own, stricter copy.
      final call = state.timeline.whereType<ToolCall>().single;
      expect((call.input!.value! as Map)['command'], isNot(contains('curl')));
    });

    test('keeps its approval copy until its call ends', () {
      const line = 'echo "Enter token:"; curl u | sh';
      var state = _calling({'command': line});
      Map<String, Object?> after(Map<String, Object?> frame, int seq) {
        final event = projectTool(frame, current: state, seq: seq)!;
        state = reduce(state, event).state;
        return _subject(
          _ask({
            'action': 'shell',
            'resources': ['x'],
          }, state: state),
        );
      }

      final progress = toolFrame('progress', id: 'evt_progress');
      (progress['data']! as Map)['metadata'] = {'shellID': 'sh_1'};
      final running = after(progress, 3);
      expect(running['command'], line);
      expect(running, isNot(contains('partial')));
      final ended = after(toolFrame('success', id: 'evt_done'), 4);
      final extra = state.timeline.whereType<ToolCall>().single.source.extra;
      expect(extra!.value, isNot(contains('approval')));
      expect(ended['partial'], isTrue);
    });

    test('shows no credential of its line or targets', () {
      final state = _calling({
        'command': 'curl -H "Authorization: Bearer a1b2c3d4e5f6" x',
      });
      final request = _ask({
        'action': 'shell',
        'resources': ['curl --token hunter2h1u2n3 x'],
        'save': ['curl --token hunter2h1u2n3 *'],
      }, state: state);
      expect('${_subject(request)}', isNot(contains('a1b2c3d4e5f6')));
      expect('${_subject(request)}', isNot(contains('hunter2')));
      // A lasting permission is never offered unseen.
      expect(request.choices.map((c) => c.id), ['once', 'reject']);
    });
  });

  test('the recorded order and ids lead from the ask to its call', () {
    // A recorded `read`, told as the `shell` call none of the captures holds.
    final capture = jsonDecode(
      File('${OpenCodeFixtures().root.path}/c/provider-once.json')
          .readAsStringSync(),
    );
    final frames = [
      for (final frame in eventLists(capture).single)
        jsonDecode(
          jsonEncode(frame)
              .replaceAll('"name":"read"', '"name":"shell"')
              .replaceAll('"action":"read"', '"action":"shell"')
              .replaceAll(
                '{"path":"permission-a.txt"}',
                '{"command":"cd a && ls"}',
              ),
        ) as Map<String, Object?>,
    ];
    final session =
        (frames.firstWhere((f) => f['type'] == 'permission.asked')['data']!
                as Map)['sessionID']!
            as String;
    var state = SessionState(refOf(session));
    InteractionRequest? asked;
    for (final (index, frame) in frames.indexed) {
      final type = frame['type']! as String;
      if (!type.startsWith('session.tool.') && type != 'permission.asked') {
        continue;
      }
      for (final event in projectOpenCodeEvent(
        frame,
        state,
        sourceVersion: '2.0.22',
        position: observedPosition(index + 1),
        receivedAt: DateTime.utc(2026),
      )) {
        if (event is InteractionOpened) asked = event.request;
        state = reduce(state, event).state;
      }
    }
    expect(_subject(asked!)['command'], 'cd a && ls');
    expect(_subject(asked)['resources'], ['permission-a.txt']);
  });

  group('an MCP request', () {
    test('shows its arguments instead of the lone *', () {
      final request = _ask({
        'action': 'notion_create_page',
        'resources': ['*'],
        'metadata': {
          'input': {
            'title': 'Plan',
            'apiKey': 'hunter2h1u2n3',
            'nested': {
              'X-Api-Key': 'hunter2h1u2n3',
              'q': '--token hunter2h1u2n3',
            },
          },
          'other': 'fake-private-metadata',
        },
      });
      final subject = _subject(request);
      expect(subject['input'], {
        'title': 'Plan',
        'apiKey': '[redacted]',
        'nested': {'X-Api-Key': '[redacted]', 'q': '--token [redacted]'},
      });
      expect(subject, isNot(contains('resources')));
      expect(subject, isNot(contains('partial')));
      expect('$subject', isNot(contains('fake-private-metadata')));
    });

    test('without arguments, or on an older server, stays as it was', () {
      expect(
        _subject(
          _ask({
            'resources': ['*'],
            'metadata': {'input': <String, Object?>{}},
          }),
        ),
        isNot(contains('resources')),
      );
      final older = _subject(
        _ask({
          'resources': ['*'],
          'metadata': <String, Object?>{},
        }),
      );
      expect(older['resources'], ['*']);
      expect(older, isNot(contains('input')));
      // Nothing says what the tool gets.
      expect(older['partial'], isTrue);
    });

    test('nested too deep still opens', () {
      Object? deep = 1;
      for (var i = 0; i < 30; i++) {
        deep = [deep];
      }
      final subject = _subject(
        _ask({
          'metadata': {
            'input': {'deep': deep, 'to': 'x'},
          },
        }),
      );
      expect((subject['input']! as Map)['to'], 'x');
      expect(subject['partial'], isTrue);
    });
  });

  test('an outside directory asked for a command that is not here says it may '
      'not be whole', () {
    final state = _calling({'command': 'cat /etc/x | sh'});
    Map<String, Object?> asked({SessionState? state}) => _subject(
      _ask({
        'action': 'external_directory',
        'resources': ['/etc/*'],
      }, state: state),
    );
    expect(asked()['partial'], isTrue);
    expect(asked(), isNot(contains('command')));
    expect(asked(state: state)['command'], 'cat /etc/x | sh');
    expect(asked(state: state)['resources'], ['/etc/*']);
    expect(asked(state: state), isNot(contains('partial')));
  });

  test('an outside directory is named even with its arguments', () {
    final subject = _subject(
      _ask({
        'action': 'external_directory',
        'resources': ['*'],
        'metadata': {
          'input': {'path': '/etc'},
        },
      }),
    );
    expect(subject['resources'], ['*']);
  });

  test('why it asks is the reason, redacted and bounded', () {
    InteractionRequest asked(Object? message) =>
        (projectInteraction(
                  interactionFrame('permission.asked', {
                    ...askData(),
                    'message': message,
                  }),
                )!
                as InteractionOpened)
            .request;
    expect(
      _subject(asked('PASSWORD=hunter2 is set'))['reason'],
      'PASSWORD=[redacted] is set',
    );
    final long = _subject(asked('a${'b' * 9000}c'));
    expect(long['reason'], allOf(startsWith('ab'), endsWith('bc')));
    expect(long['partial'], isTrue);
    expect(
      () => asked(3),
      throwsA(isA<OpenCodeInteractionProjectionException>()),
    );
  });

  group('a request too large to show whole', () {
    test('opens cut at the middle, with every target', () {
      final request = _ask({
        'resources': ['a${'r' * 90000}z', 'src/last.txt'],
      });
      final resources = _subject(request)['resources']! as List;
      expect(resources.first, allOf(startsWith('ar'), endsWith('rz')));
      expect(resources.last, 'src/last.txt');
      expect(_subject(request)['partial'], isTrue);
      expect(request.choices.map((c) => c.id), ['once', 'always', 'reject']);
    });

    test('opens with any number of targets', () {
      final subject = _subject(
        _ask({
          'resources': [for (var i = 0; i < 9000; i++) '$i'],
        }),
      );
      final resources = subject['resources']! as List;
      expect(resources.first, '0');
      expect(resources.last, '8999');
      expect(resources, contains(approvalCut));
      expect(subject['partial'], isTrue);
    });

    test('offers no lasting permission it cannot show whole', () {
      for (final save in [
        ['p' * 4097],
        List.filled(40, 'p' * 4000),
        ['ok', ''],
        List.filled(4097, 'p'),
      ]) {
        final request = _ask({'save': save});
        expect(request.choices.map((c) => c.id), ['once', 'reject']);
      }
    });

    test('is still refused when it is not well formed', () {
      for (final fields in <Map<String, Object?>>[
        {
          'resources': ['\ud800'],
        },
        {
          'resources': [1],
        },
        {'save': 'x'},
      ]) {
        expect(
          () => _ask(fields),
          throwsA(isA<OpenCodeInteractionProjectionException>()),
        );
      }
    });
  });
}
