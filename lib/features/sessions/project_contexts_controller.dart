import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../platform/sessions/project_workspace_store.dart';
import '../../platform/sessions/workspace_store.dart';
import '../../shared/sessions/server_path.dart';
import '../../shared/sessions/session_visibility.dart';
import 'session_list_projection.dart';
import 'session_tab_reconciler.dart';
import 'session_tabs_controller.dart';
import 'sessions_controller.dart';
import 'workspace_draft_controller.dart';
import 'worktree_catalog.dart';

/// Why a project change did not go through, for the drawer to say.
enum ProjectContextNotice {
  none,

  /// The only open project stays open.
  soleContext,

  /// The open projects or the pins reached their bound.
  capacity,

  /// The projects could not be read or saved.
  unavailable,
}

/// The project contexts of the selected server: the open ones, the one the
/// list shows, the closed history, the pinned sessions and what the list
/// shows.
///
/// The contexts are CodeWalk's own state: opening, closing or pinning never
/// creates, archives, aborts or deletes a session on the server. A server
/// with no context yet starts in the project of its most recent session, or
/// in its default location when it holds none. It owns its store.
class ProjectContextsController extends ChangeNotifier {
  ProjectContextsController({
    required this.catalog,
    required ProjectWorkspaceStore store,
    WorkspaceStore? workspace,
    SessionTabsController? tabs,
    WorkspaceDraftController? drafts,
  }) : _store = store,
       _workspace = workspace,
       _tabs = tabs,
       _drafts = drafts {
    catalog.addListener(_sync);
    _store.addListener(_storeChanged);
  }

  final SessionsController catalog;
  final ProjectWorkspaceStore _store;

  /// The worktrees of the open projects (#699).
  late final worktrees = WorktreeCatalog(store: _store, notify: _notify);

  /// The open project [directory] belongs to; see [ProjectWorkspace.homeOf].
  String homeOf(String directory) => workspace.homeOf(directory);

  /// The last project each server used before contexts existed; it only
  /// chooses where a server without contexts starts.
  final WorkspaceStore? _workspace;
  final SessionTabsController? _tabs;
  final WorkspaceDraftController? _drafts;

  String? _profile;
  bool _disposed = false;
  bool _syncing = false;
  bool _starting = false;
  bool _startFailed = false;
  int _startToken = 0;
  bool _busy = false;
  ProjectContextNotice _notice = ProjectContextNotice.none;

  /// The query being typed, ahead of its saved copy.
  String? _query;
  Timer? _queryWrite;

  /// How long typing waits before the query is saved.
  static const queryWriteDelay = Duration(milliseconds: 400);

  /// The session last shown in each context of the selected server.
  final _views = <String, SessionRef>{};

  /// The session last shown in each context, kept when the drawer goes back
  /// to the list; the Recent section reads it (#610).
  final _lastViews = <String, SessionRef>{};

  /// The empty contexts that already opened their draft once.
  final _drafted = <String>{};

  Future<void> initialize() => _store.initialize();

  /// Whether the contexts can be read and changed.
  bool get available =>
      _store.loaded && !_store.unreadable && catalog.selectedProfile != null;

  /// Whether the saved contexts could not be read; the list then reads every
  /// session of the server.
  bool get unreadable => _store.unreadable;

  /// A context change is in flight; another waits for it.
  bool get busy => _busy;

  ProjectContextNotice get notice => _notice;

  ProjectWorkspace get workspace {
    final profile = catalog.selectedProfile?.id;
    return profile == null || !available
        ? ProjectWorkspace.empty
        : _store.workspace(profile);
  }

  List<String> get open => workspace.open;
  String? get active => workspace.active;
  List<String> get closed => workspace.closed;

  /// The open contexts in the drawer's order (#534): the active one first,
  /// then the others by what happened last in each, a reply (the latest
  /// update of the conversations read for it) or the moment it was last
  /// shown. [open] keeps the opening order.
  List<String> get ordered {
    final shown = workspace.shown;
    return projectDrawerOrder(
      open,
      active: active,
      activity: (directory) {
        final replied = latestSessionUpdate(
          catalog.contextRows(directory) ?? const [],
        );
        final at = shown[directory];
        final seen = at == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(at, isUtc: true);
        if (replied == null) return seen;
        if (seen == null) return replied;
        return replied.isAfter(seen) ? replied : seen;
      },
    );
  }

  /// The catalog's clock, which stamps when a context was shown.
  int get _nowMs => catalog.now.millisecondsSinceEpoch;

  /// What the list shows: the latest change asked for ahead of its saved
  /// copy, so overlapping changes never undo one another.
  SessionListPreferences get preferences =>
      _requested ?? _store.listPreferences;
  SessionListPreferences? _requested;

  /// The preference writes still in flight; the store closes after them.
  final _writes = <Future<Object?>>{};

  Future<ProjectStoreResult> _write(SessionListPreferences next) {
    final write = _store.setListPreferences(next);
    _writes.add(write);
    write.whenComplete(() => _writes.remove(write)).ignore();
    return write;
  }

  /// The search query of the list: what is typed, at once.
  String get query => _query ?? preferences.query;

  /// Whether [row] is pinned in its context.
  bool isPinned(SessionSummary row) {
    final directory = catalog.families.home(row);
    return directory != null &&
        workspace.isPinned(directory, row.info.ref.storageKey);
  }

  /// The session last shown in [directory], or null for its list or draft.
  SessionRef? viewOf(String directory) => _views[directory];

  /// The sessions last shown in the projects that count as open for the
  /// Recent section: the shown project and those shown within
  /// [sessionTabReopenWindow] (#609, #610).
  Set<SessionRef> get recentViews {
    final shown = workspace.shown;
    final start = _nowMs - sessionTabReopenWindow.inMilliseconds;
    return {
      for (final MapEntry(key: directory, value: ref) in _lastViews.entries)
        if (directory == active || (shown[directory] ?? 0) > start) ref,
    };
  }

  /// How long until the first project that is not shown stops counting as
  /// open for [recentViews], or null when none will.
  Duration? get nextRecentViewEnd {
    final shown = workspace.shown;
    int? next;
    for (final directory in _lastViews.keys) {
      if (directory == active) continue;
      final left =
          (shown[directory] ?? 0) +
          sessionTabReopenWindow.inMilliseconds -
          _nowMs;
      if (left > 0 && (next == null || left < next)) next = left;
    }
    return next == null ? null : Duration(milliseconds: next);
  }

  /// Whether the user is looking for a conversation: the compact drawer is
  /// open, or a visible list is filtered. The query is kept between runs, so
  /// it alone does not say it (#670).
  final browsing = ValueNotifier<bool>(false);
  int _drawers = 0;
  int _lists = 0;

  /// A session list came on screen, or left it with [shown] false; [drawer]
  /// when it covers the conversation.
  void listShown({required bool shown, required bool drawer}) {
    if (_disposed) return;
    final change = shown ? 1 : -1;
    _lists += change;
    if (drawer) _drawers += change;
    _updateBrowsing();
  }

  void _updateBrowsing() =>
      browsing.value = _drawers > 0 || (_lists > 0 && query.trim().isNotEmpty);

  /// Clears a notice the drawer has shown.
  void clearNotice() {
    if (_notice == ProjectContextNotice.none) return;
    _notice = ProjectContextNotice.none;
    _notify();
  }

  /// Opens [directory], or reopens it from the history, and shows it.
  Future<bool> openContext(String directory) =>
      _transition((profile) => _store.open(profile, directory, nowMs: _nowMs));

  /// Shows the open context at [directory].
  Future<bool> activate(String directory) => _transition(
    (profile) => _store.activate(profile, directory, nowMs: _nowMs),
  );

  /// Closes [directory]: its pins leave with it in the same write, and its
  /// tabs, rows and remembered view are dropped locally. The server keeps
  /// every session.
  Future<bool> close(String directory) => _transition((profile) async {
    final result = await _store.close(profile, directory);
    if (result == ProjectStoreResult.saved) {
      // Another server's view and draft guard stay with that server.
      if (catalog.selectedProfile?.id == profile) {
        _views.remove(directory);
        _lastViews.remove(directory);
        _drafted.remove(directory);
      }
      // The project is closed either way; tabs that could not be closed
      // would come back with it, so the close says it did not go through.
      if (await _tabs?.closeContext(profile, directory) == false) {
        return ProjectStoreResult.failed;
      }
    }
    return result;
  });

  /// Forgets [directory] in the closed history until it is opened again.
  Future<bool> forgetClosed(String directory) =>
      _transition((profile) => _store.forgetClosed(profile, directory));

  /// Pins or unpins [row] in its context.
  Future<bool> setPinned(SessionSummary row, {required bool pinned}) async {
    final profile = catalog.selectedProfile?.id;
    final directory = catalog.families.home(row);
    if (_disposed || profile == null || directory == null || !available) {
      return false;
    }
    final result = await _store.setPinned(
      profile,
      directory,
      row.info.ref.storageKey,
      pinned: pinned,
    );
    if (_disposed || catalog.selectedProfile?.id != profile) return false;
    return _report(result);
  }

  /// Takes what this device keeps of a moved conversation to its new folder
  /// (#677), which opens as a project: its pin and, when it is the one shown,
  /// the view. False when the project could not be opened; the move stands.
  Future<bool> followMove(SessionSummary before, SessionSummary after) async {
    final profile = catalog.selectedProfile?.id;
    final ref = after.info.ref;
    final from = catalog.families.home(before);
    final to = catalog.families.home(after);
    if (_disposed ||
        profile == null ||
        ref.host.value != profile ||
        to == null ||
        !available) {
      return false;
    }
    if (from == to) return true;
    await _tabs?.moved(after);
    if (_disposed) return false;
    // Another server chosen meanwhile does not leave the pin behind.
    final shown =
        catalog.selectedProfile?.id == profile &&
        from != null &&
        from == active &&
        _views[from] == ref;
    final result = await _store.open(
      profile,
      to,
      activate: shown,
      nowMs: _nowMs,
    );
    final opened =
        result == ProjectStoreResult.saved ||
        result == ProjectStoreResult.unchanged;
    if (opened && from != null) {
      await _store.movePin(profile, from, to, ref.storageKey);
    }
    if (_disposed || catalog.selectedProfile?.id != profile) return opened;
    if (opened) {
      if (_views[from] == ref) _views.remove(from);
      if (_lastViews[from] == ref) _lastViews.remove(from);
      _lastViews[to] = ref;
      if (shown) _views[to] = ref;
      _notify();
    }
    return _report(result);
  }

  bool _followingPins = false;

  /// A conversation moved elsewhere keeps its pin (#677): once the rows of
  /// another open project hold it, and those of the project it is pinned in
  /// do not, the pin goes along.
  Future<void> _followPins(String profile) async {
    if (_followingPins) return;
    final state = _store.workspace(profile);
    if (state.pins.isEmpty || state.open.length < 2) return;
    Set<String> keys(String directory) => {
      for (final row in catalog.contextRows(directory) ?? const [])
        if (!catalog.moves.outdated(row)) row.info.ref.storageKey,
    };
    final read = {
      for (final directory in state.open)
        if (catalog.contextRead(directory)) directory: keys(directory),
    };
    final moves = <(String, String, String)>[
      for (final MapEntry(key: from, value: pins) in state.pins.entries)
        if (read[from] case final listed?)
          for (final key in pins)
            if (!listed.contains(key))
              for (final MapEntry(key: to, value: rows) in read.entries)
                if (to != from && rows.contains(key)) (from, to, key),
    ];
    if (moves.isEmpty) return;
    _followingPins = true;
    try {
      for (final (from, to, key) in moves) {
        await _store.movePin(profile, from, to, key);
      }
    } finally {
      _followingPins = false;
    }
  }

  /// Saves what the list shows.
  Future<bool> setPreferences(SessionListPreferences next) async {
    if (_disposed) return false;
    if (!_store.loaded || _store.unreadable) return false;
    _requested = next;
    final profile = catalog.selectedProfile?.id;
    final result = await _write(next);
    if (identical(_requested, next)) _requested = null;
    if (_disposed || catalog.selectedProfile?.id != profile) {
      return result == ProjectStoreResult.saved ||
          result == ProjectStoreResult.unchanged;
    }
    return _report(result);
  }

  /// Filters the list by [value] at once; the query is saved once the
  /// typing pauses.
  void setQuery(String value) {
    if (_disposed || value == query) return;
    _query = value;
    _queryWrite?.cancel();
    _queryWrite = Timer(queryWriteDelay, _saveQuery);
    _notify();
  }

  void _saveQuery() {
    final value = _query;
    if (_disposed || value == null) return;
    unawaited(
      setPreferences(SessionListPreferences(query: value)).whenComplete(() {
        // The saved copy takes over once it holds what was typed.
        if (_query == value && preferences.query == value) _query = null;
      }),
    );
  }

  /// The route shows [summary]: it becomes the view of its context, and the
  /// context it belongs to becomes the shown one. A child session is visited
  /// from its parent and never remembered: [remember] false still opens the
  /// context it belongs to, but leaves the remembered view where it was.
  void recordView(SessionSummary summary, {bool remember = true}) {
    final profile = catalog.selectedProfile?.id;
    final directory = catalog.families.home(summary);
    if (_disposed ||
        profile == null ||
        directory == null ||
        summary.info.ref.host.value != profile ||
        !available) {
      return;
    }
    if (active != directory) {
      if (_busy) return;
      if (_unplaced(directory)) {
        _waitingView = (summary, remember: remember);
        unawaited(_place(directory));
        return;
      }
      unawaited(openContext(directory));
    }
    _stopPlacing();
    if (remember) _lastViews[directory] = summary.info.ref;
    if (remember && _views[directory] != summary.info.ref) {
      _views[directory] = summary.info.ref;
      _notify();
    }
  }

  /// The folders the server said are no worktree.
  final _placed = <String>{};
  String? _placing;

  /// The view to record once the folder [_placing] is known.
  (SessionSummary, {bool remember})? _waitingView;

  /// Whether [directory] could be a worktree made elsewhere since the last
  /// read: it must not become a project of its own.
  /// The server's own source tells, also before a project is shown (#720);
  /// without one yet it is not known, and nothing is opened by guess.
  bool _unplaced(String directory) {
    final source = catalog.directorySourceForBuild;
    return (source == null || WorktreeCatalog.offers(source)) &&
        !workspace.open.contains(directory) &&
        !_placed.contains(directory);
  }

  void _stopPlacing() {
    _placing = null;
    _waitingView = null;
  }

  /// The view that waited for its server is recorded once there is one.
  void _placeWaiting() {
    if (_placing != null || _busy || catalog.directorySourceForBuild == null) {
      return;
    }
    if (_waitingView case (final summary, :final remember)?) {
      _waitingView = null;
      recordView(summary, remember: remember);
    }
  }

  /// Asks what [directory] is, then records the waiting view in its project,
  /// unless one of another folder was shown meanwhile.
  Future<void> _place(String directory) async {
    if (_placing == directory) return;
    final source = catalog.directorySourceForBuild;
    // Asked once the server answers, see [_apply].
    if (source == null) {
      _placing = null;
      return;
    }
    _placing = directory;
    final profile = catalog.selectedProfile?.id;
    final shown = active;
    // A closed project remembers its worktrees, also the removed ones.
    final closed = workspace.closedCheckouts.entries
        .where((entry) => entry.value.directories.contains(directory))
        .firstOrNull;
    ({String projectId, String origin})? at;
    var told = true;
    try {
      at = closed == null
          ? await worktrees.originOf(directory, source)
          : (projectId: closed.value.projectId, origin: closed.key);
    } on Object {
      // Opened as a project it would stay one: it is asked about again when
      // one of its conversations is next shown.
      told = false;
    }
    bool current() =>
        !_disposed &&
        _placing == directory &&
        catalog.selectedProfile?.id == profile;
    // Another project picked during the read stays.
    if (current() && active != shown) _stopPlacing();
    if (!current()) return;
    if (!told) {
      _stopPlacing();
      // A server without projects can start by itself now.
      _sync();
      return;
    }
    if (at != null && await openContext(at.origin) && profile != null) {
      await _store.addCheckouts(profile, at.origin, at.projectId, [directory]);
      if (!current()) return;
    }
    final waiting = _waitingView;
    _stopPlacing();
    if (at == null) _placed.add(directory);
    // With no room for its project it is not opened in the project's place.
    if (at == null || catalog.families.homeOf(directory) != directory) {
      if (waiting case (final summary, :final remember)?) {
        recordView(summary, remember: remember);
      }
    }
  }

  /// The drawer shows the list or the draft of the active context.
  void recordHome() {
    _stopPlacing();
    final directory = active;
    if (directory != null && _views.remove(directory) != null) _notify();
  }

  /// A project not shown no longer comes back to [ref], a deleted session;
  /// the shown project keeps what its route shows.
  void forgetView(SessionRef ref) {
    bool gone(String directory, SessionRef view) =>
        directory != active && view == ref;
    final before = _views.length + _lastViews.length;
    _views.removeWhere(gone);
    _lastViews.removeWhere(gone);
    if (_views.length + _lastViews.length != before) _notify();
  }

  /// One context transition at a time: a second waits for nothing and is
  /// dropped, as rapid repeated taps must not overlap.
  Future<bool> _transition(
    Future<ProjectStoreResult> Function(String profile) change,
  ) async {
    final profile = catalog.selectedProfile?.id;
    if (_disposed || _busy || profile == null || !available) return false;
    _tabs?.takeLaunchTab();
    // A project chosen here wins over a link still waiting for its server.
    if (_placing == null) _waitingView = null;
    _busy = true;
    _startToken++;
    _starting = false;
    _notify();
    try {
      final result = await change(profile);
      if (_disposed || catalog.selectedProfile?.id != profile) return false;
      return _report(result);
    } finally {
      _busy = false;
      if (!_disposed) {
        _sync();
        _notify();
      }
    }
  }

  bool _report(ProjectStoreResult result) {
    final notice = switch (result) {
      ProjectStoreResult.saved ||
      ProjectStoreResult.unchanged ||
      ProjectStoreResult.notOpen => ProjectContextNotice.none,
      ProjectStoreResult.soleContext => ProjectContextNotice.soleContext,
      ProjectStoreResult.capacity => ProjectContextNotice.capacity,
      ProjectStoreResult.unavailable ||
      ProjectStoreResult.failed => ProjectContextNotice.unavailable,
    };
    if (notice != _notice) {
      _notice = notice;
      _notify();
    }
    return result == ProjectStoreResult.saved ||
        result == ProjectStoreResult.unchanged;
  }

  void _storeChanged() {
    _sync();
    _notify();
  }

  /// Applies the saved contexts of the selected server to the list.
  void _sync() {
    if (_disposed || _syncing) return;
    _syncing = true;
    try {
      _apply();
    } finally {
      _syncing = false;
    }
  }

  void _apply() {
    final profile = catalog.selectedProfile?.id;
    if (profile != _profile) {
      _profile = profile;
      _stopPlacing();
      _placed.clear();
      _views.clear();
      _lastViews.clear();
      _drafted.clear();
      _startToken++;
      _starting = false;
      _startFailed = false;
      _notice = ProjectContextNotice.none;
    }
    if (profile == null) return;
    if (!_store.loaded) {
      unawaited(_store.initialize());
      return;
    }
    // Unreadable contexts are never overwritten: the list reads the whole
    // server until they can be read.
    if (_store.unreadable) {
      catalog.setOpenDirectories(const []);
      if (catalog.directory != null) catalog.setDirectory(null);
      return;
    }
    _placeWaiting();
    final saved = _store.workspace(profile);
    final active = saved.active;
    if (active == null) return _start(profile);
    catalog.families.replace({
      for (final MapEntry(:key, :value) in saved.checkouts.entries)
        // One opened as a project lists its own conversations.
        if (value.directories.where((d) => !saved.open.contains(d)).toList()
            case final checkouts when checkouts.isNotEmpty)
          key: SessionFamily(projectId: value.projectId, checkouts: checkouts),
    });
    catalog.setOpenDirectories(saved.open);
    worktrees.follow(
      profile,
      catalog.directorySourceForBuild,
      catalog.projects.entries,
      saved.open,
    );
    if (catalog.directory != active) catalog.setDirectory(active);
    unawaited(_followPins(profile));
    _draftEmpty(active);
  }

  /// A server without contexts starts in the project the user left, else in
  /// the project of its most recent session, else in its default location.
  void _start(String profile) {
    // An explicit change in flight decides the context instead.
    if (_starting ||
        _busy ||
        // A link is being placed: it chooses the project.
        _placing != null ||
        _waitingView != null ||
        _startFailed ||
        catalog.directory != null ||
        !catalog.loaded ||
        catalog.loading ||
        catalog.stale ||
        catalog.failure != null) {
      return;
    }
    String? hinted;
    final hint = _workspace?.lastProject(profile);
    if (hint != null) {
      try {
        hinted = ProjectRef.fromStorageKey(hint).canonicalDirectory;
      } on Object {
        hinted = null;
      }
    }
    // The rows come newest first; the saved filter does not choose, nor does
    // an archived session.
    final recent = [
      for (final row in catalog.loadedSessions)
        if (row.info.project?.canonicalDirectory case final directory?
            when directory != '/' && row.archivedAt == null)
          directory,
    ].firstOrNull;
    final choice = hinted != null && isAbsoluteServerPath(hinted)
        ? hinted
        : recent;
    if (choice != null) {
      // The latest conversation can be in a worktree of the project.
      return _startIn(
        profile,
        choice == hinted
            ? Future.value(choice)
            : worktrees
                  .originOf(choice, catalog.directorySourceForBuild)
                  .then((at) => at?.origin ?? choice, onError: (_) => choice),
      );
    }
    final source = catalog.directorySource;
    if (source == null) return;
    _startIn(
      profile,
      source.location().result.then((location) => location.canonicalDirectory),
    );
  }

  void _startIn(String profile, Future<String> directory) {
    final token = _startToken;
    _starting = true;
    unawaited(() async {
      ProjectStoreResult result;
      try {
        final chosen = await directory;
        // A left server, or a context the user opened or is opening
        // meanwhile, wins.
        if (_disposed || token != _startToken) return;
        if (_busy ||
            _placing != null ||
            _store.workspace(profile).active != null) {
          _starting = false;
          return;
        }
        result = await _store.open(profile, chosen);
      } on Object {
        result = ProjectStoreResult.unavailable;
      }
      if (_disposed || token != _startToken) return;
      _starting = false;
      if (result != ProjectStoreResult.saved &&
          result != ProjectStoreResult.unchanged) {
        _startFailed = true;
      }
      _report(result);
      _sync();
    }());
  }

  /// An empty project opens its draft once its read proves it holds no
  /// session but archived ones; the draft never replaces a session or a draft
  /// in place, and nothing is created on the server until the first send.
  void _draftEmpty(String directory) {
    final drafts = _drafts;
    if (drafts == null ||
        _drafted.contains(directory) ||
        _views.containsKey(directory) ||
        catalog.directory != directory ||
        !catalog.contextComplete(directory) ||
        (catalog.contextRows(directory)?.any(isListedSummary) ?? true) ||
        drafts.isDraftActive) {
      return;
    }
    _drafted.add(directory);
    unawaited(drafts.openDraft(directory: directory));
  }

  void _notify() {
    if (_disposed) return;
    _updateBrowsing();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    catalog.removeListener(_sync);
    _store.removeListener(_storeChanged);
    final pending = _queryWrite?.isActive ?? false;
    _queryWrite?.cancel();
    final query = _query;
    if (pending && query != null && _store.loaded && !_store.unreadable) {
      // The last query typed is saved before the store closes.
      _write(SessionListPreferences(query: query)).ignore();
    }
    // Every write still in flight lands before the store closes, a refusal
    // answered at once included.
    unawaited(
      Future.wait(
        _writes.map((write) => write.then<void>((_) {}, onError: (_) {})),
      ).whenComplete(_store.dispose),
    );
    worktrees.dispose();
    browsing.dispose();
    super.dispose();
  }
}
