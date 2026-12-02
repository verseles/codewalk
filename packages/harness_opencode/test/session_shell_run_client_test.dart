import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net_io.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

import 'project_file_reader_test.dart';

void main() {
  const harness = HarnessRef(HostId('h1'), HarnessInstanceId('i1'));
  const session = SessionRef(
    HostId('h1'),
    HarnessInstanceId('i1'),
    'ses_0123456789abcdef',
  );

  test(
    'POSTs /api/session/:id/shell with command and optional id -> 204 accepted',
    () async {
      final transport = TestTransport(
        (_) => bytesResponse(const [], status: 204),
      );
      final client = OpenCodeSessionShellRunClient(
        transport,
        harness: harness,
        connectedVersion: '2.0.22',
      );

      final outcome = await client.run(
        session: session,
        command: 'git status',
        messageId: 'msg_012345',
      );
      expect(outcome, OpenCodeSessionShellRunOutcome.accepted);
      expect(transport.requests, hasLength(1));
      expect(transport.requests.single.method, 'POST');
      expect(
        transport.requests.single.path,
        'api/session/ses_0123456789abcdef/shell',
      );
      expect(jsonDecode(utf8.decode(transport.requests.single.body!)), {
        'command': 'git status',
        'id': 'msg_012345',
      });
    },
  );

  test(
    'maps 404, 503, 401, empty command, and timeout->uncertain without retry',
    () async {
      var status = 404;
      final transport = TestTransport(
        (_) => bytesResponse(const [], status: status),
      );
      final client = OpenCodeSessionShellRunClient(
        transport,
        harness: harness,
        connectedVersion: '2.0.22',
      );

      expect(
        await client.run(session: session, command: '   '),
        OpenCodeSessionShellRunOutcome.rejected,
      );
      expect(transport.requests, isEmpty);

      expect(
        await client.run(session: session, command: 'ls'),
        OpenCodeSessionShellRunOutcome.notFound,
      );
      status = 503;
      expect(
        await client.run(session: session, command: 'ls'),
        OpenCodeSessionShellRunOutcome.unavailable,
      );
      status = 401;
      expect(
        await client.run(session: session, command: 'ls'),
        OpenCodeSessionShellRunOutcome.authRequired,
      );

      var sendCalls = 0;
      final flaky = TestTransport((_) {
        sendCalls++;
        throw const TransportException(TransportFailure.timeout);
      });
      final flakyClient = OpenCodeSessionShellRunClient(
        flaky,
        harness: harness,
        connectedVersion: '2.0.22',
      );
      expect(
        await flakyClient.run(session: session, command: 'make test'),
        OpenCodeSessionShellRunOutcome.uncertain,
      );
      expect(sendCalls, 1);
    },
  );
}
