import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import 'shell_command.dart';
import 'ssh_transport.dart';

/// Shells already started over one transport, each waiting for the only
/// command it will run (#760).
///
/// A command in a channel of its own takes a round trip to open it, another to
/// start, and only then goes what it reads. A shell that already waits takes
/// the command and its input together, so all of it takes one round trip.
/// There is still a process per command, with its own output and exit status,
/// and it ends with its channel: nothing stays on the server.
final class SshReadyShells {
  SshReadyShells(
    this._transport, {
    this.quickOpening = const Duration(milliseconds: 60),
  });

  /// Commands in a row find one ready while the next starts, and most of the
  /// ten channels a server usually allows stay free.
  static const count = 2;

  final SshTransport _transport;

  /// Reading the command costs the shell some milliseconds, more than what it
  /// saves on a link that opens a channel within this time.
  final Duration quickOpening;

  /// How long a refused command waits for the channels of these shells.
  static const _freeing = Duration(seconds: 3);

  final _waiting = <SshReadyShell>[];
  bool _stopped = false;
  Future<bool>? _ending;

  /// Whether [command] can go to a waiting shell: only what `shellCommand`
  /// wrote means the same to `sh` and to the user's own shell.
  static bool takes(String command) => command.startsWith("sh -c '");

  /// What a waiting shell reads to run [command]. Its input goes after it.
  static Uint8List request(String command) =>
      utf8.encode('${'\n'.allMatches(command).length + 1}\n$command\n');

  /// A shell that waits for its [request], or null when there is none. From
  /// then on it belongs to who took it, even if the others stop meanwhile.
  Future<SshReadyShell?> take() async {
    if (_waiting.isEmpty) return null;
    final shell = _waiting.removeAt(0);
    fill();
    await shell._opening;
    return shell._ended || shell._session == null ? null : shell;
  }

  /// Starts the shells that are missing.
  void fill() {
    while (!_stopped && _waiting.length < count) {
      final shell = SshReadyShell._();
      _waiting.add(shell);
      shell._opening = _open(shell);
    }
  }

  /// Ends the waiting shells and starts no more. Returns whether there were
  /// any, once the server freed their channels: it keeps each until its
  /// process ends.
  Future<bool> stop() {
    _stopped = true;
    final ending = _ending;
    if (ending != null) return ending;
    if (_waiting.isEmpty) return Future.value(false);
    final shells = _waiting.toList();
    _waiting.clear();
    return _ending =
        Future.wait([
              for (final shell in shells)
                shell._opening.then((_) => shell._close()),
            ])
            .timeout(_freeing, onTimeout: () => const [])
            .then((_) => true)
            .whenComplete(() => _ending = null);
  }

  Future<void> _open(SshReadyShell shell) async {
    final watch = Stopwatch()..start();
    try {
      final session = await _transport.execute(_wait(shell._mark));
      shell._session = session;
      unawaited(
        session.done.then((_) => _ended(shell), onError: (_) => _ended(shell)),
      );
      if (watch.elapsed < quickOpening) unawaited(stop());
    } on Object {
      // The server allows no more channels, or the connection is gone.
      unawaited(stop());
    }
  }

  /// One that ends unasked says that this server does not keep them.
  void _ended(SshReadyShell shell) {
    shell._ended = true;
    if (_waiting.remove(shell)) unawaited(stop());
  }
}

/// A shell of [SshReadyShells].
final class SshReadyShell {
  SshReadyShell._();

  /// What only this shell writes, and the command it runs never sees.
  final _mark = List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  late final Future<void> _opening;
  SSHSession? _session;
  bool _ended = false;

  SSHSession get session => _session!;

  /// Whether it ended without having got its whole command, so the command did
  /// not start.
  bool ranNothing(int? exitCode, List<int> stderr) =>
      exitCode == 75 && utf8.decode(stderr, allowMalformed: true) == '$_mark\n';

  /// Lets it end, having nothing to read, until the server closes its channel.
  Future<void> _close() async {
    try {
      await _session?.channel.close();
    } on Object {
      // The connection is gone, and the shell with it.
    }
  }
}

final _random = Random.secure();

/// Reads how many lines the command has and then them, one byte at a time as
/// `read` must, so what follows is left for the command. It says [mark] when
/// there is no whole command to read.
String _wait(String mark) => shellCommand(
  r"""
cw_none() { echo "$1" >&2; exit 75; }
IFS= read -r cw_lines || cw_none "$1"
cw_command=
while [ "$cw_lines" -gt 0 ]; do
  IFS= read -r cw_line || cw_none "$1"
  cw_command="$cw_command$cw_line
"
  cw_lines=$((cw_lines - 1))
done
eval "exec $cw_command"
""",
  [mark],
);
