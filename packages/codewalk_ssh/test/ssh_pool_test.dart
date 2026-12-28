import 'dart:async';
import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:dartssh2/dartssh2.dart';
// ignore: implementation_imports
import 'package:dartssh2/src/ssh_channel.dart';
import 'package:test/test.dart';

const _login = SshAccess.password(
  user: 'alice',
  password: 'secret-value',
  identity: 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAItest',
);

const _otherLogin = SshAccess.password(
  user: 'alice',
  password: 'other-secret-value',
  identity: 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAItest',
);

final class _FakeTimer implements Timer {
  _FakeTimer(this.at, this.callback, this._onCancel);
  final DateTime at;
  final void Function() callback;
  final void Function(_FakeTimer) _onCancel;
  bool _active = true;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;

  @override
  void cancel() {
    if (!_active) return;
    _active = false;
    _onCancel(this);
  }
}

final class _FakeClock {
  DateTime now = DateTime.utc(2026, 12, 28, 12, 0);
  final _timers = <_FakeTimer>[];

  Timer schedule(Duration delay, void Function() callback) {
    late final _FakeTimer timer;
    timer = _FakeTimer(now.add(delay), callback, _timers.remove);
    _timers.add(timer);
    return timer;
  }

  void advance(Duration delta) {
    now = now.add(delta);
    while (true) {
      final due = _timers.where((t) => !t.at.isAfter(now)).toList()
        ..sort((a, b) => a.at.compareTo(b.at));
      if (due.isEmpty) break;
      final next = due.first;
      _timers.remove(next);
      next._active = false;
      next.callback();
    }
  }
}

final class _FakeChannel implements SSHChannel {
  bool destroyed = false;

  @override
  void destroy() => destroyed = true;

  @override
  Never noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FakeSession implements SSHSession {
  _FakeSession();
  @override
  final _FakeChannel channel = _FakeChannel();
  final _done = Completer<void>();
  final _stdout = StreamController<Uint8List>.broadcast();
  final _stderr = StreamController<Uint8List>.broadcast();
  final _stdin = StreamController<Uint8List>();
  bool closed = false;

  @override
  int? exitCode;

  @override
  Future<void> get done => _done.future;

  @override
  Stream<Uint8List> get stdout => _stdout.stream;

  @override
  Stream<Uint8List> get stderr => _stderr.stream;

  @override
  StreamSink<Uint8List> get stdin => _stdin.sink;

  void finish([int code = 0]) {
    exitCode = code;
    if (!_done.isCompleted) _done.complete();
    unawaited(_stdout.close());
    unawaited(_stderr.close());
  }

  @override
  void close() {
    closed = true;
    finish();
  }

  @override
  Never noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FakeTransport implements SshTransport {
  final _done = Completer<void>();
  final sessions = <_FakeSession>[];
  bool closed = false;
  int verifyCalls = 0;
  bool failVerify = false;
  int refuseOpenCount = 0;
  int _open = 0;

  @override
  int get openChannels => _open;

  @override
  Future<void> get done => _done.future;

  void drop() {
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<void> close() async {
    closed = true;
    drop();
  }

  @override
  Future<void> verify(Duration timeout) async {
    verifyCalls++;
    if (failVerify || closed) {
      await close();
      throw const SshException(SshFailure.disconnected);
    }
  }

  @override
  Future<SSHSession> execute(String command, {SSHPtyConfig? pty}) async {
    if (refuseOpenCount > 0) {
      refuseOpenCount--;
      throw SSHChannelOpenError(1, 'max sessions');
    }
    final session = _FakeSession();
    sessions.add(session);
    _open++;
    unawaited(session.done.then((_) => _open = _open > 0 ? _open - 1 : 0));
    return session;
  }

  @override
  Future<SSHSession> shell({required SSHPtyConfig pty}) =>
      execute('shell', pty: pty);

  @override
  Future<SSHForwardChannel> forwardLocalUnix(String path) async {
    if (refuseOpenCount > 0) {
      refuseOpenCount--;
      throw SSHChannelOpenError(1, 'forward refused');
    }
    throw UnimplementedError();
  }

  @override
  Future<SftpClient> sftp() async => throw UnimplementedError();
}

final class _RecordingObserver implements SshObserver {
  _RecordingObserver({this.enabled = true});

  @override
  bool enabled;
  @override
  int generation = 0;
  int _seq = 0;
  final events = <SshEvent>[];
  int nextLinkCalls = 0;

  @override
  int nextLink() {
    nextLinkCalls++;
    return ++_seq;
  }

  @override
  void onEvent(SshEvent event) => events.add(event);
}

void main() {
  test('same identity coalesces concurrent dials onto one transport', () async {
    final clock = _FakeClock();
    final created = <_FakeTransport>[];
    final gate = Completer<void>();
    final pool = SshConnectionPool(
      now: () => clock.now,
      schedule: clock.schedule,
      dialer:
          ({
            required host,
            required port,
            required login,
            required timeout,
            observer,
            link,
          }) async {
            await gate.future;
            final transport = _FakeTransport();
            created.add(transport);
            return transport;
          },
    );

    final f1 = pool.connect(host: 'desk.local', port: 22, login: _login);
    final f2 = pool.connect(host: 'DESK.LOCAL', port: 0, login: _login);
    gate.complete();
    final l1 = await f1;
    final l2 = await f2;

    expect(created, hasLength(1));
    expect(sameSshTransport(l1, l2), isTrue);
    await l1.close();
    expect(created.single.closed, isFalse);
    await l2.close();
    expect(created.single.closed, isFalse);
    clock.advance(const Duration(minutes: 3));
    expect(created.single.closed, isTrue);
  });

  test('closing one lease destroys only its own channels', () async {
    final clock = _FakeClock();
    final transport = _FakeTransport();
    final pool = SshConnectionPool(
      now: () => clock.now,
      schedule: clock.schedule,
      dialer:
          ({
            required host,
            required port,
            required login,
            required timeout,
            observer,
            link,
          }) async => transport,
    );

    final a = await pool.connect(host: 'desk.local', port: 22, login: _login);
    final b = await pool.connect(host: 'desk.local', port: 22, login: _login);
    await a.start('tail-a');
    await b.start('tail-b');
    await a.close();
    // Double close is a safe no-op.
    await a.close();

    expect(transport.sessions[0].channel.destroyed, isTrue);
    expect(transport.sessions[1].channel.destroyed, isFalse);
    expect(transport.closed, isFalse);
    await expectLater(
      a.start('after-close'),
      throwsA(
        isA<SshException>().having(
          (e) => e.failure,
          'failure',
          SshFailure.disconnected,
        ),
      ),
    );
    await b.close();
    expect(transport.sessions[1].channel.destroyed, isTrue);
  });

  test(
    'background shrinks linger and probe lease does not extend idle clock',
    () async {
      final clock = _FakeClock();
      final transport = _FakeTransport();
      final pool = SshConnectionPool(
        now: () => clock.now,
        schedule: clock.schedule,
        dialer:
            ({
              required host,
              required port,
              required login,
              required timeout,
              observer,
              link,
            }) async => transport,
      );

      final work = await pool.connect(
        host: 'desk.local',
        port: 22,
        login: _login,
      );
      await work.close();
      clock.advance(const Duration(minutes: 2));
      // Health probe borrows and releases without resetting the 3 min idle clock.
      final probe = await pool.connect(
        host: 'desk.local',
        port: 22,
        login: _login,
        probe: true,
      );
      await probe.close();
      clock.advance(const Duration(minutes: 1));
      expect(transport.closed, isTrue);

      final transport2 = _FakeTransport();
      final pool2 = SshConnectionPool(
        now: () => clock.now,
        schedule: clock.schedule,
        dialer:
            ({
              required host,
              required port,
              required login,
              required timeout,
              observer,
              link,
            }) async => transport2,
      );
      final work2 = await pool2.connect(
        host: 'desk.local',
        port: 22,
        login: _login,
      );
      await work2.close();
      pool2.setForeground(false);
      clock.advance(const Duration(seconds: 20));
      expect(transport2.closed, isTrue);
    },
  );

  test('verifyAll closes dead transport once and coalesces redial', () async {
    final clock = _FakeClock();
    final created = <_FakeTransport>[];
    final pool = SshConnectionPool(
      now: () => clock.now,
      schedule: clock.schedule,
      dialer:
          ({
            required host,
            required port,
            required login,
            required timeout,
            observer,
            link,
          }) async {
            final t = _FakeTransport();
            created.add(t);
            return t;
          },
    );

    final l1 = await pool.connect(host: 'desk.local', port: 22, login: _login);
    final l2 = await pool.connect(host: 'desk.local', port: 22, login: _login);
    created.first.failVerify = true;
    await pool.verifyAll();
    await Future.wait([l1.done, l2.done]);
    expect(created.first.closed, isTrue);
    expect(pool.transportCount, 0);

    final r1 = pool.connect(host: 'desk.local', port: 22, login: _login);
    final r2 = pool.connect(host: 'desk.local', port: 22, login: _login);
    final next = await Future.wait([r1, r2]);
    expect(created, hasLength(2));
    expect(sameSshTransport(next[0], next[1]), isTrue);
    await pool.dispose();
  });

  test('retain evicts idle unsaved keys and retires held ones', () async {
    final clock = _FakeClock();
    final created = <_FakeTransport>[];
    final pool = SshConnectionPool(
      now: () => clock.now,
      schedule: clock.schedule,
      dialer:
          ({
            required host,
            required port,
            required login,
            required timeout,
            observer,
            link,
          }) async {
            final t = _FakeTransport();
            created.add(t);
            return t;
          },
    );

    final idle = await pool.connect(
      host: 'desk.local',
      port: 22,
      login: _login,
    );
    await idle.close();
    final held = await pool.connect(
      host: 'desk.local',
      port: 22,
      login: _otherLogin,
    );

    final keepKey = pool.keyFor(host: 'other.local', port: 22, login: _login)!;
    pool.retain({keepKey});
    expect(created[0].closed, isTrue);
    expect(created[1].closed, isFalse);
    await held.close();
    expect(created[1].closed, isTrue);
  });

  test('refused pre-command open retries once on overflow transport', () async {
    final clock = _FakeClock();
    final observer = _RecordingObserver();
    final created = <_FakeTransport>[];
    final pool = SshConnectionPool(
      now: () => clock.now,
      schedule: clock.schedule,
      observer: observer,
      dialer:
          ({
            required host,
            required port,
            required login,
            required timeout,
            observer,
            link,
          }) async {
            final t = _FakeTransport();
            created.add(t);
            return t;
          },
    );

    final lease = await pool.connect(
      host: 'desk.local',
      port: 22,
      login: _login,
    );
    created.first.refuseOpenCount = 1;
    final proc = await lease.start('echo ok');
    expect(created, hasLength(2));
    expect(created[1].sessions, hasLength(1));
    expect(
      observer.events.any(
        (e) => e is SshPoolEvent && e.action == SshPoolAction.overflow,
      ),
      isTrue,
    );
    expect(
      observer.events.any(
        (e) =>
            e is SshChannelOpenEvent && e.refusalStage == SshRefusalStage.open,
      ),
      isTrue,
    );
    proc.close();
    await lease.close();
    await pool.dispose();
  });

  test('disabled observer allocates no links or events', () async {
    final clock = _FakeClock();
    final observer = _RecordingObserver(enabled: false);
    final pool = SshConnectionPool(
      now: () => clock.now,
      schedule: clock.schedule,
      observer: observer,
      dialer:
          ({
            required host,
            required port,
            required login,
            required timeout,
            observer,
            link,
          }) async => _FakeTransport(),
    );

    final lease = await pool.connect(
      host: 'desk.local',
      port: 22,
      login: _login,
    );
    await lease.start('echo hi');
    await lease.close();

    expect(observer.nextLinkCalls, 0);
    expect(observer.events, isEmpty);
    await pool.dispose();
  });

  test(
    'overflow drop does not drop primary lease and respects cap of 3',
    () async {
      final clock = _FakeClock();
      final created = <_FakeTransport>[];
      final gate = Completer<void>();
      final pool = SshConnectionPool(
        now: () => clock.now,
        schedule: clock.schedule,
        dialer:
            ({
              required host,
              required port,
              required login,
              required timeout,
              observer,
              link,
            }) async {
              if (created.isNotEmpty) await gate.future;
              final t = _FakeTransport();
              created.add(t);
              return t;
            },
      );

      final lease = await pool.connect(
        host: 'desk.local',
        port: 22,
        login: _login,
      );
      var primaryDropped = false;
      unawaited(lease.done.then((_) => primaryDropped = true));
      created.first.refuseOpenCount = 4;
      final burst = [
        lease.start('c1'),
        lease.start('c2'),
        lease.start('c3'),
        lease.start('c4'),
      ];
      gate.complete();
      final results = await Future.wait(
        burst.map((f) => f.then<Object?>((p) => p, onError: (Object e) => e)),
      );
      expect(created.length, lessThanOrEqualTo(3));
      expect(results.whereType<SshProcess>().length, greaterThanOrEqualTo(2));
      // Dropping the overflow transport must not complete the healthy primary lease.
      await created[1].close();
      await Future<void>.delayed(Duration.zero);
      expect(primaryDropped, isFalse);
      await lease.close();
      await pool.dispose();
    },
  );

  test('setForeground sweeps against previous background deadline', () async {
    final clock = _FakeClock();
    final transport = _FakeTransport();
    final pool = SshConnectionPool(
      now: () => clock.now,
      schedule: clock.schedule,
      dialer:
          ({
            required host,
            required port,
            required login,
            required timeout,
            observer,
            link,
          }) async => transport,
    );
    final lease = await pool.connect(
      host: 'desk.local',
      port: 22,
      login: _login,
    );
    await lease.close();
    pool.setForeground(false);
    // Simulate frozen mobile timer: wall clock advances 25 s without firing timer.
    clock.now = clock.now.add(const Duration(seconds: 25));
    pool.setForeground(true);
    expect(transport.closed, isTrue);
    await pool.dispose();
  });

  test('retain cancels in-flight dial before it registers', () async {
    final clock = _FakeClock();
    final gate = Completer<void>();
    final transport = _FakeTransport();
    final pool = SshConnectionPool(
      now: () => clock.now,
      schedule: clock.schedule,
      dialer:
          ({
            required host,
            required port,
            required login,
            required timeout,
            observer,
            link,
          }) async {
            await gate.future;
            return transport;
          },
    );
    final pending = pool.connect(host: 'desk.local', port: 22, login: _login);
    pool.retain(const <SshPoolKey>{});
    gate.complete();
    await expectLater(
      pending,
      throwsA(
        isA<SshException>().having(
          (e) => e.failure,
          'failure',
          SshFailure.disconnected,
        ),
      ),
    );
    expect(transport.closed, isTrue);
    expect(pool.transportCount, 0);
  });

  test(
    'dynamic observer captures events on already-open leases and refreshes link',
    () async {
      final clock = _FakeClock();
      final observer = _RecordingObserver(enabled: false);
      final pool = SshConnectionPool(
        now: () => clock.now,
        schedule: clock.schedule,
        dialer:
            ({
              required host,
              required port,
              required login,
              required timeout,
              observer,
              link,
            }) async => _FakeTransport(),
      );
      final lease = await pool.connect(
        host: 'desk.local',
        port: 22,
        login: _login,
      );
      observer.enabled = true;
      pool.setObserver(observer);
      final p1 = await lease.start('cmd1');
      final link1 = observer.events.whereType<SshChannelOpenEvent>().last.link;
      expect(link1, isNotNull);
      observer.generation++;
      final p2 = await lease.start('cmd2');
      final link2 = observer.events.whereType<SshChannelOpenEvent>().last.link;
      expect(link2, isNot(equals(link1)));
      p1.close();
      p2.close();
      await lease.close();
      await pool.dispose();
    },
  );

  test('run timeout prevents executing command after overflow dial', () async {
    final clock = _FakeClock();
    final created = <_FakeTransport>[];
    final gate = Completer<void>();
    final pool = SshConnectionPool(
      now: () => clock.now,
      schedule: clock.schedule,
      dialer:
          ({
            required host,
            required port,
            required login,
            required timeout,
            observer,
            link,
          }) async {
            if (created.isNotEmpty) await gate.future;
            final t = _FakeTransport();
            created.add(t);
            return t;
          },
    );
    final lease = await pool.connect(
      host: 'desk.local',
      port: 22,
      login: _login,
    );
    created.first.refuseOpenCount = 1;
    await expectLater(
      lease.run('side-effect', timeout: const Duration(milliseconds: 20)),
      throwsA(isA<TimeoutException>()),
    );
    gate.complete();
    await Future<void>.delayed(Duration.zero);
    expect(created.length == 1 || created[1].sessions.isEmpty, isTrue);
    await lease.close();
    await pool.dispose();
  });

  test(
    'failing overflow dial with no waiter throws no uncaught error',
    () async {
      final clock = _FakeClock();
      var calls = 0;
      final pool = SshConnectionPool(
        now: () => clock.now,
        schedule: clock.schedule,
        dialer:
            ({
              required host,
              required port,
              required login,
              required timeout,
              observer,
              link,
            }) async {
              calls++;
              if (calls == 1) return _FakeTransport()..refuseOpenCount = 1;
              throw const SshException(SshFailure.unreachable);
            },
      );
      final lease = await pool.connect(
        host: 'desk.local',
        port: 22,
        login: _login,
      );
      await expectLater(
        lease.start('echo fail'),
        throwsA(
          isA<SshException>().having(
            (e) => e.failure,
            'failure',
            SshFailure.channelRefused,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      await lease.close();
      await pool.dispose();
    },
  );
}
