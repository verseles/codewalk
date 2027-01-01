import 'dart:async';

import 'origin_lock.dart';

typedef OriginLock =
    Future<T> Function<T>(String name, Future<T> Function() operation);

/// The lock that browser tabs share, which stops being waited for while the
/// page is [leaving]: a page that closes is never told that it holds one, and
/// what it does not store in microtasks is lost (#788).
final class LeavingLock {
  LeavingLock([this._lock = runExclusive]);

  final OriginLock _lock;

  /// One for each change that still waits for the lock.
  final _waiting = <Completer<void>>{};
  int _leaving = 0;

  Future<T> run<T>(String name, Future<T> Function() operation) {
    if (_leaving > 0) return operation();
    final left = Completer<void>();
    Future<T>? running;
    Future<T> start() {
      _waiting.remove(left);
      return running ??= operation();
    }

    _waiting.add(left);
    return Future.any([
      _lock(name, start),
      left.future.then((_) => start()),
    ]).whenComplete(() => _waiting.remove(left));
  }

  Future<void> leaving(Future<void> Function() flush) async {
    _leaving++;
    // Also a change that waits for the lock already, or it would hold up the
    // queue it is in.
    for (final left in [..._waiting]) {
      left.complete();
    }
    _waiting.clear();
    try {
      await flush();
    } finally {
      _leaving--;
    }
  }
}
