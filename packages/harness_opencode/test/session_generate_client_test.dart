import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

import 'project_file_reader_test.dart';

void main() {
  const harness = HarnessRef(HostId('h'), HarnessInstanceId('oc'));
  const session = SessionRef(
    HostId('h'),
    HarnessInstanceId('oc'),
    'ses_0123456789abcdef',
  );

  test(
    'a side question is answered once, outside the history (#617)',
    () async {
      var status = 200;
      Object body = {
        'data': {'text': 'It is in lib/a.dart.', 'tokens': {}},
      };
      final transport = TestTransport(
        (_) => bytesResponse(utf8.encode(jsonEncode(body)), status: status),
      );
      final client = OpenCodeSessionGenerateClient(
        transport,
        harness: harness,
        connectedVersion: '2.5.1',
      );
      final answer = await client.ask(session: session, question: ' Where? ');
      expect(answer.outcome, OpenCodeSideQuestionOutcome.answered);
      expect(answer.text, 'It is in lib/a.dart.');
      final request = transport.requests.single;
      expect(request.method, 'POST');
      expect(request.path, 'api/session/ses_0123456789abcdef/generate');
      expect(jsonDecode(utf8.decode(request.body!)), {'prompt': 'Where?'});

      for (final (code, outcome) in [
        (404, OpenCodeSideQuestionOutcome.notFound),
        (503, OpenCodeSideQuestionOutcome.failed),
        (401, OpenCodeSideQuestionOutcome.authRequired),
      ]) {
        status = code;
        body = {};
        expect(
          (await client.ask(session: session, question: 'q')).outcome,
          outcome,
        );
      }
      status = 200;
      body = {'data': {}};
      expect(
        (await client.ask(session: session, question: 'q')).outcome,
        OpenCodeSideQuestionOutcome.failed,
      );
      expect(
        (await client.ask(session: session, question: '  ')).outcome,
        OpenCodeSideQuestionOutcome.rejected,
      );
      expect(
        (await OpenCodeSessionGenerateClient(
          transport,
          harness: harness,
          connectedVersion: '1.0.0',
        ).ask(session: session, question: 'q')).outcome,
        OpenCodeSideQuestionOutcome.unavailable,
      );
    },
  );
}
