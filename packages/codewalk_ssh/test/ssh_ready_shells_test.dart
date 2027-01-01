import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/src/ssh_connection.dart';
import 'package:codewalk_ssh/src/ssh_ready_shells.dart';
import 'package:dartssh2/dartssh2.dart';
import 'package:dartssh2/src/ssh_channel.dart';
import 'package:test/test.dart';

/// A channel whose command is a process of this computer.
final class _Session implements SSHSession {
  _Session(this._process, void Function() onDone) {
    _stdin.stream.listen((data) {
      if (losesInput) {
        unawaited(_process.stdin.close());
      } else {
        _process.stdin.add(data);
      }
    }, onDone: _process.stdin.close);
    unawaited(_process.stdin.done.then((_) {}, onError: (Object _) {}));
    unawaited(
      _process.exitCode.then((code) {
        exitCode = code < 0 ? null : code;
        onDone();
        _done.complete();
      }),
    );
  }

  final Process _process;
  final _stdin = StreamController<Uint8List>();
  final _done = Completer<void>();

  /// Whether the server ends the shell as the command arrives.
  bool losesInput = false;

  @override
  int? exitCode;
  @override
  late final SSHChannel channel = _Channel(this);
  @override
  StreamSink<Uint8List> get stdin => _stdin.sink;
  @override
  Stream<Uint8List> get stdout => _process.stdout.map(Uint8List.fromList);
  @override
  Stream<Uint8List> get stderr => _process.stderr.map(Uint8List.fromList);
  @override
  Future<void> get done => _done.future;
  @override
  Future<int?> waitForExit({Duration? timeout}) async {
    await done;
    return exitCode;
  }

  @override
  void close() => channel.destroy();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Channel implements SSHChannel {
  _Channel(this.session);
  final _Session session;
  bool destroyed = false;

  @override
  void destroy([Object? error, StackTrace? stackTrace]) {
    destroyed = true;
    session._process.kill(ProcessSignal.sigkill);
  }

  /// The server closes its side, and frees the channel, as the process ends.
  @override
  Future<void> close() {
    unawaited(session._process.stdin.close());
    return session.done;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Transport implements SshTransport {
  _Transport(this.sh);

  final List<String> sh;
  final commands = <String>[];
  final sessions = <_Session>[];
  int limit = 10;
  Completer<void>? hold;

  Iterable<String> get direct => commands.where((c) => !_waits(c));
  static bool _waits(String command) => command.contains('cw_command');

  /// The shells that still wait, or run what they were given.
  Iterable<_Session> get open => sessions.where((s) => !s._done.isCompleted);

  @override
  int openChannels = 0;
  @override
  Future<void> get done => Completer<void>().future;
  @override
  Future<void> close() async {}
  @override
  Future<void> verify(Duration timeout) async {}

  @override
  Future<SSHSession> execute(String command, {SSHPtyConfig? pty}) async {
    commands.add(command);
    if (openChannels >= limit) throw SSHChannelOpenError(1, 'no more');
    openChannels++;
    await hold?.future;
    final session = _Session(
      await Process.start(sh.first, [...sh.skip(1), '-c', command]),
      () => openChannels--,
    );
    sessions.add(session);
    return session;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory temp;
  setUp(() {
    temp = (Directory(
      '/tmp/opencode',
    )..createSync(recursive: true)).createTempSync('cw-ready-');
  });
  tearDown(() => temp.deleteSync(recursive: true));

  final shells = [
    for (final (name, sh) in [
      ('sh', ['/bin/sh']),
      ('dash', ['/usr/bin/dash']),
      ('bash', ['/usr/bin/bash']),
      ('busybox', ['/usr/bin/busybox', 'sh']),
    ])
      if (File(sh.first).existsSync()) (name, sh),
  ];

  (_Transport, SshReadyShells, DartSshConnection) connect(
    List<String> sh, {
    Duration quickOpening = Duration.zero,
    SshOverflowOpener? onRefusedRetry,
  }) {
    final transport = _Transport(sh);
    final ready = SshReadyShells(transport, quickOpening: quickOpening);
    final connection = DartSshConnection.view(
      transport,
      const Duration(seconds: 10),
      ready: ready,
      onRefusedRetry: onRefusedRetry,
    );
    addTearDown(() async {
      ready.stop();
      await connection.close();
    });
    return (transport, ready, connection);
  }

  /// Appends to a file, so a command that ran twice shows.
  final count = shellCommand(r'echo ran >> "$1"; cat', ['']);
  String counting(String name) =>
      count.replaceFirst(" ''", " '${temp.path}/$name'");
  int ran(String name) {
    final file = File('${temp.path}/$name');
    return file.existsSync() ? file.readAsLinesSync().length : 0;
  }

  Future<void> settled(_Transport transport, [int shells = 2]) async {
    for (var i = 0; i < 200 && transport.open.length != shells; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(transport.open, hasLength(shells));
  }

  for (final (name, sh) in shells) {
    test('[$name] a waiting shell runs the command as a channel of its own '
        'would', () async {
      final (transport, _, connection) = connect(sh);
      final command = shellCommand(
        'printf "%s|" "\$@"\n\n  cat\nprintf err >&2\nexit 7\n',
        ['a  b', 'q\'uote" \\n \$HOME `id`', 'line\nbreak\n', '', 'é'],
      );
      final input = [0, 10, 255, ...utf8.encode('3\nfim'), 10];
      final first = await connection.run(command, stdin: input);
      expect(transport.direct, [command]);
      for (var i = 0; i < 5; i++) {
        final next = await connection.run(command, stdin: input);
        expect(next.stdout, first.stdout);
        expect(next.stderr, first.stderr);
        expect(next.exitCode, 7);
      }
      expect(first.stdout.sublist(first.stdout.length - input.length), input);
      expect(transport.direct, [command], reason: 'one trip each');
      await settled(transport);
    });
  }

  final sh = shells.first.$2;

  test('a process started there streams and takes its input', () async {
    final (transport, _, connection) = connect(sh);
    await connection.run(shellCommand('true', []));
    final process = await connection.start(
      shellCommand('echo here; exec cat', []),
    );
    final lines = StreamIterator(
      process.stdout.cast<List<int>>().transform(utf8.decoder),
    );
    unawaited(process.stderr.drain<void>());
    expect(await lines.moveNext(), isTrue);
    expect(lines.current, 'here\n');
    process.stdin.add(utf8.encode('typed'));
    expect(await lines.moveNext(), isTrue);
    expect(lines.current, 'typed');
    await process.stdin.close();
    expect(await process.exitCode, 0);
    expect(transport.direct, hasLength(1));
  });

  test('only what shellCommand wrote goes there', () async {
    final (transport, _, connection) = connect(sh);
    await connection.run('echo hi');
    await connection.run('echo hi');
    expect(transport.commands, ['echo hi', 'echo hi']);
  });

  test('a quick link starts none for the commands after', () async {
    final (transport, _, connection) = connect(
      sh,
      quickOpening: const Duration(seconds: 30),
    );
    for (var i = 0; i < 3; i++) {
      await connection.run(counting('quick'), stdin: const []);
      await settled(transport, 0);
    }
    expect(ran('quick'), 3);
    expect(transport.direct, hasLength(3));
    expect(transport.commands, hasLength(5));
  });

  test(
    'a server that allows few channels keeps them for the commands',
    () async {
      final (transport, _, connection) = connect(sh);
      transport.limit = 2;
      for (var i = 0; i < 3; i++) {
        await connection.run(counting('few'), stdin: const []);
        await settled(transport, 0);
      }
      expect(ran('few'), 3);
      expect(transport.commands, hasLength(5));
    },
  );

  test('a refused channel takes the place of the shells that wait', () async {
    var overflows = 0;
    final (transport, _, connection) = connect(
      sh,
      onRefusedRetry: (_) async {
        overflows++;
        return null;
      },
    );
    await connection.run(shellCommand('true', []));
    await settled(transport);
    transport.limit = 2;
    // Two at once: both wait for the same channels.
    final refused = await Future.wait([
      connection.run('echo one'),
      connection.run('echo two'),
    ]);
    expect(refused.map((result) => utf8.decode(result.stdout)), [
      'one\n',
      'two\n',
    ]);
    expect(overflows, 0);
    await settled(transport, 0);
    final after = await connection.run(counting('after'), stdin: const []);
    expect(after.exitCode, 0);
    expect(ran('after'), 1);
    expect(transport.direct.last, counting('after'));
  });

  test('and of the ones that are still opening', () async {
    var overflows = 0;
    final (transport, ready, connection) = connect(
      sh,
      onRefusedRetry: (_) async {
        overflows++;
        return null;
      },
    );
    final opening = Completer<void>();
    transport
      ..limit = 2
      ..hold = opening;
    ready.fill();
    final refused = connection.run('echo direct');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    transport.hold = null;
    opening.complete();
    expect(utf8.decode((await refused).stdout), 'direct\n');
    expect(overflows, 0);
  });

  test(
    'one that was taken as the others stop still runs its command',
    () async {
      final (transport, _, connection) = connect(sh);
      await connection.run(shellCommand('true', []));
      await settled(transport);
      // The one that would replace it is refused, and that stops the rest.
      transport.limit = 2;
      final results = await Future.wait([
        connection.run(counting('taken'), stdin: const []),
        connection.run('echo direct'),
      ]);
      expect(results.map((result) => result.exitCode), [0, 0]);
      expect(ran('taken'), 1);
      expect(transport.direct, isNot(contains(counting('taken'))));
      await settled(transport, 0);
    },
  );

  test('a shell that ended while it waited gets no command', () async {
    final (transport, _, connection) = connect(sh);
    await connection.run(shellCommand('true', []));
    await settled(transport);
    for (final session in transport.open.toList()) {
      session._process.kill();
    }
    await settled(transport, 0);
    await connection.run(counting('ended'), stdin: const []);
    expect(ran('ended'), 1);
    expect(transport.direct.last, counting('ended'));
  });

  test('a shell that ends before it read the command says so, and it runs '
      'once', () async {
    final (transport, _, connection) = connect(sh);
    await connection.run(shellCommand('true', []));
    await settled(transport);
    for (final session in transport.open.toList()) {
      session.losesInput = true;
    }
    final result = await connection.run(counting('once'), stdin: const []);
    expect(result.exitCode, 0);
    expect(result.stderr, isEmpty);
    expect(ran('once'), 1);
    expect(transport.direct.last, counting('once'));
  });

  test('a command that ends as such a shell would runs once too', () async {
    final (transport, _, connection) = connect(sh);
    String command(String name) => shellCommand(
      r'''echo ran >> "$1"; echo "$0 $2" >&2; exit 75''',
      ['${temp.path}/$name', 'codewalk: no command'],
    );
    // In a channel of its own, and then in a shell that waited.
    for (final name in ['own', 'waited']) {
      final result = await connection.run(command(name), stdin: const []);
      expect(result.exitCode, 75);
      expect(utf8.decode(result.stderr), 'sh codewalk: no command\n');
      expect(ran(name), 1);
      await settled(transport);
    }
    expect(transport.direct, hasLength(1));
  });

  test('one that ends without a word is not tried again', () async {
    final (transport, _, connection) = connect(sh);
    await connection.run(shellCommand('true', []));
    final result = await connection.run(
      shellCommand(r'echo ran >> "$1"; kill -KILL $$', ['${temp.path}/killed']),
      stdin: const [],
    );
    // As a signal, or as the 137 of the shell that saw it.
    expect(result.exitCode, anyOf(isNull, 137));
    expect(ran('killed'), 1);
    expect(transport.direct, hasLength(1));
  });

  test('a timeout ends its shell and leaves the next one alone', () async {
    final (transport, _, connection) = connect(sh);
    await connection.run(shellCommand('true', []));
    await expectLater(
      connection.run(
        shellCommand('sleep 30', []),
        timeout: const Duration(milliseconds: 100),
      ),
      throwsA(isA<TimeoutException>()),
    );
    await connection.run(counting('next'), stdin: const []);
    expect(ran('next'), 1);
    expect(transport.direct, hasLength(1));
    await settled(transport);
  });

  test('a command nobody waits for anymore does not start', () async {
    final (transport, _, connection) = connect(sh);
    transport.hold = Completer<void>();
    unawaited(
      connection.run(shellCommand('true', [])).then((_) {}, onError: (_) {}),
    );
    final late = connection.run(
      counting('late'),
      timeout: const Duration(milliseconds: 50),
    );
    await expectLater(late, throwsA(isA<TimeoutException>()));
    transport.hold!.complete();
    transport.hold = null;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(ran('late'), lessThanOrEqualTo(1));
    await connection.close();
    expect(
      () => connection.run(counting('closed')),
      throwsA(isA<SshException>()),
    );
    expect(ran('closed'), 0);
  });
}
