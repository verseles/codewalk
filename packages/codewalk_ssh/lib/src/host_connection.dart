import 'dart:async';

import 'byte_channel.dart';
import 'ssh_connection.dart' show SshRunResult;

/// The machine a harness runs on: this computer, or one reached over SSH.
/// Failures are `SshException`s whatever the way there.
abstract interface class HostConnection {
  Future<void> get done;
  Future<void> close();

  /// Collects both output streams and exit status. When [stdin] is supplied,
  /// sends those bytes and EOF; an empty list sends just EOF.
  /// Throws [TimeoutException] if the optional command deadline expires.
  Future<SshRunResult> run(
    String command, {
    List<int>? stdin,
    Duration? timeout,
  });

  Future<HostProcess> start(String command);

  /// Opens the Unix socket at [path] on that machine.
  Future<ByteChannel> forwardLocalUnix(String path);
}

/// A started command. Read both streams and close stdin to send EOF.
abstract interface class HostProcess {
  HostStdin get stdin;
  Stream<List<int>> get stdout;
  Stream<List<int>> get stderr;
  Future<int?> get exitCode;
  void kill();
  void close();
}

/// A process's writable input. Closing it sends EOF.
abstract interface class HostStdin {
  void add(List<int> bytes);
  Future<void> close();
}
