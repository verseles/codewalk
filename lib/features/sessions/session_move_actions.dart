import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/sessions/session_actions.dart';
import '../../shared/sessions/session_catalog_source.dart';
import 'session_catalog_actions.dart';

/// How a move ended (#677).
enum SessionMoveResult {
  /// The conversation's own record names another folder.
  moved,

  /// Nothing was sent: it or a sub-agent runs.
  busy,

  /// Nothing was sent: a message waits on the server.
  queued,

  /// Nothing was sent: an earlier move waits on the server.
  moving,

  /// Nothing was sent: a message of this device was not confirmed yet.
  unsent,

  /// Nothing was sent: the checks could not be read.
  unchecked,

  /// Nothing was sent: the server's commands are not available now.
  unavailable,

  /// The server does not have the conversation any more.
  gone,

  /// The server refused the folder.
  refused,

  /// The server took the move and has not applied it yet.
  notYet,

  /// The answer was lost and the record still names the old folder.
  unconfirmed,

  /// Another server was chosen before the record could tell.
  left,
}

/// Moves conversations to another project folder (#677): fresh checks, one
/// request, and the conversation's own record as the only proof.
final class SessionMoveActions {
  SessionMoveActions({
    required this.actions,
    required this.read,
    required this.ready,
    required this.notify,
    Future<void> Function(Duration)? wait,
  }) : _wait = wait ?? Future<void>.delayed;

  final SessionCatalogActions actions;
  final SessionReadTask? Function(SessionRef ref) read;

  /// Whether the selected server can take a command now.
  final bool Function() ready;
  final void Function() notify;
  final Future<void> Function(Duration) _wait;

  final _moving = <SessionRef>{};

  /// The record that proved the last move of each conversation made here.
  final _proofs = <SessionRef, SessionSummary>{};

  /// The records before the moves that were not seen to happen: one can still
  /// be applied later.
  final _unsettled = <SessionRef, SessionSummary>{};

  /// Whether [row] was read before a move made here, so it names a folder the
  /// conversation left. A move renews the record's update time.
  bool outdated(SessionSummary row) {
    final proof = _proofs[row.info.ref];
    if (proof == null || row.info.project == proof.info.project) {
      return false;
    }
    final at = row.updatedAt;
    final proven = proof.updatedAt;
    return at != null && proven != null && !at.isAfter(proven);
  }

  /// The waits between the reads of the record: 15 seconds in all, and up to
  /// a minute for a move the server still lists as waiting.
  static const _reads = [1, 2, 4, 8];
  static const _longReads = [15, 15, 15];

  /// Whether a move of [ref] was asked for here and is not settled yet.
  bool moving(SessionRef ref) => _moving.contains(ref);

  /// Moves [ref] to [directory]. [blocked] says why this device's own messages
  /// hold it, asked with nothing awaited between its answer and the request.
  /// The row of a move that happened is given to [moved].
  Future<SessionMoveResult> move(
    SessionRef ref,
    String directory, {
    SessionMoveResult? Function()? blocked,
    void Function(SessionSummary before, SessionSummary after)? moved,
  }) async {
    final source = actions.commands.source;
    final mover = source?.moveSource;
    if (source == null || mover == null || source.harness != ref.harnessRef) {
      return SessionMoveResult.unavailable;
    }
    if (!_moving.add(ref)) return SessionMoveResult.moving;
    notify();
    bool current() =>
        actions.alive() && identical(source, actions.commands.source);
    try {
      // The record, not the listed row: the conversation can be open while
      // the list does not hold it.
      final (before, failure) = await _record(ref);
      if (!current()) return SessionMoveResult.left;
      if (before == null) {
        return failure == SessionCatalogFailure.notFound
            ? SessionMoveResult.gone
            : SessionMoveResult.unchecked;
      }
      final from = before.info.project?.canonicalDirectory;
      if (from == directory) {
        // An earlier move of this conversation was applied late.
        final left = _unsettled.remove(ref) ?? before;
        _proofs[ref] = before;
        moved?.call(left, before);
        return SessionMoveResult.moved;
      }
      final waiting = switch (await mover.readiness(before)) {
        SessionMoveReadiness.ready => null,
        SessionMoveReadiness.busy => SessionMoveResult.busy,
        SessionMoveReadiness.queued => SessionMoveResult.queued,
        SessionMoveReadiness.moving => SessionMoveResult.moving,
        SessionMoveReadiness.unknown => SessionMoveResult.unchecked,
      };
      if (!current()) return SessionMoveResult.left;
      if (waiting != null) return waiting;
      final wasOutside = actions.outside(ref);
      if (blocked?.call() case final held?) return held;
      final outcome = await actions.commands.run(
        before,
        (source) => source.moveSource!.move(before, directory),
        current: () => current() && ready(),
        // The caller tells every result itself.
        quiet: true,
      );
      if (outcome == SessionActionOutcome.unavailable) {
        return current()
            ? SessionMoveResult.unavailable
            : SessionMoveResult.left;
      }
      if (outcome != SessionActionOutcome.rejected) {
        _unsettled.putIfAbsent(ref, () => before);
      }
      if (!current()) return SessionMoveResult.left;
      actions.answered(ref, wasOutside: wasOutside);
      if (outcome == SessionActionOutcome.rejected) {
        final (_, failure) = await _record(ref);
        return failure == SessionCatalogFailure.notFound
            ? SessionMoveResult.gone
            : SessionMoveResult.refused;
      }
      SessionSummary? after;
      Future<bool> settled(List<int> waits) async {
        for (final seconds in waits) {
          await _wait(Duration(seconds: seconds));
          if (!current()) return false;
          final (row, _) = await _record(ref);
          final now = row?.info.project?.canonicalDirectory;
          if (row != null && now != null && now != from) {
            after = row;
            return true;
          }
        }
        return false;
      }

      var done = await settled(const [0, ..._reads]);
      if (!done &&
          current() &&
          await mover.readiness(before) == SessionMoveReadiness.moving) {
        done = await settled(_longReads);
      }
      if (!current()) return SessionMoveResult.left;
      if (done) {
        _unsettled.remove(ref);
        _proofs[ref] = after!;
        actions.answered(ref, wasOutside: wasOutside);
        moved?.call(before, after!);
        return SessionMoveResult.moved;
      }
      return outcome == SessionActionOutcome.accepted
          ? SessionMoveResult.notYet
          : SessionMoveResult.unconfirmed;
    } finally {
      _moving.remove(ref);
      if (actions.alive()) notify();
    }
  }

  Future<(SessionSummary?, SessionCatalogFailure?)> _record(
    SessionRef ref,
  ) async {
    try {
      final row = await read(ref)?.result;
      return row?.info.ref == ref ? (row, null) : (null, null);
    } on SessionCatalogException catch (error) {
      return (null, error.failure);
    } on Object {
      return (null, null);
    }
  }
}
