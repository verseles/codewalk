import 'package:codewalk_core/codewalk_core.dart';

import 'session_capsule_shell_entries.dart';

/// When a session's shells were seen to start and end (#544), recorded from
/// every update its live controller receives, so a quick shell that ends
/// while the tab is hidden still never shows (#557).
final class SessionShellRecorder {
  SessionShellRecorder(this._now);

  final DateTime Function() _now;

  final sightings = ShellSightings();

  static const _maxTrackedShellIds = 256;
  final _observedShellIds = <String>{};

  /// What the shells were last recorded from: an update that changed none
  /// of it, such as a streaming text delta, records nothing.
  (List<TimelineItem>, List<ShellWork>, bool, bool)? _recordedFrom;

  /// Shells once listed live that [state]'s server list no longer holds:
  /// stopped or gone, so a timeline row still streaming for one is not
  /// running.
  Set<String> confirmedRemoved(SessionState? state, {required bool observes}) {
    if (state == null || !observes) return const {};
    return _observedShellIds.difference({
      for (final shell in state.shells) shell.id,
    });
  }

  void record(SessionState? state, {required bool observes}) {
    if (state == null) return;
    final from = (
      sessionShellTimelineItems(state.timeline),
      state.shells,
      state.shellsObserved,
      observes,
    );
    final last = _recordedFrom;
    if (last != null &&
        _sameItems(last.$1, from.$1) &&
        _sameItems(last.$2, from.$2) &&
        last.$3 == from.$3 &&
        last.$4 == from.$4) {
      return;
    }
    _recordedFrom = from;
    if (observes) {
      for (final shell in state.shells) {
        _observedShellIds.add(shell.id);
        while (_observedShellIds.length > _maxTrackedShellIds) {
          _observedShellIds.remove(_observedShellIds.first);
        }
      }
    }
    sightings.shown(
      sessionShellEntries(
        state,
        canObserveShells: observes,
        confirmedRemovedShellIds: confirmedRemoved(state, observes: observes),
      ),
      _now().toUtc(),
      settled: ShellSightings.settledFor(state, observed: observes),
    );
  }

  void dispose() => sightings.dispose();

  // Every reduction copies its lists, keeping the unchanged items.
  static bool _sameItems(List<Object> a, List<Object> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }
}
