import 'dart:io';

import 'package:codewalk_ssh/src/ssh_dial_io.dart';
import 'package:test/test.dart';

final class _Socket implements Socket {
  final options = <SocketOption, bool>{};
  bool refuses = false;

  @override
  bool setOption(SocketOption option, bool enabled) {
    if (refuses) throw const SocketException('no such option');
    options[option] = enabled;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final refuses in [false, true]) {
    test('small packets do not wait for one another, or it connects anyway '
        '(#760): refused=$refuses', () async {
      final socket = _Socket()..refuses = refuses;
      await IOOverrides.runZoned(
        () => dialSsh('desk.local', 22, const Duration(seconds: 5)),
        socketConnect:
            (host, port, {sourceAddress, sourcePort = 0, timeout}) async =>
                socket,
      );
      expect(socket.options, {if (!refuses) SocketOption.tcpNoDelay: true});
    });
  }
}
