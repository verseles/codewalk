import 'package:codewalk_core/codewalk_core.dart';

import 'antigravity_probe.dart';
import 'antigravity_receipts.dart';
import 'antigravity_runs.dart';
import 'antigravity_watch.dart';

/// Up to 1.6.2 `--dangerously-skip-permissions` could win over the controls of
/// an administrator while agy started (fixed in 1.6.3), so older ones keep
/// asking.
const antigravitySkipVersion = '1.6.3';

/// How a session stands to what the user wants of its permission requests.
enum AntigravityAccess {
  /// Its run, or the next one, does what the user wants.
  settled,

  /// The run that is alive started otherwise; the next message replaces it
  /// once it is idle.
  nextStart,

  /// agy does not start without permission requests here.
  asks,
}

/// Whether runs ask for permission. agy decides it when the process starts, so
/// a change replaces an idle run before the next message and never ends a turn
/// (#745). Plan mode always asks: nothing documents that it holds with the
/// requests skipped.
final class AntigravityRunAccess {
  AntigravityRunAccess(this.version, this._wanted);
  final String version;

  /// Whether the user wants nothing asked in a session.
  final bool Function(SessionRef ref)? _wanted;

  /// The sessions whose run only started with permission requests.
  final _asking = <SessionRef>{};

  AntigravityAccess of(AntigravityWatch? w) {
    if (w == null) return AntigravityAccess.settled;
    if (w.run != null && w.skips != skips(w)) {
      return AntigravityAccess.nextStart;
    }
    return _wants(w) && !skips(w)
        ? AntigravityAccess.asks
        : AntigravityAccess.settled;
  }

  bool _wants(AntigravityWatch w) =>
      w.selection.modeId != 'plan' && (_wanted?.call(w.ref) ?? false);

  /// Whether the next run of [w] starts without permission requests.
  bool skips(AntigravityWatch w) =>
      _wants(w) &&
      !_asking.contains(w.ref) &&
      antigravityVersionAtLeast(version, antigravitySkipVersion);

  /// Marks the live run of [state] to be replaced when it started otherwise
  /// and nothing is under way in it. A busy one goes on, but takes no message
  /// while it skips requests that the user wants to see.
  Future<void> settle(AntigravityWatch w, AntigravityRunState state) async {
    if (state.skips == skips(w)) return;
    final log = await w.run!.journal();
    if (log.idle &&
        log.inSize == state.inSize &&
        log.outSize == state.outSize) {
      w.stale = state;
    } else if (state.skips) {
      throw const Unavailable('permissionsUnsettled');
    }
  }

  /// The last word before a message is written, whoever started the run and
  /// however it was found: none goes to one that skips requests which the user
  /// wants to see.
  void admit(AntigravityWatch w) {
    if (w.run != null && w.skips && !skips(w)) {
      throw const Unavailable('permissionsUnsettled');
    }
  }

  /// Whether [run], started to skip permission requests, ended by itself. An
  /// error it answered or a lost connection does not prove that.
  Future<bool> refused(AntigravityRun run) async {
    try {
      return !(await run.state()).alive;
    } on AntigravityRunException catch (gone) {
      return gone.exitCode == 4;
    } on Object {
      return false;
    }
  }

  /// Runs [start] again as agy allows it, after it refused to skip the
  /// requests; the app then answers them. Kept only if that works, since then
  /// the flag was the reason.
  Future<void> ask(SessionRef ref, Future<void> Function() start) async {
    _asking.add(ref);
    try {
      await start();
    } on Object {
      _asking.remove(ref);
      rethrow;
    }
  }
}
