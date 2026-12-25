import 'package:codewalk/platform/notifications/attention_notices_io.dart';
import 'package:codewalk/shared/attention/attention.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records what the port asks of the plugin.
final class _Plugin implements FlutterLocalNotificationsPlugin {
  final calls = <String>[];
  void Function(NotificationResponse response)? respond;
  String? payload;

  @override
  Future<bool?> initialize({
    required InitializationSettings settings,
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
    DidReceiveBackgroundNotificationResponseCallback?
    onDidReceiveBackgroundNotificationResponse,
  }) async {
    calls.add('initialize');
    respond = onDidReceiveNotificationResponse;
    return true;
  }

  @override
  Future<void> show({
    required int id,
    String? title,
    String? body,
    NotificationDetails? notificationDetails,
    String? payload,
  }) async {
    calls.add('show $id');
    this.payload = payload;
  }

  @override
  Future<void> cancel({required int id, String? tag}) async =>
      calls.add('cancel $id $tag');

  @override
  Future<void> cancelAll() async => calls.add('cancelAll');

  @override
  Future<List<ActiveNotification>> getActiveNotifications() async => const [
    ActiveNotification(id: 1, tag: 'old'),
    ActiveNotification(id: 2, tag: 'pushed'),
  ];

  @override
  T? resolvePlatformSpecificImplementation<
    T extends FlutterLocalNotificationsPlatform
  >() => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _labels = AttentionLabels(
  open: 'Open',
  silent: 'Silent',
  kinds: {
    AttentionKind.approval: 'Approvals',
    AttentionKind.question: 'Questions',
    AttentionKind.failed: 'Errors',
    AttentionKind.finished: 'Finished',
  },
);

AttentionNotice _notice(
  String id, {
  AttentionKind kind = AttentionKind.approval,
  bool sound = true,
}) => AttentionNotice(
  id: id,
  kind: kind,
  title: 'Private title',
  body: 'Private body',
  route: '/s/server/ses_$id',
  sound: sound,
);

void main() {
  test('Android has one channel a kind, a silent one, and tags', () {
    AndroidNotificationDetails details(AttentionNotice notice) =>
        attentionNoticeDetails(
          notice,
          _labels,
          TargetPlatform.android,
        ).android!;
    final approval = details(_notice('a'));
    expect(approval.channelId, 'attention_approval');
    expect(approval.channelName, 'Approvals');
    expect(approval.importance, Importance.high);
    expect(approval.playSound, isTrue);
    expect(approval.tag, 'a');
    expect(approval.visibility, NotificationVisibility.private);
    expect(
      details(_notice('a', kind: AttentionKind.finished)).importance,
      Importance.defaultImportance,
    );
    final silent = details(_notice('a', sound: false));
    expect(silent.channelId, 'attention_silent');
    expect(silent.channelName, 'Silent');
    expect(silent.playSound, isFalse);
    expect(silent.enableVibration, isFalse);
  });

  test('the other systems play their own sound or none', () {
    final loud = _notice('a');
    final quiet = _notice('a', sound: false);
    NotificationDetails on(TargetPlatform platform, AttentionNotice notice) =>
        attentionNoticeDetails(notice, _labels, platform);
    expect(on(TargetPlatform.macOS, loud).macOS!.presentSound, isTrue);
    expect(on(TargetPlatform.macOS, quiet).macOS!.presentSound, isFalse);
    expect(on(TargetPlatform.windows, loud).windows!.audio, isNull);
    expect(on(TargetPlatform.windows, quiet).windows!.audio!.isSilent, isTrue);
    final linux = on(TargetPlatform.linux, loud).linux!;
    expect(linux.sound!.content, 'message-new-instant');
    expect(linux.suppressSound, isFalse);
    expect(linux.defaultActionName, 'Open');
    final silent = on(TargetPlatform.linux, quiet).linux!;
    expect(silent.sound, isNull);
    expect(silent.suppressSound, isTrue);
  });

  test('a payload carries ids only, and only ours is followed', () {
    final notice = _notice('a');
    final payload = attentionPayload(notice);
    expect(payload, isNot(contains('Private')));
    expect(attentionResponse(payload)?.route, '/s/server/ses_a');
    for (final other in [
      null,
      '',
      '{',
      '[]',
      '{"v":2,"route":"/s/a/b"}',
      '{"v":1,"route":"/pair"}',
      '{"v":1,"route":7}',
    ]) {
      expect(attentionResponse(other), isNull);
    }
  });

  test('Android buttons say which one and for which request', () async {
    const ask = AttentionAskRef(
      asker: SessionRef(HostId('h'), HarnessInstanceId('h'), 'ses_a'),
      request: 'per_1',
      digest: 'd',
      nonce: 'n',
      unsent: 'Not sent',
    );
    const notice = AttentionNotice(
      id: 'a',
      kind: AttentionKind.approval,
      title: 'Private title',
      body: 'Private body',
      route: '/s/server/ses_a',
      ask: ask,
      actions: [
        AttentionAction(AttentionActionKind.allow, 'Allow once'),
        AttentionAction(AttentionActionKind.refuse, 'Refuse'),
        AttentionAction(AttentionActionKind.reply, 'Reply'),
      ],
    );
    final [allow, refuse, reply] = attentionNoticeDetails(
      notice,
      _labels,
      TargetPlatform.android,
    ).android!.actions!;
    // One that opens the app has Android ask to unlock.
    expect(allow.showsUserInterface, isTrue);
    expect(reply.showsUserInterface, isTrue);
    expect(reply.inputs, hasLength(1));
    expect(refuse.showsUserInterface, isFalse);
    expect(allow.cancelNotification, isFalse);
    final payload = attentionPayload(notice);
    expect(payload, isNot(contains('Private')));
    final tap = attentionResponse(payload, action: 'reply', input: 'yes')!;
    expect((tap.id, tap.action, tap.input), ('a', 'reply', 'yes'));
    expect(tap.ask!.asker, ask.asker);
    expect(tap.ask!.nonce, 'n');
    // Without its request a button is only a tap.
    final plain = attentionPayload(_notice('a'));
    expect(attentionResponse(plain, action: 'allow')!.action, isNull);
    final android = PluginAttentionNotices(
      plugin: _Plugin(),
      platform: TargetPlatform.android,
    );
    final linux = PluginAttentionNotices(
      plugin: _Plugin(),
      platform: TargetPlatform.linux,
    );
    addTearDown(android.dispose);
    addTearDown(linux.dispose);
    expect((android.answers, linux.answers), (true, false));
  });

  test(
    'what a server pushed stays over a start and a change of server',
    () async {
      final plugin = _Plugin();
      final port = PluginAttentionNotices(
        plugin: plugin,
        platform: TargetPlatform.linux,
      );
      addTearDown(port.dispose);
      await port.prepare(_labels);
      await port.launchTap(keep: {'pushed'});
      expect(plugin.calls, ['initialize', 'cancel 1 old']);
      plugin.calls.clear();
      await port.showPushed(_notice('a'));
      await port.withdrawAll();
      expect(plugin.calls, ['show ${attentionSlot('a')}']);
      await port.cancelPushed('a');
      expect(plugin.calls.last, 'cancel ${attentionSlot('a')} a');
    },
  );

  test('what an earlier run left goes, and a tap raises the window', () async {
    final plugin = _Plugin();
    var raised = 0;
    final port = PluginAttentionNotices(
      plugin: plugin,
      platform: TargetPlatform.linux,
      raise: () async => raised++,
    );
    addTearDown(port.dispose);
    await port.prepare(_labels);
    await port.prepare(_labels);
    expect(await port.launchTap(), isNull);
    expect(plugin.calls, ['initialize', 'cancelAll']);
    await port.show(_notice('a'));
    final tapped = port.taps.first;
    plugin.respond!(
      NotificationResponse(
        notificationResponseType: NotificationResponseType.selectedNotification,
        payload: plugin.payload,
      ),
    );
    expect((await tapped).route, '/s/server/ses_a');
    expect(raised, 1);
  });

  test(
    'only shown ones are removed; Windows clears once none is left',
    () async {
      final slots = {
        for (final id in ['a', 'b']) id: attentionSlot(id),
      };
      Future<List<String>> calls(TargetPlatform platform) async {
        final plugin = _Plugin();
        final port = PluginAttentionNotices(plugin: plugin, platform: platform);
        await port.prepare(_labels);
        await port.withdraw('never shown');
        await port.show(_notice('a'));
        await port.show(_notice('b'));
        await port.withdraw('a');
        await port.withdrawAll();
        port.dispose();
        return plugin.calls.skip(1).toList();
      }

      final each = [
        'show ${slots['a']}',
        'show ${slots['b']}',
        'cancel ${slots['a']} a',
        'cancel ${slots['b']} b',
      ];
      // On Android a push may have shown one that is not known here.
      expect(await calls(TargetPlatform.android), [
        'cancel ${attentionSlot('never shown')} never shown',
        ...each,
      ]);
      expect(await calls(TargetPlatform.windows), [...each, 'cancelAll']);
    },
  );
}
