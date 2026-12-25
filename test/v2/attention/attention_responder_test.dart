import 'package:codewalk/shared/attention/attention.dart';
import 'package:codewalk/shared/sessions/session_activity.dart';
import 'package:codewalk/shared/sessions/session_permission_reply.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../sessions/live_fakes.dart';
import 'attention_fakes.dart';

const _one = SessionRef(
  HostId('profile_a'),
  HarnessInstanceId('profile_a'),
  'ses_one',
);

final _choices = [
  for (final (id, allows) in [('once', true), ('reject', false)])
    ApprovalChoice(
      id: id,
      label: id,
      allows: allows,
      scope: const OpenValue.known(ApprovalScope.once),
      resolutionScope: const OpenValue.known(ResolutionScope.request),
    ),
];

InteractionRequest _permission({
  String command = 'git push',
  String id = 'per_1',
}) => askOf(_one, id, subject: {'command': command}, choices: _choices);

InteractionRequest _question() => askOf(
  _one,
  'q_1',
  kind: InteractionKind.question,
  form: FormSpec(
    fields: [
      FormField(
        key: 'name',
        kind: const OpenValue.known(FormFieldKind.string),
        title: 'Which name?',
      ),
    ],
  ),
);

void main() {
  Future<AttentionRig> start(
    WidgetTester tester,
    InteractionRequest request,
  ) async {
    final rig = AttentionRig(
      tester,
      port: FakeNoticePort(surface: AttentionSurface.android)..answers = true,
      responds: true,
    );
    addTearDown(rig.dispose);
    await rig.start((rig) => [rig.row('one')]);
    await rig.activity(
      asks: {
        _one: [
          SessionAsk(
            request.kind.known!,
            request: request,
            directory: AttentionRig.work,
          ),
        ],
      },
    );
    await rig.wait();
    return rig;
  }

  /// Presses [action] and answers its lease with what waits by then.
  Future<LiveHandle?> press(
    AttentionRig rig,
    String action, {
    List<InteractionRequest> waiting = const [],
    String? input,
    SessionPermissionReplyPhase phase = SessionPermissionReplyPhase.requested,
  }) async {
    final opens = rig.directory.opens.length;
    rig.port.tap(rig.port.shown.first, action: action, input: input);
    await rig.tester.pump();
    await rig.tester.pump();
    if (rig.directory.opens.length == opens) return null;
    final handle = rig.directory.grant(_one)
      ..replyAvailable = true
      ..replyAction = (_, _) async => SessionPermissionReplyState(phase: phase);
    rig.show(handle, asks: waiting);
    await rig.wait(3);
    return handle;
  }

  testWidgets('allows once, after reading the request again', (tester) async {
    final rig = await start(tester, _permission());
    final notice = rig.port.shown.single;
    expect(
      [for (final action in notice.actions) action.id],
      ['allow', 'refuse'],
    );
    expect(notice.body, 'bash: git push');
    final handle = await press(rig, 'allow', waiting: [_permission()]);
    expect(rig.opened, ['/s/profile_a/ses_one']);
    expect(handle!.replies.single.$2, 'once');
    expect(handle.closes, 1);
    expect(rig.port.onScreen, isEmpty);
    expect(rig.told, isEmpty);
    // The same press delivered again sends nothing.
    expect(await press(rig, 'allow', waiting: [_permission()]), isNull);
  });

  testWidgets('refuses without opening the app, also locked', (tester) async {
    final rig = await start(tester, _permission());
    rig.port.isLocked = true;
    final handle = await press(
      rig,
      'refuse',
      waiting: [_permission(command: 'git push --force')],
    );
    expect(handle!.replies.single.$2, 'reject');
    expect(rig.opened, isEmpty);
    expect(rig.port.onScreen, isEmpty);
  });

  testWidgets('a refusal that was not sent says so in its place', (
    tester,
  ) async {
    final rig = await start(tester, _permission());
    await press(
      rig,
      'refuse',
      waiting: [_permission()],
      phase: SessionPermissionReplyPhase.refused,
    );
    final left = rig.port.onScreen.values.single;
    expect(left.body, 'Not sent. Open CodeWalk to answer.');
    expect(left.actions, isEmpty);
    expect(rig.told, isEmpty);
  });

  testWidgets('sends nothing locked, changed or answered', (tester) async {
    for (final (locked, waiting, message) in [
      (
        true,
        <InteractionRequest>[],
        'The answer was not sent. Answer it here.',
      ),
      (
        false,
        [_permission(command: 'rm -rf x')],
        'The request changed, so nothing was sent. Answer it here.',
      ),
      (
        false,
        [_permission(id: 'per_2')],
        'The request changed, so nothing was sent. Answer it here.',
      ),
      (false, <InteractionRequest>[], 'This was already answered.'),
    ]) {
      final rig = await start(tester, _permission());
      rig.port.isLocked = locked;
      final handle = await press(rig, 'allow', waiting: waiting);
      expect(handle?.replies ?? const [], isEmpty);
      expect(rig.told, [message]);
    }
  });

  testWidgets('a request asked again after the state is waited for', (
    tester,
  ) async {
    final rig = await start(tester, _permission());
    rig.port.tap(rig.port.shown.first, action: 'allow');
    await tester.pump();
    await tester.pump();
    final handle = rig.directory.grant(_one)
      ..replyAvailable = true
      ..replyAction = (_, _) async => const SessionPermissionReplyState(
        phase: SessionPermissionReplyPhase.requested,
      );
    rig.show(handle);
    await rig.wait(1);
    expect(rig.told, isEmpty);
    rig.show(handle, asks: [_permission()]);
    await rig.wait(1);
    expect(handle.replies.single.$2, 'once');
  });

  testWidgets('a device locked during the wait sends nothing', (tester) async {
    final rig = await start(tester, _permission());
    rig.port.tap(rig.port.shown.first, action: 'allow');
    await tester.pump();
    await tester.pump();
    rig.port.isLocked = true;
    final handle = rig.directory.grant(_one)..replyAvailable = true;
    rig.show(handle, asks: [_permission()]);
    await rig.wait(1);
    expect(handle.replies, isEmpty);
    // It stays, without the buttons this press spent.
    expect(rig.port.onScreen.values.single.actions, isEmpty);
    expect(rig.told, ['The answer was not sent. Answer it here.']);
  });

  testWidgets('a failed refusal does not bring back a settled request', (
    tester,
  ) async {
    final rig = await start(tester, _permission());
    rig.port.tap(rig.port.shown.first, action: 'refuse');
    await tester.pump();
    await rig.activity(asks: {});
    await rig.wait(30);
    expect(rig.port.onScreen, isEmpty);
  });

  testWidgets('a button that opened the app answers once', (tester) async {
    final first = await start(tester, _permission());
    final payload = attentionPayload(first.port.shown.single);
    final launched = attentionResponse(payload, action: 'allow')!;
    final rig = AttentionRig(
      tester,
      port: FakeNoticePort(surface: AttentionSurface.android)
        ..answers = true
        ..launchResponse = launched,
      responds: true,
    );
    addTearDown(rig.dispose);
    await rig.start((rig) => [rig.row('one')]);
    await rig.wait(1);
    final handle = rig.directory.grant(_one)
      ..replyAvailable = true
      ..replyAction = (_, _) async => const SessionPermissionReplyState(
        phase: SessionPermissionReplyPhase.requested,
      );
    rig.show(handle, asks: [_permission()]);
    await rig.wait(1);
    expect(handle.replies.single.$2, 'once');
  });

  testWidgets('a new connection gets its own wait for the request', (
    tester,
  ) async {
    final rig = await start(tester, _permission());
    rig.port.tap(rig.port.shown.first, action: 'allow');
    await tester.pump();
    await tester.pump();
    final handle = rig.directory.grant(_one)
      ..replyAvailable = true
      ..replyAction = (_, _) async => SessionPermissionReplyState(
        phase: SessionPermissionReplyPhase.refused,
        receipt: CommandReceipt.rejected(
          id: const CommandId('cmd_1'),
          owner: const SessionOwner(_one),
          error: ErrorInfo(
            kind: const OpenValue.known(ErrorKind.unknown),
            rawType: 'NotFoundError',
            rawMessage: '',
          ),
        ),
      );
    rig.show(handle);
    await rig.wait(1);
    rig.show(handle, stale: true);
    await rig.wait(5);
    rig.show(handle);
    await rig.wait(1);
    expect(rig.told, isEmpty);
    rig.show(handle, asks: [_permission()]);
    await rig.wait(1);
    expect(handle.replies, hasLength(1));
    // Somebody else was faster, and the state still lists it.
    expect(rig.told, ['This was already answered.']);
    expect(rig.port.onScreen, isEmpty);
  });

  testWidgets('a button that opened the app and failed leaves its notice', (
    tester,
  ) async {
    final first = await start(tester, _permission());
    final launched = attentionResponse(
      attentionPayload(first.port.shown.single),
      action: 'allow',
    )!;
    final rig = AttentionRig(
      tester,
      port: FakeNoticePort(surface: AttentionSurface.android)
        ..answers = true
        ..launchResponse = launched,
      responds: true,
    );
    addTearDown(rig.dispose);
    await rig.start((rig) => [rig.row('one')]);
    // Nobody answers the lease.
    await rig.wait(25);
    expect(rig.port.onScreen.values.single.actions, isEmpty);
    // It is followed from then on: answered, it leaves.
    Future<void> asks(List<InteractionRequest> waiting) => rig.activity(
      asks: {
        _one: [
          for (final request in waiting)
            SessionAsk(
              InteractionKind.permission,
              request: request,
              directory: AttentionRig.work,
            ),
        ],
      },
    );
    await asks([_permission()]);
    await rig.wait();
    expect(rig.port.onScreen, hasLength(1));
    await asks([]);
    await rig.wait();
    expect(rig.port.onScreen, isEmpty);
  });

  testWidgets('a lost answer is told and never sent again', (tester) async {
    final rig = await start(tester, _permission());
    final handle = await press(
      rig,
      'allow',
      waiting: [_permission()],
      phase: SessionPermissionReplyPhase.unconfirmed,
    );
    expect(handle!.replies, hasLength(1));
    expect(rig.told, ["Couldn't confirm the answer. Check it here."]);
  });

  testWidgets('a server that does not answer sends nothing', (tester) async {
    final rig = await start(tester, _permission());
    rig.port.tap(rig.port.shown.first, action: 'allow');
    await rig.wait(25);
    expect(rig.told, ['The answer was not sent. Answer it here.']);
    final late = rig.directory.grant(_one);
    await tester.pump();
    expect(late.closes, 1);
  });

  testWidgets('a typed answer goes, or is copied when it cannot', (
    tester,
  ) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final rig = await start(tester, _question());
    expect(rig.port.shown.single.actions.single.id, 'reply');
    expect(rig.port.shown.single.body, contains('Which name?'));
    await press(rig, 'reply', waiting: [_question()], input: ' Ana ');
    expect(
      rig.directory.handles.last.formReplies.single.$2.answers['name']!
          .toJson(),
      'Ana',
    );
    expect(copied, isEmpty);

    final gone = await start(tester, _question());
    await press(gone, 'reply', input: 'Ana');
    expect(copied, ['Ana']);
    expect(gone.told, ['The answer was not sent. Your text was copied.']);
  });

  testWidgets('hidden content and other systems have no buttons', (
    tester,
  ) async {
    final rig = AttentionRig(tester, responds: true);
    addTearDown(rig.dispose);
    await rig.start((rig) => [rig.row('one')]);
    Future<List<AttentionAction>> buttons(String id) async {
      await rig.activity(
        asks: {
          _one: [
            SessionAsk(
              InteractionKind.permission,
              request: _permission(id: id),
              directory: AttentionRig.work,
            ),
          ],
        },
      );
      await rig.wait();
      return rig.port.shown.last.actions;
    }

    expect(await buttons('per_1'), isEmpty);
    rig.port.answers = true;
    expect(await buttons('per_2'), hasLength(2));
    rig.preferences.setAttentionHideContent(true);
    expect(await buttons('per_3'), isEmpty);
  });
}
