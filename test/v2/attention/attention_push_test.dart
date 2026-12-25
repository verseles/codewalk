import 'package:codewalk/shared/attention/attention.dart';
import 'package:codewalk/shared/sessions/session_activity.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'attention_fakes.dart';

const _one = SessionRef(
  HostId('profile_a'),
  HarnessInstanceId('profile_a'),
  'ses_one',
);

void main() {
  testWidgets('a push and the running app alert once for one request', (
    tester,
  ) async {
    final rig = AttentionRig(tester);
    addTearDown(rig.dispose);
    await rig.start((rig) => [rig.row('one')]);
    Future<AttentionNotice> ask(String id) async {
      await rig.activity(
        asks: {
          _one: [
            SessionAsk(
              InteractionKind.permission,
              request: askOf(_one, id),
              directory: AttentionRig.work,
            ),
          ],
        },
      );
      await rig.wait();
      return rig.port.shown.last;
    }

    final first = await ask('per_1');
    expect(first.sound, isTrue);
    AttentionItem item(String id, AttentionKind kind) =>
        AttentionItem(id: id, kind: kind, session: _one, asker: _one);
    // The push that follows tells nothing new.
    final long = DateTime.utc(2100);
    expect(
      rig.attention.told(item(first.id, AttentionKind.approval), long),
      isTrue,
    );
    expect(
      rig.attention.told(
        item(attentionTurnId(_one), AttentionKind.finished),
        long,
      ),
      isFalse,
    );
    // The other way round the app takes its place in silence.
    rig.attention.pushShown(attentionAskId(_one, 'per_2'));
    final second = await ask('per_2');
    expect(second.sound, isTrue);
    expect(second.alerted, isTrue);
  });
}
