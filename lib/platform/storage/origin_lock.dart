/// Runs work one at a time across every tab of this site, so two tabs never
/// interleave the steps of one journaled change. A native app has one
/// process per profile store, where the store's own queue suffices.
library;

export 'origin_lock_web.dart' if (dart.library.io) 'origin_lock_io.dart';
