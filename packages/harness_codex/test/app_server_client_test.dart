import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';
import 'package:test/test.dart';

import 'support/fake_app_server.dart';
import 'support/recordings.dart';

Future<CodexAppServerClient> connect(FakeAppServer server) =>
    CodexAppServerClient.connect(server, clientVersion: '2.38.0');

Matcher failsWith(CodexCallFailure failure) => throwsA(
  isA<CodexCallException>().having((e) => e.failure, 'failure', failure),
);

void main() {
  test('introduces CodeWalk and reads the server version', () async {
    final server = FakeAppServer();
    final client = await connect(server);
    addTearDown(client.close);
    expect(client.serverVersion, '0.173.0');
    expect(server.frames.map((f) => f['method']), [
      'initialize',
      'initialized',
    ]);
    expect(server.frames.first['params'], {
      'clientInfo': {
        'name': 'codewalk',
        'title': 'CodeWalk',
        'version': '2.38.0',
      },
      'capabilities': {
        'experimentalApi': true,
        'optOutNotificationMethods': ['item/commandExecution/outputDelta'],
      },
    });
  });

  for (final chunk in [0, 1, 7]) {
    test('every recorded frame arrives whole and in order, in pieces of '
        '$chunk', () async {
      final server = FakeAppServer(chunk: chunk);
      final client = await connect(server);
      addTearDown(client.close);
      final recorded = [
        for (final line in recording('approvals'))
          if (!line.sent && line.client == 'b' && line.frame['method'] != null)
            line.frame,
      ];
      final seen = client.messages.take(recorded.length).toList();
      recorded.forEach(server.say);
      final messages = await seen;
      expect(
        [for (final m in messages) (m.method, m.params)],
        [for (final f in recorded) (f['method'], f['params'])].map(
          (e) => isA<(String, Map<String, Object?>)>()
              .having((m) => m.$1, 'method', e.$1)
              .having((m) => m.$2, 'params', e.$2),
        ),
      );
      expect(messages.whereType<CodexServerRequest>(), isNotEmpty);
    });
  }

  test('a request is answered under the id it came with', () async {
    final server = FakeAppServer();
    final client = await connect(server);
    addTearDown(client.close);
    final asked = client.messages.first;
    server.say({'id': 'r-1', 'method': 'item/x/requestApproval', 'params': {}});
    client.reply(await asked as CodexServerRequest, {'decision': 'accept'});
    await Future<void>.delayed(Duration.zero);
    expect(server.frames.last, {
      'id': 'r-1',
      'result': {'decision': 'accept'},
    });
  });

  test('tells a missing method from a refusal, as 0.173 answers', () async {
    final errors = {
      for (final name in ['catalog', 'steer-and-queue'])
        for (final line in recording(name))
          if (line.frame['error'] case final Map<String, Object?> error)
            error['message'].toString().split(' ').take(3).join(' '): error,
    };
    final server = FakeAppServer();
    final client = await connect(server);
    addTearDown(client.close);
    Map<String, Object?>? next;
    server.answer = (call) => {'id': call['id'], 'error': next};
    Future<Object?> call(String method) => client.call(method, const {});

    next = errors.values.firstWhere(
      (e) => '${e['message']}'.contains('codewalk/noSuchMethod'),
    );
    await expectLater(
      call('codewalk/noSuchMethod'),
      failsWith(CodexCallFailure.unsupported),
    );
    // The same words about a value inside a known method are a refusal.
    await expectLater(call('turn/start'), failsWith(CodexCallFailure.refused));
    next = errors.values.firstWhere(
      (e) => '${e['message']}'.contains('expected active turn'),
    );
    await expectLater(call('turn/steer'), failsWith(CodexCallFailure.refused));
    next = {'code': -32601, 'message': 'Method not found'};
    await expectLater(call('x'), failsWith(CodexCallFailure.unsupported));
  });

  test('a lost connection leaves the calls in flight unanswered', () async {
    final server = FakeAppServer();
    final client = await connect(server);
    server.answer = (_) => null;
    final ended = client.messages.toList();
    final call = expectLater(
      client.call('turn/start', const {}),
      failsWith(CodexCallFailure.unanswered),
    );
    await Future<void>.delayed(Duration.zero);
    await server.drop();
    await call;
    await client.done;
    expect(await ended, isEmpty);
    expect(server.closed, isTrue);
    await expectLater(
      client.call('turn/start', const {}),
      failsWith(CodexCallFailure.disconnected),
    );
  });

  test('closing while a burst is being read is quiet', () async {
    final server = FakeAppServer();
    final client = await connect(server);
    final seen = <String>[];
    client.messages.listen((message) {
      seen.add(message.method);
      unawaited(client.close());
    });
    for (var i = 0; i < 5; i++) {
      server.say({'method': 'm$i', 'params': <String, Object?>{}});
    }
    await client.done;
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(seen, isNotEmpty);
  });

  test('an error of another shape is still a refusal', () async {
    final server = FakeAppServer();
    final client = await connect(server);
    addTearDown(client.close);
    server.answer = (call) => {'id': call['id'], 'error': 'boom'};
    await expectLater(
      client.call('x', const {}),
      failsWith(CodexCallFailure.refused),
    );
  });

  test('a frame completed exactly at its end is read at once', () async {
    final server = FakeAppServer();
    final client = await connect(server);
    addTearDown(client.close);
    final first = client.messages.first;
    final text = utf8.encode('{"method":"whole","params":{}}');
    final frame = [0x81, text.length, ...text];
    server
      ..raw(frame.sublist(0, 10))
      ..raw(frame.sublist(10));
    expect((await first.timeout(const Duration(seconds: 1))).method, 'whole');
  });

  test('a call without an answer ends by itself, and a late one is '
      'ignored', () async {
    final server = FakeAppServer();
    final client = await connect(server);
    addTearDown(client.close);
    server.answer = (_) => null;
    await expectLater(
      client.call('a', const {}, timeout: const Duration(milliseconds: 20)),
      failsWith(CodexCallFailure.unanswered),
    );
    server
      ..say({'id': server.frames.last['id'], 'result': {}})
      ..answer = (call) => {
        'id': call['id'],
        'result': {'fine': true},
      };
    expect(await client.call('b', const {}), {'fine': true});
  });

  group('the WebSocket', () {
    test('joins fragments, answers pings and takes big messages', () async {
      final server = FakeAppServer(chunk: 4096);
      final client = await connect(server);
      addTearDown(client.close);
      final two = client.messages.take(2).toList();
      final text = utf8.encode('{"method":"a","params":{"t":"é"}}');
      server
        ..wire(1, text.sublist(0, 28), last: false)
        ..wire(9, [1, 2, 3])
        ..wire(0, text.sublist(28))
        ..say({
          'method': 'big',
          'params': {'t': 'x' * 200000},
        });
      final messages = await two;
      expect(messages.first.params['t'], 'é');
      expect(messages.last.params['t'], hasLength(200000));
      expect(server.pongs, [
        [1, 2, 3],
      ]);
      client.reply(const CodexServerRequest('m', {}, 1, order: 0), {
        't': 'y' * 70000,
      });
      await Future<void>.delayed(Duration.zero);
      expect((server.frames.last['result']! as Map)['t'], hasLength(70000));
    });

    test('a refused upgrade, a masked or an extended frame, and an end '
        'close it', () async {
      final refused = FakeAppServer(status: '403 Forbidden');
      await expectLater(connect(refused), throwsA(isException));
      expect(refused.closed, isTrue);
      for (final bytes in [
        [0x81, 0x81, 0, 0, 0, 0, 65],
        [0xC1, 0x01, 65],
        [0x80, 0x01, 65],
        [0x88, 0x00],
        [0x81, 127, 0, 0, 0, 1, 0, 0, 0, 0],
        [0x81, 0x01, 0xff],
      ]) {
        final server = FakeAppServer();
        final client = await connect(server);
        server.raw(bytes);
        await client.done.timeout(const Duration(seconds: 2));
        expect(server.closed, isTrue, reason: '$bytes');
      }
    });
  });

  test('finds the socket in what a login shell printed', () {
    expect(
      codexSocketPath(
        'Welcome {user}!\n{\n  "status": "running",\n'
        '  "socketPath": "/home/u/.codex/app-server-control/a.sock"\n}\n',
      ),
      '/home/u/.codex/app-server-control/a.sock',
    );
    for (final output in ['', '{}', 'no {', '{"socketPath":"relative"}']) {
      expect(codexSocketPath(output), isNull, reason: output);
    }
  });

  test('no message carries a key, a password or the server\'s words', () {
    expect(
      '${const CodexCallException(CodexCallFailure.refused, 'm', 'secret')}',
      isNot(contains('secret')),
    );
    expect(
      '${const SshAccess.password(user: 'user', password: 'secret')}',
      isNot(contains('secret')),
    );
    expect(SshHostKey.parse('ssh-ed25519 QUJD').toString(), 'ssh-ed25519 QUJD');
    expect(SshHostKey.parse('nonsense'), isNull);
  });
}
