import 'dart:math';

import 'package:codewalk/platform/sessions/prompt_outbox_store.dart';
import 'package:codewalk/shared/sessions/prompt_outbox.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_opencode/harness_opencode.dart';

import 'outbox_fakes.dart';

const _harness = HarnessRef(
  HostId('profile_host'),
  HarnessInstanceId('instance'),
);
const _session = SessionRef(
  HostId('profile_host'),
  HarnessInstanceId('instance'),
  'ses_one',
);

OpenCodePromptOutbox _outbox(
  OutboxStore store,
  OutboxTransport transport, {
  void Function(SessionRef)? onSteerAdmitted,
}) => OpenCodePromptOutbox(
  profile: EndpointProfile(
    id: _session.host.value,
    label: 'Fixture server',
    endpoint: transport.endpoint,
  ),
  store: store,
  client: OpenCodePromptClient(
    transport,
    harness: _harness,
    connectedVersion: '2.0.22',
    deadline: const Duration(milliseconds: 200),
  ),
  reader: OpenCodeSessionReader(transport, harness: _harness),
  ids: OpenCodeMessageIds(
    now: () => DateTime.utc(2026, 10, 15),
    random: Random(1),
  ),
  now: () => DateTime.utc(2026, 10, 15, 12),
  wait: (_) async {},
  onSteerAdmitted: onSteerAdmitted,
);

Future<OutboxSubmission> _submit(
  PromptOutbox outbox, {
  String command = 'cmd_1',
  Delivery delivery = Delivery.steer,
}) => outbox.submit(
  session: _session,
  commandId: CommandId(command),
  draft: PromptDraft(text: 'Hello'),
  delivery: delivery,
);

void main() {
  test('an admitted steer calls the hook once', () async {
    final server = OutboxServer();
    final calls = <SessionRef>[];
    final outbox = _outbox(
      OutboxStore(),
      server.transport,
      onSteerAdmitted: calls.add,
    );
    final sent = await _submit(outbox);
    expect(sent.entry!.state, SubmissionKind.admitted);
    expect(calls, [_session]);
  });

  test('a queued send never calls the hook', () async {
    final server = OutboxServer();
    final calls = <SessionRef>[];
    final outbox = _outbox(
      OutboxStore(),
      server.transport,
      onSteerAdmitted: calls.add,
    );
    final sent = await _submit(outbox, delivery: Delivery.queue);
    expect(sent.entry!.state, SubmissionKind.admitted);
    expect(calls, isEmpty);
  });

  test('refused and uncertain sends never call the hook', () async {
    final calls = <SessionRef>[];

    final refusedServer = OutboxServer();
    final refused = _outbox(
      OutboxStore(),
      refusedServer.transport,
      onSteerAdmitted: calls.add,
    );
    refusedServer.transport.isClosed = true;
    final refusedResult = await _submit(refused);
    expect(refusedResult.entry!.state, SubmissionKind.rejected);
    expect(calls, isEmpty);

    final uncertainServer = OutboxServer()..loseResponse = true;
    final uncertain = _outbox(
      OutboxStore(),
      uncertainServer.transport,
      onSteerAdmitted: calls.add,
    );
    final uncertainResult = await _submit(uncertain);
    expect(uncertainResult.entry!.state, SubmissionKind.uncertain);
    expect(calls, isEmpty);
  });

  test('a steer the automatic check finds admitted calls the hook', () async {
    for (final (reached, delivery, expected) in [
      // Held by the server, its answer lost.
      (true, Delivery.steer, 1),
      // Lost on the way, sent again under the same id.
      (false, Delivery.steer, 1),
      (true, Delivery.queue, 0),
      (false, Delivery.queue, 0),
    ]) {
      final calls = <SessionRef>[];
      final server = OutboxServer()
        ..reachServer = reached
        ..loseResponse = true;
      final outbox = _outbox(
        OutboxStore(),
        server.transport,
        onSteerAdmitted: calls.add,
      );
      await _submit(outbox, delivery: delivery);
      expect(calls, isEmpty);
      server
        ..reachServer = true
        ..loseResponse = false;
      final checked = await outbox.reconcile(
        _session,
        const CommandId('cmd_1'),
      );
      expect(checked.entry!.state, SubmissionKind.admitted);
      expect(calls, hasLength(expected), reason: '$reached $delivery');
    }
  });

  test('a resubmitted command never calls the hook again', () async {
    final server = OutboxServer();
    final calls = <SessionRef>[];
    final outbox = _outbox(
      OutboxStore(),
      server.transport,
      onSteerAdmitted: calls.add,
    );
    final first = await _submit(outbox);
    expect(first.sent, isTrue);
    final again = await _submit(outbox);
    expect(again.sent, isFalse);
    expect(again.entry!.state, SubmissionKind.admitted);
    expect(calls, [_session]);
    expect(server.transport.bodies, hasLength(1));
  });

  test('a completed switch to steer calls the hook once', () async {
    final server = OutboxServer();
    final calls = <SessionRef>[];
    final outbox = _outbox(
      OutboxStore(),
      server.transport,
      onSteerAdmitted: calls.add,
    );
    await _submit(outbox, delivery: Delivery.queue);
    expect(calls, isEmpty);
    final switched = await outbox.switchDelivery(
      _session,
      const CommandId('cmd_1'),
      Delivery.steer,
    );
    expect(switched.entry!.state, SubmissionKind.admitted);
    expect(switched.entry!.delivery, Delivery.steer);
    expect(calls, [_session]);
    // Already steered: nothing is sent or called again.
    await outbox.switchDelivery(
      _session,
      const CommandId('cmd_1'),
      Delivery.steer,
    );
    expect(calls, [_session]);
    // A completed switch back to queue does not trigger the move either.
    await outbox.switchDelivery(
      _session,
      const CommandId('cmd_1'),
      Delivery.queue,
    );
    expect(calls, [_session]);
  });

  test('a switch not sent or refused never calls the hook', () async {
    final calls = <SessionRef>[];

    final closedServer = OutboxServer();
    final closed = _outbox(
      OutboxStore(),
      closedServer.transport,
      onSteerAdmitted: calls.add,
    );
    await _submit(closed, delivery: Delivery.queue);
    closedServer.transport.isClosed = true;
    final notSent = await closed.switchDelivery(
      _session,
      const CommandId('cmd_1'),
      Delivery.steer,
    );
    expect(notSent.refusal, 'closed');
    expect(calls, isEmpty);

    final refusedServer = OutboxServer();
    final refused = _outbox(
      OutboxStore(),
      refusedServer.transport,
      onSteerAdmitted: calls.add,
    );
    await _submit(refused, delivery: Delivery.queue);
    refusedServer.changeAnswer = (_) =>
        outboxJson({'_tag': 'ConflictError'}, status: 409);
    final refusedResult = await refused.switchDelivery(
      _session,
      const CommandId('cmd_1'),
      Delivery.steer,
    );
    expect(refusedResult.entry!.state, SubmissionKind.admitted);
    expect(refusedResult.entry!.reason, 'ConflictError');
    expect(calls, isEmpty);
  });

  test(
    'a throwing hook leaves the record admitted and not duplicated',
    () async {
      final server = OutboxServer();
      final outbox = _outbox(
        OutboxStore(),
        server.transport,
        onSteerAdmitted: (_) => throw StateError('hook failure'),
      );
      final sent = await _submit(outbox);
      expect(sent.sent, isTrue);
      expect(sent.entry!.state, SubmissionKind.admitted);
      expect(sent.entry!.delivery, Delivery.steer);
      final again = await _submit(outbox);
      expect(again.sent, isFalse);
      expect(again.entry!.state, SubmissionKind.admitted);
      expect(server.transport.bodies, hasLength(1));
      expect(server.inbox, hasLength(1));
    },
  );
}
