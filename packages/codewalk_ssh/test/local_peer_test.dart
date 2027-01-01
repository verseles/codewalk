@TestOn('linux || mac-os')
library;

import 'dart:convert';
import 'dart:io';

import 'package:codewalk_ssh/local.dart';
import 'package:codewalk_ssh/src/local_peer.dart' show LinuxPeer;
import 'package:test/test.dart';

/// Listens on a port of its own, which it prints, and keeps what it accepts.
const _server = r'''
import ctypes, socket, sys, time
host, mode = sys.argv[1], sys.argv[2]
family = socket.AF_INET6 if ':' in host else socket.AF_INET
server = socket.socket(family)
if family == socket.AF_INET6:
    server.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, int(host != '::'))
if mode == 'shared':
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
if 'deferred' in mode or mode == 'shared':
    server.setsockopt(socket.IPPROTO_TCP, socket.TCP_DEFER_ACCEPT, 1)
if 'hidden' in mode:
    ctypes.CDLL(None).prctl(4, 0, 0, 0, 0)
server.bind((host, int(sys.argv[3])))
server.listen()
print(server.getsockname()[1], flush=True)
if mode == 'late':
    time.sleep(1)
if mode == 'never':
    time.sleep(60)
kept = []
while True:
    kept.append(server.accept()[0])
''';

Future<(int pid, int port)> _serve(
  String host, {
  String mode = 'plain',
  int port = 0,
}) async {
  final process = await Process.start('python3', [
    '-c',
    _server,
    host,
    mode,
    '$port',
  ]);
  addTearDown(process.kill);
  final line = await process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .first;
  return (process.pid, int.parse(line));
}

Future<(bool, Duration)> _ask(String host, int port, int pid) async {
  final socket = await Socket.connect(host, port);
  addTearDown(socket.destroy);
  final watch = Stopwatch()..start();
  return (await isLocalPeer(socket, pid), watch.elapsed);
}

void main() {
  for (final (listens, connects) in [
    ('127.0.0.1', '127.0.0.1'),
    ('::1', '::1'),
    ('::', '127.0.0.1'),
    ('::', '::1'),
  ]) {
    test('only who accepted it is there, $connects to $listens', () async {
      final (pid, port) = await _serve(listens);
      final (stranger, _) = await _serve(listens);
      expect((await _ask(connects, port, pid)).$1, isTrue);
      expect((await _ask(connects, port, stranger)).$1, isFalse);
    });
  }

  test('one that accepts late is waited for, but not for ever', () async {
    final (pid, port) = await _serve('127.0.0.1', mode: 'late');
    expect((await _ask('127.0.0.1', port, pid)).$1, isTrue);
    final (busy, other) = await _serve('127.0.0.1', mode: 'never');
    final (there, took) = await _ask('127.0.0.1', other, busy);
    expect(there, isFalse);
    expect(took, lessThan(const Duration(seconds: 4)));
  });

  test('a process that ended is not there', () async {
    final (_, port) = await _serve('127.0.0.1');
    final ended = await Process.start('true', const []);
    await ended.exitCode;
    expect((await _ask('127.0.0.1', port, ended.pid)).$1, isFalse);
  });

  group('on Linux', () {
    test('one that waits for the first data costs no second', () async {
      for (final host in ['127.0.0.1', '::1']) {
        final (pid, port) = await _serve(host, mode: 'deferred');
        final (stranger, _) = await _serve(host);
        final (there, took) = await _ask(host, port, pid);
        expect(there, isTrue);
        expect(took, lessThan(const Duration(milliseconds: 700)));
        expect((await _ask(host, port, stranger)).$1, isFalse);
      }
    });

    test('a port that two share is told by who got the connection', () async {
      final (one, port) = await _serve('127.0.0.1', mode: 'shared');
      final (two, _) = await _serve('127.0.0.1', mode: 'shared', port: port);
      for (var i = 0; i < 4; i++) {
        final socket = await Socket.connect('127.0.0.1', port);
        addTearDown(socket.destroy);
        final answers = await Future.wait([
          isLocalPeer(socket, one),
          isLocalPeer(socket, two),
        ]);
        expect(answers.where((there) => there), hasLength(1));
      }
    });

    test('one that hides what it holds is told by its user', () async {
      for (final mode in ['hidden', 'hidden deferred']) {
        final (pid, port) = await _serve('127.0.0.1', mode: mode);
        expect(
          () => Directory('/proc/$pid/fd').listSync(),
          throwsA(isA<PathAccessException>()),
        );
        expect((await _ask('127.0.0.1', port, pid)).$1, isTrue, reason: mode);
      }
    });

    test('another address of this computer is known too', () async {
      for (final host in ['127.0.0.2', '::']) {
        final (pid, port) = await _serve(host);
        final (stranger, _) = await _serve(host);
        final (there, took) = await _ask('127.0.0.2', port, pid);
        expect(there, isTrue);
        expect(took, lessThan(const Duration(milliseconds: 700)));
        expect((await _ask('127.0.0.2', port, stranger)).$1, isFalse);
      }
    });

    test('who listens at another address does not count', () async {
      final (pid, port) = await _serve('127.0.0.1', mode: 'deferred');
      await _serve('127.0.0.2', port: port);
      await _serve('::1', port: port);
      final (there, took) = await _ask('127.0.0.1', port, pid);
      expect(there, isTrue);
      expect(took, lessThan(const Duration(milliseconds: 700)));
    });

    group('as /proc tells it,', () {
      late Directory proc;
      late Socket socket;
      late LinuxPeer peer;
      void owner(String process, int uid) =>
          File('${proc.path}/$process/status')
            ..createSync(recursive: true)
            ..writeAsStringSync('Name:\tx\nUid:\t1\t$uid\t1\t1\n');
      setUp(() async {
        proc = Directory.systemTemp.createTempSync('cw-peer-');
        Directory('${proc.path}/net').createSync();
        Directory('${proc.path}/42/fd').createSync(recursive: true);
        owner('self', 1000);
        owner('42', 1000);
        final server = await ServerSocket.bind('127.0.0.1', 0);
        socket = await Socket.connect('127.0.0.1', server.port);
        addTearDown(() {
          socket.destroy();
          Process.runSync('chmod', ['-R', 'u+rwx', proc.path]);
          proc.deleteSync(recursive: true);
          return server.close();
        });
        peer = LinuxPeer(socket, 42, proc: proc.path);
      });

      String hex(int port) =>
          port.toRadixString(16).toUpperCase().padLeft(4, '0');
      void table({
        required String state,
        required int inode,
        int uid = 1000,
        List<int> listeners = const [],
      }) {
        String row(String from, String state, int uid, int inode) =>
            '   0: 0100007F:${hex(socket.remotePort)} $from $state '
            '00000000:00000000 00:00000000 00000000  $uid        0 $inode 1';
        File('${proc.path}/net/tcp').writeAsStringSync(
          [
            'sl',
            for (final owner in listeners) row('00000000:0000', '0A', owner, 7),
            row('0100007F:${hex(socket.port)}', state, uid, inode),
          ].join('\n'),
        );
      }

      void hold(int inode) =>
          Link('${proc.path}/42/fd/$inode').createSync('socket:[$inode]');

      test('links that are denied leave it to the user', () async {
        hold(3);
        // Listed, but not to be read.
        Process.runSync('chmod', ['400', '${proc.path}/42/fd']);
        table(state: '01', inode: 8);
        expect(await peer.look(), isTrue);
        table(state: '03', inode: 0, listeners: [1000]);
        expect(await peer.look(), isTrue);
        // The number of one that ended is another user's now.
        owner('42', 1001);
        table(state: '03', inode: 0, uid: 1001, listeners: [1001]);
        expect(await peer.look(), isNull);
        owner('42', 1000);
        // Somebody else's.
        table(state: '03', inode: 0, listeners: [1000, 1001]);
        expect(await peer.look(), isNull);
        table(state: '01', inode: 8, uid: 1001);
        expect(await peer.look(), isNull);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(await peer.look(), isFalse);
      });

      test('an older connection on the same ports is not this one', () async {
        final server = await ServerSocket.bind('127.0.0.2', 0);
        addTearDown(server.close);
        final other = await Socket.connect('127.0.0.2', server.port);
        addTearDown(other.destroy);
        String row(String from, int inode) =>
            '   0: 0200007F:${hex(other.remotePort)} $from:${hex(other.port)} '
            '01 00000000:00000000 00:00000000 00000000  1000        0 $inode 1';
        hold(3);
        File('${proc.path}/net/tcp').writeAsStringSync(
          ['sl', row('0100007F', 8), row('0200007F', 3)].join('\n'),
        );
        final peer = LinuxPeer(other, 42, proc: proc.path);
        expect(await peer.look(), isNull);
      });

      test('every listener that could take it counts', () async {
        for (final taker in [
          '0100007F',
          '00000000',
          '0' * 32,
          '0000000000000000FFFF00000100007F',
          '0000000000000000FFFF000000000000',
        ]) {
          hold(3);
          table(state: '03', inode: 0, listeners: [1000]);
          final tcp = File('${proc.path}/net/tcp');
          final mine = tcp.readAsStringSync().replaceFirst(' 7 1', ' 3 1');
          tcp.writeAsStringSync(mine);
          expect(await peer.look(), isTrue);
          tcp.writeAsStringSync(
            '$mine\n   0: $taker:${hex(socket.remotePort)} 00000000:0000 0A '
            '00000000:00000000 00:00000000 00000000  1001        0 9 1',
          );
          expect(await peer.look(), isNull, reason: taker);
          Link('${proc.path}/42/fd/3').deleteSync();
        }
      });

      test('another user is refused also when what it holds is told', () async {
        // As root reads it.
        hold(8);
        owner('42', 1001);
        table(state: '01', inode: 8, uid: 1001);
        expect(await peer.look(), isNull);
        owner('42', 1000);
        expect(await peer.look(), isNull);
        table(state: '01', inode: 8);
        expect(await peer.look(), isTrue);
      });

      test('the user is not enough when what it holds is told', () async {
        hold(3);
        table(state: '01', inode: 8);
        expect(await peer.look(), isNull);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(await peer.look(), isFalse);
      });

      test('one being accepted has time to be held', () async {
        table(state: '01', inode: 8);
        for (var i = 0; i < 4; i++) {
          expect(await peer.look(), isNull);
        }
        hold(8);
        expect(await peer.look(), isTrue);
      });
    });
  }, testOn: 'linux');
}
