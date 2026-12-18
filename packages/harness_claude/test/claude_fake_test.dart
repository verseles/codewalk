import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/claude_harness.dart';

final class FakeCli {
  FakeCli._(this.process, this.frames, this._done);

  static Future<FakeCli> start({
    required String sessionId,
    required Directory project,
    required Directory home,
    required Directory config,
    bool resume = false,
    Map<String, String> extraEnv = const {},
  }) async {
    final env = <String, String>{
      'HOME': home.path,
      'CLAUDE_CONFIG_DIR': config.path,
      'FAKE_CLAUDE_VERSION': '2.1.350',
      'FAKE_CLAUDE_SLOW_FIRST_DELAY': '1.0',
      'FAKE_CLAUDE_SLOW_DELAY': '0.002',
      ...extraEnv,
    };
    final args = <String>[
      '-p',
      '--input-format',
      'stream-json',
      '--output-format',
      'stream-json',
      '--verbose',
      '--include-partial-messages',
      '--replay-user-messages',
      '--permission-prompt-tool',
      'stdio',
      '--permission-mode',
      'default',
      resume ? '--resume' : '--session-id',
      sessionId,
      '--model',
      'claude-sonnet-5-5',
    ];
    final process = await Process.start(
      fakeClaudePath(),
      args,
      workingDirectory: project.path,
      environment: env,
      includeParentEnvironment: true,
    );
    final frames = <Map<String, Object?>>[];
    final done = Completer<void>();
    final stdoutSub = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            frames.add(Map<String, Object?>.from(jsonDecode(line) as Map));
          },
          onError: (Object _) {},
          onDone: () {
            if (!done.isCompleted) done.complete();
          },
        );
    final stderr = StringBuffer();
    final stderrSub = process.stderr
        .transform(utf8.decoder)
        .listen(stderr.write, onError: (Object _) {});
    final cli = FakeCli._(process, frames, done.future);
    cli._stdoutSub = stdoutSub;
    cli._stderrSub = stderrSub;
    cli._stderr = stderr;
    addTearDown(cli.dispose);
    return cli;
  }

  final Process process;
  final List<Map<String, Object?>> frames;
  final Future<void> _done;
  late final StreamSubscription<String> _stdoutSub;
  late final StreamSubscription<String> _stderrSub;
  late final StringBuffer _stderr;
  bool _closed = false;

  String get stderrText => _stderr.toString();

  List<String> get kinds => [
    for (final frame in frames)
      frame['subtype'] is String && (frame['subtype']! as String).isNotEmpty
          ? frame['subtype']! as String
          : frame['type']! as String,
  ];

  Future<void> send(Map<String, Object?> frame) async {
    process.stdin.writeln(jsonEncode(frame));
    await process.stdin.flush();
  }

  Future<void> wait(
    bool Function() condition, {
    Duration timeout = const Duration(seconds: 12),
    String reason = 'fake output',
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!condition()) {
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException(
          'Timed out waiting for $reason; kinds=$kinds stderr=$stderrText',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Map<String, Object?>? lastControlResponseFor(String requestId) {
    for (final frame in frames.reversed) {
      if (frame['type'] != 'control_response') continue;
      final envelope = frame['response'];
      if (envelope is Map && envelope['request_id'] == requestId) {
        return Map<String, Object?>.from(envelope);
      }
    }
    return null;
  }

  Future<int?> close() async {
    if (_closed) return process.exitCode;
    _closed = true;
    try {
      await process.stdin.close();
    } on Object {
      // Already closed.
    }
    try {
      final code = await process.exitCode.timeout(const Duration(seconds: 5));
      await _done.timeout(const Duration(seconds: 2), onTimeout: () {});
      return code;
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      return await process.exitCode.timeout(
        const Duration(seconds: 2),
        onTimeout: () => -1,
      );
    }
  }

  Future<void> dispose() async {
    if (!_closed) {
      try {
        process.kill(ProcessSignal.sigkill);
      } on Object {
        // Already gone.
      }
      _closed = true;
      await _done.timeout(const Duration(seconds: 2), onTimeout: () {});
    }
    try {
      await _stdoutSub.cancel();
      await _stderrSub.cancel();
    } on Object {
      // Already done.
    }
  }
}

Future<void> sendInitialize(FakeCli cli) async {
  final id = claudeUuid();
  await cli.send({
    'type': 'control_request',
    'request_id': id,
    'request': {'subtype': 'initialize'},
  });
  await cli.wait(
    () => cli.lastControlResponseFor(id) != null,
    reason: 'initialize response',
  );
}

Future<void> sendUser(
  FakeCli cli,
  String text, {
  required String sessionId,
  String? uuid,
}) => cli.send({
  'type': 'user',
  'session_id': sessionId,
  'uuid': uuid ?? claudeUuid(),
  'message': {'role': 'user', 'content': text},
  'parent_tool_use_id': null,
});

Future<Map<String, Object?>> sendControl(
  FakeCli cli,
  String subtype, [
  Map<String, Object?> params = const {},
]) async {
  final id = claudeUuid();
  await cli.send({
    'type': 'control_request',
    'request_id': id,
    'request': {...params, 'subtype': subtype},
  });
  await cli.wait(
    () => cli.lastControlResponseFor(id) != null,
    reason: '$subtype response',
  );
  return cli.lastControlResponseFor(id)!;
}

Future<Map<String, Object?>> waitRequest(FakeCli cli) async {
  while (true) {
    for (final frame in cli.frames) {
      if (frame['type'] == 'control_request' &&
          (frame['request'] as Map?)?['subtype'] == 'can_use_tool') {
        return Map<String, Object?>.from(frame);
      }
    }
    await cli.wait(
      () => cli.frames.any(
        (frame) =>
            frame['type'] == 'control_request' &&
            (frame['request'] as Map?)?['subtype'] == 'can_use_tool',
      ),
      reason: 'can_use_tool',
    );
  }
}

Future<void> answer(
  FakeCli cli,
  Map<String, Object?> request, {
  required Map<String, Object?> response,
}) async {
  final id = request['request_id']! as String;
  await cli.send({
    'type': 'control_response',
    'response': {'subtype': 'success', 'request_id': id, 'response': response},
  });
}

Future<void> waitCompleted(FakeCli cli, {int count = 1}) => cli.wait(
  () =>
      cli.frames
          .where(
            (frame) =>
                frame['type'] == 'command_lifecycle' &&
                frame['state'] == 'completed',
          )
          .length >=
      count,
  reason: 'command completed',
);

void main() {
  late Directory temp;
  late Directory home;
  late Directory config;
  late Directory project;

  setUp(() {
    Directory('/tmp/opencode').createSync(recursive: true);
    temp = Directory('/tmp/opencode').createTempSync('cc-fake-');
    home = Directory('${temp.path}/home')..createSync();
    config = Directory('${temp.path}/config')..createSync();
    project = Directory('${temp.path}/project')..createSync();
  });

  tearDown(() {
    try {
      temp.deleteSync(recursive: true);
    } on Object {
      // Best effort.
    }
  });

  Future<FakeCli> start({
    String? sessionId,
    bool resume = false,
    Map<String, String> extraEnv = const {},
  }) => FakeCli.start(
    sessionId: sessionId ?? claudeUuid(),
    project: project,
    home: home,
    config: config,
    resume: resume,
    extraEnv: extraEnv,
  );

  test('fake emits the same message kinds as the 2.1.350 recordings '
      'per scenario', () async {
    final scenarios = <String, Future<List<String>> Function()>{
      'text': () async {
        final session = claudeUuid();
        final cli = await start(sessionId: session);
        await sendInitialize(cli);
        await sendUser(cli, 'SCRIPT:text', sessionId: session);
        await waitCompleted(cli);
        final kinds = cli.kinds;
        await cli.close();
        return kinds;
      },
      'error': () async {
        final session = claudeUuid();
        final cli = await start(sessionId: session);
        await sendInitialize(cli);
        await sendUser(cli, 'SCRIPT:error', sessionId: session);
        await waitCompleted(cli);
        final kinds = cli.kinds;
        await cli.close();
        return kinds;
      },
      'controls': () async {
        final cli = await start();
        await sendInitialize(cli);
        await sendControl(cli, 'set_model', {'model': 'claude-haiku-5-5'});
        await sendControl(cli, 'set_permission_mode', {'mode': 'plan'});
        await sendControl(cli, 'get_context_usage');
        final error = await sendControl(cli, 'codewalk_unknown_request');
        expect(error['error_code'], 'unsupported_request');
        final kinds = cli.kinds;
        await cli.close();
        return kinds;
      },
      'approval-allow': () async {
        final session = claudeUuid();
        final cli = await start(sessionId: session);
        await sendInitialize(cli);
        await sendUser(cli, 'SCRIPT:sh', sessionId: session);
        final request = await waitRequest(cli);
        final input = (request['request'] as Map)['input'];
        await answer(
          cli,
          request,
          response: {'behavior': 'allow', 'updatedInput': input},
        );
        await waitCompleted(cli);
        final kinds = cli.kinds;
        await cli.close();
        return kinds;
      },
      'approval-deny': () async {
        final session = claudeUuid();
        final cli = await start(sessionId: session);
        await sendInitialize(cli);
        await sendUser(cli, 'SCRIPT:deny', sessionId: session);
        final request = await waitRequest(cli);
        await answer(
          cli,
          request,
          response: {
            'behavior': 'deny',
            'message': 'Keep the project unchanged.',
          },
        );
        await waitCompleted(cli);
        final kinds = cli.kinds;
        await cli.close();
        return kinds;
      },
      'question': () async {
        final session = claudeUuid();
        final cli = await start(sessionId: session);
        await sendInitialize(cli);
        await sendUser(cli, 'SCRIPT:ask', sessionId: session);
        final request = await waitRequest(cli);
        final input = (request['request'] as Map)['input'];
        await answer(
          cli,
          request,
          response: {
            'behavior': 'allow',
            'updatedInput': {
              ...Map<String, Object?>.from(input as Map),
              'answers': {'Which color?': 'Blue'},
            },
          },
        );
        await waitCompleted(cli);
        final kinds = cli.kinds;
        await cli.close();
        return kinds;
      },
      'plan': () async {
        final session = claudeUuid();
        final cli = await start(sessionId: session);
        await sendInitialize(cli);
        await sendControl(cli, 'set_permission_mode', {'mode': 'plan'});
        await sendUser(cli, 'SCRIPT:plan', sessionId: session);
        final request = await waitRequest(cli);
        await answer(
          cli,
          request,
          response: {'behavior': 'allow', 'updatedInput': <String, Object?>{}},
        );
        await waitCompleted(cli);
        final kinds = cli.kinds;
        await cli.close();
        return kinds;
      },
      'initialize-pending': () async {
        final session = claudeUuid();
        final cli = await start(sessionId: session);
        await sendInitialize(cli);
        await sendUser(cli, 'SCRIPT:sh', sessionId: session);
        final request = await waitRequest(cli);
        final id = claudeUuid();
        await cli.send({
          'type': 'control_request',
          'request_id': id,
          'request': {'subtype': 'initialize'},
        });
        await cli.wait(() {
          final envelope = cli.lastControlResponseFor(id);
          if (envelope == null) return false;
          final pending = envelope['pending_permission_requests'];
          return pending is List && pending.isNotEmpty;
        }, reason: 'second initialize pending');
        await answer(
          cli,
          request,
          response: {
            'behavior': 'allow',
            'updatedInput': (request['request'] as Map)['input'],
          },
        );
        await waitCompleted(cli);
        final kinds = cli.kinds;
        await cli.close();
        return kinds;
      },
      'interrupt-pending': () async {
        final session = claudeUuid();
        final cli = await start(sessionId: session);
        await sendInitialize(cli);
        await sendUser(cli, 'SCRIPT:sh', sessionId: session);
        await waitRequest(cli);
        await cli.wait(
          () => cli.frames.any(
            (frame) =>
                frame['type'] == 'stream_event' &&
                (frame['event'] as Map?)?['type'] == 'message_stop',
          ),
          reason: 'message_stop before interrupt',
        );
        final id = claudeUuid();
        await cli.send({
          'type': 'control_request',
          'request_id': id,
          'request': {'subtype': 'interrupt'},
        });
        await cli.wait(
          () => cli.frames.any(
            (frame) =>
                frame['type'] == 'command_lifecycle' &&
                frame['state'] == 'cancelled',
          ),
          reason: 'cancelled',
        );
        final kinds = cli.kinds;
        await cli.close();
        return kinds;
      },
      'interrupt': () async {
        final session = claudeUuid();
        final cli = await start(sessionId: session);
        await sendInitialize(cli);
        await sendUser(cli, 'SCRIPT:slow', sessionId: session);
        await cli.wait(
          () => cli.frames.any(
            (frame) =>
                frame['type'] == 'stream_event' &&
                (frame['event'] as Map?)?['type'] == 'content_block_delta',
          ),
          reason: 'first delta',
        );
        final id = claudeUuid();
        await cli.send({
          'type': 'control_request',
          'request_id': id,
          'request': {'subtype': 'interrupt'},
        });
        await cli.wait(
          () => cli.frames.any(
            (frame) =>
                frame['type'] == 'command_lifecycle' &&
                frame['state'] == 'cancelled',
          ),
          reason: 'cancelled',
        );
        final kinds = cli.kinds;
        await cli.close();
        return kinds;
      },
      'queue': () async {
        final session = claudeUuid();
        final cli = await start(sessionId: session);
        await sendInitialize(cli);
        await sendUser(cli, 'SCRIPT:slow', sessionId: session);
        await cli.wait(
          () => cli.frames.any(
            (frame) =>
                frame['type'] == 'stream_event' &&
                (frame['event'] as Map?)?['type'] == 'content_block_delta',
          ),
          reason: 'first delta',
        );
        final second = claudeUuid();
        final third = claudeUuid();
        cli.process.stdin.writeln(
          jsonEncode({
            'type': 'user',
            'session_id': session,
            'uuid': second,
            'message': {'role': 'user', 'content': 'SCRIPT:text queued'},
            'parent_tool_use_id': null,
          }),
        );
        cli.process.stdin.writeln(
          jsonEncode({
            'type': 'user',
            'session_id': session,
            'uuid': third,
            'message': {'role': 'user', 'content': 'SCRIPT:text cancelled'},
            'parent_tool_use_id': null,
          }),
        );
        cli.process.stdin.writeln(
          jsonEncode({
            'type': 'control_request',
            'request_id': claudeUuid(),
            'request': {
              'subtype': 'cancel_async_message',
              'message_uuid': third,
            },
          }),
        );
        await cli.process.stdin.flush();
        await waitCompleted(cli, count: 2);
        final kinds = cli.kinds;
        await cli.close();
        return kinds;
      },
      'resume': () async {
        final session = claudeUuid();
        final first = await start(sessionId: session);
        await sendInitialize(first);
        final uuid = claudeUuid();
        await sendUser(first, 'SCRIPT:text', sessionId: session, uuid: uuid);
        await waitCompleted(first);
        await first.close();
        final kindsA = first.kinds;

        final second = await start(sessionId: session, resume: true);
        await sendInitialize(second);
        await sendUser(second, 'SCRIPT:text', sessionId: session, uuid: uuid);
        await waitCompleted(second);
        final kindsB = second.kinds;
        await second.close();
        return [...kindsA, ...kindsB];
      },
    };

    for (final entry in scenarios.entries) {
      final actual = await entry.value();
      final expected = entry.key == 'resume'
          ? [
              ...fixtureKinds('resume', connection: 'a'),
              ...fixtureKinds('resume', connection: 'b'),
            ]
          : fixtureKinds(entry.key, connection: 'a');
      expect(
        actual.where((kind) => kind != 'stream_event').toList(),
        expected.where((kind) => kind != 'stream_event').toList(),
        reason: '${entry.key} kinds',
      );
      expect(
        actual.where((kind) => kind == 'stream_event').length,
        expected.where((kind) => kind == 'stream_event').length,
        reason: '${entry.key} stream_event count',
      );
      expect(actual, hasLength(expected.length), reason: '${entry.key} count');
    }
  });

  test('fake rejects an invalid input line on stderr and exits 1', () async {
    final cli = await start();
    cli.process.stdin.writeln('{not json');
    await cli.process.stdin.flush();
    final code = await cli.process.exitCode.timeout(const Duration(seconds: 5));
    expect(code, 1);
    expect(cli.stderrText, contains('Error parsing streaming input line'));
    await cli.dispose();
  });
}
