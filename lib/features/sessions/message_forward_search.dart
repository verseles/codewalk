import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../shared/sessions/session_catalog_source.dart';
import 'message_forward.dart';

/// Whether [source] can search the whole server's sessions.
bool sessionSearchSupported(SessionCatalogSource? source) {
  if (source is! SessionListCapabilitySource) return false;
  final capability = (source as SessionListCapabilitySource)
      .listCapabilities[SessionListCapabilities.search];
  return capability?.isAvailable == true &&
      capability?.support.known == Support.native;
}

/// The server-wide search of the Forward dialog (#555): with text typed,
/// after a pause, the unarchived top-level conversations of the whole server
/// outside the open projects. Nothing without the capability, so the dialog
/// keeps listing only the open projects.
final class ForwardServerSearch extends ChangeNotifier {
  ForwardServerSearch({
    required this.source,
    required this.from,
    this.delay = const Duration(milliseconds: 300),
    this.limit = 30,
  });

  final SessionCatalogSource? Function() source;
  final SessionRef from;
  final Duration delay;
  final int limit;

  Timer? _timer;
  SessionCatalogTask? _task;
  int _generation = 0;
  String _text = '';
  List<SessionSummary> _rows = const [];
  bool _loading = false;
  bool _failed = false;
  bool _disposed = false;

  bool get loading => _loading;
  bool get failed => _failed;

  /// Retries the current query after a rejected or timed-out server read.
  void retry() {
    final text = _text;
    _text = '';
    update(text);
  }

  /// Matches not already visible in the open-project groups. A server hit
  /// inside an open project still matters when the local head did not load it.
  List<SessionSummary> others(Iterable<SessionSummary> shown) {
    final visible = {for (final row in shown) row.info.ref};
    return [
      for (final row in _rows)
        if (forwardTargetAllowed(row, from) && !visible.contains(row.info.ref))
          row,
    ];
  }

  /// Searches for [text] after the pause; empty text clears the results.
  void update(String text) {
    final trimmed = text.trim();
    if (trimmed == _text) return;
    _text = trimmed;
    _failed = false;
    _timer?.cancel();
    _task?.cancel();
    final generation = ++_generation;
    if (trimmed.isEmpty || !sessionSearchSupported(source())) {
      _set(rows: const [], loading: false);
      return;
    }
    _set(rows: const [], loading: true);
    _timer = Timer(delay, () => unawaited(_run(trimmed, generation)));
  }

  Future<void> _run(String text, int generation) async {
    final current = source();
    if (current == null) return _set(rows: const [], loading: false);
    final task = current.list(SessionQuery(search: text, limit: limit));
    _task = task;
    try {
      final page = await task.result;
      if (generation != _generation) return;
      _set(rows: page.items, loading: false);
      // One bounded page is the product contract; open groups remain visible.
    } on Object {
      // A failed search leaves the open projects' list as it is, with Retry.
      if (generation != _generation) return;
      _failed = true;
      _set(rows: const [], loading: false);
    } finally {
      if (identical(_task, task)) _task = null;
    }
  }

  void _set({required List<SessionSummary> rows, required bool loading}) {
    if (_disposed) return;
    _rows = rows;
    _loading = loading;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _task?.cancel();
    super.dispose();
  }
}
