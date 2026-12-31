import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:dartssh2/dartssh2.dart' show SftpClient;

import 'byte_channel.dart';
import 'host_connection.dart';
import 'ssh_connection.dart';
import 'ssh_observer.dart';
import 'ssh_pool_key.dart';
import 'ssh_ready_shells.dart';
import 'ssh_transport.dart';

/// A leased view over a pooled transport. Kept separate from [SshConnection]
/// so existing test fakes implementing [SshConnection] remain unchanged.
abstract interface class SharedSshLease implements SshConnection {
  Object get transportToken;

  /// Promotes a probe-acquired lease into a regular working lease so adopting
  /// it resets the idle linger clock on release.
  void promoteFromProbe();
}

/// Whether two connections share the same underlying pooled transport.
bool sameSshTransport(HostConnection a, HostConnection b) =>
    a is SharedSshLease &&
    b is SharedSshLease &&
    identical(a.transportToken, b.transportToken);

typedef SshTransportDialer =
    Future<SshTransport> Function({
      required String host,
      required int port,
      required SshAccess login,
      required Duration timeout,
      SshObserver? observer,
      int? link,
    });

/// Process-wide pool of refcounted SSH transports shared across harnesses.
///
/// Each lease owns only the channels opened through it; closing a lease never
/// destroys another holder's channels.
final class SshConnectionPool {
  SshConnectionPool({
    SshTransportDialer? dialer,
    this.foregroundLinger = const Duration(minutes: 3),
    this.backgroundLinger = const Duration(seconds: 20),
    this.verifyTimeout = const Duration(seconds: 8),
    this.verifyIdleAfter = const Duration(seconds: 30),
    this.maxTransportsPerKey = 3,
    DateTime Function()? now,
    Timer Function(Duration, void Function())? schedule,
    SshObserver? observer,
  }) : _dialer = dialer ?? _defaultDialer,
       _now = now ?? DateTime.now,
       _schedule = schedule ?? Timer.new,
       _observer = observer;

  static final shared = SshConnectionPool();

  final SshTransportDialer _dialer;
  final Duration foregroundLinger;
  final Duration backgroundLinger;
  final Duration verifyTimeout;
  final Duration verifyIdleAfter;
  final int maxTransportsPerKey;
  final DateTime Function() _now;
  final Timer Function(Duration, void Function()) _schedule;

  SshObserver? _observer;
  bool _foreground = true;
  bool _disposed = false;

  final _entries = <SshPoolKey, _PoolTransport>{};
  final _overflow = <SshPoolKey, List<_PoolTransport>>{};
  final _inflight = <SshPoolKey, _InflightDial>{};
  final _pendingOverflow = <SshPoolKey, int>{};
  final _inflightOverflow = <SshPoolKey, List<_InflightDial>>{};
  final _allTransports = <_PoolTransport>{};

  static Future<SshTransport> _defaultDialer({
    required String host,
    required int port,
    required SshAccess login,
    required Duration timeout,
    SshObserver? observer,
    int? link,
  }) => connectSshTransport(
    host: host,
    port: port,
    login: login,
    timeout: timeout,
    observer: observer,
    link: link,
  );

  SshObserver? get observer => _observer;

  void setObserver(SshObserver? observer) => _observer = observer;

  int get transportCount => _allTransports.length;

  int get openChannels {
    var total = 0;
    for (final entry in _allTransports) {
      total += entry.transport.openChannels;
    }
    return total;
  }

  SshPoolKey? keyFor({
    required String host,
    required int port,
    required SshAccess login,
  }) => SshPoolKey.tryFrom(host: host, port: port, login: login);

  bool hasLive(SshPoolKey key) {
    final entry = _entries[key];
    return entry != null && !entry.closed && !entry.retired;
  }

  /// Acquires a channel-owning lease for [host]:[port] and [login].
  /// Unconfirmed host keys bypass the pool so verification never pools trust.
  Future<SshConnection> connect({
    required String host,
    required int port,
    required SshAccess login,
    Duration timeout = const Duration(seconds: 15),
    bool probe = false,
  }) async {
    if (_disposed) throw const SshException(SshFailure.disconnected);
    final key = SshPoolKey.tryFrom(host: host, port: port, login: login);
    if (key == null) {
      return SshConnection.connect(
        host: host,
        port: port,
        login: login,
        timeout: timeout,
        observer: _observer,
      );
    }

    while (!_disposed) {
      final existing = _entries[key];
      if (existing != null && existing.retired) {
        throw const SshException(SshFailure.disconnected);
      }
      if (existing != null && !existing.closed) {
        final activeVerify = existing.verifying;
        if (activeVerify != null) {
          final ok = await activeVerify;
          if (existing.retired) {
            throw const SshException(SshFailure.disconnected);
          }
          if (!ok || existing.closed || _disposed) continue;
          _hold(existing, probe: probe);
          _emitPool(
            SshPoolAction.reused,
            SshEventOutcome.success,
            count: existing.totalHolds,
            link: existing.linkFor(_observer),
          );
          return _createLease(existing, timeout, probe: probe);
        }
        final shouldVerify =
            existing.totalHolds == 0 &&
            existing.idleSince != null &&
            _now().difference(existing.idleSince!) > verifyIdleAfter;
        _hold(existing, probe: probe);
        if (!shouldVerify) {
          _emitPool(
            SshPoolAction.reused,
            SshEventOutcome.success,
            count: existing.totalHolds,
            link: existing.linkFor(_observer),
          );
          return _createLease(existing, timeout, probe: probe);
        }
        final ok = await _verifyEntry(existing, verifyTimeout);
        if (ok && !existing.closed && !existing.retired && !_disposed) {
          _emitPool(
            SshPoolAction.reused,
            SshEventOutcome.success,
            count: existing.totalHolds,
            link: existing.linkFor(_observer),
          );
          return _createLease(existing, timeout, probe: probe);
        }
        final wasRetired = existing.retired;
        _release(existing, probe: probe);
        if (wasRetired) throw const SshException(SshFailure.disconnected);
        continue;
      }

      final inflight = _inflight[key];
      if (inflight != null) {
        final link = inflight.link;
        inflight.waiters++;
        var releasedWaiter = false;
        void releaseWaiter() {
          if (releasedWaiter) return;
          releasedWaiter = true;
          inflight.waiters--;
        }

        final _PoolTransport entry;
        try {
          entry = await inflight.future.timeout(timeout);
        } on TimeoutException {
          releaseWaiter();
          throw const SshException(SshFailure.unreachable);
        } on Object {
          releaseWaiter();
          rethrow;
        }
        if (entry.retired) {
          releaseWaiter();
          throw const SshException(SshFailure.disconnected);
        }
        if (entry.closed || _disposed) {
          releaseWaiter();
          continue;
        }
        _hold(entry, probe: probe);
        releaseWaiter();
        _emitPool(
          SshPoolAction.joined,
          SshEventOutcome.success,
          count: entry.totalHolds,
          link: entry.linkFor(_observer) ?? link,
        );
        return _createLease(entry, timeout, probe: probe);
      }

      final entry = await _dialPrimary(
        key: key,
        host: host,
        port: port == 0 ? 22 : port,
        login: login,
        timeout: timeout,
        probe: probe,
      );
      if (entry == null) continue;
      return _createLease(entry, timeout, probe: probe);
    }
    throw const SshException(SshFailure.disconnected);
  }

  Future<_PoolTransport?> _dialPrimary({
    required SshPoolKey key,
    required String host,
    required int port,
    required SshAccess login,
    required Duration timeout,
    required bool probe,
  }) async {
    final activeObserver = _activeObserver;
    final link = activeObserver?.nextLink();
    final linkGen = activeObserver?.generation ?? -1;
    final completer = Completer<_PoolTransport>();
    final inflight = _InflightDial(completer.future, link, linkGen);
    inflight.waiters = 1;
    _inflight[key] = inflight;
    var callerExited = false;

    final dialFuture = _dialer(
      host: host,
      port: port,
      login: login,
      timeout: timeout,
      observer: activeObserver,
      link: link,
    );
    unawaited(
      dialFuture.then(
        (transport) {
          if (identical(_inflight[key], inflight)) _inflight.remove(key);
          if (_disposed || inflight.retired) {
            unawaited(transport.close().then((_) {}, onError: (Object _) {}));
            if (!completer.isCompleted) {
              completer.completeError(
                const SshException(SshFailure.disconnected),
              );
            }
            return;
          }
          final entry = _registerTransport(
            key: key,
            host: host,
            port: port,
            login: login,
            transport: transport,
            primary: true,
            link: link,
            linkGeneration: linkGen,
          );
          _emitPool(
            SshPoolAction.dialed,
            SshEventOutcome.success,
            count: inflight.waiters,
            link: entry.linkFor(_observer),
          );
          if (!completer.isCompleted) completer.complete(entry);
          // If every waiter timed out before dialing finished, start linger.
          if (inflight.waiters <= 0 && entry.totalHolds == 0 && !entry.closed) {
            _scheduleIdle(entry, resetTimer: true, useLinger: _currentLinger);
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          if (identical(_inflight[key], inflight)) _inflight.remove(key);
          if (error is SshException &&
              error.failure == SshFailure.changedHostKey) {
            evictHostPort(key.host, key.port);
          }
          if (!completer.isCompleted) {
            completer.completeError(error, stackTrace);
          }
        },
      ),
    );

    try {
      final entry = await completer.future.timeout(timeout);
      if (entry.retired) {
        callerExited = true;
        inflight.waiters--;
        throw const SshException(SshFailure.disconnected);
      }
      if (entry.closed || _disposed) {
        callerExited = true;
        inflight.waiters--;
        return null;
      }
      _hold(entry, probe: probe);
      callerExited = true;
      inflight.waiters--;
      return entry;
    } on TimeoutException {
      if (!callerExited) inflight.waiters--;
      throw const SshException(SshFailure.unreachable);
    } on Object {
      if (!callerExited) inflight.waiters--;
      rethrow;
    }
  }

  SshObserver? get _activeObserver {
    final obs = _observer;
    return obs != null && obs.enabled ? obs : null;
  }

  Duration get _currentLinger =>
      _foreground ? foregroundLinger : backgroundLinger;

  _PoolTransport _registerTransport({
    required SshPoolKey key,
    required String host,
    required int port,
    required SshAccess login,
    required SshTransport transport,
    required bool primary,
    required int? link,
    required int linkGeneration,
  }) {
    final entry = _PoolTransport(
      key: key,
      host: host,
      port: port,
      login: login,
      transport: transport,
      primary: primary,
      link: link,
      linkGeneration: linkGeneration,
    );
    _allTransports.add(entry);
    if (primary) {
      _entries[key] = entry;
    } else {
      (_overflow[key] ??= []).add(entry);
    }
    unawaited(
      transport.done.then(
        (_) => _handleDrop(entry, SshDropKind.remoteClosed),
        onError: (Object _) => _handleDrop(entry, SshDropKind.remoteClosed),
      ),
    );
    return entry;
  }

  SshConnection _createLease(
    _PoolTransport primary,
    Duration timeout, {
    required bool probe,
  }) {
    final leaseState = _LeaseState(this, primary, timeout, probe: probe);
    return leaseState.view;
  }

  int _activeOrPendingCount(SshPoolKey key) {
    // Count every non-closed transport (including retired ones still draining)
    // plus all in-flight primary and overflow reservations.
    var live = 0;
    for (final entry in _allTransports) {
      if (!entry.closed && entry.key == key) live++;
    }
    return live +
        (_inflight.containsKey(key) ? 1 : 0) +
        (_pendingOverflow[key] ?? 0);
  }

  Future<SshOverflowHandle?> _openOverflow(
    _LeaseState lease,
    SshTransport refused,
  ) async {
    final key = lease.primary.key;
    final probe = lease.probe;
    while (!_disposed && !lease.closed && !lease.primary.retired) {
      final existing = _overflow[key];
      _PoolTransport? best;
      if (existing != null) {
        for (final candidate in existing) {
          if (candidate.closed ||
              candidate.retired ||
              identical(candidate.transport, refused)) {
            continue;
          }
          if (best == null ||
              candidate.transport.openChannels < best.transport.openChannels) {
            best = candidate;
          }
        }
      }
      final activeCount = _activeOrPendingCount(key);
      // Reuse the least-loaded existing overflow if it has fewer channels than
      // the refused transport or if the transport cap is already reached.
      if (best != null &&
          (best.transport.openChannels < refused.openChannels ||
              activeCount >= maxTransportsPerKey)) {
        var joinedVerify = false;
        final activeVerify = best.verifying;
        if (activeVerify != null) {
          final ok = await activeVerify;
          if (!ok || best.closed || best.retired) continue;
          joinedVerify = true;
        }
        final shouldVerify =
            !joinedVerify &&
            best.totalHolds == 0 &&
            best.idleSince != null &&
            _now().difference(best.idleSince!) > verifyIdleAfter;
        _hold(best, probe: probe);
        if (shouldVerify) {
          final ok = await _verifyEntry(best, verifyTimeout);
          if (!ok || best.closed || best.retired || lease.closed) {
            _release(best, probe: probe);
            continue;
          }
        }
        final chosen = best;
        _emitPool(
          SshPoolAction.overflow,
          SshEventOutcome.success,
          count: _activeOrPendingCount(key),
          link: chosen.linkFor(_observer),
        );
        return (
          transport: chosen.transport,
          link: () => chosen.linkFor(_observer),
          release: () => _release(chosen, probe: probe),
        );
      }
      if (activeCount >= maxTransportsPerKey) {
        // Wait for an in-flight overflow dial instead of spuriously refusing.
        final pending = _inflightOverflow[key];
        if (pending != null && pending.isNotEmpty) {
          try {
            await pending.first.future.timeout(lease.timeout);
            continue;
          } on TimeoutException {
            return null;
          } on Object {
            continue;
          }
        }
        return null;
      }
      // Reserve the slot before awaiting so concurrent refusals honor the cap.
      _pendingOverflow[key] = (_pendingOverflow[key] ?? 0) + 1;
      final activeObserver = _activeObserver;
      final link = activeObserver?.nextLink();
      final linkGen = activeObserver?.generation ?? -1;
      final completer = Completer<_PoolTransport>();
      // Prevent uncaught async errors when no burst waiter joined this dial.
      completer.future.ignore();
      final inflight = _InflightDial(completer.future, link, linkGen);
      (_inflightOverflow[key] ??= []).add(inflight);
      try {
        final transport = await _dialer(
          host: lease.primary.host,
          port: lease.primary.port,
          login: lease.primary.login,
          timeout: lease.timeout,
          observer: activeObserver,
          link: link,
        );
        if (_disposed || lease.primary.retired || inflight.retired) {
          unawaited(transport.close().then((_) {}, onError: (Object _) {}));
          if (!completer.isCompleted) {
            completer.completeError(
              const SshException(SshFailure.disconnected),
            );
          }
          return null;
        }
        final entry = _registerTransport(
          key: key,
          host: lease.primary.host,
          port: lease.primary.port,
          login: lease.primary.login,
          transport: transport,
          primary: false,
          link: link,
          linkGeneration: linkGen,
        );
        if (lease.closed) {
          if (!completer.isCompleted) completer.complete(entry);
          _scheduleIdle(entry, resetTimer: true, useLinger: _currentLinger);
          return null;
        }
        _hold(entry, probe: probe);
        if (!completer.isCompleted) completer.complete(entry);
        _emitPool(
          SshPoolAction.overflow,
          SshEventOutcome.success,
          count: _activeOrPendingCount(key),
          link: entry.linkFor(_observer),
        );
        return (
          transport: entry.transport,
          link: () => entry.linkFor(_observer),
          release: () => _release(entry, probe: probe),
        );
      } on SshException catch (error) {
        if (!completer.isCompleted) completer.completeError(error);
        if (error.failure == SshFailure.changedHostKey) {
          evictHostPort(key.host, key.port);
        }
        if (_activeObserver?.generation == linkGen) {
          _emitPool(
            SshPoolAction.overflow,
            SshEventOutcome.failure,
            count: _activeOrPendingCount(key),
            link: link,
          );
        }
        return null;
      } on Object catch (error) {
        if (!completer.isCompleted) completer.completeError(error);
        if (_activeObserver?.generation == linkGen) {
          _emitPool(
            SshPoolAction.overflow,
            SshEventOutcome.failure,
            count: _activeOrPendingCount(key),
            link: link,
          );
        }
        return null;
      } finally {
        final remaining = (_pendingOverflow[key] ?? 1) - 1;
        if (remaining <= 0) {
          _pendingOverflow.remove(key);
        } else {
          _pendingOverflow[key] = remaining;
        }
        final list = _inflightOverflow[key];
        if (list != null) {
          list.remove(inflight);
          if (list.isEmpty) _inflightOverflow.remove(key);
        }
      }
    }
    return null;
  }

  void _hold(_PoolTransport entry, {required bool probe}) {
    entry.totalHolds++;
    if (!probe) {
      entry.workingHolds++;
      entry.idleSince = null;
      entry.backgroundExpired = false;
    }
    entry.idleTimer?.cancel();
    entry.idleTimer = null;
  }

  void _promote(_PoolTransport entry) {
    entry.workingHolds++;
    entry.idleSince = null;
    entry.backgroundExpired = false;
  }

  void _release(_PoolTransport entry, {required bool probe}) {
    if (entry.totalHolds > 0) entry.totalHolds--;
    if (!probe && entry.workingHolds > 0) {
      entry.workingHolds--;
      if (entry.workingHolds == 0 && entry.idleSince == null) {
        entry.idleSince = _now();
      }
    }
    if (entry.totalHolds > 0 || entry.closed) return;
    if (entry.retired || _disposed) {
      _evictAndClose(entry, SshDropKind.invalidated);
      return;
    }
    if (entry.backgroundExpired) {
      _evictAndClose(entry, SshDropKind.background);
      return;
    }
    _scheduleIdle(
      entry,
      resetTimer: !probe || entry.idleSince == null,
      useLinger: _currentLinger,
    );
  }

  void _scheduleIdle(
    _PoolTransport entry, {
    required bool resetTimer,
    required Duration useLinger,
  }) {
    entry.idleTimer?.cancel();
    entry.idleTimer = null;
    final now = _now();
    if (resetTimer || entry.idleSince == null) {
      entry.idleSince = now;
    }
    final elapsed = now.difference(entry.idleSince!);
    final remaining = useLinger - elapsed;
    if (remaining <= Duration.zero) {
      _evictAndClose(
        entry,
        _foreground ? SshDropKind.expired : SshDropKind.background,
      );
      return;
    }
    entry.idleTimer = _schedule(remaining, () {
      entry.idleTimer = null;
      if (entry.totalHolds > 0 || entry.closed) return;
      _evictAndClose(
        entry,
        _foreground ? SshDropKind.expired : SshDropKind.background,
      );
    });
  }

  /// Updates foreground/background linger policy. Returning to foreground
  /// first sweeps idle transports against the previous background deadline so
  /// frozen mobile timers cannot resurrect expired connections.
  void setForeground(bool foreground) {
    if (_disposed || _foreground == foreground) return;
    final previousLinger = _currentLinger;
    final entries = _allTransports.toList();
    if (foreground) {
      final now = _now();
      for (final entry in entries) {
        if (entry.closed) continue;
        final idleSince = entry.idleSince;
        if (idleSince == null || now.difference(idleSince) < previousLinger) {
          continue;
        }
        if (entry.totalHolds == 0) {
          _evictAndClose(entry, SshDropKind.background);
        } else if (entry.workingHolds == 0) {
          entry.backgroundExpired = true;
        }
      }
    }
    _foreground = foreground;
    final newLinger = _currentLinger;
    for (final entry in _allTransports.toList()) {
      if (entry.closed || entry.totalHolds > 0) continue;
      _scheduleIdle(entry, resetTimer: false, useLinger: newLinger);
    }
  }

  /// Runs a bounded single-flight ping against every live transport and
  /// closes any dead ones once so holders coalesce into one redial.
  Future<void> verifyAll({Duration? timeout}) async {
    if (_disposed) return;
    final limit = timeout ?? verifyTimeout;
    final entries = _allTransports.where((e) => !e.closed).toList();
    if (entries.isEmpty) return;
    await Future.wait([
      for (final entry in entries) _verifyEntry(entry, limit),
    ]);
  }

  void _verifyAsync(SshTransport transport) {
    for (final entry in _allTransports) {
      if (identical(entry.transport, transport) && !entry.closed) {
        unawaited(_verifyEntry(entry, verifyTimeout));
        return;
      }
    }
  }

  Future<bool> _verifyEntry(_PoolTransport entry, Duration timeout) {
    if (entry.closed) return Future.value(false);
    final inFlight = entry.verifying;
    if (inFlight != null) return inFlight;
    final future = _runVerifyEntry(entry, timeout);
    entry.verifying = future;
    future.whenComplete(() {
      if (identical(entry.verifying, future)) entry.verifying = null;
    });
    return future;
  }

  Future<bool> _runVerifyEntry(_PoolTransport entry, Duration timeout) async {
    final watch = _activeObserver != null ? (Stopwatch()..start()) : null;
    try {
      await entry.transport.verify(timeout);
      if (watch != null) {
        watch.stop();
        _emitPool(
          SshPoolAction.verifyOk,
          SshEventOutcome.success,
          elapsedMs: watch.elapsedMilliseconds,
          count: entry.totalHolds,
          link: entry.linkFor(_observer),
        );
      }
      return !entry.closed && !entry.retired;
    } on Object {
      if (watch != null) {
        watch.stop();
        _emitPool(
          SshPoolAction.verifyFailed,
          SshEventOutcome.failure,
          elapsedMs: watch.elapsedMilliseconds,
          count: entry.totalHolds,
          link: entry.linkFor(_observer),
        );
      }
      _evictAndClose(entry, SshDropKind.verifyFailed);
      return false;
    }
  }

  /// On a complete, error-free profile reconcile, closes idle transports for
  /// unsaved keys immediately, retires held ones, and marks matching in-flight
  /// dials retired so they never register on completion.
  void retain(Set<SshPoolKey> savedKeys) {
    if (_disposed) return;
    for (final entry in _allTransports.toList()) {
      if (entry.closed || savedKeys.contains(entry.key)) continue;
      entry.retired = true;
      if (entry.totalHolds == 0) {
        _evictAndClose(entry, SshDropKind.invalidated);
      }
    }
    for (final MapEntry(:key, :value) in _inflight.entries) {
      if (!savedKeys.contains(key)) value.retired = true;
    }
    for (final MapEntry(:key, :value) in _inflightOverflow.entries) {
      if (!savedKeys.contains(key)) {
        for (final inflight in value) {
          inflight.retired = true;
        }
      }
    }
  }

  /// Evicts idle transports and retires held/in-flight ones matching
  /// [host]:[port] after a confirmed changed host key (including fresh checks).
  void evictHostPort(String host, int port) {
    for (final entry in _allTransports.toList()) {
      if (entry.closed || !entry.key.matchesHostPort(host, port)) continue;
      entry.retired = true;
      if (entry.totalHolds == 0) {
        _evictAndClose(entry, SshDropKind.trustChanged);
      }
    }
    for (final MapEntry(:key, :value) in _inflight.entries) {
      if (key.matchesHostPort(host, port)) value.retired = true;
    }
    for (final MapEntry(:key, :value) in _inflightOverflow.entries) {
      if (key.matchesHostPort(host, port)) {
        for (final inflight in value) {
          inflight.retired = true;
        }
      }
    }
  }

  void _handleDrop(_PoolTransport entry, SshDropKind kind) {
    if (entry.closed) return;
    _evictState(entry);
    _emitDrop(entry, kind);
    entry.notifyDropped();
  }

  void _evictAndClose(_PoolTransport entry, SshDropKind kind) {
    if (entry.closed) return;
    _evictState(entry);
    _emitDrop(entry, kind);
    unawaited(entry.transport.close().then((_) {}, onError: (Object _) {}));
    entry.notifyDropped();
  }

  void _evictState(_PoolTransport entry) {
    entry.closed = true;
    entry.idleTimer?.cancel();
    entry.idleTimer = null;
    _allTransports.remove(entry);
    if (identical(_entries[entry.key], entry)) _entries.remove(entry.key);
    final overflow = _overflow[entry.key];
    if (overflow != null) {
      overflow.remove(entry);
      if (overflow.isEmpty) _overflow.remove(entry.key);
    }
  }

  void _emitPool(
    SshPoolAction action,
    SshEventOutcome outcome, {
    int? elapsedMs,
    int? count,
    int? link,
  }) {
    final observer = _activeObserver;
    if (observer == null) return;
    observer.onEvent(
      SshPoolEvent(
        action: action,
        outcome: outcome,
        severity: outcome == SshEventOutcome.success
            ? SshEventSeverity.info
            : SshEventSeverity.warning,
        elapsedMs: elapsedMs,
        count: count,
        link: link,
      ),
    );
  }

  void _emitDrop(_PoolTransport entry, SshDropKind kind) {
    final observer = _activeObserver;
    if (observer == null) return;
    observer.onEvent(
      SshDropEvent(
        kind: kind,
        holders: entry.totalHolds,
        outcome: kind == SshDropKind.expired || kind == SshDropKind.background
            ? SshEventOutcome.success
            : SshEventOutcome.failure,
        severity: kind == SshDropKind.expired || kind == SshDropKind.background
            ? SshEventSeverity.info
            : SshEventSeverity.warning,
        count: entry.transport.openChannels,
        link: entry.linkFor(observer),
      ),
    );
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final entries = _allTransports.toList();
    _entries.clear();
    _overflow.clear();
    _inflight.clear();
    _pendingOverflow.clear();
    _inflightOverflow.clear();
    _allTransports.clear();
    await Future.wait([
      for (final entry in entries)
        () async {
          entry.closed = true;
          entry.idleTimer?.cancel();
          entry.idleTimer = null;
          await entry.transport.close().then((_) {}, onError: (Object _) {});
          entry.notifyDropped();
        }(),
    ]);
  }
}

final class _PoolTransport {
  _PoolTransport({
    required this.key,
    required this.host,
    required this.port,
    required this.login,
    required this.transport,
    required this.primary,
    required int? link,
    required int linkGeneration,
  }) : _link = link,
       _linkGeneration = linkGeneration;

  final SshPoolKey key;
  final String host;
  final int port;
  final SshAccess login;
  final SshTransport transport;
  late final ready = SshReadyShells(transport);
  final bool primary;
  int? _link;
  int _linkGeneration;
  final _dropListeners = <void Function()>{};

  int totalHolds = 0;
  int workingHolds = 0;
  DateTime? idleSince;
  Timer? idleTimer;
  Future<bool>? verifying;
  bool retired = false;
  bool backgroundExpired = false;
  bool closed = false;

  int? linkFor(SshObserver? observer) {
    if (observer == null || !observer.enabled) return null;
    if (_link == null || _linkGeneration != observer.generation) {
      _linkGeneration = observer.generation;
      _link = observer.nextLink();
    }
    return _link;
  }

  void addDropListener(void Function() listener) {
    if (closed) {
      listener();
      return;
    }
    _dropListeners.add(listener);
  }

  void removeDropListener(void Function() listener) {
    _dropListeners.remove(listener);
  }

  void notifyDropped() {
    for (final listener in _dropListeners.toList()) {
      _dropListeners.remove(listener);
      listener();
    }
  }
}

final class _InflightDial {
  _InflightDial(this.future, this.link, this.linkGeneration);
  final Future<_PoolTransport> future;
  final int? link;
  final int linkGeneration;
  int waiters = 0;
  bool retired = false;
}

final class _LeaseState {
  _LeaseState(this.pool, this.primary, this.timeout, {required this.probe}) {
    _doneCompleter = Completer<void>();
    primary.addDropListener(_completeDone);
    view = _PooledSshLease(
      primary.token,
      this,
      DartSshConnection.view(
        primary.transport,
        timeout,
        getObserver: () => pool._observer,
        getLink: () => primary.linkFor(pool._observer),
        onRefusedRetry: (refused) => pool._openOverflow(this, refused),
        onExecTimeout: pool._verifyAsync,
        onClose: _releaseAll,
        externalDone: _doneCompleter.future,
        ready: primary.ready,
      ),
    );
  }

  final SshConnectionPool pool;
  final _PoolTransport primary;
  final Duration timeout;
  bool probe;
  late final Completer<void> _doneCompleter;
  late final SharedSshLease view;
  bool closed = false;

  void promoteFromProbe() {
    if (closed || !probe) return;
    probe = false;
    pool._promote(primary);
  }

  void _completeDone() {
    if (!_doneCompleter.isCompleted) _doneCompleter.complete();
  }

  Future<void> _releaseAll() async {
    if (closed) return;
    closed = true;
    primary.removeDropListener(_completeDone);
    _completeDone();
    pool._release(primary, probe: probe);
  }
}

extension on _PoolTransport {
  Object get token => this;
}

final class _PooledSshLease implements SharedSshLease {
  _PooledSshLease(this.transportToken, this._state, this._inner);

  @override
  final Object transportToken;
  final _LeaseState _state;
  final DartSshConnection _inner;

  @override
  void promoteFromProbe() => _state.promoteFromProbe();

  @override
  Future<void> get done => _inner.done;

  @override
  Future<void> close() => _inner.close();

  @override
  Future<SshRunResult> run(
    String command, {
    List<int>? stdin,
    Duration? timeout,
  }) => _inner.run(command, stdin: stdin, timeout: timeout);

  @override
  Future<SshProcess> start(String command) => _inner.start(command);

  @override
  Future<ByteChannel> forwardLocalUnix(String path) =>
      _inner.forwardLocalUnix(path);

  @override
  Future<SftpClient> sftp() => _inner.sftp();

  @override
  Future<SshProcess> shell({
    required int width,
    required int height,
    String? command,
  }) => _inner.shell(width: width, height: height, command: command);
}
