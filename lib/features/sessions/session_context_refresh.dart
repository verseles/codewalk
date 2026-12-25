import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/sessions/session_catalog_source.dart';
import 'session_pages.dart';

/// The head rows last read for one open project context the list does not
/// show, and whether they are all of its sessions.
final class SessionContextSnapshot {
  SessionContextSnapshot(
    Iterable<SessionSummary> rows, {
    required this.complete,
    this.kept = false,
  }) : rows = List.unmodifiable(rows);
  final List<SessionSummary> rows;
  final bool complete;

  /// Whether they are from an earlier run of the app, not read in this one
  /// (#452): they show, and decide nothing.
  final bool kept;

  /// Whether [ref] is a row read in this run.
  bool holds(SessionRef ref) => !kept && rows.any((row) => row.info.ref == ref);
}

enum _PassOutcome { ok, interrupted, passing, stopped }

/// Re-reads the head page of the open contexts the list does not show, one
/// at a time, so their counts and recent sessions follow the server without
/// a request per row or per event.
///
/// A pass is coalesced: requests during a pass become one more pass, and
/// passes start at least [minInterval] apart. Passing read failures retry by
/// themselves with a wait that doubles from [minInterval] up to sixteen times
/// it, at most eight failed passes in a row; a rate limit waits the cap at
/// once. A read interrupted by a server-list reload is not a failure and
/// resumes when the reload ends. Other failures stop the automatic passes
/// until the next explicit [refresh].
final class SessionContextRefresh {
  SessionContextRefresh({
    required this.read,
    required this.publish,
    this.family,
    this.failed,
    this.minInterval = const Duration(seconds: 10),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// Starts the head read of one context, or throws when the server is not
  /// ready.
  final SessionCatalogTask Function(String directory) read;

  /// Receives a context's fresh head rows; it drops them when the context
  /// was closed or the server changed meanwhile.
  final void Function(String directory, SessionContextSnapshot snapshot)
  publish;

  /// The other checkouts read with a context.
  final SessionFamily? Function(String directory)? family;

  /// Told when a pass ends with a read that failed.
  final void Function()? failed;
  final Duration minInterval;
  final DateTime Function() _now;

  /// The contexts each pass reads, in order.
  List<String> _directories = const [];
  int _token = 0;
  bool _running = false;
  bool _again = false;
  bool _halted = false;

  /// A [refresh] came during the pass: it runs at once after it, however
  /// that pass ends.
  bool _asked = false;
  int _failures = 0;
  DateTime? _earliest;
  Timer? _timer;
  SessionCatalogTask? _task;

  /// Whether the last pass had a read that failed; the next good pass, or a
  /// [refresh], clears it.
  bool get failing => _failures > 0 || _halted;

  /// The open contexts the list does not show. A context new to the set is
  /// read at once; one that left it stops being read.
  void track(Iterable<String> directories, {Set<String> known = const {}}) {
    final next = directories.toList(growable: false);
    final fresh = next.any(
      (d) => !_directories.contains(d) && !known.contains(d),
    );
    _directories = next;
    // With nothing to read, no failure is left to tell.
    if (next.isEmpty) {
      _failures = 0;
      _halted = false;
    }
    if (fresh) refresh();
  }

  /// A pass the user or a context change asked for: it lifts a stop and skips
  /// any wait.
  void refresh() {
    _failures = 0;
    _halted = false;
    _earliest = null;
    _timer?.cancel();
    _timer = null;
    _asked = _running;
    _schedule(immediate: true);
  }

  /// A change the server reported: a pass within the current wait, unless
  /// the automatic passes stopped.
  void changed() {
    if (_halted || _failures >= 8) return;
    _schedule(immediate: false);
  }

  void _schedule({required bool immediate}) {
    if (_directories.isEmpty) return;
    if (_running) {
      _again = true;
      return;
    }
    if (_timer != null) return;
    final now = _now();
    final earliest = _earliest;
    final wait = immediate || earliest == null || !now.isBefore(earliest)
        ? Duration.zero
        : earliest.difference(now);
    final token = _token;
    _timer = Timer(wait, () {
      _timer = null;
      if (token == _token) unawaited(_pass(token));
    });
  }

  Future<void> _pass(int token) async {
    _running = true;
    _again = false;
    var outcome = _PassOutcome.ok;
    var rateLimited = false;
    void recordFailure(Object error) {
      final failure = error is SessionCatalogException ? error.failure : null;
      if (failure == SessionCatalogFailure.cancelled) {
        outcome = _PassOutcome.interrupted;
        return;
      }
      if (sessionCatalogFailurePasses(failure)) {
        if (outcome == _PassOutcome.ok) outcome = _PassOutcome.passing;
        if (failure == SessionCatalogFailure.rateLimited) {
          rateLimited = true;
        }
        return;
      }
      outcome = _PassOutcome.stopped;
    }

    try {
      for (final directory in _directories.toList()) {
        if (token != _token) return;
        if (!_directories.contains(directory)) continue;
        // What this read asks for, whatever changes until it answers.
        final asked = family?.call(directory);
        final SessionCatalogTask task;
        try {
          task = read(directory);
        } on Object catch (error) {
          recordFailure(error);
          break;
        }
        _task = task;
        try {
          final page = await task.result;
          if (token != _token) return;
          publish(
            directory,
            SessionContextSnapshot(
              page.items,
              complete: endsSessionList(page, asked),
            ),
          );
        } on Object catch (error) {
          if (token != _token) return;
          recordFailure(error);
          if (outcome != _PassOutcome.passing || rateLimited) break;
        } finally {
          if (identical(_task, task)) _task = null;
        }
      }
    } finally {
      if (token == _token) {
        _running = false;
        final now = _now();
        switch (outcome) {
          case _PassOutcome.ok:
            _failures = 0;
            _earliest = now.add(minInterval);
            if (_again) _schedule(immediate: false);
          case _PassOutcome.interrupted:
            _again = true;
          case _PassOutcome.passing:
            _failures++;
            final cap = minInterval * 16;
            final doubled = _failures > 4
                ? cap
                : minInterval * (1 << (_failures - 1));
            final wait = rateLimited ? cap : doubled;
            _earliest = now.add(wait > cap ? cap : wait);
            if (_failures < 8) _schedule(immediate: false);
            failed?.call();
          case _PassOutcome.stopped:
            _halted = true;
            failed?.call();
        }
        if (_asked) {
          _asked = false;
          refresh();
        }
      }
    }
  }

  /// Stops every pass and read: the server or its binding changed.
  void cancel() {
    _token++;
    _timer?.cancel();
    _timer = null;
    _task?.cancel();
    _task = null;
    _running = false;
    _again = false;
    _halted = false;
    _asked = false;
    _failures = 0;
    _earliest = null;
    _directories = const [];
  }
}
