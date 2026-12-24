import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_opencode/src/script_calls.dart';
import 'package:test/test.dart';

import 'history_projection_test.dart' show project;
import 'history_test_data.dart';
import 'tool_test_data.dart';

const _call = 'functions.execute:0';

// Shaped as OpenCode 2.6.7's codemode/tool.ts writes them.
Map<String, Object?> _row(String tool, String status, [Object? input]) => {
  'tool': tool,
  'status': status,
  'input': ?input,
};

NestedCalls? _calls(
  List<Object?> rows, {
  bool settled = true,
  int inputBudget = openCodeScriptInputLimit,
}) => openCodeScriptCalls(
  {'toolCalls': rows},
  settled: settled,
  inputBudget: inputBudget,
)?.calls;

SessionState _running() => applyTool(
  toolFrame(
    'called',
    id: 'evt_call',
    call: _call,
    input: const {'code': 'await tools.github.search_issues({})'},
  ),
  applyTool(
    toolFrame('input.started', call: _call, name: openCodeScriptTool),
    SessionState(historyRef),
    1,
  ),
  2,
);

Map<String, Object?> _frame(
  String phase,
  Map<String, Object?> metadata, {
  String id = 'evt_next',
}) {
  final frame = toolFrame(phase, id: id, call: _call);
  toolData(frame)['metadata'] = metadata;
  return frame;
}

ToolCall _only(SessionState state) => state.timeline.single as ToolCall;

List<(String, ItemStatus)> _states(NestedCalls? calls) => [
  for (final call in calls!.calls) (call.name, call.status),
];

void main() {
  test('rows become calls in order; a malformed one is skipped', () {
    final calls = _calls([
      _row('github.search_issues', 'completed', {'q': 'bug'}),
      'not a row',
      {'tool': 7, 'status': 'completed'},
      _row(' ', 'completed'),
      _row('github.get_issue', 'waiting'),
      {'status': 'completed'},
      _row('github.get_issue', 'error', 'not arguments'),
      _row('github.list', 'interrupted', const <String, Object?>{}),
      _row('github.list', 'running'),
    ])!;
    expect(_states(calls), [
      ('github.search_issues', ItemStatus.completed),
      ('github.get_issue', ItemStatus.failed),
      ('github.list', ItemStatus.interrupted),
      ('github.list', ItemStatus.interrupted),
    ]);
    expect(calls.calls.map((call) => call.index), [0, 6, 7, 8]);
    expect((calls.total, calls.failed), (4, 1));
    expect(calls.language, 'typescript');
    expect(calls.calls.first.input!.value, {'q': 'bug'});
    expect(calls.calls.skip(1).map((call) => call.input), [null, null, null]);
    expect(_calls(const []), isNull);
    expect(openCodeScriptCalls(const {'toolCalls': 'x'}), isNull);
    expect(openCodeScriptCalls(const {'jobID': 'job_1'}), isNull);
  });

  test('while it runs a script reports names and states only', () {
    final calls = _calls([
      _row('a.b', 'completed', {'q': 'bug'}),
      _row('a.c', 'running', {'q': 'bug'}),
    ], settled: false)!;
    expect(_states(calls), [
      ('a.b', ItemStatus.completed),
      ('a.c', ItemStatus.streaming),
    ]);
    expect(calls.calls.map((call) => call.input), [null, null]);
  });

  test('past the limit every failed call stays, then the earliest', () {
    final calls = _calls([
      for (var i = 0; i < 150; i++)
        _row('t.$i', i >= 100 && i < 130 ? 'error' : 'completed'),
    ])!;
    expect((calls.total, calls.failed), (150, 30));
    expect(calls.calls, hasLength(openCodeScriptCallLimit));
    expect(calls.calls.map((call) => call.index), [
      for (var i = 0; i < 34; i++) i,
      for (var i = 100; i < 130; i++) i,
    ]);
  });

  test('failed calls have the arguments budget first', () {
    final calls = _calls([
      for (var i = 0; i < 60; i++)
        _row('t.$i', i >= 50 ? 'error' : 'completed', {'text': '$i' * 5000}),
    ])!;
    expect(calls.calls, hasLength(60));
    final kept = [
      for (final call in calls.calls)
        if (call.input != null) call.index,
    ];
    expect(kept, containsAll([for (var i = 50; i < 60; i++) i]));
    expect(kept.length, lessThan(20));
    var bytes = 0;
    for (final call in calls.calls) {
      final size = utf8.encode(jsonEncode(call.input?.value)).length;
      expect(size, lessThan(3 * 1024));
      if (call.input != null) bytes += size;
    }
    expect(bytes, lessThanOrEqualTo(openCodeScriptInputLimit));
  });

  test('credentials go before anything is cut', () {
    const token = 'ghp_abcdefghijklmnopqrstuvwxyz0123456789';
    for (final pad in [900, 1000, 1010, 1020, 1030, 2020, 2040]) {
      final calls = _calls([
        _row('t.a', 'error', {
          'text': '${'x ' * (pad ~/ 2)}$token ${'y' * 4000}',
        }),
        _row('t.b', 'completed', {'authorization': 'Basic c2VjcmV0OnZhbHVl'}),
      ])!;
      final shown = jsonEncode([for (final c in calls.calls) c.input?.value]);
      for (var from = 0; from + 12 <= token.length; from++) {
        expect(shown, isNot(contains(token.substring(from, from + 12))));
      }
      expect(shown, isNot(contains('c2VjcmV0')));
      expect(shown, contains(approvalCut));
    }
    expect(
      _calls([_row('t $token', 'completed')])!.calls.single.name,
      isNot(contains('abcdef')),
    );
  });

  test('half a surrogate pair is replaced, a long or broken name bounded', () {
    final calls = _calls([
      _row('t.a', 'completed', {'text': 'cut \uD83D', 'k\uDE00': 1}),
      _row('t\n  .${'b' * 900}\uD83D', 'completed'),
    ])!;
    expect(calls.calls.first.input!.value, {
      'text': 'cut \uFFFD',
      'k\uFFFD': 1,
    });
    final name = calls.calls.last.name;
    expect(name, startsWith('t .b'));
    expect(name, endsWith('\uFFFD'));
    expect(name.length, lessThan(210));
  });

  test('progress adds and updates calls, and the same rows say nothing', () {
    var state = _running();
    expect(_only(state).nested, isNull);
    state = applyTool(
      _frame('progress', {
        'toolCalls': [
          _row('github.search_issues', 'running', {'q': 'a'}),
        ],
      }),
      state,
      3,
    );
    final first = _only(state);
    expect(_states(first.nested), [
      ('github.search_issues', ItemStatus.streaming),
    ]);
    expect(first.status.known, ItemStatus.streaming);
    expect(first.input!.value, {
      'code': 'await tools.github.search_issues({})',
    });
    expect(first.source.durability.known, Durability.durable);
    // The arguments of a row may be rewritten while the script runs.
    expect(
      projectTool(
        _frame('progress', {
          'toolCalls': [
            _row('github.search_issues', 'running', {'q': 'b'}),
          ],
          'files': const <Object?>[],
        }),
        current: state,
        seq: 4,
      ),
      isNull,
    );
    state = applyTool(
      _frame('progress', {
        'toolCalls': [
          _row('github.search_issues', 'error', {'q': 'a'}),
          _row('github.get_issue', 'running', {'n': 1}),
        ],
      }, id: 'evt_error'),
      state,
      5,
    );
    expect(_only(state).nested!.failed, 1);
    expect(_only(state).nested!.total, 2);

    // A failed call of the harness carries its last progress.
    final failed = applyTool(
      _frame('failed', {
        'toolCalls': [
          _row('github.search_issues', 'error', {'q': 'a'}),
          _row('github.get_issue', 'running', {'n': 1}),
        ],
      }, id: 'evt_failed'),
      state,
      6,
    );
    expect(_states(_only(failed).nested), [
      ('github.search_issues', ItemStatus.failed),
      ('github.get_issue', ItemStatus.interrupted),
    ]);
    expect(_only(failed).nested!.calls.last.input!.value, {'n': 1});
    // One without metadata settles what was seen.
    final bare = applyTool(
      toolFrame('failed', id: 'evt_bare', call: _call),
      state,
      6,
    );
    expect(_states(_only(bare).nested), _states(_only(failed).nested));
    // A script moved to the background reports a job and no calls.
    final background = applyTool(
      _frame('success', const {'jobID': 'job_1'}, id: 'evt_job'),
      state,
      6,
    );
    expect(_only(background).nested, isNull);
    expect(_only(background).status.known, ItemStatus.completed);
  });

  test('a successful call whose script failed is failed', () {
    Map<String, Object?> end(List<Object?> rows) => {
      'toolCalls': rows,
      'error': true,
    };
    final state = _running();
    final thrown = _only(
      applyTool(
        _frame('success', end([_row('github.get_issue', 'completed')])),
        state,
        3,
      ),
    );
    expect(thrown.status.known, ItemStatus.failed);
    expect(thrown.error, isNull);
    expect(thrown.nested!.failed, 0);
    expect(thrown.output!.value, [
      {'type': 'text', 'text': 'result'},
    ]);
    // One that did not compile called nothing.
    final uncompiled = _only(
      applyTool(_frame('success', end(const [])), state, 3),
    );
    expect(uncompiled.status.known, ItemStatus.failed);
    expect(uncompiled.nested, isNull);
    // The flag means nothing in the metadata of another tool.
    final other = toolFrame('success', id: 'evt_read');
    toolData(other)['metadata'] = <String, Object?>{'error': true};
    expect(
      _only(applyTool(other, startedTool(), 2)).status.known,
      ItemStatus.completed,
    );
  });

  test('history gives the same calls as the live end', () {
    final rows = [
      _row('github.search_issues', 'completed', {'q': 'bug'}),
      _row('github.get_issue', 'error', {'authorization': 'secret-value'}),
      _row('github.list', 'running'),
    ];
    for (final (phase, status, error) in [
      ('success', 'completed', false),
      ('success', 'completed', true),
      ('failed', 'error', false),
    ]) {
      final metadata = {'toolCalls': rows, if (error) 'error': true};
      final live = _only(applyTool(_frame(phase, metadata), _running(), 3));
      final read =
          project([
                assistant('a', [
                  toolBlock(
                    _call,
                    status,
                    name: openCodeScriptTool,
                    input: const {'code': 'x'},
                    metadata: metadata,
                  ),
                ], completed: true),
              ]).single
              as ToolCall;
      expect(read.nested, live.nested);
      expect(read.status, live.status);
      expect(read.nested!.calls.first.input!.value, {'q': 'bug'});
    }
  });

  test('a session opened mid-run reads the calls, and its end re-reads', () {
    final read =
        project([
              assistant('a', [
                toolBlock(
                  _call,
                  'running',
                  name: openCodeScriptTool,
                  input: const {'code': 'x'},
                  metadata: {
                    'toolCalls': [
                      _row('github.search_issues', 'running', {'q': 'bug'}),
                    ],
                  },
                ),
              ]),
            ]).single
            as ToolCall;
    expect(read.nested!.calls.single.status, ItemStatus.streaming);
    expect(read.nested!.calls.single.input, isNull);
    final state = residentState(read);
    expect(
      projectTool(
        _frame('progress', {
          'toolCalls': [_row('github.search_issues', 'completed')],
        }),
        current: state,
        seq: 2,
      ),
      isNull,
    );
    expect(
      projectTool(
        _frame('success', {
          'toolCalls': [_row('github.search_issues', 'completed')],
        }),
        current: state,
        seq: 3,
      ),
      isA<ResyncRequired>(),
    );
  });

  test('a page keeps the names of every call past its arguments budget', () {
    final items = project([
      for (var i = 0; i < 12; i++)
        assistant('m$i', [
          toolBlock(
            '$_call$i',
            'completed',
            name: openCodeScriptTool,
            input: const {'code': 'x'},
            metadata: {
              'toolCalls': [
                for (var j = 0; j < 64; j++)
                  _row('t.$j', 'completed', {'text': 'z' * 1900}),
              ],
            },
          ),
        ], completed: true),
    ]).cast<ToolCall>();
    int kept(ToolCall item) =>
        item.nested!.calls.where((call) => call.input != null).length;
    expect(items.map((item) => item.nested!.calls.length).toSet(), {64});
    expect(kept(items.first), greaterThan(10));
    expect(kept(items.last), 0);
  });
}
