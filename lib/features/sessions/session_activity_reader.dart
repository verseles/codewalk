import 'dart:async';

import '../../shared/sessions/session_activity.dart';
import '../../shared/sessions/session_catalog_source.dart';

/// Reads the activity of the selected profile: the running sessions and the
/// sessions of every open project that wait for the user (#668).
///
/// One read runs at a time; a request during it becomes one more read. A read
/// of a profile that was left is dropped, a request the new profile made
/// during it still runs, and a failure leaves its part unknown without
/// touching the rows.
class SessionActivityReader {
  SessionActivityReader({
    required this.source,
    required this.directories,
    required this.notify,
    required this.answered,
  });

  /// The selected profile's source, or null while there is none or the list
  /// is gone.
  final SessionCatalogSource? Function() source;

  /// The locations whose pending permission requests and forms are read, the
  /// shown one first.
  final Set<String> Function() directories;

  /// Tells the list that the activity changed: the shown location answered
  /// and the others are still read.
  final void Function() notify;

  /// Tells the list that a whole read ended.
  final void Function() answered;

  /// The activity the endpoint last reported.
  SessionActivity activity = const SessionActivity();

  /// How long after an answer that misses a location the one re-read waits: a
  /// session that waits there tells nothing by itself.
  static const missingRetry = Duration(seconds: 15);
  Timer? _retry;
  bool _retrying = false;

  /// Whether a read is in flight.
  bool get reading => _reading;
  bool _reading = false;
  bool _again = false;

  /// Counts the drops of the feed: what was asked before one is not told
  /// after it.
  int _generation = 0;

  /// The feed dropped: what was told, or is being read, is not known any more.
  void lost() {
    _generation++;
    activity = const SessionActivity();
  }

  /// Forgets the activity and its re-read.
  void clear() {
    activity = const SessionActivity();
    _retry?.cancel();
    _retry = null;
    _retrying = false;
  }

  /// Forgets the activity and a request of the profile that was left.
  void reset() {
    clear();
    _again = false;
  }

  Future<void> sync() async {
    final source = this.source();
    if (source == null) return;
    if (_reading) {
      _again = true;
      return;
    }
    _reading = true;
    try {
      do {
        _again = false;
        _retry?.cancel();
        _retry = null;
        final retrying = _retrying;
        _retrying = false;
        final asked = directories();
        final generation = _generation;
        final activity = await source.activity(
          directories: asked,
          onShown: (activity) {
            if (!identical(source, this.source()) ||
                generation != _generation) {
              return;
            }
            this.activity = activity;
            notify();
          },
        );
        if (!identical(source, this.source())) return;
        if (generation != _generation) continue;
        this.activity = activity;
        answered();
        // One re-read, whatever it answers: the next event asks again.
        if (!retrying && !activity.directories.containsAll(asked)) {
          _retry = Timer(missingRetry, () {
            _retrying = true;
            unawaited(sync());
          });
        }
      } while (_again);
    } finally {
      _reading = false;
      if (_again && !identical(source, this.source())) {
        _again = false;
        unawaited(sync());
      }
    }
  }
}
