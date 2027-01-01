import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../features/hosts/endpoint_health_controller.dart';
import '../features/sessions/session_tabs_controller.dart';
import '../features/sessions/sessions_controller.dart';
import '../platform/sessions/workspace_store.dart';
import '../shared/diagnostics/diagnostics_controller.dart';
import '../shared/diagnostics/switch_timing.dart';

enum ServerSwitchResult { selected, unchanged, busy, unhealthy, unavailable }

/// Brings the workspace back where it was left: the server it used and the
/// last real project of that server.
///
/// The server is chosen only after the saved servers and their credentials
/// have loaded, so no session read starts before them. The server of the
/// launch tab wins, then the server used last, the default, or the first saved,
/// a single saved server is never asked for. When the server in use is
/// removed, another one is chosen the same way. It owns [store].
class WorkspaceController extends ChangeNotifier {
  WorkspaceController({
    required SessionsController catalog,
    required WorkspaceStore store,
    SessionTabsController? tabs,
    this.health,
    DiagnosticsController? diagnostics,
    int Function()? openChannels,
  }) : _catalog = catalog,
       _store = store,
       _tabs = tabs,
       _switchTiming = SwitchTiming(
         diagnostics,
         DiagnosticOperation.projectSwitch,
         openChannels: openChannels,
         defer: true,
       ) {
    _catalog.addListener(_catalogChanged);
    _catalog.hosts.addListener(_hostsChanged);
    _store.addListener(_storeChanged);
    _tabs?.addListener(_retry);
  }

  final SessionsController _catalog;
  final WorkspaceStore _store;
  final SessionTabsController? _tabs;
  final EndpointHealthController? health;
  final SwitchTiming _switchTiming;
  String? _timingProfile;
  bool _switching = false;
  bool get switchingServer => _switching;
  bool _savingDefault = false;
  bool get savingDefault => _savingDefault;
  String? get defaultProfile => _store.defaultProfile;
  bool get hasPersistenceError =>
      _store.unreadable || _store.hasPersistenceError;
  bool _disposed = false;
  bool _wanted = false;
  String? _profile;

  /// The server whose last project was already restored, for this selection.
  String? _restored;

  /// The last project recorded, so that only a change made here is written
  /// over another tab's (#788).
  (String, String)? _recorded;

  /// The servers this tab had in a complete list; null before the first.
  Set<String>? _known;

  /// Those it never had that are being looked for, or were found, in storage.
  final _elsewhere = <String>{};

  Future<void> initialize() => _store.initialize();

  Future<void> retryPreferences() => _store.retry();

  Future<bool> setDefaultProfile(String? id) async {
    final hosts = _catalog.hosts;
    bool targetExists() => id == null || hosts.profiles.any((p) => p.id == id);
    if (_disposed ||
        _savingDefault ||
        hosts.loading ||
        hosts.storageError ||
        !hosts.loaded ||
        !targetExists()) {
      return false;
    }
    _savingDefault = true;
    notifyListeners();
    try {
      await _store.initialize();
      if (_disposed || !targetExists()) return false;
      await _store.setDefaultProfile(id);
      if (_disposed) return false;
      if (!targetExists()) {
        if (id != null) await _store.forget(id);
        return false;
      }
      return !hasPersistenceError && _store.defaultProfile == id;
    } finally {
      _savingDefault = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _storeChanged() {
    if (!_disposed && _known == null) _forgetRemoved();
    _retry();
    if (!_disposed) notifyListeners();
  }

  /// One explicit switch at a time, shared by the header and Servers page.
  /// The acknowledged local choice survives a later connectivity failure.
  Future<ServerSwitchResult> selectServer(String id) async {
    if (_disposed) return ServerSwitchResult.unavailable;
    if (_switching) return ServerSwitchResult.busy;
    final hosts = _catalog.hosts;
    final target = hosts.profiles
        .where((profile) => profile.id == id)
        .firstOrNull;
    final already = _catalog.selectedProfile?.id == id;
    final stoppedLocal =
        target != null &&
        target.isLocal &&
        health?.view(target).status == EndpointHealthStatus.stopped;
    if (already && !stoppedLocal) return ServerSwitchResult.unchanged;
    if (target == null || hosts.loading || hosts.storageError) {
      return ServerSwitchResult.unavailable;
    }
    if (health?.view(target).status == EndpointHealthStatus.offline) {
      return ServerSwitchResult.unhealthy;
    }
    _switching = true;
    _timingProfile = id;
    _switchTiming.start(detail: DiagnosticDetail.cold);
    notifyListeners();
    try {
      if (target.isLocal) {
        final found = await _catalog.hosts.prepareOpen(target);
        if (_disposed) return ServerSwitchResult.unavailable;
        if (found != null && !found.canUse) {
          if (_timingProfile == id) {
            _timingProfile = null;
            _switchTiming.complete(outcome: DiagnosticOutcome.failure);
          }
          return ServerSwitchResult.unhealthy;
        }
      }
      final current = _catalog.hosts.profiles
          .where((profile) => profile.id == id)
          .firstOrNull;
      if (current == null ||
          !current.sameBinding(target) ||
          _catalog.hosts.loading ||
          _catalog.hosts.storageError) {
        if (_timingProfile == id) {
          _timingProfile = null;
          _switchTiming.complete(outcome: DiagnosticOutcome.failure);
        }
        return ServerSwitchResult.unavailable;
      }
      if (already) {
        unawaited(_catalog.refresh());
        if (_timingProfile == id) {
          _timingProfile = null;
          _switchTiming.complete();
        }
        return ServerSwitchResult.selected;
      }
      await _store.initialize();
      if (_disposed) return ServerSwitchResult.unavailable;
      final afterInit = _catalog.hosts.profiles
          .where((profile) => profile.id == id)
          .firstOrNull;
      if (afterInit == null ||
          !afterInit.sameBinding(target) ||
          _catalog.hosts.loading ||
          _catalog.hosts.storageError) {
        if (_timingProfile == id) {
          _timingProfile = null;
          _switchTiming.complete(outcome: DiagnosticOutcome.failure);
        }
        return ServerSwitchResult.unavailable;
      }
      await _store.setActiveProfile(id);
      if (_disposed || _store.activeProfile != id) {
        if (_timingProfile == id) {
          _timingProfile = null;
          _switchTiming.complete(outcome: DiagnosticOutcome.failure);
        }
        return ServerSwitchResult.unavailable;
      }
      await _catalog.selectProfile(id);
      final selected = _catalog.selectedProfile?.id == id;
      if (!selected && _timingProfile == id) {
        _timingProfile = null;
        _switchTiming.complete(outcome: DiagnosticOutcome.failure);
      }
      return selected
          ? ServerSwitchResult.selected
          : ServerSwitchResult.unavailable;
    } finally {
      _switching = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Selects a server for the workspace when none is selected yet. It waits
  /// for what it needs and tries again as that arrives.
  void restoreServer() {
    if (_disposed) return;
    _wanted = true;
    // The saved servers are read once, whoever asks first.
    unawaited(_catalog.initialize());
    _retry();
  }

  void _retry() {
    if (_disposed || !_wanted) return;
    if (_catalog.selectedProfile != null) {
      _wanted = false;
      return;
    }
    final hosts = _catalog.hosts;
    if (!_store.loaded) {
      unawaited(_store.initialize());
      return;
    }
    if (hosts.loading || !hosts.loaded || hosts.storageError) return;
    final tabs = _tabs;
    if (tabs != null && !tabs.loaded) return;
    final profiles = hosts.profiles;
    if (profiles.isEmpty) return;
    final ids = {for (final profile in profiles) profile.id};
    final launch = tabs?.launchTab?.host.value;
    final saved = _store.activeProfile;
    final defaultProfile = _store.defaultProfile;
    final id = ids.contains(launch)
        ? launch!
        : ids.contains(saved)
        ? saved!
        : ids.contains(defaultProfile)
        ? defaultProfile!
        : profiles.first.id;
    _wanted = false;
    unawaited(_catalog.selectProfile(id));
  }

  void _hostsChanged() {
    if (_disposed) return;
    _forgetRemoved();
    _retry();
  }

  void _forgetRemoved() {
    final hosts = _catalog.hosts;
    if (!hosts.complete || !_store.loaded) return;
    final known = _known;
    final ids = {for (final profile in hosts.profiles) profile.id};
    _known = {...?known, ...ids};
    for (final saved in <String>{
      ?_store.activeProfile,
      ?_store.defaultProfile,
    }) {
      if (ids.contains(saved)) continue;
      if (known == null || known.contains(saved)) {
        unawaited(_store.forget(saved));
      } else if (_elsewhere.add(saved)) {
        unawaited(_forgetUnlessSaved(saved));
      }
    }
  }

  /// A server this tab never had may be one that another tab added, which
  /// also forgets it when it is removed there (#788).
  Future<void> _forgetUnlessSaved(String id) async {
    final saved = await _catalog.hosts.isSaved(id);
    if (saved == true || _disposed) return;
    if (saved == false) await _store.forget(id);
    _elsewhere.remove(id);
  }

  void _catalogChanged() {
    if (_disposed) return;
    final profile = _catalog.selectedProfile?.id;
    if (profile != _profile) {
      final lost = _profile != null && profile == null;
      _profile = profile;
      _restored = null;
      if (_timingProfile != profile) {
        _switchTiming.cancel();
        _timingProfile = profile;
        if (profile != null) {
          _switchTiming.start(detail: DiagnosticDetail.warm);
        }
      }
      if (profile != null) unawaited(_store.setActiveProfile(profile));
      // The server in use was removed: the workspace moves to another one.
      if (lost) restoreServer();
    }
    if (profile == null) return;
    if (_timingProfile == profile) {
      if (_catalog.loaded) {
        _timingProfile = null;
        _switchTiming.complete();
      } else if (_catalog.failure != null) {
        _timingProfile = null;
        _switchTiming.complete(outcome: DiagnosticOutcome.failure);
      }
    }
    if (!_catalog.loaded) return;
    if (_restored != profile) {
      // Once per selection: a project that only shows up later, after the
      // user moved on, does not take the list back.
      _restored = profile;
      if (!_catalog.projectChosen) _restoreProject(profile);
      return;
    }
    if (!_catalog.selectedProjectWasChosen) return;
    final project = _catalog.selectedProject?.project;
    if (project != null && isRealProject(project)) {
      unawaited(_record(profile, project.storageKey));
    }
  }

  Future<void> _record(String profile, String project) async {
    final pair = (profile, project);
    if (pair == _recorded || !_store.loaded) return;
    _recorded = pair;
    await _store.setLastProject(profile, project);
    // One that was not saved is tried again.
    if (!_disposed && hasPersistenceError && _recorded == pair) {
      _recorded = null;
    }
  }

  void _restoreProject(String profile) {
    final saved = _store.lastProject(profile);
    if (saved == null) return;
    for (final row in _catalog.sessions) {
      final project = row.info.project;
      if (project != null &&
          isRealProject(project) &&
          project.storageKey == saved) {
        _recorded = (profile, saved);
        _catalog.selectProject(project);
        return;
      }
    }
  }

  /// The placeholder root is never a project the workspace returns to.
  static bool isRealProject(ProjectRef project) =>
      project.canonicalDirectory != '/';

  @override
  void dispose() {
    _disposed = true;
    _switchTiming.cancel();
    _catalog.removeListener(_catalogChanged);
    _catalog.hosts.removeListener(_hostsChanged);
    _store.removeListener(_storeChanged);
    _tabs?.removeListener(_retry);
    _store.dispose();
    super.dispose();
  }
}
