import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../features/hosts/endpoint_health_controller.dart';
import '../features/sessions/session_list_projection.dart';
import '../features/sessions/session_live_controller.dart';
import '../features/sessions/session_tabs_controller.dart';
import '../features/sessions/sessions_controller.dart';
import '../features/settings/apk_update_controller.dart';
import '../features/settings/update_check_controller.dart';
import '../shared/releases/update_selector.dart';
import '../shared/sessions/session_activity.dart';
import '../shared/sessions/session_live_source.dart';
import '../shared/sessions/session_visibility.dart';

enum WorkspaceBadgeKind {
  none,
  serverAlert,
  syncAlert,
  error,
  needsInput,
  updateReady,
  updateAvailable,
  unread,
}

/// How long the list or the open conversation may take to catch up before
/// the hamburger says so: a sync that ends sooner shows nothing (#562).
const syncAlertAfter = Duration(seconds: 30);

final class WorkspaceBadge {
  const WorkspaceBadge(this.kind, {this.session, this.title = ''});
  final WorkspaceBadgeKind kind;
  final SessionRef? session;
  final String title;
}

/// One reason drives both the hamburger and its drawer notice. Health never
/// borrows the stream's reconnecting state to claim an endpoint is offline.
final class WorkspaceChromeController extends ChangeNotifier {
  WorkspaceChromeController({
    required this.health,
    required this.catalog,
    required this.tabs,
    this.apkUpdates,
    this.updates,
  }) {
    health.addListener(_changed);
    catalog.addListener(_changed);
    tabs.addListener(_changed);
    apkUpdates?.addListener(_changed);
    updates?.addListener(_changed);
  }

  final EndpointHealthController health;
  final SessionsController catalog;
  final SessionTabsController tabs;
  final ApkUpdateController? apkUpdates;
  final UpdateCheckController? updates;
  final _observed = <SessionLiveController>{};
  Timer? _timer;
  String _location = '';
  String? _profile;
  DateTime? _resume;
  DateTime? _offlineSince;
  DateTime? _syncSince;
  bool _warned = false;
  bool _pendingWarning = false;
  bool _disposed = false;
  int _warning = 0;
  int get warningRevision => _warning;

  bool get hasPendingCachedUpdate => apkUpdates?.hasPendingCachedUpdate == true;

  UpdateCandidate? get pendingCachedCandidate =>
      hasPendingCachedUpdate ? apkUpdates?.candidate : null;

  UpdateCandidate? get availableUpdateCandidate =>
      hasPendingCachedUpdate ? null : updates?.visibleCandidate;

  Future<void> installPendingCachedUpdate() async {
    final apk = apkUpdates;
    if (apk == null || !apk.hasPendingCachedUpdate) return;
    await apk.openInstaller();
  }

  bool get _workspace =>
      _location == '/' ||
      _location == '/sessions' ||
      _location.startsWith('/s/');
  SessionRef? get currentSession {
    final parts = Uri.tryParse(_location)?.pathSegments;
    if (parts == null || parts.length != 3 || parts.first != 's') return null;
    return SessionRef(HostId(parts[1]), HarnessInstanceId(parts[1]), parts[2]);
  }

  SessionLiveController? get _live => tabs.warmViews
      .where(
        (live) =>
            live.session == currentSession &&
            live.session.host.value == catalog.selectedProfile?.id &&
            !live.disposed,
      )
      .firstOrNull;
  SessionLiveController? get activeLive => _live;
  bool get _recovering {
    final live = _live;
    return live != null &&
        // One that failed to open waits for the user or for a recovery, also
        // when its last messages still show.
        live.failure == null &&
        (const {
              SessionLivePhase.connecting,
              SessionLivePhase.hydrating,
              SessionLivePhase.reconnecting,
              SessionLivePhase.degraded,
            }.contains(live.phase) ||
            (live.phase == SessionLivePhase.live &&
                (live.view?.stale ?? false)));
  }

  /// The open conversation or the session list catches up with the server.
  /// Both recover by themselves (#467): the hamburger shows it only once it
  /// lasts [syncAlertAfter] (#562).
  bool get _syncing => _recovering || _catalogSyncing;

  /// The list is behind its feed or recovers from a failed head read,
  /// between retries or reading again, so a failing streak counts as one.
  bool get _catalogSyncing =>
      catalog.behind || catalog.retrying || catalog.readFailing;

  DateTime get _graceEnd =>
      (health.resumedAt ?? health.now).add(liveResumeGrace);
  bool get _offline =>
      catalog.selectedProfile != null &&
      health.view(catalog.selectedProfile!).status ==
          EndpointHealthStatus.offline;

  WorkspaceBadge get badge {
    if (!health.foreground || !_workspace) {
      return const WorkspaceBadge(WorkspaceBadgeKind.none);
    }
    final now = health.now;
    final syncEscalated =
        _syncSince != null && !now.isBefore(_syncSince!.add(syncAlertAfter));
    if (!now.isBefore(_graceEnd)) {
      if (_offline) {
        return const WorkspaceBadge(WorkspaceBadgeKind.serverAlert);
      }
      if (syncEscalated) {
        return WorkspaceBadge(
          WorkspaceBadgeKind.syncAlert,
          session: currentSession,
        );
      }
    }
    final project = catalog.selectedProject?.project;
    final loaded = catalog.loadedSessions;
    WorkspaceBadge? needsInput;
    WorkspaceBadge? unread;
    for (final row in loaded) {
      if (!isListedSummary(row) ||
          row.info.ref == currentSession ||
          row.info.ref.host.value != catalog.selectedProfile?.id ||
          !_inProject(row, project)) {
        continue;
      }
      // A failure stays one while its open view syncs again.
      final execution =
          _observed
              .where((live) => live.session == row.info.ref)
              .firstOrNull
              ?.state
              ?.execution ??
          row.execution;
      final marks = catalog.activityMarks(row);
      if (execution?.lastOutcome?.kind.known == ExecutionOutcomeKind.failed) {
        return WorkspaceBadge(
          WorkspaceBadgeKind.error,
          session: row.info.ref,
          title: row.info.title,
        );
      }
      if (_waits(row)) {
        needsInput ??= _needsInput(row);
      } else if (unread == null && marks.contains(SessionActivityMark.unread)) {
        final view = row.view;
        final fresh =
            view == null || now.isBefore(view.idleAt.add(unreadEmphasis));
        if (fresh) {
          unread = WorkspaceBadge(
            WorkspaceBadgeKind.unread,
            session: row.info.ref,
            title: row.info.title,
          );
        }
      }
    }
    needsInput ??= _waitingElsewhere(project?.canonicalDirectory);
    if (needsInput != null) return needsInput;
    if (pendingCachedCandidate case final candidate?) {
      return WorkspaceBadge(
        WorkspaceBadgeKind.updateReady,
        title: '${candidate.version}',
      );
    }
    if (availableUpdateCandidate case final candidate?) {
      return WorkspaceBadge(
        WorkspaceBadgeKind.updateAvailable,
        title: '${candidate.version}',
      );
    }
    if (unread != null) return unread;
    return const WorkspaceBadge(WorkspaceBadgeKind.none);
  }

  /// Whether [row] is listed in [project], its worktrees included.
  bool _inProject(SessionSummary row, ProjectRef? project) =>
      catalog.families.projectOf(row) == project;

  /// Whether [row] or a sub-agent below it waits for the user, the sub-agent
  /// on screen and those below it left out: their requests are there (#685,
  /// #679).
  bool _waits(SessionSummary row) => catalog.waitsForUser(
    row,
    live: tabs.liveExecution(row.info.ref),
    except: {?currentSession},
  );

  WorkspaceBadge _needsInput(SessionSummary row) => WorkspaceBadge(
    WorkspaceBadgeKind.needsInput,
    session: row.info.ref,
    title: row.info.title,
  );

  /// The first root conversation, other than the one on screen, that waits
  /// for the user and is not a row of the project at [shown]: one its rows
  /// miss, then one of another open project (#668).
  WorkspaceBadge? _waitingElsewhere(String? shown) {
    for (final directory in {?shown, ...catalog.openDirectories}) {
      for (final row in [
        if (directory != shown) ...?catalog.contextRows(directory),
        ...catalog.unlistedWaiting(directory),
      ]) {
        if (isListedSummary(row) &&
            row.info.ref != currentSession &&
            _waits(row)) {
          return _needsInput(row);
        }
      }
    }
    return null;
  }

  void locationChanged(String location) {
    if (_disposed || _location == location) return;
    _location = location;
    _pendingWarning = false;
    _warned = false;
    _offlineSince = null;
    _changed();
  }

  EndpointProfile? takeWarning() {
    if (!_pendingWarning) return null;
    _pendingWarning = false;
    return health.foreground && _workspace && _offline
        ? catalog.selectedProfile
        : null;
  }

  void _changed() {
    if (_disposed) return;
    final warm = tabs.warmViews.where((live) => !live.disposed).toSet();
    for (final live in _observed.difference(warm)) {
      live.removeListener(_changed);
    }
    for (final live in warm.difference(_observed)) {
      live.addListener(_changed);
    }
    _observed
      ..clear()
      ..addAll(warm);
    final now = health.now;
    final profile = catalog.selectedProfile?.id;
    final resumed = _resume != health.resumedAt;
    if (profile != _profile || resumed || !health.foreground || !_workspace) {
      _offlineSince = null;
      _syncSince = null;
      _warned = false;
      _pendingWarning = false;
    }
    _resume = health.resumedAt;
    _profile = profile;
    // Time offline is the server's alert, not a slow sync: the count starts
    // again once it answers.
    if (!_syncing || _offline || !health.foreground || !_workspace) {
      _syncSince = null;
    } else {
      _syncSince ??= now;
    }
    if (!_offline || !health.foreground || !_workspace) {
      _offlineSince = null;
      _warned = false;
      _pendingWarning = false;
    } else {
      _offlineSince ??= now;
    }
    _timer?.cancel();
    final deadlines = <DateTime>[];
    if (health.foreground && _workspace) {
      if ((_offline || _syncing) && now.isBefore(_graceEnd)) {
        deadlines.add(_graceEnd);
      }
      if (_syncSince case final since?) {
        final deadline = since.add(syncAlertAfter);
        if (deadline.isAfter(now)) deadlines.add(deadline);
      }
      if (!_warned && _offlineSince != null) {
        final since = _offlineSince!;
        final start = since.isAfter(_graceEnd) ? since : _graceEnd;
        final deadline = start.add(const Duration(seconds: 5));
        if (deadline.isAfter(now)) {
          deadlines.add(deadline);
        } else {
          _warned = true;
          _pendingWarning = true;
          _warning++;
        }
      }
      final project = catalog.selectedProject?.project;
      final loaded = catalog.loadedSessions;
      for (final row in loaded) {
        final view = row.view;
        if (view == null ||
            !isListedSummary(row) ||
            row.info.ref == currentSession ||
            row.info.ref.host.value != profile ||
            !_inProject(row, project)) {
          continue;
        }
        if (!catalog.activityMarks(row).contains(SessionActivityMark.unread)) {
          continue;
        }
        final expiry = view.idleAt.add(unreadEmphasis);
        if (expiry.isAfter(now)) {
          deadlines.add(expiry);
        }
      }
    }
    deadlines.sort();
    _timer = deadlines.isEmpty
        ? null
        : Timer(deadlines.first.difference(now), _changed);
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    health.removeListener(_changed);
    catalog.removeListener(_changed);
    tabs.removeListener(_changed);
    apkUpdates?.removeListener(_changed);
    updates?.removeListener(_changed);
    for (final live in _observed) {
      live.removeListener(_changed);
    }
    _observed.clear();
    super.dispose();
  }
}
