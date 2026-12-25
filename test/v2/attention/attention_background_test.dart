import 'dart:isolate';
import 'dart:ui';

import 'package:codewalk/platform/notifications/attention_background_io.dart';
import 'package:codewalk/shared/attention/attention.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

final _payload = attentionPayload(
  const AttentionNotice(
    id: 'a',
    kind: AttentionKind.approval,
    title: 'Private title',
    body: 'Private body',
    route: '/s/server/ses_a',
    ask: AttentionAskRef(
      asker: SessionRef(HostId('h'), HarnessInstanceId('h'), 'ses_a'),
      request: 'per_1',
      digest: 'd',
      nonce: 'n',
      unsent: 'Open it',
    ),
    actions: [AttentionAction(AttentionActionKind.refuse, 'Refuse')],
  ),
);

void main() {
  test('a button that does not open the app reaches it once', () async {
    final heard = <AttentionResponse>[];
    final port = AttentionBackgroundPort(heard.add);
    addTearDown(port.close);
    // It returns only once the app took it, so nothing is shown instead.
    await attentionBackgroundResponse(
      NotificationResponse(
        notificationResponseType:
            NotificationResponseType.selectedNotificationAction,
        actionId: 'refuse',
        payload: _payload,
      ),
    );
    expect(heard.single.action, 'refuse');
    expect(heard.single.ask!.request, 'per_1');
  });

  test('one the other side gave up on is not taken', () async {
    final heard = <AttentionResponse>[];
    final port = AttentionBackgroundPort(heard.add);
    addTearDown(port.close);
    final taken = ReceivePort();
    addTearDown(taken.close);
    final now = DateTime.now().millisecondsSinceEpoch;
    IsolateNameServer.lookupPortByName('cw2.attention')!
      ..send([_payload, 'refuse', now - 1, taken.sendPort])
      ..send([_payload, 'refuse', now + 60000, taken.sendPort]);
    expect(await taken.first, isTrue);
    expect(heard, hasLength(1));
  });

  test('a closed app leaves no port behind', () {
    AttentionBackgroundPort((_) {}).close();
    expect(IsolateNameServer.lookupPortByName('cw2.attention'), isNull);
  });
}
