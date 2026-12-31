import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

/// Opens the TCP connection of an SSH transport.
///
/// SSH sends small packets that the server answers one by one. By default the
/// system holds each until the one before is acknowledged, which added a whole
/// round trip to every command (#760).
Future<SSHSocket> dialSsh(String host, int port, Duration timeout) async {
  final socket = await Socket.connect(host, port, timeout: timeout);
  try {
    socket.setOption(SocketOption.tcpNoDelay, true);
  } on Object {
    // Slower, but it works without it.
  }
  return _SshSocket(socket);
}

final class _SshSocket implements SSHSocket {
  _SshSocket(this._socket);

  final Socket _socket;

  @override
  Stream<Uint8List> get stream => _socket;
  @override
  StreamSink<List<int>> get sink => _socket;
  @override
  Future<void> get done => _socket.done;
  @override
  Future<void> close() async => _socket.close();
  @override
  void destroy() => _socket.destroy();
  @override
  Future<void> flush() async => _socket.flush();
}
