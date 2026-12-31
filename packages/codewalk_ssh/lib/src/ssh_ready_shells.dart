import 'dart:async';
import 'dart:convert';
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

  final _waiting = <_Shell>[];
  bool _stopped = false;

  /// Whether [command] can go to a waiting shell: only what `shellCommand`
  /// wrote means the same to `sh` and to the user's own shell.
  static bool takes(String command) => command.startsWith("sh -c '");

  /// What a waiting shell reads to run [command]. Its input goes after it.
  static Uint8List request(String command) =>
      utf8.encode('${'\n'.allMatches(command).length + 1}\n$command\n');

  /// Whether a shell ended without having got its whole command.
  static bool ranNothing(int? exitCode, List<int> stderr) =>
      exitCode == 75 &&
      utf8.decode(stderr, allowMalformed: true) == '$_nothing\n';

  /// A shell that waits for its [request], or null when there is none.
  Future<SSHSession?> take() async {
    if (_waiting.isEmpty) return null;
    final shell = _waiting.removeAt(0);
    fill();
    await shell.opening;
    return shell.ended ? null : shell.session;
  }

  /// Starts the shells that are missing.
  void fill() {
    while (!_stopped && _waiting.length < count) {
      final shell = _Shell();
      _waiting.add(shell);
      shell.opening = _open(shell);
    }
  }

  /// Ends the waiting shells and starts no more. Returns whether there were
  /// any, so their channels are free now.
  bool stop() {
    _stopped = true;
    if (_waiting.isEmpty) return false;
    for (final shell in _waiting) {
      shell.session?.channel.destroy();
    }
    _waiting.clear();
    return true;
  }

  Future<void> _open(_Shell shell) async {
    final watch = Stopwatch()..start();
    try {
      final session = await _transport.execute(_wait);
      if (watch.elapsed < quickOpening) stop();
      if (_stopped) {
        session.channel.destroy();
        return;
      }
      shell.session = session;
      unawaited(
        session.done.then((_) => _ended(shell), onError: (_) => _ended(shell)),
      );
    } on Object {
      // The server allows no more channels, or the connection is gone.
      stop();
    }
  }

  /// One that ends unasked says that this server does not keep them.
  void _ended(_Shell shell) {
    shell.ended = true;
    if (_waiting.remove(shell)) stop();
  }
}

final class _Shell {
  late final Future<void> opening;
  SSHSession? session;
  bool ended = false;
}

const _nothing = 'codewalk: no command';

/// Reads how many lines the command has and then them, one byte at a time as
/// `read` must, so what follows is left for the command.
final _wait = shellCommand(
  r'''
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
''',
  const [_nothing],
);
