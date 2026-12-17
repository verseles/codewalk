import 'dart:async';

/// Keeps a conversation that catches up with its server from saying so for
/// a while: most syncs end sooner, and only one that lasts is worth a word.
///
/// The wait starts when the view stops being current, and starts over only
/// once it was current again, so a retry after a failure reports at once.
final class SyncQuiet {
  SyncQuiet(this._changed, {this.wait = const Duration(seconds: 7)});

  final void Function() _changed;
  final Duration wait;
  Timer? _timer;
  bool _waited = false;

  /// Whether a sync under way still goes unreported.
  bool get active => !_waited;

  /// Follows whether the view is [current].
  void follow({required bool current}) {
    if (current) {
      _timer?.cancel();
      _timer = null;
      _waited = false;
    } else if (!_waited) {
      _timer ??= Timer(wait, () {
        _timer = null;
        _waited = true;
        _changed();
      });
    }
  }

  void dispose() => _timer?.cancel();
}
