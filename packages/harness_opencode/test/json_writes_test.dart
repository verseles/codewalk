import 'dart:async';

import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/src/json_writes.dart';
import 'package:test/test.dart';

import 'support/scripted_transport.dart';

void main() {
  Future<OpenCodeWriteAnswer> post(
    ScriptedTransport transport, {
    int expected = 200,
    Duration deadline = const Duration(seconds: 20),
  }) => OpenCodeJsonWrites(transport).send(
    method: 'POST',
    path: ['api', 'mcp', 'a b/c', 'connect'],
    query: {'location[directory]': '/w x'},
    body: {'code': 'private'},
    expected: expected,
    deadline: deadline,
  );

  test('one request, with each segment and value encoded', () async {
    final transport = ScriptedTransport((_) => answer({'data': 1}));
    final result = await post(transport);
    expect(result.state, OpenCodeWriteState.accepted);
    expect(result.json, {'data': 1});
    expect(transport.asked, [
      'POST api/mcp/a%20b%2Fc/connect?location%5Bdirectory%5D=%2Fw+x',
    ]);
    expect('$result', isNot(contains('private')));
  });

  test('the answer decides, and nothing is sent twice', () async {
    for (final (response, expected, state) in [
      (noContent(), 204, OpenCodeWriteState.accepted),
      (answer({'message': 'no'}, status: 400), 204, OpenCodeWriteState.refused),
      (answer('', status: 404), 204, OpenCodeWriteState.refused),
      (answer('', status: 408), 204, OpenCodeWriteState.uncertain),
      (answer('', status: 503), 204, OpenCodeWriteState.uncertain),
      (answer('', status: 302), 204, OpenCodeWriteState.uncertain),
      // A page is no route, a garbled answer may be of a done write.
      (page(), 200, OpenCodeWriteState.refused),
      (page(), 204, OpenCodeWriteState.refused),
      (answer('{'), 200, OpenCodeWriteState.uncertain),
    ]) {
      final transport = ScriptedTransport((_) => response);
      final result = await post(transport, expected: expected);
      expect(result.state, state, reason: '${response.statusCode} $expected');
      expect(transport.requests, hasLength(1));
    }
  });

  test('a lost answer is uncertain; what never left is not sent', () async {
    for (final (failure, state) in [
      (TransportFailure.connection, OpenCodeWriteState.uncertain),
      (TransportFailure.timeout, OpenCodeWriteState.uncertain),
      // It closed under a request already on its way.
      (TransportFailure.closed, OpenCodeWriteState.uncertain),
      (TransportFailure.invalidTarget, OpenCodeWriteState.notSent),
    ]) {
      final transport = ScriptedTransport(
        (_) => throw TransportException(failure),
      );
      expect((await post(transport)).state, state, reason: '$failure');
      expect(transport.requests, hasLength(1));
    }
    final slow = ScriptedTransport(
      (_) => Completer<TransportResponse>().future,
    );
    final result = await post(slow, deadline: const Duration(milliseconds: 5));
    expect(result.state, OpenCodeWriteState.uncertain);
    final closed = ScriptedTransport((_) => noContent())..close();
    expect((await post(closed)).state, OpenCodeWriteState.notSent);
    expect(closed.requests, isEmpty);
  });

  test('a refusal keeps the server words without secrets', () async {
    final secret = 'sk-${'a1B2c3D4' * 20}';
    final transport = ScriptedTransport(
      (_) => answer({
        'message':
            'Failed at https://mcp.test/x?token=abc123#frag '
            '${'.' * 200} password=$secret',
      }, status: 400),
    );
    final reason = (await post(transport)).reason!;
    expect(reason, startsWith('Failed at https://mcp.test/x '));
    expect(reason, isNot(contains('abc123')));
    // The secret crosses the cut, and no part of it is left.
    expect(reason, isNot(contains('a1B2')));
    expect(reason.length, lessThanOrEqualTo(300));
  });
}
