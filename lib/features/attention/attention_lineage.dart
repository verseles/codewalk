import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/sessions/session_catalog_source.dart';

/// Finds the conversation a sub-agent belongs to. The lists hold root
/// conversations only, so a sub-agent that asks or runs is read once, on its
/// own (#309).
final class AttentionLineage {
  AttentionLineage({
    required this.known,
    required this.read,
    required this.changed,
    required this.now,
  });

  /// What a view or a list already tells of a session.
  final SessionInfo? Function(SessionRef ref) known;

  /// Starts the read of one session, or null while the server is not ready.
  final SessionReadTask? Function(SessionRef ref) read;

  /// Told when a read ended.
  final void Function() changed;
  final DateTime Function() now;

  static const _depth = 8;
  static const _reads = 4;
  static const _retry = Duration(minutes: 1);

  final _infos = <SessionRef, SessionInfo>{};
  final _parents = <SessionRef, SessionRef>{};
  final _failed = <SessionRef, DateTime>{};
  final _tasks = <SessionRef, SessionReadTask>{};

  void reset() {
    for (final task in _tasks.values) {
      task.cancel();
    }
    _tasks.clear();
    _infos.clear();
    _parents.clear();
    _failed.clear();
  }

  SessionInfo? info(SessionRef ref) => known(ref) ?? _infos[ref];

  /// A view shows [child] as a sub-agent of [parent].
  void learn(SessionRef child, SessionRef parent) => _parents[child] = parent;

  SessionRef? parent(SessionRef ref) =>
      _parents[ref] ?? info(ref)?.lineage.parent;

  /// The root conversation of [ref], and whether that is sure. A session that
  /// cannot be read is taken for its own root, and asked for again at [retry].
  ({SessionRef root, bool resolved, DateTime? retry}) root(SessionRef ref) {
    var at = ref;
    for (var level = 0; level < _depth; level++) {
      final parent = this.parent(at);
      if (parent == null && info(at) == null) {
        final failed = _failed[at];
        if (failed != null && now().difference(failed) < _retry) {
          return (root: at, resolved: true, retry: failed.add(_retry));
        }
        _start(at);
        return (
          root: at,
          resolved: failed != null,
          retry: failed == null ? null : now().add(_retry),
        );
      }
      if (parent == null) break;
      at = parent;
    }
    return (root: at, resolved: true, retry: null);
  }

  void _start(SessionRef ref) {
    if (_tasks.containsKey(ref) || _tasks.length >= _reads) return;
    final task = read(ref);
    if (task == null) return;
    _tasks[ref] = task;
    unawaited(_finish(ref, task));
  }

  Future<void> _finish(SessionRef ref, SessionReadTask task) async {
    SessionInfo? info;
    try {
      info = (await task.result).info;
    } on Object {
      info = null;
    }
    // Another server is watched by now.
    if (!identical(_tasks[ref], task)) return;
    _tasks.remove(ref);
    if (info != null && info.ref == ref) {
      _infos[ref] = info;
      _failed.remove(ref);
    } else {
      _failed[ref] = now();
    }
    changed();
  }
}
