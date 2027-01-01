import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'local_windows.dart';

/// How long the other end may take to be told, as when its program is busy and
/// has not accepted the connection yet.
const _patience = Duration(seconds: 2);

/// Whether process [pid] is at the other end of [socket], a connection to
/// this computer. False when the system does not tell. Where Linux hides what
/// [pid] holds, any process of this same user will do.
Future<bool> isLocalPeer(Socket socket, int pid) async {
  try {
    if (Platform.isWindows) return await WindowsHost.isPeer(socket, pid);
    final Future<bool?> Function(Duration left) look;
    if (Platform.isLinux) {
      final peer = LinuxPeer(socket, pid);
      look = (_) => peer.look();
    } else if (Platform.isMacOS) {
      look = (left) => _macPeer(socket, pid, left);
    } else {
      return false;
    }
    final watch = Stopwatch()..start();
    var pause = 10;
    while (true) {
      final left = _patience - watch.elapsed;
      if (left <= Duration.zero) return false;
      if (await look(left) case final answer?) return answer;
      await Future<void>.delayed(Duration(milliseconds: pause));
      pause = min(pause * 2, 100);
    }
  } on IOException {
    return false;
  }
}

/// Reads the connections of this app's own network, where the other end of a
/// loopback connection always is. Those of `/proc/<pid>/net` could be another
/// network's, with the same addresses and ports.
final class LinuxPeer {
  LinuxPeer(Socket socket, this.pid, {this.proc = '/proc'})
    : _port = ':${_hexPort(socket.remotePort)}',
      _ends = _pairs(socket);

  final int pid;
  final String proc;
  final String _port;

  /// The connection as the server's side lists it, by an IPv4 socket and by an
  /// IPv6 one.
  final Set<String> _ends;

  /// Where a server that gets this connection may listen.
  late final _takers = {
    for (final end in _ends) ...[
      end.split(' ').first,
      '${'0' * end.indexOf(':')}$_port',
    ],
    '${_hex(_mapped(Uint8List(4)))}$_port',
  };

  /// Since the connection was first seen with a socket the process lacks.
  final _unheld = Stopwatch();

  /// Null while it is not settled.
  Future<bool?> look() async {
    String? state;
    _Owned? connection;
    final listeners = <_Owned>[];
    for (final table in const ['tcp', 'tcp6']) {
      final List<String> lines;
      try {
        lines = await File('$proc/net/$table').readAsLines();
      } on PathNotFoundException {
        continue; // No IPv6 here.
      }
      for (final line in lines) {
        if (!line.contains(_port)) continue;
        final row = line.trim().split(RegExp(r'\s+'));
        if (row.length < 10 || !row[1].endsWith(_port)) continue;
        final owned = (inode: row[9], uid: row[7]);
        if (row[3] == '0A') {
          if (_takers.contains(row[1])) listeners.add(owned);
        } else if (_ends.contains('${row[1]} ${row[2]}')) {
          (state, connection) = (row[3], owned);
        }
      }
    }
    if (connection == null) return null;
    if (connection.inode != '0') {
      if (await _holds([connection])) return true;
      // One being accepted is listed a moment before the process holds it.
      _unheld.start();
      return _unheld.elapsedMilliseconds < 250 ? null : false;
    }
    // TCP_SYN_RECV: the server asked to be given connections only once
    // something is sent (TCP_DEFER_ACCEPT), as OpenCode does, and Linux holds
    // them back for a second. It can only go to who listens there: when that is
    // the process alone, there is nothing to wait for.
    if (state == '03' && listeners.isNotEmpty && await _holds(listeners)) {
      return true;
    }
    return null;
  }

  /// Whether all [sockets] are the process's, and both of this app's user:
  /// another one may have got the number of a process that ended. Linux hides
  /// what a process holds even from its own user, as when it has another
  /// primary group (`newgrp`); then the user is enough.
  Future<bool> _holds(List<_Owned> sockets) async {
    final user = await _user('self');
    if (user == null ||
        await _user('$pid') != user ||
        sockets.any((socket) => socket.uid != user)) {
      return false;
    }
    try {
      final held = await _sockets();
      return sockets.every((socket) => held.contains(socket.inode));
    } on PathAccessException {
      return true;
    }
  }

  Future<String?> _user(String process) async => RegExp(
    r'^Uid:\s+\d+\s+(\d+)',
    multiLine: true,
  ).firstMatch(await File('$proc/$process/status').readAsString())?[1];

  Future<Set<String>> _sockets() async {
    final held = <String>{};
    final all = Directory('$proc/$pid/fd').list(followLinks: false);
    await for (final entry in all) {
      try {
        final target = await Link(entry.path).target();
        if (target.startsWith('socket:[')) {
          held.add(target.substring(8, target.length - 1));
        }
      } on PathNotFoundException {
        continue; // Closed meanwhile.
      }
    }
    return held;
  }

  static Set<String> _pairs(Socket socket) {
    final server = socket.remoteAddress.rawAddress;
    final client = _client(socket).rawAddress;
    final to = _hexPort(socket.remotePort), from = _hexPort(socket.port);
    return {
      '${_hex(server)}:$to ${_hex(client)}:$from',
      if (server.length == 4)
        '${_hex(_mapped(server))}:$to ${_hex(_mapped(client))}:$from',
    };
  }

  static Uint8List _mapped(Uint8List v4) => Uint8List(16)
    ..[10] = 0xFF
    ..[11] = 0xFF
    ..setAll(12, v4);

  /// Linux prints an address as 32-bit numbers in the order of the machine.
  static String _hex(Uint8List address) {
    final words = ByteData.sublistView(address);
    return [
      for (var at = 0; at < address.length; at += 4)
        words
            .getUint32(at, Endian.host)
            .toRadixString(16)
            .toUpperCase()
            .padLeft(8, '0'),
    ].join();
  }

  static String _hexPort(int port) =>
      port.toRadixString(16).toUpperCase().padLeft(4, '0');
}

typedef _Owned = ({String inode, String uid});

/// Where [socket] leaves from. To any address of 127.0.0.0/8 that is 127.0.0.1,
/// unless it was assigned on its own, which is refused, while Dart tells the one
/// that was dialled. That one must not match too: an older connection from it
/// may be another's.
InternetAddress _client(Socket socket) =>
    socket.address.type == InternetAddressType.IPv4
    ? InternetAddress.loopbackIPv4
    : socket.address;

/// Null while the process is not there: macOS does not tell a stranger from
/// one that has not accepted yet.
Future<bool?> _macPeer(Socket socket, int pid, Duration left) async {
  String end(InternetAddress address, int port) =>
      address.type == InternetAddressType.IPv6
      ? '[${address.address}]:$port'
      : '${address.address}:$port';
  final name =
      'n${end(socket.remoteAddress, socket.remotePort)}'
      '->${end(_client(socket), socket.port)}';
  final lsof = await Process.start(
    '/usr/sbin/lsof',
    ['-nPw', '-a', '-p', '$pid', '-iTCP:${socket.port}', '-Fn'],
    environment: const {'LC_ALL': 'C'},
    includeParentEnvironment: false,
  );
  unawaited(lsof.stderr.drain<void>());
  final lines = await lsof.stdout
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .toList()
      .timeout(
        left,
        onTimeout: () {
          lsof.kill(ProcessSignal.sigkill);
          return const [];
        },
      );
  return lines.contains(name) ? true : null;
}
