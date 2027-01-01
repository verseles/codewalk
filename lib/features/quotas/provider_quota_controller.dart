import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/widgets.dart';

import '../../platform/storage/metadata_store.dart';
import '../../platform/storage/origin_lock.dart';
import '../../shared/quotas/provider_quota_source.dart';
import '../hosts/hosts_controller.dart';

/// What the screens show of one server's provider quotas.
final class ProviderQuotaView {
  const ProviderQuotaView({
    this.loading = false,
    this.availability,
    this.fetchedAt,
    this.reports = const {},
    this.lastOk = const {},
  });

  final bool loading;

  /// Null until a read finished.
  final ProviderLoginAvailability? availability;
  final DateTime? fetchedAt;

  /// The latest report of each enabled service.
  final Map<QuotaProvider, ProviderQuotaReport> reports;

  /// The last report with numbers of each enabled service, for the detailed
  /// screen to show beside a later failure, with its time.
  final Map<QuotaProvider, ProviderQuotaReport> lastOk;
}

/// Result of requesting an immediate foreground read for expired quota resets.
enum ResetRefreshOutcome { started, deferredIdle, deferredCooldown }

/// Keeps a screen's interest in a server's quotas; closing it stops the
/// periodic refresh that [ProviderQuotaController.watch] may have started.
final class ProviderQuotaLease {
  ProviderQuotaLease._(this._controller, this.profileId, this.keepFresh);
  final ProviderQuotaController _controller;
  final String profileId;
  final bool keepFresh;
  bool _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    _controller._release(this);
  }
}

/// Reads and caches the provider quotas of one server at a time (ADR-066):
/// once when a screen asks, again after [ttl], on demand, and every
/// [keepFreshEvery] while a wide screen stays open. A service the server
/// holds a login for is on unless the user turned it off for that server.
class ProviderQuotaController extends ChangeNotifier {
  ProviderQuotaController({
    required this.hosts,
    required V2MetadataStore store,
    required ProviderQuotaSourceFactory? factory,
    DateTime Function()? now,
    this.ttl = const Duration(seconds: 60),
    this.minRefreshGap = const Duration(seconds: 5),
    this.keepFreshEvery = const Duration(minutes: 20),
    this.retryAfterFailure = const [Duration(minutes: 1), Duration(minutes: 5)],
    bool Function()? foreground,
    bool Function(EndpointProfile profile)? supportsProfile,
  }) : _supportsProfile = supportsProfile,
       _store = store,
       _factory = factory,
       _now = now ?? DateTime.now,
       _foreground = foreground ?? _appInForeground {
    hosts.addListener(_hostsChanged);
    _rememberBindings();
  }

  final HostsController hosts;
  final V2MetadataStore _store;
  final ProviderQuotaSourceFactory? _factory;
  final bool Function(EndpointProfile profile)? _supportsProfile;
  final DateTime Function() _now;
  final bool Function() _foreground;
  final Duration ttl;
  final Duration minRefreshGap;
  final Duration keepFreshEvery;

  /// When a screen that stays open asks again after a failure that may pass
  /// by itself, instead of showing it until [keepFreshEvery] (#779).
  final List<Duration> retryAfterFailure;

  /// Consent and its loads by server ([_key]). A load or change that
  /// finishes after the address moved never lands: [_current] drops it.
  final _prefs = <String, _Prefs>{};

  /// The services each server holds a login for, by server id, for the
  /// address it was read from. Never stored.
  final _detected = <String, _Detection>{};
  final _detecting = <String, Future<void>>{};
  final _prefLoads = <String, Future<void>>{};
  final _consentChanges = <String, Future<void>>{};
  final _leases = <ProviderQuotaLease>{};
  EndpointProfile? _bound;
  ProviderQuotaSource? _source;
  ProviderQuotaTask? _task;
  Object? _starting;
  String? _startingFor;

  /// The services [_task] still has to answer for.
  Set<QuotaProvider>? _taskFor;
  EndpointCredential? _sourceCredential;
  Set<QuotaProvider> _fetchedFor = const {};
  ProviderQuotaView _view = const ProviderQuotaView();
  DateTime? _lastStart;
  Timer? _timer;
  Timer? _retryTimer;
  int _retries = 0;
  int _generation = 0;
  bool _disposed = false;

  /// The record writes of one server, one at a time in this process and,
  /// on the Web, across tabs.
  final _locks = <String, Future<void>>{};

  Future<T> _exclusive<T>(String key, Future<T> Function() operation) {
    final previous = _locks[key] ?? Future<void>.value();
    final run = previous.then((_) => runExclusive(key, operation));
    _locks[key] = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  static bool _appInForeground() {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  /// Whether servers of this app can hand out provider logins at all.
  bool get available => _factory != null;

  /// Whether [profileId]'s server can hand out its provider logins; the
  /// screens show its native quota text otherwise.
  bool supports(String profileId) {
    final profile = _profile(profileId);
    return profile != null &&
        _factory != null &&
        (_supportsProfile?.call(profile) ?? true);
  }

  EndpointProfile? _profile(String profileId) {
    for (final profile in hosts.profiles) {
      if (profile.id == profileId) return profile;
    }
    return null;
  }

  /// Whether [profile] still has the address it had when a wait began.
  bool _current(EndpointProfile profile) =>
      !_disposed && _profile(profile.id)?.sameBinding(profile) == true;

  // --- Consent, per server ---

  /// The services on for [profileId]: each one the user turned on, and each
  /// one the server holds a login for that the user did not turn off. Empty
  /// until the consent is read; only the ones turned on until the server
  /// told which logins it holds.
  Set<QuotaProvider> enabled(String profileId) {
    final profile = _profile(profileId);
    if (profile == null) return const {};
    final prefs = _prefs[_key(profile)];
    if (prefs == null) {
      unawaited(_loadPrefs(profile));
      return const {};
    }
    return _effective(profile, prefs);
  }

  Set<QuotaProvider> _effective(EndpointProfile profile, _Prefs prefs) {
    if (!prefs.usableBy(profile)) return const {};
    final detection = _detected[profile.id];
    final detected = detection != null && detection.sameBinding(profile)
        ? detection.connected
        : const <QuotaProvider>{};
    return {
      for (final provider in QuotaProvider.values)
        if (prefs.choices[provider] ?? detected.contains(provider)) provider,
    };
  }

  /// Whether the server told which logins it holds.
  bool detected(String profileId) {
    final profile = _profile(profileId);
    return profile != null &&
        (_detected[profileId]?.sameBinding(profile) ?? false);
  }

  /// Whether the consent of [profileId] was read.
  bool consentLoaded(String profileId) {
    final profile = _profile(profileId);
    return profile != null && _prefs.containsKey(_key(profile));
  }

  /// Turns [provider] on or off for [profileId]; the choice outlives later
  /// logins and address changes of that server.
  Future<bool> setEnabled(String profileId, QuotaProvider provider, bool on) {
    // Each change starts from the last one saved, so two quick switches
    // never restore a service the user just turned off.
    final profile = _profile(profileId);
    if (profile == null || _disposed) return Future.value(false);
    final previous = _consentChanges[profileId] ?? Future<void>.value();
    // The change is for the address shown when the user made it.
    final change = previous.then((_) => _setEnabled(profile, provider, on));
    _consentChanges[profileId] = change.then<void>((_) {}, onError: (_) {});
    return change;
  }

  Future<bool> _setEnabled(
    EndpointProfile profile,
    QuotaProvider provider,
    bool on,
  ) async {
    final profileId = profile.id;
    if (!_current(profile)) return false;
    await _loadPrefs(profile);
    if (!_current(profile)) return false;
    // One tab at a time reads, changes and writes this server's consent.
    final next = await _exclusive(
      _key(profile),
      () => _changeStored(profile, provider, on),
    );
    if (next == null) return false;
    if (!_current(profile)) {
      // Saved for the server, whose address changed meanwhile: the new
      // address reads it again.
      _prefs.remove(_key(profile));
      _prefLoads.remove(_key(profile))?.ignore();
      notifyListeners();
      return true;
    }
    _prefs[_key(profile)] = next;
    // A start still reading the consent read it before this change.
    final pending = _starting != null && _startingFor == profileId;
    if (pending) _starting = null;
    var restart = on || pending;
    if (!on && _bound?.id == profileId) {
      // A read that would still send this service's token is stopped.
      if (_taskFor?.contains(provider) ?? false) {
        _task?.cancel();
        _task = null;
        _taskFor = null;
        _generation++;
        restart = true;
      }
      _fetchedFor = {..._fetchedFor}..remove(provider);
      _keepWaits(profile, [?_view.reports[provider]]);
      _view = ProviderQuotaView(
        loading: _task != null,
        availability: _view.availability,
        fetchedAt: _view.fetchedAt,
        reports: Map.of(_view.reports)..remove(provider),
        lastOk: Map.of(_view.lastOk)..remove(provider),
      );
    }
    notifyListeners();
    if (restart && _leases.any((lease) => lease.profileId == profileId)) {
      _start(profile);
    }
    return true;
  }

  /// The stored consent with [provider] turned [on], written back; null when
  /// the stored value could not be read or the write failed.
  Future<_Prefs?> _changeStored(
    EndpointProfile profile,
    QuotaProvider provider,
    bool on,
  ) async {
    // Read what is stored now: another tab may have changed it.
    final current = await _readPrefs(profile);
    // A server that moved meanwhile keeps nothing for its old address.
    if (current == null || !_current(profile)) return null;
    // A retired address never regains consent, whatever a stale tab holds;
    // a stale tab learns it now.
    if (current.retired) {
      _applyConsent(profile, current);
      return null;
    }
    // A tab that has not seen the server's newer address writes nothing.
    if (!current.usableBy(profile)) return null;
    final next = current.withChoice(profile, provider, on);
    try {
      // False means the same value was already stored.
      await _store.write(_key(profile), jsonEncode(next.toJson()));
    } on Object {
      return null;
    }
    return next;
  }

  /// The stored consent; a malformed value is no choice, and a failed read
  /// is null so a change never starts from a guess. Without a record yet,
  /// the choices stored by an earlier version for this address carry over.
  Future<_Prefs?> _readPrefs(EndpointProfile profile) async {
    final Object? raw;
    final Object? legacy;
    try {
      raw = await _store.read(_key(profile));
      legacy = raw == null ? await _store.read(_legacyKey(profile)) : null;
    } on Object {
      return null;
    }
    try {
      if (raw is String) return _Prefs.fromJson(jsonDecode(raw));
      if (legacy is String) {
        return _Prefs.fromLegacy(jsonDecode(legacy), profile);
      }
    } on Object {
      // Treated as no choice below.
    }
    return _Prefs.empty(profile);
  }

  /// Saves the carried-over choices of an earlier version once, so a later
  /// address change keeps them.
  Future<void> _saveMigrated(EndpointProfile profile) =>
      _exclusive(_key(profile), () async {
        if (await _store.read(_key(profile)) != null) return;
        final legacy = await _readPrefs(profile);
        if (legacy == null || legacy.choices.isEmpty) return;
        await _store.write(_key(profile), jsonEncode(legacy.toJson()));
      }).catchError((Object _) {});

  /// Reads [profileId]'s consent again, as a screen showing it opens.
  Future<void> refreshConsent(String profileId) {
    // In line with this server's changes, so it never lands an older value.
    final previous = _consentChanges[profileId] ?? Future<void>.value();
    final refresh = previous.then((_) async {
      final profile = _profile(profileId);
      if (profile == null || _disposed) return;
      await _loadPrefs(profile);
      final fresh = await _readPrefs(profile);
      if (fresh != null) _applyConsent(profile, fresh);
      await _detect(profile, force: true);
    });
    _consentChanges[profileId] = refresh.then<void>((_) {}, onError: (_) {});
    return refresh;
  }

  /// Takes [fresh] as [profile]'s consent and forgets the quotas of
  /// services it no longer enables; those it newly enables are asked when
  /// [ask].
  void _applyConsent(EndpointProfile profile, _Prefs fresh, {bool ask = true}) {
    // Read for an address the server no longer has: nothing to apply.
    if (!_current(profile)) return;
    final before = enabled(profile.id);
    _prefs[_key(profile)] = fresh;
    _changed(profile, before, ask: ask);
  }

  /// Forgets the quotas of services [profile] no longer enables since
  /// [before], and when [ask] asks the ones it newly enables.
  void _changed(
    EndpointProfile profile,
    Set<QuotaProvider> before, {
    bool ask = true,
  }) {
    final after = enabled(profile.id);
    if (setEquals(before, after)) return;
    final removed = before.difference(after);
    if (_bound?.id == profile.id &&
        (_taskFor?.intersection(removed).isNotEmpty ?? false)) {
      // A read that would still send a revoked service's token stops; the
      // others are asked again.
      _task?.cancel();
      _task = null;
      _taskFor = null;
      _generation++;
      if (_leases.any((lease) => lease.profileId == profile.id)) {
        scheduleMicrotask(() => _start(profile));
      }
    }
    if (_bound?.id == profile.id) {
      _fetchedFor = _fetchedFor.intersection(after);
      _keepWaits(profile, [for (final p in removed) ?_view.reports[p]]);
      _view = ProviderQuotaView(
        loading: _task != null,
        availability: _view.availability,
        fetchedAt: _view.fetchedAt,
        reports: {
          for (final e in _view.reports.entries)
            if (after.contains(e.key)) e.key: e.value,
        },
        lastOk: {
          for (final e in _view.lastOk.entries)
            if (after.contains(e.key)) e.key: e.value,
        },
      );
    }
    notifyListeners();
    if (ask &&
        after.difference(before).isNotEmpty &&
        _leases.any((lease) => lease.profileId == profile.id)) {
      scheduleMicrotask(() {
        if (_current(profile)) _ensureFresh(profile);
      });
    }
  }

  // --- Detection, per server ---

  /// Asks [profile]'s server which logins it holds, without any secret.
  /// One question at a time per server; a recent answer that left nothing
  /// undetermined is reused unless [force]d. A failed question keeps the last
  /// answer, as a service left undetermined keeps its own.
  Future<void> _detect(
    EndpointProfile profile, {
    bool force = false,
    void Function()? onDispatched,
  }) {
    final known = _detected[profile.id];
    if (!force &&
        known != null &&
        known.complete &&
        known.sameBinding(profile) &&
        _now().difference(known.at) < ttl) {
      return Future.value();
    }
    final pending = _detecting[profile.id];
    if (pending != null) return pending;
    final detecting = () async {
      final credential = hosts.credentialFor(profile);
      final source = credential == null
          ? null
          : _factory?.call(profile, credential);
      if (source == null) return;
      onDispatched?.call();
      final ProviderDetection detection;
      try {
        // Over the longest that the reads of a detection take together.
        detection = await source.detect().timeout(const Duration(seconds: 20));
      } on Object {
        return;
      } finally {
        source.close();
      }
      if (!_current(profile) ||
          detection.availability != ProviderLoginAvailability.available) {
        return;
      }
      final before = enabled(profile.id);
      final last = _detected[profile.id];
      _detected[profile.id] = _Detection(
        endpoint: profile.endpoint.toString(),
        binding: profile.bindingRevision,
        connected: {
          ...detection.connected,
          if (last != null && last.sameBinding(profile))
            ...last.connected.intersection(detection.undetermined),
        },
        complete: detection.undetermined.isEmpty,
        at: _now(),
      );
      _changed(profile, before);
    }();
    _detecting[profile.id] = detecting;
    // Removed once done, even when it finished before being stored.
    return detecting.whenComplete(() {
      if (identical(_detecting[profile.id], detecting)) {
        _detecting.remove(profile.id);
      }
    });
  }

  /// Whether [provider] is still enabled for [profile] as stored now; a
  /// failed read refuses.
  Future<bool?> _stillEnabled(
    EndpointProfile profile,
    QuotaProvider provider,
  ) async {
    final fresh = await _readPrefs(
      profile,
    ).timeout(const Duration(seconds: 5), onTimeout: () => null);
    if (fresh == null) return null;
    final still = _effective(profile, fresh).contains(provider);
    // Turned off elsewhere: the screens forget it now.
    if (!still) _applyConsent(profile, fresh);
    return still;
  }

  Future<void> _loadPrefs(EndpointProfile profile) =>
      _prefLoads[_key(profile)] ??= () async {
        final prefs = await _readPrefs(profile) ?? _Prefs.empty(profile);
        if (!_current(profile)) return;
        _prefs[_key(profile)] = prefs;
        if (prefs.migrated) unawaited(_saveMigrated(profile));
        notifyListeners();
        if (_leases.any((lease) => lease.profileId == profile.id)) {
          _ensureFresh(profile);
        }
      }();

  /// One record per server: an address change keeps the user's choices,
  /// and only a removal retires them.
  static String _key(EndpointProfile profile) =>
      'cw2.providerQuotas.${profile.id}';

  /// Where versions before 2.17 kept the choices of one address.
  static String _legacyKey(EndpointProfile profile) =>
      'cw2.providerQuotas.${profile.id}.r${profile.bindingRevision}';

  // --- Reading ---

  /// The quotas of [profileId], when they are the ones held.
  ProviderQuotaView? view(String profileId) =>
      _bound?.id == profileId ? _view : null;

  /// Starts a read when [profileId]'s quotas are older than [ttl]. With
  /// [keepFresh] they are read again every [keepFreshEvery] while the lease
  /// is open and the app is in the foreground.
  ProviderQuotaLease watch(String profileId, {bool keepFresh = false}) {
    final lease = ProviderQuotaLease._(this, profileId, keepFresh);
    _leases.add(lease);
    final profile = _profile(profileId);
    if (profile != null && !_disposed) {
      _updateTimer();
      // A screen asks while it builds; the read starts right after.
      scheduleMicrotask(() {
        if (_disposed || lease._closed) return;
        _bind(profile);
        _ensureFresh(profile);
        // A failure still held is asked again, as when its screen stayed.
        _keepRetry();
      });
    }
    return lease;
  }

  final Map<String, (int, DateTime)> _lastDetectAttempt = {};

  /// Runs detection only (no quota value reads) for [profileId], reusing the
  /// existing single-flight and TTL guards even after an incomplete result
  /// (#764 cold-start overflow discovery).
  void ensureDetected(String profileId) {
    final profile = _profile(profileId);
    if (profile == null || _disposed) return;
    final last = _lastDetectAttempt[profile.id];
    final now = _now();
    if (last != null &&
        last.$1 == profile.bindingRevision &&
        now.difference(last.$2) < ttl) {
      return;
    }
    unawaited(
      _detect(
        profile,
        onDispatched: () =>
            _lastDetectAttempt[profile.id] = (profile.bindingRevision, _now()),
      ),
    );
  }

  /// Checks freshness for [profileId] using the existing [ttl] reuse window,
  /// without starting a periodic lease (#764 session switch).
  void ensureFresh(String profileId) {
    final profile = _profile(profileId);
    if (profile == null || _disposed) return;
    _bind(profile);
    _ensureFresh(profile);
  }

  /// Starts one coalesced foreground read for [expiredResets], bypassing the
  /// ordinary reuse TTL while honoring in-flight reads, [minRefreshGap], and
  /// per-provider `retryAfter`. Invokes [onDispatched] only for providers
  /// actually included in `source.read` (#764).
  ResetRefreshOutcome refreshExpiredResets(
    String profileId,
    Map<QuotaProvider, Set<String>> expiredResets, {
    required void Function(Set<String> dispatchedKeys) onDispatched,
  }) {
    final profile = _profile(profileId);
    if (profile == null ||
        _disposed ||
        !_foreground() ||
        !consentLoaded(profile.id)) {
      return ResetRefreshOutcome.deferredIdle;
    }
    if (expiredResets.isEmpty) return ResetRefreshOutcome.deferredIdle;
    if (_task != null || _starting != null) {
      return ResetRefreshOutcome.deferredCooldown;
    }
    _bind(profile);
    final now = _now();
    final eligible = expiredResets.keys.where(
      (provider) => _view.reports[provider]?.retryAfter?.isAfter(now) != true,
    );
    if (eligible.isEmpty) return ResetRefreshOutcome.deferredCooldown;
    final last = _lastStart;
    if (last != null && now.difference(last) < minRefreshGap) {
      return ResetRefreshOutcome.deferredCooldown;
    }
    _start(
      profile,
      periodic: true,
      onDispatched: (wanted) {
        final keys = {for (final p in wanted) ...?expiredResets[p]};
        if (keys.isNotEmpty) onDispatched(keys);
      },
    );
    return ResetRefreshOutcome.started;
  }

  /// Reads [profileId]'s quotas now, joining a read in flight.
  void refresh(String profileId) {
    final profile = _profile(profileId);
    if (profile == null || _disposed) return;
    _bind(profile);
    if (_task != null || _starting != null) return;
    final last = _lastStart;
    if (last != null && _now().difference(last) < minRefreshGap) return;
    _start(profile);
  }

  void _release(ProviderQuotaLease lease) {
    _leases.remove(lease);
    _updateTimer();
  }

  void _updateTimer() {
    if (!_keptFresh) {
      _retryTimer?.cancel();
      _retryTimer = null;
    }
    final wanted = !_disposed && _leases.any((lease) => lease.keepFresh);
    if (!wanted) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(keepFreshEvery, (_) {
      final bound = _bound;
      if (bound == null || !_foreground()) return;
      if (_keptFresh) _start(bound, periodic: true);
    });
  }

  /// Whether a screen that stays open shows the server read now.
  bool get _keptFresh =>
      _leases.any((l) => l.keepFresh && l.profileId == _bound?.id);

  /// The services on that just failed in a way that may pass, each as the time
  /// it asked to be left alone. A server out of reach told of none of them.
  List<Duration> get _failures {
    final now = _now();
    final unreachable =
        _view.availability == ProviderLoginAvailability.unreachable;
    return [
      for (final provider in enabled(_bound?.id ?? ''))
        if (unreachable ||
            const {
              ProviderQuotaStatus.network,
              ProviderQuotaStatus.failedInBrowser,
              ProviderQuotaStatus.providerError,
            }.contains(_view.reports[provider]?.status))
          _view.reports[provider]?.retryAfter?.difference(now) ?? Duration.zero,
    ];
  }

  /// Plans the next of [retryAfterFailure] after a failure that may pass; a
  /// round without one starts the count again.
  void _planRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
    final failures = _failures;
    if (failures.isEmpty) _retries = 0;
    if (failures.isEmpty ||
        !_keptFresh ||
        _retries >= retryAfterFailure.length) {
      return;
    }
    final planned = retryAfterFailure[_retries];
    final asked = failures.reduce((a, b) => a < b ? a : b);
    _retryTimer = Timer(asked > planned ? asked : planned, () {
      _retryTimer = null;
      if (!_keptFresh || _failures.isEmpty) return;
      // Nobody sees it now: the attempt is kept for when somebody does.
      if (!_foreground()) return _planRetry();
      _start(_bound!, periodic: true, retry: true);
    });
  }

  /// Plans the retry of a failure still shown when nothing else will: no read
  /// is under way and none is planned.
  void _keepRetry() {
    if (_task == null && _starting == null && _retryTimer == null) _planRetry();
  }

  /// Holds [profile]; quotas of any other server or binding are dropped.
  void _bind(EndpointProfile profile) {
    final bound = _bound;
    if (bound != null && bound.sameBinding(profile)) return;
    _drop();
    _bound = profile;
  }

  /// What the services of each server asked to wait, while it is not shown or
  /// the service is off (#783): how it failed and until when, never a number.
  final _waits =
      <String, (EndpointProfile, Map<QuotaProvider, ProviderQuotaReport>)>{};

  void _keepWaits(
    EndpointProfile profile,
    Iterable<ProviderQuotaReport> reports,
  ) => _waits[profile.id] = (
    profile,
    {
      ..._waiting(profile),
      for (final report in reports)
        if (report.retryAfter case final until? when until.isAfter(_now()))
          report.provider: ProviderQuotaReport(
            provider: report.provider,
            status: report.status,
            observedAt: report.observedAt,
            modelProviderIds: report.modelProviderIds,
            accountSource: report.accountSource,
            retryAfter: until,
          ),
    },
  );

  /// The waits kept for [profile] that still hold.
  Map<QuotaProvider, ProviderQuotaReport> _waiting(EndpointProfile profile) {
    final kept = _waits[profile.id];
    if (kept == null || !kept.$1.sameBinding(profile)) return const {};
    return {
      for (final MapEntry(key: provider, value: report) in kept.$2.entries)
        if (report.retryAfter!.isAfter(_now())) provider: report,
    };
  }

  StreamSubscription<ProviderQuotaReport>? _live;

  void _closeSource() {
    unawaited(_live?.cancel());
    _live = null;
    _source?.close();
  }

  /// Brings the numbers of the last read up to date with those a conversation
  /// heard since (#726). A window that renews at another time than the one still
  /// running tells of another account: nothing of it is taken.
  void _heard(ProviderQuotaReport heard) {
    final bound = _bound;
    final shown = _view.reports[heard.provider];
    if (_disposed ||
        bound == null ||
        shown == null ||
        shown.status != ProviderQuotaStatus.ok ||
        shown.accountSource != heard.accountSource ||
        !heard.observedAt.isAfter(shown.observedAt) ||
        !enabled(bound.id).contains(heard.provider)) {
      return;
    }
    final pairs = {
      for (final window in shown.windows)
        window: ?heard.windows.where((w) => _same(window, w)).firstOrNull,
    };
    if (pairs.isEmpty ||
        !pairs.entries.every((pair) => _renews(pair.key, pair.value))) {
      return;
    }
    final windows = [for (final w in shown.windows) pairs[w] ?? w];
    final report = ProviderQuotaReport(
      provider: shown.provider,
      status: shown.status,
      observedAt: heard.observedAt,
      windows: windows,
      modelProviderIds: shown.modelProviderIds,
      accountSource: shown.accountSource,
    );
    _view = ProviderQuotaView(
      loading: _view.loading,
      availability: _view.availability,
      fetchedAt: _view.fetchedAt,
      reports: {..._view.reports, report.provider: report},
      lastOk: _lastOkWith([report], enabled(bound.id)),
    );
    notifyListeners();
  }

  static bool _same(ProviderQuotaWindow shown, ProviderQuotaWindow heard) =>
      shown.kind == heard.kind &&
      shown.length == heard.length &&
      shown.scope == heard.scope &&
      shown.ownService == heard.ownService;

  bool _renews(ProviderQuotaWindow shown, ProviderQuotaWindow heard) {
    final before = shown.resetsAt;
    final after = heard.resetsAt;
    return before == null ||
        !before.isAfter(_now()) ||
        after != null &&
            after.difference(before).abs() < const Duration(minutes: 5);
  }

  void _drop() {
    if (_bound case final bound?) _keepWaits(bound, _view.reports.values);
    _generation++;
    _retryTimer?.cancel();
    _retryTimer = null;
    _retries = 0;
    _task?.cancel();
    _task = null;
    _taskFor = null;
    _starting = null;
    _closeSource();
    _source = null;
    _sourceCredential = null;
    _bound = null;
    _fetchedFor = const {};
    _lastStart = null;
    _view = const ProviderQuotaView();
  }

  void _ensureFresh(EndpointProfile profile) {
    if (_task != null || _starting != null) return;
    final wanted = enabled(profile.id);
    final fetchedAt = _view.fetchedAt;
    final fresh =
        fetchedAt != null &&
        _now().difference(fetchedAt) < ttl &&
        wanted.difference(_fetchedFor).isEmpty;
    if (!fresh) _start(profile);
  }

  /// Starts a read once the stored consent is read again, so a service
  /// another tab turned off is never asked.
  void _start(
    EndpointProfile profile, {
    bool periodic = false,
    bool retry = false,
    void Function(Set<QuotaProvider> wanted)? onDispatched,
  }) {
    if (_disposed ||
        _task != null ||
        _starting != null ||
        !consentLoaded(profile.id)) {
      return;
    }
    _bind(profile);
    final token = _starting = Object();
    _startingFor = profile.id;
    unawaited(() async {
      // Which logins the server holds decides what is on by default.
      await _detect(profile);
      final fresh = await _readPrefs(
        profile,
      ).timeout(const Duration(seconds: 5), onTimeout: () => null);
      if (_disposed || !identical(token, _starting)) return;
      _starting = null;
      if (!_current(profile)) return;
      final hidden = periodic && !_foreground();
      // A failed read keeps the consent already known.
      if (fresh != null) _applyConsent(profile, fresh, ask: !hidden);
      // Nobody watches any more, or a periodic read found the app in the
      // background: nothing to read for.
      if (!_leases.any((lease) => lease.profileId == profile.id) ||
          hidden ||
          (retry && (!_keptFresh || _failures.isEmpty))) {
        return _keepRetry();
      }
      _startNow(
        profile,
        // Only a read that is made uses an attempt.
        onDispatched: retry ? (_) => _retries++ : onDispatched,
      );
      // Every service may have asked to wait longer: nothing was read.
      _keepRetry();
    }());
  }

  void _startNow(
    EndpointProfile profile, {
    void Function(Set<QuotaProvider> wanted)? onDispatched,
  }) {
    if (_disposed || _task != null) return;
    _bind(profile);
    final now = _now();
    final requested = enabled(profile.id);
    final waiting = {
      for (final MapEntry(key: provider, value: report) in _waiting(
        profile,
      ).entries)
        if (requested.contains(provider) &&
            !_view.reports.containsKey(provider))
          provider: report,
    };
    if (waiting.isNotEmpty) {
      _view = ProviderQuotaView(
        loading: _view.loading,
        availability: _view.availability,
        fetchedAt: _view.fetchedAt,
        reports: {..._view.reports, ...waiting},
        lastOk: _view.lastOk,
      );
      notifyListeners();
    }
    final wanted = {
      for (final provider in requested)
        // A service that asked to wait keeps its state until then.
        if (_view.reports[provider]?.retryAfter?.isAfter(now) != true) provider,
    };
    if (wanted.isEmpty) return;
    final credential = hosts.credentialFor(profile);
    if (credential == null) {
      // Waiting for a credential: its return, even the same one, reads again.
      _closeSource();
      _source = null;
      _sourceCredential = null;
      _view = ProviderQuotaView(
        availability: ProviderLoginAvailability.unauthorized,
        fetchedAt: now,
        // A service's own wait still holds.
        reports: {
          for (final e in _view.reports.entries)
            if (e.value.retryAfter?.isAfter(now) ?? false) e.key: e.value,
        },
      );
      notifyListeners();
      return;
    }
    // A repaired or replaced server credential gets a new source.
    if (_source != null && !credential.matches(_sourceCredential)) {
      _closeSource();
      _source = null;
    }
    if (_source == null) {
      _source = _factory?.call(profile, credential);
      _sourceCredential = credential;
      if (_source case final LiveProviderQuotaSource live) {
        _live = live.live.listen(_heard);
      }
    }
    final source = _source;
    if (source == null) {
      _view = ProviderQuotaView(
        availability: ProviderLoginAvailability.notOffered,
        fetchedAt: now,
      );
      notifyListeners();
      return;
    }
    final generation = _generation;
    final task = _task = source.read(
      wanted,
      stillEnabled: (provider) => _stillEnabled(profile, provider),
    );
    _taskFor = wanted;
    _lastStart = now;
    onDispatched?.call(wanted);
    _view = ProviderQuotaView(
      loading: true,
      availability: _view.availability,
      fetchedAt: _view.fetchedAt,
      reports: _view.reports,
      lastOk: _view.lastOk,
    );
    notifyListeners();
    task.reports.listen((report) => _publish(task, report));
    unawaited(_finish(task, generation, wanted, requested));
  }

  /// Shows one service's answer while the others are still asked. [_finish]
  /// decides everything about the round itself.
  void _publish(ProviderQuotaTask task, ProviderQuotaReport report) {
    if (_disposed || !identical(task, _task)) return;
    _taskFor = {...?_taskFor}..remove(report.provider);
    final enabledNow = enabled(_bound!.id);
    if (!enabledNow.contains(report.provider)) return;
    _view = ProviderQuotaView(
      loading: true,
      availability: ProviderLoginAvailability.available,
      // The time of a read the server refused says nothing of these numbers.
      fetchedAt: _view.availability == ProviderLoginAvailability.available
          ? _view.fetchedAt
          : null,
      reports: {..._view.reports, report.provider: report},
      lastOk: _lastOkWith([report], enabledNow),
    );
    notifyListeners();
  }

  /// The last numbers of the services in [enabledNow] once [fresh] landed.
  /// Those of one account never stand in for another's: a report from
  /// another source drops them (#637).
  Map<QuotaProvider, ProviderQuotaReport> _lastOkWith(
    List<ProviderQuotaReport> fresh,
    Set<QuotaProvider> enabledNow,
  ) {
    final sources = {
      for (final report in fresh) report.provider: report.accountSource,
    };
    return {
      for (final entry in _view.lastOk.entries)
        if (enabledNow.contains(entry.key) &&
            (sources[entry.key] ?? entry.value.accountSource) ==
                entry.value.accountSource)
          entry.key: entry.value,
      for (final report in fresh)
        if (report.status == ProviderQuotaStatus.ok &&
            enabledNow.contains(report.provider))
          report.provider: report,
    };
  }

  Future<void> _finish(
    ProviderQuotaTask task,
    int generation,
    Set<QuotaProvider> wanted,
    Set<QuotaProvider> requested,
  ) async {
    ProviderQuotaFetch? fetch;
    try {
      fetch = await task.result;
    } on Object {
      fetch = null;
    }
    if (_disposed || generation != _generation || !identical(task, _task)) {
      return;
    }
    _task = null;
    _taskFor = null;
    final bound = _bound!;
    final enabledNow = enabled(bound.id);
    if (fetch == null) {
      _view = ProviderQuotaView(
        availability: _view.availability,
        fetchedAt: _view.fetchedAt,
        reports: _view.reports,
        lastOk: _view.lastOk,
      );
      notifyListeners();
      _planRetry();
      return;
    }
    final answered = {for (final report in fetch.reports) report.provider};
    final reports = <QuotaProvider, ProviderQuotaReport>{
      // A service not asked, or asked but left unanswered because its
      // consent could not be confirmed, keeps what it showed.
      for (final entry in _view.reports.entries)
        if (enabledNow.contains(entry.key) &&
            (!wanted.contains(entry.key) || !answered.contains(entry.key)))
          entry.key: entry.value,
      for (final report in fetch.reports)
        if (enabledNow.contains(report.provider)) report.provider: report,
    };
    // A service left waiting for its retry time still counts as read; a
    // server failure counts for every service asked, so the cache holds it.
    _fetchedFor = fetch.availability == ProviderLoginAvailability.available
        ? {
            for (final provider in requested)
              if (enabledNow.contains(provider) &&
                  reports.containsKey(provider))
                provider,
          }
        : requested.intersection(enabledNow);
    final missed = enabledNow
        .difference(wanted)
        .any((provider) => !reports.containsKey(provider));
    _view = ProviderQuotaView(
      availability: fetch.availability,
      fetchedAt: fetch.fetchedAt,
      // A server failure hides the services, but a service's own wait
      // still holds.
      reports: fetch.availability == ProviderLoginAvailability.available
          ? reports
          : {
              for (final e in _view.reports.entries)
                if (enabledNow.contains(e.key) &&
                    (e.value.retryAfter?.isAfter(_now()) ?? false))
                  e.key: e.value,
            },
      lastOk: _lastOkWith(fetch.reports, enabledNow),
    );
    notifyListeners();
    _planRetry();
    // A service enabled while this read ran is asked now.
    if (missed && _leases.any((lease) => lease.profileId == bound.id)) {
      _start(bound);
    }
  }

  /// The servers as last seen loaded, to notice an address change or a
  /// removal.
  final _bindings = <String, EndpointProfile>{};

  void _rememberBindings() {
    if (!hosts.complete) return;
    final current = {for (final p in hosts.profiles) p.id: p};
    for (final MapEntry(key: id, value: before) in _bindings.entries) {
      final now = current[id];
      if (now == null) {
        _retire(before);
      } else if (!now.sameBinding(before)) {
        // A question asked of the old address answers nothing for the new.
        _detected.remove(id);
        _detecting.remove(id);
        // Edits queued before one is saved start from the first address,
        // whose earlier-version choices they carry.
        final from = _advanceFrom[id] ??= before;
        _pendingWrites[_key(now)] = () async {
          await _advanceBinding(from, now);
          _advanceFrom.remove(id);
        };
      }
    }
    if (_pendingWrites.isNotEmpty) _retryRetirements();
    _bindings
      ..clear()
      ..addAll(current);
  }

  /// Marks the stored choices as known to [profile]'s new address, so a tab
  /// still on [old] can no longer change them or send a login. Without a
  /// record yet, one is written: the choices an earlier version kept for
  /// [old], or none.
  Future<void> _advanceBinding(
    EndpointProfile old,
    EndpointProfile profile,
  ) async {
    final raw = await _store.read(_key(profile));
    final _Prefs stored;
    if (raw is String) {
      stored = _Prefs.fromJson(jsonDecode(raw));
    } else {
      final legacy = await _store.read(_legacyKey(old));
      stored = legacy is String
          ? _Prefs.fromLegacy(jsonDecode(legacy), old)
          : _Prefs.empty(old);
    }
    if (stored.retired || stored.binding >= profile.bindingRevision) {
      return;
    }
    await _store.write(
      _key(profile),
      jsonEncode(stored.withBinding(profile.bindingRevision).toJson()),
    );
  }

  /// A removed server retires its consent in every tab: a stale tab can
  /// neither use nor restore it.
  void _retire(EndpointProfile old) {
    _prefs.remove(_key(old));
    _prefLoads.remove(_key(old))?.ignore();
    _detected.remove(old.id);
    _detecting.remove(old.id);
    _advanceFrom.remove(old.id);
    _waits.remove(old.id);
    _pendingWrites[_key(old)] = () =>
        _store.write(_key(old), jsonEncode(_Prefs.retire(old).toJson()));
  }

  /// Retirements and address advances not saved yet, by record; kept until
  /// saved, so a failed write is tried again, then again on the next change
  /// of the servers.
  final _pendingWrites = <String, Future<void> Function()>{};

  /// The address each server's unsaved advance starts from.
  final _advanceFrom = <String, EndpointProfile>{};
  bool _retiring = false;
  bool _retireQueued = false;
  int _retireAttempt = 0;
  Timer? _retireTimer;

  /// Saves the pending retirements now, with fresh retries.
  void _retryRetirements() {
    _retireAttempt = 0;
    _retireTimer?.cancel();
    _retireTimer = null;
    unawaited(_saveRetirements());
  }

  Future<void> _saveRetirements() async {
    _retireQueued = true;
    if (_retiring) return;
    _retiring = true;
    try {
      // One queued while a pass ran gets a pass of its own.
      while (_retireQueued && !_disposed) {
        _retireQueued = false;
        for (final MapEntry(:key, value: write) in [
          ..._pendingWrites.entries,
        ]) {
          try {
            await _exclusive(key, write);
            if (identical(_pendingWrites[key], write)) {
              _pendingWrites.remove(key);
            }
          } on Object {
            // Tried again below.
          }
          if (_disposed) return;
        }
      }
    } finally {
      _retiring = false;
    }
    if (_pendingWrites.isEmpty || _retireAttempt == _retireRetries.length) {
      return;
    }
    _retireTimer = Timer(_retireRetries[_retireAttempt++], () {
      _retireTimer = null;
      unawaited(_saveRetirements());
    });
  }

  static const _retireRetries = [
    Duration(seconds: 2),
    Duration(seconds: 15),
    Duration(minutes: 1),
  ];

  void _hostsChanged() {
    _rememberBindings();
    final bound = _bound;
    if (bound == null) return;
    final current = _profile(bound.id);
    if (current == null || !current.sameBinding(bound)) {
      // Quotas read from the old address go; the choices stay with the
      // server, read again for the new address.
      _drop();
      _waits.remove(bound.id);
      _prefs.remove(_key(bound));
      _prefLoads.remove(_key(bound));
      notifyListeners();
      return;
    }
    // A repaired or replaced credential: quotas read with the old one, or
    // refused for it, are read again with the new one.
    final credential = hosts.credentialFor(current);
    if (credential == null) return;
    final stale = _sourceCredential != null
        ? !credential.matches(_sourceCredential)
        : _view.availability == ProviderLoginAvailability.unauthorized;
    if (stale) {
      final now = _now();
      final waiting = {
        for (final e in _view.reports.entries)
          if (e.value.retryAfter?.isAfter(now) ?? false) e.key: e.value,
      };
      final fetchedAt = _view.fetchedAt;
      _drop();
      // Same server: a service's own wait still holds.
      _bound = current;
      _view = ProviderQuotaView(
        fetchedAt: waiting.isEmpty ? null : fetchedAt,
        reports: waiting,
      );
      notifyListeners();
      if (_leases.any((lease) => lease.profileId == current.id)) {
        _start(current);
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    hosts.removeListener(_hostsChanged);
    _timer?.cancel();
    _retireTimer?.cancel();
    _drop();
    super.dispose();
  }
}

/// The services one server's user turned on or off. [binding] is the
/// newest address revision that wrote it: a tab on an older address can
/// neither change it nor send a login on it.
final class _Prefs {
  _Prefs({
    required this.binding,
    required this.choices,
    this.retired = false,
    this.migrated = false,
  });

  /// The marker of a removed server.
  factory _Prefs.retire(EndpointProfile profile) => _Prefs(
    binding: profile.bindingRevision,
    choices: const {},
    retired: true,
  );

  factory _Prefs.empty(EndpointProfile profile) =>
      _Prefs(binding: profile.bindingRevision, choices: const {});

  factory _Prefs.fromJson(Object? json) {
    if (json is! Map || json['v'] != 2) throw const FormatException('prefs');
    final binding = json['binding'];
    final choices = json['choices'];
    if (binding is! int || choices is! Map) {
      throw const FormatException('prefs');
    }
    return _Prefs(
      binding: binding,
      retired: json['retired'] == true,
      choices: {
        for (final MapEntry(:key, :value) in choices.entries)
          if (_provider(key) case final p? when value is bool) p: value,
      },
    );
  }

  /// The choices an earlier version stored for [profile]'s current address:
  /// the services it enabled stay on, and Claude, whose warning was
  /// accepted and is no longer enabled, stays off. Any other service was
  /// never stored as off, so it has no choice.
  factory _Prefs.fromLegacy(Object? json, EndpointProfile profile) {
    if (json is! Map ||
        json['v'] != 1 ||
        json['retired'] == true ||
        json['endpoint'] != profile.endpoint.toString() ||
        json['binding'] != profile.bindingRevision ||
        json['enabled'] is! List ||
        json['warnings'] is! Map) {
      return _Prefs.empty(profile);
    }
    final enabled = {
      for (final name in json['enabled'] as List) ?_provider(name),
    };
    final warned = {
      for (final name in (json['warnings'] as Map).keys) ?_provider(name),
    };
    return _Prefs(
      binding: profile.bindingRevision,
      migrated: true,
      choices: {
        for (final p in enabled) p: true,
        for (final p in warned.difference(enabled)) p: false,
      },
    );
  }

  static QuotaProvider? _provider(Object? name) =>
      QuotaProvider.values.where((p) => p.name == name).firstOrNull;

  final int binding;
  final Map<QuotaProvider, bool> choices;
  final bool retired;

  /// Read from an earlier version's record, not saved yet.
  final bool migrated;

  bool usableBy(EndpointProfile profile) =>
      !retired && binding <= profile.bindingRevision;

  _Prefs withChoice(EndpointProfile profile, QuotaProvider provider, bool on) =>
      _Prefs(
        binding: binding > profile.bindingRevision
            ? binding
            : profile.bindingRevision,
        choices: {...choices, provider: on},
      );

  _Prefs withBinding(int revision) =>
      _Prefs(binding: revision, choices: choices);

  Map<String, Object?> toJson() => {
    'v': 2,
    'binding': binding,
    'choices': {for (final e in choices.entries) e.key.name: e.value},
    if (retired) 'retired': true,
  };
}

/// Which services one address of a server holds a login for.
final class _Detection {
  _Detection({
    required this.endpoint,
    required this.binding,
    required this.connected,
    required this.complete,
    required this.at,
  });

  final String endpoint;
  final int binding;
  final Set<QuotaProvider> connected;

  /// Whether the server told of every service; otherwise the next read asks
  /// again.
  final bool complete;
  final DateTime at;

  bool sameBinding(EndpointProfile profile) =>
      endpoint == profile.endpoint.toString() &&
      binding == profile.bindingRevision;
}
