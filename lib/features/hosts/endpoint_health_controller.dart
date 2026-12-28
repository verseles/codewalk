import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import 'hosts_controller.dart';

/// Checking is neutral: no answer yet. Delayed means the first check has been
/// waiting for longer than [EndpointHealthController.delayedAfter] (#514).
/// Stopped is no failure: opening the server starts it (#763).
enum EndpointHealthStatus { checking, online, delayed, stopped, offline }

enum EndpointCredentialFailure { missing, unreadable, expired }

/// The one rule for a saved server's credential, shared by the health lane
/// and the server list.
EndpointCredentialFailure? endpointCredentialFailure({
  required bool unreadable,
  required EndpointCredential? credential,
  required DateTime now,
}) {
  if (unreadable) return EndpointCredentialFailure.unreadable;
  if (credential == null) return EndpointCredentialFailure.missing;
  final expiresAt = credential.expiresAt;
  if (expiresAt != null && !expiresAt.isAfter(now)) {
    return EndpointCredentialFailure.expired;
  }
  return null;
}

/// Endpoint reachability stays separate from a conversation's stream state.
final class EndpointHealthView {
  const EndpointHealthView({
    this.assessment,
    this.credentialFailure,
    this.checking = false,
    this.checkedAt,
    this.slow = false,
  });

  final EndpointAssessment? assessment;
  final EndpointCredentialFailure? credentialFailure;
  final bool checking;
  final DateTime? checkedAt;

  /// The first check has gone unanswered for longer than the delay threshold.
  final bool slow;

  EndpointHealthStatus get status {
    if (credentialFailure != null) return EndpointHealthStatus.offline;
    return switch (assessment?.status) {
      EndpointStatus.compatible => EndpointHealthStatus.online,
      null || EndpointStatus.cancelled =>
        slow ? EndpointHealthStatus.delayed : EndpointHealthStatus.checking,
      _ when assessment?.detail == EndpointDetail.notStarted =>
        EndpointHealthStatus.stopped,
      _ => EndpointHealthStatus.offline,
    };
  }
}

/// How long a return from the background hides a connection that is still
/// coming back: the open conversation's reconnect, the hamburger's server
/// and sync alerts and the Offline warning wait this long (#503, owner
/// 2026-11-25, was 5 s for the hamburger).
const liveResumeGrace = Duration(seconds: 7);

/// Observes every saved endpoint while the app is visible. Each probe belongs
/// to this lane; it never borrows or cancels the Hosts page's manual task.
final class EndpointHealthController extends ChangeNotifier {
  EndpointHealthController({
    required this.hosts,
    DateTime Function()? now,
    this.interval = const Duration(seconds: 10),
    this.delayedAfter = const Duration(seconds: 5),
  }) : _now = now ?? DateTime.now {
    if (interval <= Duration.zero) throw ArgumentError.value(interval);
    if (delayedAfter <= Duration.zero) {
      throw ArgumentError.value(delayedAfter);
    }
    hosts.addListener(_sync);
  }

  final HostsController hosts;
  final Duration interval;

  /// How long a server that never answered stays Checking before it reads
  /// Delayed. Rechecks of a known status never use it (owner, 2026-11-27).
  final Duration delayedAfter;
  final DateTime Function() _now;
  final _records = <String, _HealthRecord>{};
  Timer? _timer;
  Timer? _expiry;
  bool _started = false;
  bool _foreground = false;
  bool _disposed = false;
  DateTime? _resumedAt;

  bool get foreground => _foreground;
  DateTime? get resumedAt => _resumedAt;
  DateTime get now => _now().toUtc();
  bool get _ready =>
      hosts.loaded &&
      !hosts.loading &&
      !hosts.storageError &&
      hosts.pendingBindingChange == null;

  void start({required bool foreground}) {
    if (_disposed || _started) return;
    _started = true;
    _foreground = foreground;
    if (foreground) _resumedAt = now;
    if (!hosts.loaded && !hosts.loading) unawaited(hosts.load());
    _sync();
  }

  void setForeground(bool value) {
    if (_disposed || !_started || value == _foreground) return;
    _foreground = value;
    if (value) {
      _resumedAt = now;
      // A resume rechecks now, while retaining the server's retry fence.
      for (final record in _records.values) {
        record.nextAt = now;
        record.lastNetworkCheck = null;
      }
    }
    _sync();
  }

  EndpointHealthView view(EndpointProfile profile) {
    if (!_saved(profile)) return const EndpointHealthView();
    if (!_ready) {
      final record = _records[profile.id];
      if (record == null || !record.profile.sameBinding(profile)) {
        return const EndpointHealthView();
      }
      // Reloading temporarily empties the credential cache. It cannot prove
      // recovery from a confirmed failure or unblock the retained live view.
      final retained = EndpointHealthView(
        assessment: record.assessment,
        credentialFailure: record.credentialFailure,
        checkedAt: record.checkedAt,
      );
      return retained.status == EndpointHealthStatus.offline
          ? retained
          : const EndpointHealthView();
    }
    final credential = hosts.credentialFor(profile);
    final failure = _credentialFailure(profile, credential);
    final record = _records[profile.id];
    if (record == null || !_matches(record, profile, credential)) {
      return EndpointHealthView(credentialFailure: failure);
    }
    return EndpointHealthView(
      assessment: record.assessment,
      credentialFailure: failure,
      checking: record.task != null,
      checkedAt: record.checkedAt,
      slow: record.slow,
    );
  }

  bool canRefresh(EndpointProfile profile) {
    final record = _records[profile.id];
    return record != null &&
        _saved(profile) &&
        _canProbe(record, automatic: false);
  }

  Future<void> refresh(EndpointProfile profile) async {
    final record = _records[profile.id];
    if (record == null || !canRefresh(profile)) return;
    await _probe(record, asked: true);
  }

  /// Recheck saved endpoints after a network signal, without assuming that
  /// the signal says anything about the reachability of a particular server.
  void networkChanged({bool routeChanged = false}) {
    if (_disposed || !_started || !_foreground || !_ready) return;
    for (final record in _records.values) {
      final previous = record.assessment;
      if (previous?.retryDeferred == true ||
          (previous?.retryAt?.isAfter(now) ?? false)) {
        continue;
      }
      if (!routeChanged &&
          (record.lastNetworkCheck?.add(interval).isAfter(now) ?? false)) {
        continue;
      }
      if (record.task != null) _cancel(record);
      if (_canProbe(record, automatic: false)) {
        record.lastNetworkCheck = now;
        unawaited(
          _probe(record, connectionTimeout: const Duration(seconds: 5)),
        );
      }
    }
  }

  bool _saved(EndpointProfile profile) =>
      hosts.profiles.any((saved) => saved.sameBinding(profile));

  EndpointCredentialFailure? _credentialFailure(
    EndpointProfile profile,
    EndpointCredential? credential,
  ) => endpointCredentialFailure(
    unreadable: hosts.credentialUnreadable(profile),
    credential: credential,
    now: now,
  );

  bool _matches(
    _HealthRecord record,
    EndpointProfile profile,
    EndpointCredential? credential,
  ) =>
      record.profile.sameBinding(profile) &&
      (record.credential == null
          ? credential == null
          : record.credential!.matches(credential));

  void _sync() {
    if (_disposed || !_started) return;
    if (!_ready || !_foreground) {
      _timer?.cancel();
      _timer = null;
      _expiry?.cancel();
      _expiry = null;
      for (final record in _records.values) {
        _cancel(record);
      }
      _notify();
      return;
    }
    final ids = {for (final profile in hosts.profiles) profile.id};
    for (final id in _records.keys.toList()) {
      if (!ids.contains(id)) _cancel(_records.remove(id)!);
    }
    for (final profile in hosts.profiles) {
      final credential = hosts.credentialFor(profile);
      var record = _records[profile.id];
      if (record == null || !_matches(record, profile, credential)) {
        if (record != null) _cancel(record);
        record = _records[profile.id] = _HealthRecord(
          profile,
          credential,
          now,
          hosts.assessments[profile.id],
        );
      }
      final failure = _credentialFailure(profile, credential);
      if (failure != record.credentialFailure) {
        record.credentialFailure = failure;
        if (failure != null) _cancel(record);
      }
      final observed = hosts.assessments[profile.id];
      if (!identical(observed, record.hostAssessment)) {
        record.hostAssessment = observed;
        if (observed != null && observed.status != EndpointStatus.cancelled) {
          // A manual result is newer evidence than this lane's pending read.
          // Its revision prevents that older result from replacing it.
          record.observation++;
          record.assessment = observed;
          record.checkedAt = now;
          record.nextAt = now.add(interval);
        }
      }
      if (_canProbe(record)) unawaited(_probe(record, notify: false));
    }
    if (_records.isEmpty) {
      _timer?.cancel();
      _timer = null;
    } else {
      _timer ??= Timer.periodic(interval, (_) => _sync());
    }
    _expiry?.cancel();
    final expiries =
        _records.values
            .map((record) => record.credential?.expiresAt)
            .whereType<DateTime>()
            .where((expiry) => expiry.isAfter(now))
            .toList()
          ..sort();
    _expiry = expiries.isEmpty
        ? null
        : Timer(expiries.first.difference(now), _sync);
    _notify();
  }

  bool _canProbe(_HealthRecord record, {bool automatic = true}) {
    if (_disposed ||
        !_started ||
        !_foreground ||
        !_ready ||
        record.task != null ||
        _credentialFailure(record.profile, record.credential) != null ||
        !(_matches(
          record,
          record.profile,
          hosts.credentialFor(record.profile),
        )) ||
        !_saved(record.profile)) {
      return false;
    }
    final assessment = record.assessment;
    return assessment?.retryDeferred != true &&
        !(assessment?.retryAt?.isAfter(now) ?? false) &&
        (!automatic || !record.nextAt.isAfter(now));
  }

  /// Checking a server over SSH signs in to the machine: rarely while
  /// nothing changed, and hardly ever when only the user can change it, so a
  /// password that was replaced is not tried until the machine locks it out.
  ///
  /// On this computer a check starts programs, though it signs in to nothing.
  static Duration? _recheckAfter(
    EndpointProfile profile,
    EndpointAssessment found,
  ) => found.detail == EndpointDetail.notStarted
      // Opened meanwhile, it runs.
      ? null
      : profile.isLocal
      ? const Duration(minutes: 2)
      : profile.endpoint.scheme != 'ssh'
      ? null
      : switch (found.status) {
          EndpointStatus.authenticationRequired ||
          EndpointStatus.identityUnconfirmed ||
          EndpointStatus.identityChanged ||
          EndpointStatus.credentialUnusable ||
          EndpointStatus.harnessMissing ||
          EndpointStatus.harnessSignedOut ||
          EndpointStatus.belowMinimum ||
          EndpointStatus.sshUnsupported => const Duration(minutes: 30),
          _ => const Duration(minutes: 2),
        };

  Future<void> _probe(
    _HealthRecord record, {
    bool notify = true,
    bool asked = false,
    Duration? connectionTimeout,
  }) async {
    final credential = record.credential;
    if (credential == null) return;
    final generation = ++record.generation;
    final observation = record.observation;
    record.nextAt = now.add(interval);
    EndpointAssessment result;
    try {
      final prober = asked ? hosts.askedProber(record.profile) : hosts.prober;
      final task = record.task = prober.start(
        record.profile.endpoint,
        credential.secret,
        connectionTimeout: connectionTimeout,
        harnessKind: record.profile.harnessKind,
      );
      if (record.assessment == null) _watchSlow(record, generation);
      if (notify) _notify();
      result = await task.result;
    } on Object {
      result = const EndpointAssessment(EndpointStatus.unreachable);
    }
    if (_disposed ||
        !identical(_records[record.profile.id], record) ||
        generation != record.generation) {
      return;
    }
    record.task = null;
    _stopSlow(record);
    if (_recheckAfter(record.profile, result) case final wait?) {
      record.nextAt = now.add(wait);
    }
    if (!_foreground ||
        !_ready ||
        !_matches(
          record,
          record.profile,
          hosts.credentialFor(record.profile),
        )) {
      return;
    }
    record.credentialFailure = _credentialFailure(record.profile, credential);
    if (record.credentialFailure == null &&
        observation == record.observation &&
        result.status != EndpointStatus.cancelled) {
      record.observation++;
      record.assessment = result;
      record.hostAssessment = result;
      record.checkedAt = now;
      hosts.observeAssessment(record.profile, credential, result);
    }
    _notify();
  }

  void _cancel(_HealthRecord record) {
    record.generation++;
    // A first check cut short by a reload never answered: recheck as soon as
    // the lane is ready instead of waiting a whole interval in Checking.
    if (record.task != null && record.assessment == null) record.nextAt = now;
    record.task?.cancel();
    record.task = null;
    _stopSlow(record);
  }

  // Only a server without a known status can read Delayed: a slow recheck
  // keeps the last answer instead of flashing orange.
  void _watchSlow(_HealthRecord record, int generation) {
    record.slowTimer?.cancel();
    record.slowTimer = Timer(delayedAfter, () {
      record.slowTimer = null;
      if (_disposed ||
          !identical(_records[record.profile.id], record) ||
          generation != record.generation ||
          record.task == null ||
          record.assessment != null) {
        return;
      }
      record.slow = true;
      _notify();
    });
  }

  void _stopSlow(_HealthRecord record) {
    record.slowTimer?.cancel();
    record.slowTimer = null;
    record.slow = false;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    hosts.removeListener(_sync);
    _timer?.cancel();
    _expiry?.cancel();
    for (final record in _records.values) {
      _cancel(record);
    }
    _records.clear();
    super.dispose();
  }
}

final class _HealthRecord {
  _HealthRecord(this.profile, this.credential, this.nextAt, this.hostAssessment)
    : assessment = hostAssessment?.status == EndpointStatus.cancelled
          ? null
          : hostAssessment;

  final EndpointProfile profile;
  final EndpointCredential? credential;
  DateTime nextAt;
  EndpointAssessment? hostAssessment;
  EndpointAssessment? assessment;
  EndpointCredentialFailure? credentialFailure;
  EndpointProbeTask? task;
  Timer? slowTimer;
  bool slow = false;
  DateTime? checkedAt;
  DateTime? lastNetworkCheck;
  int generation = 0;
  int observation = 0;
}
