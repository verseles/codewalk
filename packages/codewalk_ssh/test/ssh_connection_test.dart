import 'dart:async';
import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/src/ssh_connection.dart'
    show DartSshConnection, hostKeyOrder;
import 'package:dartssh2/dartssh2.dart';
import 'package:test/test.dart';

void main() {
  group('connect', () {
    const timeout = Duration(seconds: 1);
    const password = SshAccess.password(user: 'me', password: 'secret');

    test('puts the confirmed host key algorithms first', () {
      const usual = SSHAlgorithms();
      expect(hostKeyOrder(null), usual.hostkey);
      for (final (type, preferred) in [
        ('ssh-rsa', ['rsa-sha2-512', 'rsa-sha2-256']),
        ('ecdsa-sha2-nistp256', ['ecdsa-sha2-nistp256']),
      ]) {
        final key = SshHostKey.parse('$type blob');
        expect(key.toString(), '$type blob');
        expect(hostKeyOrder(key).map((algorithm) => algorithm.name), [
          ...preferred,
          for (final algorithm in usual.hostkey)
            if (!preferred.contains(algorithm.name)) algorithm.name,
        ]);
      }
    });

    test('a failed dial is unreachable', () async {
      (String, int, Duration)? address;
      await expectLater(
        SshConnection.connect(
          host: 'desk',
          port: 2200,
          login: password,
          timeout: timeout,
          dial: (host, port, limit) async {
            address = (host, port, limit);
            throw StateError('connection failed');
          },
        ),
        throwsA(_sshFailure(SshFailure.unreachable)),
      );
      expect(address, ('desk', 2200, timeout));
    });

    test('checks private key format and passphrase before dialing', () async {
      // Test data only: never used to authenticate or sign anything.
      final key = OpenSSHEd25519KeyPair(Uint8List(32), Uint8List(64), 'test');
      final encrypted = key.toPem(passphrase: 'secret', rounds: 2);
      for (final (pem, passphrase, failure) in [
        ('bad PEM', null, SshFailure.invalidPrivateKey),
        (encrypted, null, SshFailure.passphraseNeeded),
        (encrypted, '', SshFailure.passphraseNeeded),
        (encrypted, 'wrong', SshFailure.passphraseNeeded),
        (encrypted, 'secret', SshFailure.unreachable),
        (key.toPem(), 'ignored', SshFailure.unreachable),
      ]) {
        var dialed = false;
        await expectLater(
          SshConnection.connect(
            host: 'desk',
            port: 22,
            login: SshAccess.privateKey(
              user: 'me',
              privateKey: pem,
              passphrase: passphrase,
            ),
            dial: (_, _, _) async {
              dialed = true;
              throw StateError('stop at dial');
            },
          ),
          throwsA(_sshFailure(failure)),
        );
        expect(dialed, failure == SshFailure.unreachable);
      }
    });
  });

  group('channels', () {
    late _Client client;
    late SshConnection connection;

    setUp(() {
      client = _Client();
      connection = DartSshConnection(client, const Duration(seconds: 1));
    });

    test(
      'run sends bytes and EOF, and collects separate output and status',
      () async {
        final command = connection.run('echo input', stdin: [0, 128, 255]);
        expect(
          await client.session.input.stream.expand((chunk) => chunk).toList(),
          [0, 128, 255],
        );
        client.session.output.add(Uint8List.fromList([1, 2]));
        client.session.errors.add(Uint8List.fromList([3]));
        client.session.output.add(Uint8List.fromList([4]));
        client.session.finish(7);

        final result = await command;
        expect(client.command, 'echo input');
        expect(result.stdout, [1, 2, 4]);
        expect(result.stderr, [3]);
        expect(result.exitCode, 7);
      },
    );

    test('run keeps an unreported exit status null', () async {
      final command = connection.run('no status');
      client.session.finish(null);
      final result = await command;
      expect(result.exitCode, isNull);
      expect(client.session.input.isClosed, isFalse);
    });

    test('run deadline includes the time spent opening the channel', () async {
      final pending = client.pendingSession = Completer<SSHSession>();
      await expectLater(
        connection.run('late', timeout: Duration.zero),
        throwsA(isA<TimeoutException>()),
      );
      // A late failure belongs to the expired operation.
      pending.completeError(SSHChannelOpenError(1, 'refused'));
    });

    test(
      'start exposes independent streams, stdin, exit status, and kill',
      () async {
        final process = await connection.start('stream');
        final input = client.session.input.stream.toList();
        final stdout = process.stdout.toList();
        final stderr = process.stderr.toList();

        process.stdin.add([0, 255]);
        await process.stdin.close();
        client.session.output.add(Uint8List.fromList([1]));
        client.session.errors.add(Uint8List.fromList([2]));
        process.kill();
        process.close();
        client.session.finish(9);

        expect(client.command, 'stream');
        expect(client.session.signal, SSHSignal.KILL);
        expect(client.session.closed, isTrue);
        expect(await input, [
          [0, 255],
        ]);
        expect(await stdout, [
          [1],
        ]);
        expect(await stderr, [
          [2],
        ]);
        expect(await process.exitCode, 9);
      },
    );

    test(
      'shell allocates a PTY for an interactive shell or a command',
      () async {
        final terminal = await connection.shell(width: 100, height: 35);
        expect(client.command, isNull);
        expect((client.pty?.width, client.pty?.height), (100, 35));

        terminal.resize(80, 25);
        expect(client.session.dimensions, (80, 25));

        await connection.shell(width: 120, height: 40, command: 'tui');
        expect(client.command, 'tui');
        expect((client.pty?.width, client.pty?.height), (120, 40));
      },
    );

    test('channel refusals and disconnects have distinct failures', () async {
      for (final (error, failure) in [
        (SSHChannelOpenError(1, 'refused'), SshFailure.channelRefused),
        (SSHChannelRequestError('refused'), SshFailure.channelRefused),
        (SSHStateError('closed'), SshFailure.disconnected),
      ]) {
        client.error = error;
        await expectLater(
          connection.start('command'),
          throwsA(_sshFailure(failure)),
        );
      }
    });
  });
}

Matcher _sshFailure(SshFailure failure) =>
    isA<SshException>().having((e) => e.failure, 'failure', failure);

final class _Client implements SSHClient {
  final session = _Session();
  String? command;
  SSHPtyConfig? pty;
  Object? error;
  Completer<SSHSession>? pendingSession;

  @override
  Never noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<SSHSession> execute(
    String command, {
    SSHPtyConfig? pty,
    SSHX11Config? x11,
    Map<String, String>? environment,
  }) async {
    this.command = command;
    return shell(pty: pty);
  }

  @override
  Future<SSHSession> shell({
    SSHPtyConfig? pty = const SSHPtyConfig(),
    SSHX11Config? x11,
    Map<String, String>? environment,
  }) async {
    this.pty = pty;
    if (error case final failure?) throw failure;
    if (pendingSession case final pending?) return pending.future;
    return session;
  }
}

final class _Session implements SSHSession {
  final input = StreamController<Uint8List>();
  final output = StreamController<Uint8List>();
  final errors = StreamController<Uint8List>();
  final exited = Completer<int?>();

  SSHSignal? signal;
  bool closed = false;
  (int, int)? dimensions;
  @override
  int? exitCode;

  @override
  Never noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  StreamSink<Uint8List> get stdin => input.sink;
  @override
  Stream<Uint8List> get stdout => output.stream;
  @override
  Stream<Uint8List> get stderr => errors.stream;
  @override
  Future<void> get done async => exited.future;
  @override
  Future<int?> waitForExit({Duration? timeout}) => exited.future;
  @override
  void kill(SSHSignal signal) => this.signal = signal;
  @override
  void close() => closed = true;
  @override
  void resizeTerminal(
    int width,
    int height, [
    int pixelWidth = 0,
    int pixelHeight = 0,
  ]) {
    dimensions = (width, height);
  }

  void finish(int? code) {
    exitCode = code;
    unawaited(output.close());
    unawaited(errors.close());
    exited.complete(code);
  }
}
