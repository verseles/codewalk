import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../shared/sessions/session_catalog_source.dart';

/// Whether [source] can search the whole server's sessions.
bool sessionSearchSupported(SessionCatalogSource? source) {
  if (source is! SessionListCapabilitySource) return false;
  final capability = (source as SessionListCapabilitySource)
      .listCapabilities[SessionListCapabilities.search];
  return capability?.isAvailable == true &&
      capability?.support.known == Support.native;
}

/// A search of the whole server's conversations as text is typed: after a
/// pause, one bounded page. Without the capability it finds nothing, so its
/// caller keeps showing only what it already lists.
///
/// Results belong to the text and to the source that gave them: another text,
/// or another source in its place, drops them and whatever is still on its
/// way.
class SessionServerSearch extends ChangeNotifier {
  SessionServerSearch({
    required this.source,
    required this.allowed,
    this.delay = const Duration(milliseconds: 300),
    this.limit = 30,
  });

  /// The source of the shown server now, or null while it has none.
  final SessionCatalogSource? Function() source;

  /// Which of the server's matches this search may show.
  final bool Function(SessionSummary row) allowed;
  final Duration delay;
  final int limit;

  Timer? _timer;
  SessionCatalogTask? _task;
  int _generation = 0;
  String _text = '';

  /// The source [_text] was searched on.
  SessionCatalogSource? _searched;
  List<SessionSummary> _rows = const [];
  bool _loading = false;
  bool _failed = false;
  bool _disposed = false;

  bool get _current => identical(source(), _searched);

  bool get loading => _loading && _current;
  bool get failed => _failed && _current;

  /// The matches the caller may show, in the server's order.
  List<SessionSummary> get matches => [
    if (_current)
      for (final row in _rows)
        if (allowed(row)) row,
  ];

  /// The [matches] that are not among the rows already [shown].
  List<SessionSummary> others(Iterable<SessionSummary> shown) {
    final visible = {for (final row in shown) row.info.ref};
    return [
      for (final row in matches)
        if (!visible.contains(row.info.ref)) row,
    ];
  }

  /// Retries the current query after a rejected or timed-out server read.
  void retry() {
    final text = _text;
    _text = '';
    update(text);
  }

  /// Searches for [text] after the pause; empty text clears the results. The
  /// same text searches again only when the source changed.
  void update(String text) {
    if (_disposed) return;
    final trimmed = text.trim();
    final current = source();
    if (trimmed == _text && identical(current, _searched)) return;
    _text = trimmed;
    _searched = current;
    _failed = false;
    _timer?.cancel();
    _task?.cancel();
    final generation = ++_generation;
    if (trimmed.isEmpty || !sessionSearchSupported(current)) {
      _set(rows: const [], loading: false);
      return;
    }
    _set(rows: const [], loading: true);
    _timer = Timer(delay, () => unawaited(_run(current!, trimmed, generation)));
  }

  Future<void> _run(
    SessionCatalogSource searched,
    String text,
    int generation,
  ) async {
    if (!_current) {
      // The server changed, or reloads, during the pause: asked for again,
      // the same text starts over.
      _text = '';
      _searched = null;
      return _set(rows: const [], loading: false);
    }
    SessionCatalogTask? task;
    try {
      task = _task = searched.list(SessionQuery(search: text, limit: limit));
      final page = await task.result;
      if (generation != _generation) return;
      // One bounded page is the product contract.
      _set(rows: page.items, loading: false);
    } on Object {
      // A failed search leaves the caller's own rows as they are, with Retry.
      if (generation != _generation) return;
      _failed = true;
      _set(rows: const [], loading: false);
    } finally {
      if (identical(_task, task)) _task = null;
    }
  }

  void _set({required List<SessionSummary> rows, required bool loading}) {
    _rows = rows;
    _loading = loading;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _timer?.cancel();
    _task?.cancel();
    super.dispose();
  }
}
