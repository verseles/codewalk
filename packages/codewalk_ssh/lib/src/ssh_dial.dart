import 'package:dartssh2/dartssh2.dart';

/// Opens the TCP connection of an SSH transport.
Future<SSHSocket> dialSsh(String host, int port, Duration timeout) =>
    SSHSocket.connect(host, port, timeout: timeout);
