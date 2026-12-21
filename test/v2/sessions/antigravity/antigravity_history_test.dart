import 'package:codewalk/platform/sessions/antigravity/antigravity_history_source.dart';
import 'package:codewalk/shared/sessions/session_history_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

import 'antigravity_rig.dart';

void main() {
  test('history is one replay page with no older cursor', () async {
    final harness = AgyHarness();
    addTearDown(harness.dispose);
    const id = 's-history';
    harness.writeSession(
      id: id,
      cwd: harness.project,
      title: 'Saved title',
      messages: [
        {'role': 'user', 'text': 'FIRST'},
        {'role': 'assistant', 'text': 'ANSWER'},
      ],
    );
    final runs = AntigravityRuns(shell: harness.shell);
    await runs.own(id, harness.project);
    final source = AntigravityHistorySource(
      antigravityProfile,
      antigravityCredential,
      antigravityTestRef(id),
      servers: serversFor(harness),
    );
    addTearDown(source.close);
    final result = await source.read().result;
    expect(result.session, antigravityTestRef(id));
    expect(result.version, '1.6.1');
    expect(result.page.nextCursor, isNull);
    expect(result.page.items.whereType<UserInput>().map((i) => i.text), [
      'FIRST',
    ]);
    expect(
      result.page.items.whereType<AssistantText>().map((i) => i.text),
      contains('ANSWER'),
    );
    await expectLater(
      source.read(cursor: 'older').result,
      throwsA(
        isA<SessionHistoryException>().having(
          (e) => e.failure,
          'failure',
          SessionHistoryFailure.invalidCursor,
        ),
      ),
    );

    final missing = AntigravityHistorySource(
      antigravityProfile,
      antigravityCredential,
      antigravityTestRef('s-missing'),
      servers: serversFor(harness),
    );
    await expectLater(
      missing.read().result,
      throwsA(
        isA<SessionHistoryException>().having(
          (e) => e.failure,
          'failure',
          SessionHistoryFailure.notFound,
        ),
      ),
    );
    missing.close();

    final wrongHarness = AntigravityHistorySource(
      antigravityProfile,
      antigravityCredential,
      SessionRef(
        const HostId('other_host'),
        antigravityTestHarness.harness,
        id,
      ),
      servers: serversFor(harness),
    );
    await expectLater(
      wrongHarness.read().result,
      throwsA(
        isA<SessionHistoryException>().having(
          (e) => e.failure,
          'failure',
          SessionHistoryFailure.incompatibleResponse,
        ),
      ),
    );
    wrongHarness.close();

    final bad = AntigravityHistorySource(
      antigravityProfile,
      EndpointCredential(kind: EndpointAuthKind.sshLogin, secret: 'bad'),
      antigravityTestRef(id),
      servers: serversFor(harness),
    );
    await expectLater(
      bad.read().result,
      throwsA(
        isA<SessionHistoryException>().having(
          (e) => e.failure,
          'failure',
          SessionHistoryFailure.authenticationRequired,
        ),
      ),
    );
    bad.close();

    final unreachable = AntigravityHistorySource(
      antigravityProfile,
      antigravityCredential,
      antigravityTestRef(id),
      servers: serversFor(
        harness,
        connect: (_, _) async =>
            throw const SshException(SshFailure.unreachable),
      ),
    );
    await expectLater(
      unreachable.read().result,
      throwsA(
        isA<SessionHistoryException>().having(
          (e) => e.failure,
          'failure',
          SessionHistoryFailure.connection,
        ),
      ),
    );
    unreachable.close();
  });
}
