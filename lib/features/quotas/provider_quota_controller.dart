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
/// [keepFreshEvery] while a wide screen stays open. Services are off until
/// the user enables them for that server.
class ProviderQuotaController extends ChangeNotifier {
  ProviderQuotaController({
    required this.hosts,
    required V2MetadataStore store,
    required ProviderQuotaSourceFactory? factory,
    DateTime Function()? now,
    this.ttl = const Duration(seconds: 60),
    this.minRefreshGap = const Duration(seconds: 5),
    this.keepFreshEvery = const Duration(minutes: 20),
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

  /// Consent and its loads by server address ([_key]), so a load or change
  /// that finishes after the address moved never lands on the new one.
  final _prefs = <String, _Prefs>{};
  final _prefLoads = <String, Future<void>>{};
  final _consentChanges = <String, Future<void>>{};
  final _leases = <ProviderQuotaLease>{};
  EndpointProfile? _bound;
  ProviderQuotaSource? _source;
  ProviderQuotaTask? _task;
  Object? _starting;
  String? _startingFor;
  Set<QuotaProvider>? _taskFor;
  EndpointCredential? _sourceCredential;
  Set<QuotaProvider> _fetchedFor = const {};
  ProviderQuotaView _view = const ProviderQuotaView();
  DateTime? _lastStart;
  Timer? _timer;
  int _generation = 0;
  bool _disposed = false;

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

  /// The services the user enabled for [profileId]; empty until loaded.
  Set<QuotaProvider> enabled(String profileId) {
    final profile = _profile(profileId);
    if (profile == null) return const {};
    final prefs = _prefs[_key(profile)];
    if (prefs == null) {
      unawaited(_loadPrefs(profile));
      return const {};
    }
    return prefs.matches(profile) && !prefs.retired ? prefs.enabled : const {};
  }

  /// Whether the consent of [profileId] was read.
  bool consentLoaded(String profileId) {
    final profile = _profile(profileId);
    return profile != null && _prefs.containsKey(_key(profile));
  }

  /// Turns [provider] on or off for [profileId]. Turning on a service with a
  /// policy warning records that the user accepted its current revision.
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
    final next = await runExclusive(
      _key(profile),
      () => _changeStored(profile, provider, on),
    );
    if (next == null || !_current(profile)) return false;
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
    final base = current.matches(profile) ? current : _Prefs.empty(profile);
    final warning = providerQuotaDescriptors[provider]!.policyWarning;
    final next = base.copyWith(
      enabled: on
          ? {...base.enabled, provider}
          : ({...base.enabled}..remove(provider)),
      warnings: on && warning > 0
          ? {...base.warnings, provider: warning}
          : base.warnings,
    );
    try {
      // False means the same value was already stored.
      await _store.write(_key(profile), jsonEncode(next.toJson()));
    } on Object {
      return null;
    }
    return next;
  }

  /// The stored consent; a malformed value is no consent, and a failed read
  /// is null so a change never starts from a guess.
  Future<_Prefs?> _readPrefs(EndpointProfile profile) async {
    final Object? raw;
    try {
      raw = await _store.read(_key(profile));
    } on Object {
      return null;
    }
    try {
      return raw is String
          ? _Prefs.fromJson(jsonDecode(raw))
          : _Prefs.empty(profile);
    } on Object {
      return _Prefs.empty(profile);
    }
  }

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
    });
    _consentChanges[profileId] = refresh.then<void>((_) {}, onError: (_) {});
    return refresh;
  }

  /// Takes [fresh] as [profile]'s consent and forgets the quotas of
  /// services it no longer enables.
  void _applyConsent(EndpointProfile profile, _Prefs fresh) {
    // Read for an address the server no longer has: nothing to apply.
    if (!_current(profile)) return;
    final before = enabled(profile.id);
    _prefs[_key(profile)] = fresh;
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
    final still =
        fresh.matches(profile) &&
        !fresh.retired &&
        fresh.enabled.contains(provider);
    // Turned off elsewhere: the screens forget it now.
    if (!still) _applyConsent(profile, fresh);
    return still;
  }

  Future<void> _loadPrefs(EndpointProfile profile) =>
      _prefLoads[_key(profile)] ??= () async {
        final prefs = await _readPrefs(profile) ?? _Prefs.empty(profile);
        if (!_current(profile)) return;
        _prefs[_key(profile)] = prefs;
        notifyListeners();
        if (_leases.any((lease) => lease.profileId == profile.id)) {
          _ensureFresh(profile);
        }
      }();

  /// One record per server address: a moved server reads a new record, so
  /// nothing written for its old address can reach the new one.
  static String _key(EndpointProfile profile) =>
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
      });
    }
    return lease;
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
    final wanted = !_disposed && _leases.any((lease) => lease.keepFresh);
    if (!wanted) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(keepFreshEvery, (_) {
      final bound = _bound;
      if (bound == null || !_foreground()) return;
      if (_leases.any((l) => l.keepFresh && l.profileId == bound.id)) {
        _start(bound, periodic: true);
      }
    });
  }

  /// Holds [profile]; quotas of any other server or binding are dropped.
  void _bind(EndpointProfile profile) {
    final bound = _bound;
    if (bound != null && bound.sameBinding(profile)) return;
    _drop();
    _bound = profile;
  }

  void _drop() {
    _generation++;
    _task?.cancel();
    _task = null;
    _taskFor = null;
    _starting = null;
    _source?.close();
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
  void _start(EndpointProfile profile, {bool periodic = false}) {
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
      final fresh = await _readPrefs(
        profile,
      ).timeout(const Duration(seconds: 5), onTimeout: () => null);
      if (_disposed || !identical(token, _starting)) return;
      _starting = null;
      if (!_current(profile)) return;
      // A failed read keeps the consent already known.
      if (fresh != null) _applyConsent(profile, fresh);
      // Nobody watches any more, or a periodic read found the app in the
      // background: nothing to read for.
      if (!_leases.any((lease) => lease.profileId == profile.id) ||
          (periodic && !_foreground())) {
        return;
      }
      _startNow(profile);
    }());
  }

  void _startNow(EndpointProfile profile) {
    if (_disposed || _task != null) return;
    _bind(profile);
    final now = _now();
    final requested = enabled(profile.id);
    final wanted = {
      for (final provider in requested)
        // A service that asked to wait keeps its state until then.
        if (_view.reports[provider]?.retryAfter?.isAfter(now) != true) provider,
    };
    if (wanted.isEmpty) return;
    final credential = hosts.credentialFor(profile);
    if (credential == null) {
      // Waiting for a credential: its return, even the same one, reads again.
      _source?.close();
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
      _source!.close();
      _source = null;
    }
    if (_source == null) {
      _source = _factory?.call(profile, credential);
      _sourceCredential = credential;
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
    _view = ProviderQuotaView(
      loading: true,
      availability: _view.availability,
      fetchedAt: _view.fetchedAt,
      reports: _view.reports,
      lastOk: _view.lastOk,
    );
    notifyListeners();
    unawaited(_finish(task, generation, wanted, requested));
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
    final lastOk = <QuotaProvider, ProviderQuotaReport>{
      for (final entry in _view.lastOk.entries)
        if (enabledNow.contains(entry.key)) entry.key: entry.value,
      for (final report in fetch.reports)
        if (report.status == ProviderQuotaStatus.ok &&
            enabledNow.contains(report.provider))
          report.provider: report,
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
      lastOk: lastOk,
    );
    notifyListeners();
    // A service enabled while this read ran is asked now.
    if (missed && _leases.any((lease) => lease.profileId == bound.id)) {
      _start(bound);
    }
  }

  /// The servers as last seen loaded, to notice an address change or a
  /// removal.
  final _bindings = <String, EndpointProfile>{};

  void _rememberBindings() {
    if (!hosts.loaded || hosts.loading || hosts.storageError) return;
    final current = {for (final p in hosts.profiles) p.id: p};
    for (final MapEntry(key: id, value: before) in _bindings.entries) {
      final now = current[id];
      if (now == null || !now.sameBinding(before)) _retire(before);
    }
    if (_unretired.isNotEmpty) _retryRetirements();
    _bindings
      ..clear()
      ..addAll(current);
  }

  /// A server removed or moved to another address retires the consent of
  /// its old address in every tab: a stale tab can neither use nor restore
  /// it. This tab's address check already voids it.
  void _retire(EndpointProfile old) {
    _prefs.remove(_key(old));
    _prefLoads.remove(_key(old))?.ignore();
    _unretired[_key(old)] = old;
    _retryRetirements();
  }

  /// Retirements not saved yet; kept until saved, so a failed write is tried
  /// again, then again on the next change of the servers.
  final _unretired = <String, EndpointProfile>{};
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
        for (final old in [..._unretired.values]) {
          try {
            await runExclusive(
              _key(old),
              () => _store.write(
                _key(old),
                jsonEncode(_Prefs.retire(old).toJson()),
              ),
            );
            _unretired.remove(_key(old));
          } on Object {
            // Tried again below.
          }
          if (_disposed) return;
        }
      }
    } finally {
      _retiring = false;
    }
    if (_unretired.isEmpty || _retireAttempt == _retireRetries.length) return;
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
      _drop();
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

/// The consent of one server, valid only for the address it was given for.
final class _Prefs {
  _Prefs({
    required this.endpoint,
    required this.bindingRevision,
    required this.enabled,
    required this.warnings,
    this.retired = false,
  });

  /// The marker of an address the server no longer has.
  factory _Prefs.retire(EndpointProfile profile) => _Prefs(
    endpoint: profile.endpoint.toString(),
    bindingRevision: profile.bindingRevision,
    enabled: const {},
    warnings: const {},
    retired: true,
  );

  factory _Prefs.empty(EndpointProfile profile) => _Prefs(
    endpoint: profile.endpoint.toString(),
    bindingRevision: profile.bindingRevision,
    enabled: const {},
    warnings: const {},
  );

  factory _Prefs.fromJson(Object? json) {
    if (json is! Map || json['v'] != 1) throw const FormatException('prefs');
    final endpoint = json['endpoint'];
    final revision = json['binding'];
    final enabled = json['enabled'];
    final warnings = json['warnings'];
    if (endpoint is! String ||
        revision is! int ||
        enabled is! List ||
        warnings is! Map) {
      throw const FormatException('prefs');
    }
    QuotaProvider? provider(Object? name) =>
        QuotaProvider.values.where((p) => p.name == name).firstOrNull;
    final accepted = <QuotaProvider, int>{
      for (final entry in warnings.entries)
        if (provider(entry.key) case final p? when entry.value is int)
          p: entry.value as int,
    };
    return _Prefs(
      endpoint: endpoint,
      bindingRevision: revision,
      retired: json['retired'] == true,
      enabled: {
        for (final name in enabled)
          if (provider(name) case final p?)
            // A service whose warning changed waits for a new acceptance.
            if ((accepted[p] ?? 0) >=
                providerQuotaDescriptors[p]!.policyWarning)
              p,
      },
      warnings: accepted,
    );
  }

  final String endpoint;
  final int bindingRevision;
  final Set<QuotaProvider> enabled;
  final Map<QuotaProvider, int> warnings;
  final bool retired;

  bool matches(EndpointProfile profile) =>
      endpoint == profile.endpoint.toString() &&
      bindingRevision == profile.bindingRevision;

  _Prefs copyWith({
    Set<QuotaProvider>? enabled,
    Map<QuotaProvider, int>? warnings,
  }) => _Prefs(
    endpoint: endpoint,
    bindingRevision: bindingRevision,
    enabled: enabled ?? this.enabled,
    warnings: warnings ?? this.warnings,
  );

  Map<String, Object?> toJson() => {
    'v': 1,
    'endpoint': endpoint,
    'binding': bindingRevision,
    'enabled': [for (final p in enabled) p.name],
    'warnings': {for (final e in warnings.entries) e.key.name: e.value},
    if (retired) 'retired': true,
  };
}
