import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'session_reader.dart';

/// The folders of [sessions], in their order.
Set<String> openCodeFolders(Iterable<SessionInfo?> sessions) => {
  for (final info in sessions) ?info?.project?.canonicalDirectory,
};

/// Whether the folder of [session] is not in [read]: a first read learns the
/// conversation's own folder too late to list who asks there.
bool openCodeFolderUnread(SessionInfo? session, Set<String> read) =>
    !read.containsAll(openCodeFolders([session]));

/// Which session is below which, for the requests of sub-agents of
/// sub-agents (#679): a watched conversation shows those of every sub-agent
/// under it.
///
/// Only a `parentID` the server gave, in a creation event or a record, makes
/// a link. The pending lists of a location only say who asks there; what is
/// asked is read by session.
final class OpenCodeFamily {
  OpenCodeFamily(
    this._reader, {
    required Set<SessionRef>? Function(SessionRef top) followed,
    required Timer Function(Duration delay, void Function() run) schedule,
  }) : _followed = followed,
       _schedule = schedule;

  final OpenCodeSessionReader _reader;

  /// The direct sub-agents a conversation follows.
  final Set<SessionRef>? Function(SessionRef top) _followed;
  final Timer Function(Duration delay, void Function() run) _schedule;

  /// The levels between a conversation and a sub-agent it can show.
  static const maxDepth = 8;
  static const _maxParents = 2048;

  /// Askers placed by one read, each with at most [maxDepth] records.
  static const _maxPlaced = 20;
  static const _maxLocations = 4;
  static const _maxAskers = 64;
  static const _workers = 4;

  /// How long a hydration waits for who asks below, or for what is above.
  static const _limit = Duration(seconds: 5);

  final _parents = <SessionRef, SessionRef?>{};
  final _reading = <SessionRef, _RecordRead>{};
  final _askers = <SessionRef, Set<SessionRef>>{};

  void learn(SessionRef session, SessionRef? parent) {
    _parents
      ..remove(session)
      ..[session] = parent;
    if (_parents.length > _maxParents) _parents.remove(_parents.keys.first);
  }

  SessionRef? parentOf(SessionRef session) => _parents[session];

  /// Whether [session] is known to have no parent.
  bool isRoot(SessionRef session) =>
      _parents.containsKey(session) && _parents[session] == null;

  /// `[session, ..., top]` by known links, or null when [session] is not
  /// known to be below [top].
  List<SessionRef>? path(SessionRef session, SessionRef top) {
    if (session == top) return [top];
    final direct = _followed(top);
    final path = [session];
    while (path.length <= maxDepth) {
      final at = path.last;
      final up = direct != null && direct.contains(at) ? top : _parents[at];
      if (up == null || path.contains(up)) return null;
      path.add(up);
      if (up == top) return path;
    }
    return null;
  }

  /// The first session from [session] up whose parent is not known, or null
  /// when nothing more can be learned.
  SessionRef? unknownAbove(SessionRef session) {
    final seen = <SessionRef>{};
    SessionRef? at = session;
    while (at != null && seen.length < maxDepth && seen.add(at)) {
      if (!_parents.containsKey(at)) return at;
      at = _parents[at];
    }
    return null;
  }

  /// Reads the records above [session] that are not known, up to [top] when
  /// it is given. A read that fails leaves the rest unknown.
  Future<void> place(
    SessionRef session, {
    SessionRef? top,
    RequestCancellation? cancellation,
  }) async {
    while (top == null || path(session, top) == null) {
      final at = unknownAbove(session);
      if (at == null || at == top) return;
      await _record(at, cancellation);
      if (!_parents.containsKey(at)) return;
    }
  }

  /// [place] up to the real top, for a hydration of [session].
  Future<void> placeWithin(SessionRef session, RequestCancellation attempt) =>
      _within(attempt, (own) => place(session, cancellation: own));

  /// Who asks at [directories] and is below [top], with [also]. A list that
  /// fails adds nobody; what is not known in time is left out.
  Future<Set<SessionRef>> askingBelow(
    SessionRef top,
    Set<String> directories, {
    required Set<SessionRef> also,
    required RequestCancellation attempt,
  }) async {
    final below = {...also};
    await _within(attempt, (own) async {
      final askers = <SessionRef>{};
      Future<void> list(String directory) async {
        try {
          final asks = await _reader.readPendingSessions(
            directory,
            cancellation: own,
          );
          askers.addAll(asks.keys);
        } on OpenCodeSessionReadException {
          // Live events and the known askers still tell.
        }
      }

      await Future.wait(directories.take(_maxLocations).map(list));
      below.addAll(askers.where((asker) => path(asker, top) != null));
      final unplaced = askers
          .where((asker) => asker != top && !below.contains(asker))
          .where((asker) => unknownAbove(asker) != null)
          .take(_maxPlaced)
          .toList()
          .iterator;
      Future<void> worker() async {
        while (!own.isCancelled && unplaced.moveNext()) {
          final asker = unplaced.current;
          await place(asker, top: top, cancellation: own);
          if (path(asker, top) != null) below.add(asker);
        }
      }

      await Future.wait([for (var i = 0; i < _workers; i++) worker()]);
    });
    return {...below}..remove(top);
  }

  /// [asker], below [top], showed a request there.
  void asked(SessionRef top, SessionRef asker) {
    final askers = _askers[top] ??= {};
    askers
      ..remove(asker)
      ..add(asker);
    if (askers.length > _maxAskers) askers.remove(askers.first);
  }

  Set<SessionRef> askersOf(SessionRef top) => _askers[top] ?? const {};

  void forget(SessionRef top) => _askers.remove(top);

  void close() {
    for (final read in _reading.values.toList()) {
      read.cancellation.cancel();
    }
  }

  /// Runs [work] until it ends, [attempt] is cancelled or [_limit] passed;
  /// the last two cancel its reads.
  Future<void> _within(
    RequestCancellation attempt,
    Future<void> Function(RequestCancellation own) work,
  ) async {
    if (attempt.isCancelled) return;
    final own = RequestCancellation();
    final ended = own.onCancel.first;
    final attempted = attempt.onCancel.listen((_) => own.cancel());
    final timer = _schedule(_limit, own.cancel);
    try {
      await Future.any([work(own), ended]);
    } finally {
      timer.cancel();
      unawaited(attempted.cancel());
      own.cancel();
    }
  }

  /// Reads the record of [at] once for everyone who waits for it: it is
  /// cancelled only when nobody waits any more.
  Future<void> _record(SessionRef at, RequestCancellation? by) async {
    if (by != null && by.isCancelled) return;
    final read = _reading[at] ??= _start(at);
    read.waiting++;
    final left = Completer<void>();
    final leaving = by?.onCancel.listen((_) => left.complete());
    await Future.any([read.done, left.future]);
    unawaited(leaving?.cancel());
    if (--read.waiting > 0 || !identical(_reading[at], read)) return;
    _reading.remove(at);
    read.cancellation.cancel();
  }

  _RecordRead _start(SessionRef at) {
    final cancellation = RequestCancellation();
    Future<void> read() async {
      try {
        final row = await _reader.readSession(at, cancellation: cancellation);
        if (!cancellation.isCancelled) learn(at, row.info.lineage.parent);
      } on OpenCodeSessionReadException catch (error) {
        // A session that is gone leads nowhere.
        if (error.failure == OpenCodeSessionReadFailure.notFound) {
          learn(at, null);
        }
      }
    }

    return _RecordRead(cancellation, read());
  }
}

final class _RecordRead {
  _RecordRead(this.cancellation, this.done);

  final RequestCancellation cancellation;
  final Future<void> done;
  int waiting = 0;
}
