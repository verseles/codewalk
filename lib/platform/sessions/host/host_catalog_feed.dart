import 'dart:async';

import '../../../shared/sessions/session_catalog_changes.dart';

/// What one screen hears of the list of a harness that has no event stream.
final class HostCatalogFeed implements SessionCatalogChanges {
  HostCatalogFeed(this._closed, this._live);
  final void Function() _closed;
  bool _live;
  final _signals = StreamController<SessionCatalogSignal>.broadcast();

  void add(SessionCatalogSignal signal) {
    if (signal is SessionCatalogConnection) _live = signal.connected;
    if (!_signals.isClosed) _signals.add(signal);
  }

  @override
  Stream<SessionCatalogSignal> get signals => Stream.multi((listener) {
    listener.add(SessionCatalogConnection(_live));
    final subscription = _signals.stream.listen(
      listener.add,
      onDone: listener.close,
    );
    listener.onCancel = subscription.cancel;
  });

  @override
  void close() {
    if (_signals.isClosed) return;
    unawaited(_signals.close());
    _closed();
  }
}
