import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../shared/manage/server_manage.dart';
import '../../shared/sessions/session_catalog_changes.dart';
import '../hosts/hosts_controller.dart';

enum ManageProblemKind {
  refused,

  /// Not known whether the server got the action.
  uncertain,
  notSent,

  /// The row the action was for is no longer listed.
  gone,
}

/// What came of an action that did not reach what the user wanted.
typedef ManageProblem = ({String name, ManageProblemKind kind, String? detail});

typedef _Action<T> = ({
  String id,
  String name,
  ManageResult result,
  bool Function(T? now) settled,
});

/// One list a server keeps and the actions on its rows.
///
/// It is bound to one saved server: once that server is removed, or its
/// address or credential changes, the connection closes and the rows are
/// dropped. An action is sent once; what came of it is decided by reading the
/// list again, never by its answer alone.
class ManageListController<T> extends ChangeNotifier {
  ManageListController({
    required this.hosts,
    required this.profile,
    required this.manage,
    required this.version,
    required Future<List<T>> Function(ServerManageSource source) read,
    required String Function(T row) idOf,
    required String Function(T row) nameOf,
    int Function(T a, T b)? order,
    bool Function(T row)? moving,
    SessionCatalogChangesFactory? events,
  }) : _readRows = read,
       _idOf = idOf,
       _nameOf = nameOf,
       _order = order,
       _moving = moving,
       _events = events {
    hosts.addListener(_hostsChanged);
  }

  final HostsController hosts;
  final EndpointProfile profile;
  final ServerManage manage;
  final String version;
  final Future<List<T>> Function(ServerManageSource source) _readRows;
  final String Function(T row) _idOf;
  final String Function(T row) _nameOf;

  /// The order of the first read. Later ones keep each row where it is and
  /// put new ones last, so a tap never lands on a row that moved.
  final int Function(T a, T b)? _order;

  /// Whether a row changes by itself while it is as it is.
  final bool Function(T row)? _moving;

  /// The server's event stream, for a list it tells the changes of. While it
  /// is live nothing is read by the clock.
  final SessionCatalogChangesFactory? _events;
  SessionCatalogChanges? _feed;
  StreamSubscription<SessionCatalogSignal>? _signals;
  bool _live = false;

  /// Something changed while a read was in flight.
  bool _again = false;

  /// The list is read again this often while something moves on it, only
  /// while visible and at most this long after the user last did something
  /// (v2-plan §6.14).
  static const _pace = Duration(seconds: 3);
  static const _longest = Duration(minutes: 5);
  Timer? _next;
  Timer? _limit;

  /// How long a list is followed after [follow] though nothing moves on it.
  static const _settling = Duration(seconds: 30);
  Timer? _settle;

  List<T>? _rows;
  ManageFailure? _failure;
  ManageProblem? _problem;
  _Action<T>? _last;
  final _busy = <String>{};
  final _held = <String>{};
  EndpointCredential? _credential;
  ServerManageSource? _source;
  Future<bool>? _reading;
  int _generation = 0;
  bool _visible = true;
  bool _disposed = false;

  /// The rows last read, or null before the first read.
  List<T>? get rows => _rows;

  /// The connection in use; another one takes its place with another
  /// credential.
  ServerManageSource? get source => _source;

  /// Why the last read failed; the rows then are of an earlier one.
  ManageFailure? get failure => _failure;
  bool get loading => _reading != null;

  /// Whether the rows are what the last read answered, which actions need.
  bool get current => _rows != null && _failure == null;
  ManageProblem? get problem => _problem;

  /// Whether an action on [row] waits for its answer and for the read that
  /// follows it.
  bool isBusy(T row) => _busy.contains(_idOf(row));

  /// Whether an action on [row] that lasts as long as what it started is on
  /// its way; the row takes other actions meanwhile.
  bool isHeld(T row) => _held.contains(_idOf(row));

  bool canAct(T row) => current && !isBusy(row);

  EndpointCredential? _currentCredential() =>
      hosts.isCurrentProfile(profile) ? hosts.credentialFor(profile) : null;

  void _hostsChanged() {
    // While the servers are read again, their credentials are missing.
    if (_disposed || hosts.loading || _source == null) return;
    if (_credential?.matches(_currentCredential()) ?? false) return;
    _unbind();
    notifyListeners();
  }

  void _unbind() {
    _generation++;
    _source?.close();
    _source = null;
    _leaveFeed();
    _again = false;
    _credential = null;
    _reading = null;
    _rows = null;
    _problem = null;
    _last = null;
    _busy.clear();
    _held.clear();
    _rest();
    _failure = ManageFailure.authenticationRequired;
  }

  bool _bind() {
    if (_source != null) return true;
    if (hosts.loading) {
      _failure = ManageFailure.unavailable;
      return false;
    }
    final credential = _currentCredential();
    if (credential == null) {
      _failure = ManageFailure.authenticationRequired;
      return false;
    }
    _credential = credential;
    final source = _source = manage.open(profile, credential, version: version);
    if (_events case final events?) {
      unawaited(_join(events, credential, source));
    }
    return true;
  }

  /// Listens to the stream the app already has open for the server.
  Future<void> _join(
    SessionCatalogChangesFactory events,
    EndpointCredential credential,
    ServerManageSource source,
  ) async {
    final SessionCatalogChanges feed;
    try {
      feed = await events(profile, credential);
    } on Object {
      // Without a stream the clock tells.
      return;
    }
    if (_disposed || !identical(source, _source)) {
      feed.close();
      return;
    }
    _feed = feed;
    _signals = feed.signals.listen(
      (signal) {
        switch (signal) {
          case SessionCatalogConnection(:final connected):
            if (connected == _live) return;
            _live = connected;
            // What changed while it was down is not told again.
            connected ? _changed() : _follow();
          case McpServersChanged():
            _changed();
          case SessionCatalogChanged() ||
              SessionActivityChanged() ||
              ProjectCatalogChanged():
            break;
        }
      },
      onDone: () {
        _leaveFeed();
        _follow();
      },
    );
  }

  void _changed() {
    if (!_visible) return;
    if (_reading == null) {
      unawaited(reload());
    } else {
      _again = true;
    }
  }

  void _leaveFeed() {
    unawaited(_signals?.cancel());
    _feed?.close();
    _signals = null;
    _feed = null;
    _live = false;
  }

  /// Reads the list again because the user asked, who has then seen what the
  /// last action came to.
  Future<void> refresh() {
    _problem = null;
    _last = null;
    _watch();
    return reload();
  }

  /// Starts the time in which a moving list is read again by itself.
  void _watch() {
    _rest();
    if (_moving == null || !_visible) return;
    _limit = Timer(_longest, _rest);
  }

  void _rest() {
    _next?.cancel();
    _limit?.cancel();
    _settle?.cancel();
    _next = _limit = _settle = null;
  }

  /// Keeps reading the list for a while, since what was done shows on it
  /// later.
  void follow() {
    _watch();
    if (_limit != null) _settle = Timer(_settling, () => _settle = null);
    _follow();
  }

  void _follow() {
    _next?.cancel();
    _next = null;
    if (_limit == null || _reading != null || _live) return;
    if (_held.isEmpty && _settle == null && !(_rows?.any(_moving!) ?? false)) {
      return;
    }
    _next = Timer(_pace, () => unawaited(reload()));
  }

  /// Reads the list again; a read in flight answers for this one too.
  Future<void> reload() async {
    if (_disposed) return;
    await (_reading ?? _startRead());
  }

  void setVisible(bool visible) {
    if (_disposed || visible == _visible) return;
    _visible = visible;
    if (visible) {
      _watch();
      unawaited(reload());
    } else {
      _rest();
    }
  }

  Future<bool> _startRead() {
    if (!_bind()) {
      notifyListeners();
      return Future.value(false);
    }
    final generation = ++_generation;
    final reading = _reading = _read(generation, _source!);
    notifyListeners();
    return reading;
  }

  /// Whether the newest read, this one or a later one, succeeded.
  Future<bool> _read(int generation, ServerManageSource source) async {
    List<T>? read;
    var failure = ManageFailure.unreadable;
    try {
      read = await _readRows(source);
    } on ManageException catch (error) {
      failure = error.failure;
    } on Object {
      // An answer nobody expected is one that cannot be read.
    }
    if (_disposed) return false;
    if (generation != _generation) return await _reading ?? false;
    _reading = null;
    if (read == null) {
      _failure = failure;
    } else {
      _failure = null;
      _rows = _placed(read);
      _judge(read: true);
    }
    if (_again) {
      _again = false;
      if (_visible) unawaited(_startRead());
    }
    _follow();
    notifyListeners();
    return read != null;
  }

  List<T> _placed(List<T> read) {
    final before = _rows;
    final next = {for (final row in read) _idOf(row): row};
    if (before == null) {
      final first = next.values.toList();
      if (_order case final order?) first.sort(order);
      return List.unmodifiable(first);
    }
    return List.unmodifiable([
      for (final row in before) ?next.remove(_idOf(row)),
      ...next.values,
    ]);
  }

  /// Sends one action on [row], once, then reads the list. [settled] tells
  /// from the row as it is then, or null when it is no longer listed, whether
  /// what the user wanted is the case, whoever did it. A [held] action lasts
  /// as long as what it started, and the row takes others meanwhile.
  Future<void> act(
    T row,
    Future<ManageResult> Function(ServerManageSource source) send, {
    required bool Function(T? now) settled,
    bool held = false,
  }) async {
    final source = _source;
    if (_disposed || source == null || !canAct(row)) return;
    final id = _idOf(row);
    final waiting = held ? _held : _busy;
    if (!waiting.add(id)) return;
    _problem = null;
    _last = null;
    _watch();
    _follow();
    notifyListeners();
    ManageResult result;
    try {
      result = await send(source);
    } on Object {
      result = const ManageResult(ManageOutcome.uncertain);
    }
    // Another credential: the answer is of a list no longer shown.
    if (_disposed || !identical(source, _source)) return;
    _last = (id: id, name: _nameOf(row), result: result, settled: settled);
    final read = await _startRead();
    if (_disposed || !identical(source, _source)) return;
    if (!read) _judge(read: false);
    waiting.remove(id);
    notifyListeners();
  }

  /// Says what the last action came to, again after each read: one that was
  /// uncertain may turn out to be done.
  void _judge({required bool read}) {
    final last = _last;
    if (last == null) return;
    final now = _rows?.where((row) => _idOf(row) == last.id).firstOrNull;
    final done = read && last.settled(now);
    if (done) _last = null;
    final kind = done
        ? null
        : read && now == null
        ? ManageProblemKind.gone
        : switch (last.result.outcome) {
            ManageOutcome.done => null,
            ManageOutcome.refused => ManageProblemKind.refused,
            ManageOutcome.uncertain => ManageProblemKind.uncertain,
            ManageOutcome.notSent => ManageProblemKind.notSent,
          };
    _problem = kind == null
        ? null
        : (name: last.name, kind: kind, detail: last.result.detail);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    hosts.removeListener(_hostsChanged);
    _generation++;
    _rest();
    _leaveFeed();
    _source?.close();
    super.dispose();
  }
}
