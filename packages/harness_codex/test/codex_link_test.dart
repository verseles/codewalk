import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';
import 'package:test/test.dart';

import 'support/fake_app_server.dart';

final class _Timer implements Timer {
  _Timer(this.wait, this.run);
  final Duration wait;
  final void Function() run;
  @override
  bool isActive = true;
  @override
  int get tick => 0;
  @override
  void cancel() => isActive = false;
}

final class _Rig {
  _Rig({this.fail}) {
    link = CodexLink(
      clientVersion: '2',
      probeTimeout: const Duration(milliseconds: 20),
      now: () => DateTime.utc(2026),
      schedule: (wait, run) {
        timers.add(_Timer(wait, run));
        return timers.last;
      },
      dial: () async {
        dials++;
        if (fail case final failure?) throw failure;
        final server = FakeAppServer();
        servers.add(server);
        return (
          channel: server as ByteChannel,
          close: () async => hungUp++,
          runIcons: null,
        );
      },
    );
    link.changes.listen(phases.add);
    addTearDown(link.close);
  }

  Object? fail;
  late final CodexLink link;
  final servers = <FakeAppServer>[];
  final timers = <_Timer>[];
  final phases = <CodexLinkPhase>[];
  var dials = 0;
  var hungUp = 0;

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 5));
}

void main() {
  test('connects once, and gives its messages to everyone', () async {
    final rig = _Rig();
    final client = await rig.link.ready();
    expect(rig.link.phase, CodexLinkPhase.live);
    expect(rig.link.assessment!.version, '0.173.0');
    expect(await rig.link.ready(), same(client));
    final seen = <String>[];
    rig.link.messages.listen((m) => seen.add('one ${m.method}'));
    rig.link.messages.listen((m) => seen.add('two ${m.method}'));
    rig.servers.single.say({'method': 'a', 'params': <String, Object?>{}});
    await rig.settle();
    expect(seen, ['one a', 'two a']);
    expect((rig.dials, rig.link.generation), (1, 1));
  });

  test('comes back after a drop, later each time it fails', () async {
    final rig = _Rig();
    await rig.link.ready();
    await rig.servers.single.drop();
    await rig.settle();
    expect(rig.link.phase, CodexLinkPhase.waiting);
    expect(rig.hungUp, 1);
    rig.fail = const CodexSshException(CodexSshFailure.unreachable);
    for (var i = 0; i < 6; i++) {
      rig.timers.last.run();
      await rig.settle();
    }
    expect(rig.timers.map((t) => t.wait.inSeconds), [1, 2, 4, 8, 15, 30, 30]);
    expect(rig.link.retryAt, DateTime.utc(2026, 1, 1, 0, 0, 30));
    rig.fail = null;
    // The app came back, or someone needs it: no waiting for the timer.
    await rig.link.ready();
    expect(rig.link.phase, CodexLinkPhase.live);
    expect(rig.timers.last.isActive, isFalse);
    expect(rig.link.generation, 2);
    await rig.servers.last.drop();
    await rig.settle();
    expect(rig.timers.last.wait, const Duration(seconds: 1));
  });

  test('what cannot change by itself is not tried again', () async {
    for (final (failure, status) in [
      (CodexSshFailure.changedHostKey, EndpointStatus.identityChanged),
      (CodexSshFailure.refusedLogin, EndpointStatus.authenticationRequired),
      (CodexSshFailure.codexNotFound, EndpointStatus.harnessMissing),
    ]) {
      final rig = _Rig(fail: CodexSshException(failure));
      await rig.settle();
      expect(rig.link.phase, CodexLinkPhase.refused);
      expect(rig.link.assessment!.status, status);
      expect(rig.timers, isEmpty);
      await expectLater(rig.link.ready(), throwsA(isA<CodexCallException>()));
      expect(rig.dials, 1);
      // Coming back to the app asks again, but not for a sign-in or identity
      // that was refused: that takes the user.
      rig
        ..fail = null
        ..link.wake();
      await rig.settle();
      final needsUser = status != EndpointStatus.harnessMissing;
      expect(
        rig.link.phase,
        needsUser ? CodexLinkPhase.refused : CodexLinkPhase.live,
      );
      rig.link.wake(retryRefused: true);
      await rig.settle();
      expect(rig.link.phase, CodexLinkPhase.live);
      expect(rig.dials, 2);
    }
  });

  test('an open connection that answers nothing after a sleep is '
      'replaced', () async {
    final rig = _Rig();
    await rig.link.ready();
    rig.link.wake(resumed: true);
    await rig.settle();
    expect(rig.servers.single.frames.last['method'], 'thread/loaded/list');
    expect(rig.link.phase, CodexLinkPhase.live);
    rig.servers.single.answer = (_) => null;
    rig.link.wake(resumed: true);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(rig.link.phase, CodexLinkPhase.waiting);
    rig.timers.last.run();
    await rig.settle();
    expect(rig.link.generation, 2);
  });

  test('closing ends everything, also a connection still opening', () async {
    final gate = Completer<CodexLine>();
    final server = FakeAppServer();
    var hungUp = 0;
    final link = CodexLink(clientVersion: '2', dial: () => gate.future);
    final waiting = expectLater(
      link.ready(),
      throwsA(isA<CodexCallException>()),
    );
    await link.close();
    gate.complete((
      channel: server,
      close: () async => hungUp++,
      runIcons: null,
    ));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await waiting;
    expect(hungUp, 1);
    expect(server.closed, isTrue);
    expect(link.phase, CodexLinkPhase.closed);
  });
}
