import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import 'claude_runs.dart';
import 'claude_session_core.dart';
import 'claude_session_engine.dart';
import 'claude_session_support.dart';

/// Claude Code's own mode for a run that asks for almost nothing, what
/// `--dangerously-skip-permissions` starts it in. It is never one of the modes
/// the user picks: it follows the app's Allow all (#719).
const claudeBypassMode = 'bypassPermissions';

/// What one run is known to be in. Another run, or the same one opened again,
/// is unknown until it tells: it may have been left skipping permissions.
final class ClaudeNativeMode {
  ClaudeRun? _run;
  String? _mode;
  bool _refused = false;

  /// The switch changed here while the run could not be told.
  bool owed = false;

  /// A mode was picked here with an answer while Allow all kept the run
  /// skipping: the run goes back to it once it tells that mode (#723).
  bool granted = false;

  /// The id of the run started here to skip permissions, until it tells its
  /// mode.
  String? skipLaunched;

  Future<void> _turn = Future.value();

  /// One change at a time: the next one sees what the last one left.
  Future<T> _serial<T>(Future<T> Function() change) {
    final result = _turn.then((_) => change());
    _turn = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  String? of(ClaudeRun? run) => identical(run, _run) ? _mode : null;

  /// Whether [run] refused to skip permissions.
  bool refused(ClaudeRun? run) => identical(run, _run) && _refused;

  void note(ClaudeRun? run, String mode) {
    if (!identical(run, _run)) _refused = false;
    _run = run;
    _mode = mode;
  }

  void refuse(ClaudeRun run) {
    if (!identical(run, _run)) _mode = null;
    _run = run;
    _refused = true;
  }
}

/// Keeps a run in the mode that fits both the mode the user picked and Allow
/// all. Several devices may follow one run with different answers, so nothing
/// here reacts to what another one set: a run is settled when this device
/// sends, when its own switch or mode changes, and when a plan ends.
extension ClaudeSessionUnattended on ClaudeSessionEngine {
  /// What the run itself reports to be in.
  void noteNativeMode(
    SessionRef ref,
    ClaudeWatch watch,
    String mode, {
    bool answered = false,
  }) {
    final run = watch.run;
    final before = watch.native.of(run);
    if (_launchRefused(ref, watch, mode)) return;
    // What an old line of its log says may no longer hold.
    if (answered || !_replaying(watch)) watch.native.note(run, mode);
    if (mode != claudeBypassMode) {
      updateSelection(ref, watch, permissionMode: mode);
    } else if (before == 'plan' || watch.selection.permissionMode == 'plan') {
      updateSelection(ref, watch, permissionMode: 'default');
    }
    // Not for a plan that ended before this device followed the run.
    if ((before == 'plan' && mode != 'plan' ||
            watch.native.granted && mode != claudeBypassMode) &&
        !_replaying(watch)) {
      watch.native.granted = false;
      unawaited(settlePermissions(ref));
    }
  }

  /// The mode a turn starts in, which says nothing the user has to see.
  void noteInitMode(SessionRef ref, ClaudeWatch watch, String mode) {
    // Unless it is the first word of a plan that ended.
    if (mode != 'plan' && watch.native.of(watch.run) == 'plan') {
      noteNativeMode(ref, watch, mode);
      return;
    }
    if (!_launchRefused(ref, watch, mode) && !_replaying(watch)) {
      watch.native.note(watch.run, mode);
    }
  }

  /// Whether the lines read now were written before this device followed the
  /// run; one it launched itself has none.
  bool _replaying(ClaudeWatch watch) => (watch.catchupBoundary ?? 0) > 0;

  /// A run started to skip permissions that tells another mode was not
  /// allowed to: it gets the mode the user picked instead.
  bool _launchRefused(SessionRef ref, ClaudeWatch watch, String mode) {
    final run = watch.run;
    if (run == null || watch.native.skipLaunched != run.runId) return false;
    watch.native.skipLaunched = null;
    if (mode == claudeBypassMode) return false;
    watch.native
      ..note(run, mode)
      ..refuse(run);
    unawaited(
      applyPermissionMode(
        ref,
        watch,
        run,
        watch.selection.permissionMode ?? 'default',
        CommandId(claudeNewId()),
      ),
    );
    return true;
  }

  /// Whether the live run was started a moment ago as Allow all still wants.
  bool _justLaunched(SessionRef ref, ClaudeWatch watch) =>
      watch.run != null &&
      watch.native.skipLaunched == watch.run!.runId &&
      _nativeMode(ref, watch, watch.selection.permissionMode ?? 'default') ==
          claudeBypassMode;

  /// Remembers that [run] was started in [mode] with what Allow all said. What
  /// changed while it started is settled once it can be told.
  void noteLaunch(
    SessionRef ref,
    ClaudeWatch watch,
    ClaudeRun run,
    String? mode, {
    required bool skip,
  }) {
    final skips = skip && mode != 'plan';
    if (skips) watch.native.skipLaunched = run.runId;
    final wanted = _nativeMode(
      ref,
      watch,
      watch.selection.permissionMode ?? 'default',
    );
    if (skips != (wanted == claudeBypassMode)) watch.native.owed = true;
  }

  /// Settles what the switch asked for while the run was out of reach.
  void settleOwedPermissions(SessionRef ref, ClaudeWatch watch) {
    if (watch.native.owed) unawaited(settlePermissions(ref));
  }

  /// Puts the live run of [ref] in the mode it should be in. False when it may
  /// still skip permissions the user wants to be asked about.
  Future<bool> settlePermissions(SessionRef ref) async {
    final watch = watches[ref];
    if (watch == null) return true;
    return watch.native._serial(() => _settle(ref, watch));
  }

  Future<bool> _settle(SessionRef ref, ClaudeWatch watch) async {
    if (watch.run == null) await waitHydrated(ref, watch);
    if (closed || watch.readOnly) return true;
    // A run just opened tells its mode once its log is read, and the picked
    // one with it: Plan is not left because it was not known yet.
    final deadline = DateTime.now().add(controlAnswerTimeout);
    while (watch.run != null &&
        watch.native.of(watch.run) == null &&
        !_justLaunched(ref, watch) &&
        isCurrentWatch(ref, watch) &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final run = watch.run;
    final mode = watch.selection.permissionMode ?? 'default';
    final wanted = _nativeMode(ref, watch, mode);
    final asks = wanted != claudeBypassMode;
    if (!isCurrentWatch(ref, watch)) return !asks;
    if (run == null && watch.phase != ClaudeWatchPhase.live) {
      // There may be one that could not be read: it is settled once found.
      watch.native.owed = asks;
      return !asks;
    }
    if (run == null || _justLaunched(ref, watch)) return true;
    final now = watch.native.of(run);
    // Only the switch is settled here; a mode set elsewhere stands.
    if (now == wanted || (asks && now != null && now != claudeBypassMode)) {
      watch.native.owed = false;
      return true;
    }
    if (!watch.attached) {
      watch.native.owed = true;
      return !asks;
    }
    final receipt = await _apply(
      ref,
      watch,
      run,
      mode,
      CommandId(claudeNewId()),
    );
    final done = receipt.state.known == ReceiptState.accepted;
    watch.native.owed = asks && !done;
    return done || !asks;
  }

  /// Sets [mode] on [run], or the one that asks for nothing in its place.
  Future<CommandReceipt> applyPermissionMode(
    SessionRef ref,
    ClaudeWatch watch,
    ClaudeRun run,
    String mode,
    CommandId id,
  ) => watch.native._serial(() => _apply(ref, watch, run, mode, id));

  Future<CommandReceipt> _apply(
    SessionRef ref,
    ClaudeWatch watch,
    ClaudeRun run,
    String mode,
    CommandId id,
  ) async {
    Future<CommandReceipt> set(String native) async {
      if (watch.native.of(run) == native) return claudeAccepted(id, ref);
      // What it tells from here on answers this, not its launch.
      watch.native.skipLaunched = null;
      final receipt = await controlRequest(
        ref,
        watch,
        run,
        id,
        'set_permission_mode',
        {'mode': native},
      );
      if (receipt.state.known == ReceiptState.accepted && watch.run == run) {
        watch.native.note(run, native);
      }
      return receipt;
    }

    final wanted = _nativeMode(ref, watch, mode);
    final receipt = await set(wanted);
    if (wanted != claudeBypassMode ||
        receipt.state.known != ReceiptState.rejected) {
      return receipt;
    }
    // Refused for root and where the organization forbids it: the app's own
    // answers remain.
    watch.native.refuse(run);
    return set(mode);
  }

  String _nativeMode(SessionRef ref, ClaudeWatch watch, String mode) =>
      mode != 'plan' &&
          !watch.native.refused(watch.run) &&
          (skipPermissions?.call(ref) ?? false)
      ? claudeBypassMode
      : mode;
}
