import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/widgets.dart';

import '../../platform/sessions/project_workspace_store.dart';
import '../../platform/sessions/session_tab_icon_store.dart';
import '../../platform/sessions/session_tabs_store.dart';
import '../../shared/sessions/session_catalog_source.dart';
import '../../shared/sessions/session_visibility.dart';
import 'session_live_controller.dart';
import 'session_tab_projection.dart';
import 'session_tab_reconciler.dart';
import 'sessions_controller.dart';

/// What opening a session did to its tab.
///
/// [subagent] opens nothing: a session the endpoint attributes to a parent
/// is visited from its parent, never tabbed.
enum SessionTabOpen { opened, focused, full, unsaved, subagent, archived }

typedef ClosedSessionTab = ({SessionTab tab, int index});
typedef SessionTabBulkCloseResult = ({
  List<ClosedSessionTab> closed,
  Map<SessionRef, SessionRef?> selectedAfter,
});

/// The open session tabs of the workspace.
///
/// Every tab is keyed by its full [SessionRef], so two servers with the same
/// session id never share a tab. The tabs of the selected server follow its
/// recent sessions (see [reconcileSessionTabs]); the pins of [workspace]
/// keep theirs. The live view of a tab stays open while the user visits
/// others, up to [maxWarm] of them; a restored tab opens its view only when
/// shown.
class SessionTabsController extends ChangeNotifier {
  SessionTabsController({
    required SessionTabsStore store,
    SessionsController? catalog,
    ProjectWorkspaceStore? workspace,
    SessionTabIconStore? icons,
    DateTime Function()? now,
  }) : _store = store,
       _catalog = catalog,
       _workspace = workspace,
       _icons = icons,
       _now = now ?? DateTime.now {
    _store
      ..addListener(_notify)
      ..addListener(_tabsChanged);
    _catalog?.addListener(_validate);
    _catalog?.addListener(_scheduleReconcile);
    // A removed server clears the list before it is noticed there.
    _catalog?.hosts.addListener(_validate);
    _workspace?.addListener(_scheduleReconcile);
    _workspace?.addListener(_notify);
    _icons?.addListener(_notify);
    _icons?.addListener(_followIcons);
  }

  /// The live views kept open beside the shown one.
  static const maxWarm = 8;

  final SessionTabsStore _store;
  final SessionsController? _catalog;
  final ProjectWorkspaceStore? _workspace;
  final SessionTabIconStore? _icons;
  final DateTime Function() _now;

  /// The live views, least recently shown first.
  final _warm = <SessionRef, SessionLiveController>{};
  final _checked = <SessionRef>{};
  final _reads = <SessionRef, SessionReadTask>{};
  // Direct reads can prove a restored tab is a child outside the loaded list.
  final _childParents = <SessionRef, SessionRef>{};
  final _bindings = <String, EndpointProfile>{};
  final _removed = <String>[];

  /// The sessions their server said no longer exist.
  final _deleted = <SessionRef>{};

  /// The tabs a close or an undo is changing, left alone meanwhile.
  final _frozen = <SessionRef>{};

  /// The projects just opened, by server, that get one tab if they hold none.
  final _fallbacks = <(String, String)>{};

  /// The projects to list anew, by server: the one shown as the app starts,
  /// one opened again, or one shown after a while away (#609).
  final _reopened = <(String, String)>{};

  /// The servers whose shown project was already listed anew in this run.
  final _started = <String>{};
  Timer? _expiry;
  bool _reconcileScheduled = false;
  SessionTabsState? _lastTabState;
  bool _tabsWereLoaded = false;
  bool _disposed = false;
  bool _launched = false;

  Future<void> initialize() async {
    await Future.wait([_store.initialize(), ?_icons?.initialize()]);
    _validate();
  }

  bool isPinned(SessionTab tab) => _pinOf(tab) != null;
  String? iconFor(SessionRef ref) => _icons?.presetFor(ref);
  Future<bool> setIcon(SessionTab tab, String? preset) async =>
      await _icons?.set(tab, preset) ?? false;

  /// Forgets the glyph of [ref], whose deletion the server accepted.
  Future<bool> forgetIcon(SessionRef ref) async =>
      await _icons?.removeWhere((iconRef, _) => iconRef == ref) ?? true;

  SessionTabProjection projection(HostId host) =>
      SessionTabProjection(tabs: tabs, host: host, isPinned: isPinned);

  bool get loaded => _store.loaded;

  /// The saved tabs could not be read; they are kept as they were and no
  /// tab is saved.
  bool get unreadable => _store.unreadable;
  bool get hasPersistenceError => _store.hasPersistenceError;

  List<SessionTab> get tabs => [
    for (final tab in _store.state.tabs)
      if (parentOf(tab.ref) == null) tab,
  ];

  SessionRef? parentOf(SessionRef ref) {
    final row = _catalog?.findSession(ref);
    if (row != null) return row.info.lineage.parent;
    final live = _warm[ref];
    if (live != null) return live.summary.info.lineage.parent;
    return _childParents[ref];
  }

  SessionRef? selectedFor(HostId host) {
    final selected = _store.state.selected[host];
    return selected == null || parentOf(selected) != null ? null : selected;
  }

  /// The tabs of [project] on [host], in visual order.
  List<SessionTab> visible(HostId host, ProjectRef? project) => [
    for (final tab in tabs)
      if (tab.ref.host == host && tab.project == project) tab,
  ];

  /// The tabs of [host], the selected one first and then the most recently
  /// opened; ties keep the visual order.
  List<SessionTab> recent(HostId host) {
    final candidates = [
      for (final tab in tabs)
        if (tab.ref.host == host) tab,
    ];
    final selected = selectedFor(host);
    final current = candidates.where((tab) => tab.ref == selected).firstOrNull;
    final rest = [
      for (final tab in candidates)
        if (tab.ref != selected) tab,
    ];
    final order = {for (final (i, tab) in candidates.indexed) tab.ref: i};
    rest.sort((a, b) {
      final recency = b.lastOpenedAtMs.compareTo(a.lastOpenedAtMs);
      return recency != 0 ? recency : order[a.ref]!.compareTo(order[b.ref]!);
    });
    return [?current, ...rest];
  }

  /// The tab to show when the app opens on the workspace home: the selected
  /// tab of the server whose tab was opened last. Only the first call of a
  /// launch gets it, so returning to the home later stays there.
  SessionRef? takeLaunchTab() {
    final tab = launchTab;
    _launched = true;
    return tab;
  }

  /// The tab [takeLaunchTab] would return, without spending it.
  SessionRef? get launchTab {
    if (_launched) return null;
    final latest = _store.state.tabs.fold<SessionTab?>(
      null,
      (latest, tab) =>
          latest == null || tab.lastOpenedAtMs > latest.lastOpenedAtMs
          ? tab
          : latest,
    );
    if (latest == null) return null;
    if (_store.state.selected[latest.ref.host] == null) return null;
    return selectedFor(latest.ref.host) ??
        recent(latest.ref.host).firstOrNull?.ref;
  }

  /// An absent restored row must finish its direct read before launch.
  bool get launchPending {
    final ref = launchTab;
    if (ref == null) return false;
    if (_reads.containsKey(ref)) return true;
    final catalog = _catalog;
    return catalog != null &&
        catalog.loaded &&
        catalog.failure == null &&
        catalog.selectedProfile?.id == ref.host.value &&
        catalog.findSession(ref) == null &&
        !_checked.contains(ref);
  }

  /// Whether the tab of [ref] left because its server said the session no
  /// longer exists; a tab closed or expired here did not.
  bool deleted(SessionRef ref) => _deleted.contains(ref);

  /// The titles of the tabs dropped because their session no longer exists,
  /// once each, for one notice.
  List<String> takeRemoved() {
    final removed = List<String>.of(_removed);
    _removed.clear();
    return removed;
  }

  /// Adds the tab of [summary], or focuses it when it is open already, and
  /// makes it the selected tab of its server. A child session gets no tab:
  /// it is opened from its parent and read through the route, so nothing is
  /// written and no selection changes.
  Future<SessionTabOpen> open(SessionSummary summary) async {
    if (_disposed) return SessionTabOpen.unsaved;
    final ref = summary.info.ref;
    if (!isPrimarySummary(summary)) {
      if (_store.state.tabs.any((tab) => tab.ref == ref)) {
        _childParents[ref] = summary.info.lineage.parent!;
        await _remove({ref}, keepWarm: true);
      }
      return SessionTabOpen.subagent;
    }
    // An archived session is visited without a tab, as a child is (#609).
    if (summary.archivedAt != null) {
      if (_store.state.tabs.any((tab) => tab.ref == ref)) {
        await _remove({ref}, keepWarm: true);
      }
      return SessionTabOpen.archived;
    }
    _childParents.remove(ref);
    var result = SessionTabOpen.unsaved;
    final saved = await _store.update((state) {
      state = _withoutChildren(state);
      final index = state.tabs.indexWhere((tab) => tab.ref == ref);
      if (index < 0 && state.tabs.length >= SessionTabsStore.maxTabs) {
        result = SessionTabOpen.full;
        return null;
      }
      final project = summary.info.project;
      final tab = SessionTab(
        ref: ref,
        // A project of another server never groups this tab.
        project: project?.host == ref.host ? project : null,
        title: SessionTabsStore.boundTitle(summary.info.title),
        lastOpenedAtMs: _nextOpened(state),
        updatedAtMs: _latest(
          index < 0 ? null : state.tabs[index].updatedAtMs,
          summary.updatedAt?.millisecondsSinceEpoch,
        ),
      );
      final next = [...state.tabs];
      if (index < 0) {
        next.add(tab);
      } else {
        next[index] = tab;
      }
      result = index < 0 ? SessionTabOpen.opened : SessionTabOpen.focused;
      // Opening a closed session ends its close.
      return state
          .unsuppressing(ref)
          .copyWith(tabs: next, selected: {...state.selected, ref.host: ref});
    });
    if (!saved && result != SessionTabOpen.full) return SessionTabOpen.unsaved;
    if (result == SessionTabOpen.opened) {
      _checked.remove(ref);
      _deleted.remove(ref);
    }
    return result;
  }

  static int? _latest(int? a, int? b) =>
      a == null || (b != null && b > a) ? b : a;

  /// A strictly later time than every tab, so the most recent order never
  /// ties on a coarse or rewound clock.
  int _nextOpened(SessionTabsState state) {
    final latest = state.tabs.fold<int>(
      0,
      (latest, tab) =>
          tab.lastOpenedAtMs > latest ? tab.lastOpenedAtMs : latest,
    );
    final now = _now().millisecondsSinceEpoch;
    return now > latest ? now : latest + 1;
  }

  /// Closes the tab of [ref] and its live view; the session stays on the
  /// server and its tab stays closed until it is opened again or updated.
  /// A pinned tab is unpinned first, and [unpinned] says so. [removed] is
  /// false when this call removed nothing: the tab was gone already, another
  /// close or undo of it was running, or a change was not saved, in which
  /// case its pin is put back. When the tab was the selected tab of its
  /// server, the next tab of its project is selected, else the previous
  /// one, and returned as [next].
  Future<({bool removed, SessionRef? next, bool unpinned})> close(
    SessionRef ref,
  ) async {
    const none = (removed: false, next: null, unpinned: false);
    final tab = tabs.where((tab) => tab.ref == ref).firstOrNull;
    if (_disposed || tab == null || !_frozen.add(ref)) return none;
    try {
      final workspace = _workspace;
      if (tab.project != null &&
          workspace != null &&
          (!workspace.loaded || workspace.unreadable)) {
        return none;
      }
      final pin = _pinOf(tab);
      var unpinned = false;
      if (pin != null) {
        final result = await _setPin(pin, ref, pinned: false);
        if (result == null) return none;
        unpinned = result;
      }
      final closedAt = _now().millisecondsSinceEpoch;
      final row = _catalog?.findSession(ref);
      final (:removed, :selectedAfter, indices: _, failed: _) = await _remove(
        {ref},
        pinned: (tab) => (tab.ref == ref && unpinned) || isPinned(tab),
        suppress: (tab) => SessionTabSuppression(
          ref: tab.ref,
          project: tab.project,
          closedAtMs: closedAt,
          updatedAtMs: _latest(
            tab.updatedAtMs,
            row?.updatedAt?.millisecondsSinceEpoch,
          ),
        ),
      );
      if (removed.isEmpty) {
        // The pin goes back once; a failure there is reported by the store.
        if (unpinned) await _setPin(pin!, ref, pinned: true);
        return none;
      }
      return (removed: true, next: selectedAfter[ref], unpinned: unpinned);
    } finally {
      _frozen.remove(ref);
      _scheduleReconcile();
    }
  }

  /// Closes unpinned primary tabs in one store update and records their
  /// original order for one aggregate Undo. Pinned tabs never join a batch.
  Future<SessionTabBulkCloseResult?> closeMany(
    Set<SessionRef> refs, {
    SessionRef? preferredNext,
  }) async {
    if (_disposed) return null;
    final before = tabs;
    final candidates = [
      for (final tab in before)
        if (refs.contains(tab.ref) &&
            parentOf(tab.ref) == null &&
            !isPinned(tab) &&
            !_frozen.contains(tab.ref))
          tab,
    ];
    if (candidates.any(
      (tab) =>
          tab.project != null &&
          _workspace != null &&
          (!_workspace.loaded || _workspace.unreadable),
    )) {
      return null;
    }
    if (candidates.isEmpty) {
      return (
        closed: const <ClosedSessionTab>[],
        selectedAfter: const <SessionRef, SessionRef?>{},
      );
    }
    final candidateRefs = {for (final tab in candidates) tab.ref};
    _frozen.addAll(candidateRefs);
    try {
      final closedAt = _now().millisecondsSinceEpoch;
      final (:removed, :selectedAfter, :indices, :failed) = await _remove(
        candidateRefs,
        where: (tab) =>
            candidateRefs.contains(tab.ref) &&
            parentOf(tab.ref) == null &&
            !isPinned(tab),
        preferredNext: preferredNext,
        suppress: (tab) => SessionTabSuppression(
          ref: tab.ref,
          project: tab.project,
          closedAtMs: closedAt,
          updatedAtMs: _latest(
            tab.updatedAtMs,
            _catalog?.findSession(tab.ref)?.updatedAt?.millisecondsSinceEpoch,
          ),
        ),
      );
      if (failed) return null;
      if (removed.isEmpty) {
        return (
          closed: const <ClosedSessionTab>[],
          selectedAfter: const <SessionRef, SessionRef?>{},
        );
      }
      return (
        closed: [
          for (final tab in removed) (tab: tab, index: indices[tab.ref] ?? 0),
        ],
        selectedAfter: selectedAfter,
      );
    } finally {
      _frozen.removeAll(candidateRefs);
      _scheduleReconcile();
    }
  }

  /// Restores one bulk-close batch without selecting or navigating. The write
  /// is all-or-nothing when the 32-tab capacity would be exceeded.
  Future<bool> reopenMany(List<ClosedSessionTab> entries) async {
    if (_disposed) return false;
    if (entries.isEmpty) return true;
    final unique = <SessionRef, ClosedSessionTab>{
      for (final entry in entries) entry.tab.ref: entry,
    };
    final refs = unique.keys.toSet();
    if (refs.any(_frozen.contains)) return false;
    _frozen.addAll(refs);
    try {
      final restored = <SessionRef>[];
      final saved = await _store.update((state) {
        state = _withoutChildren(state);
        if (unique.values.any((entry) => parentOf(entry.tab.ref) != null)) {
          return null;
        }
        final pending = [
          for (final entry in unique.values)
            if (!state.tabs.any((tab) => tab.ref == entry.tab.ref)) entry,
        ];
        if (state.tabs.length + pending.length > SessionTabsStore.maxTabs) {
          return null;
        }
        final next = [...state.tabs];
        pending.sort((a, b) => a.index.compareTo(b.index));
        for (final entry in pending) {
          next.insert(entry.index.clamp(0, next.length), entry.tab);
          state = state.unsuppressing(entry.tab.ref);
          restored.add(entry.tab.ref);
        }
        return state.copyWith(tabs: next);
      });
      if (!saved) return false;
      for (final ref in restored) {
        _checked.remove(ref);
        _deleted.remove(ref);
      }
      _validate();
      return true;
    } finally {
      _frozen.removeAll(refs);
      _scheduleReconcile();
    }
  }

  /// The server and directory of [tab] when it is pinned there.
  ({String profile, String directory})? _pinOf(SessionTab tab) {
    final project = tab.project;
    final workspace = _workspace;
    if (project == null || workspace == null) return null;
    final profile = tab.ref.host.value;
    final directory = project.canonicalDirectory;
    return workspace.workspace(profile).isPinned(directory, tab.ref.storageKey)
        ? (profile: profile, directory: directory)
        : null;
  }

  /// Pins or unpins [ref] at [pin]: true when this call changed it, false
  /// when it was so already, null when it could not be saved.
  Future<bool?> _setPin(
    ({String profile, String directory}) pin,
    SessionRef ref, {
    required bool pinned,
  }) async {
    final result = await _workspace?.setPinned(
      pin.profile,
      pin.directory,
      ref.storageKey,
      pinned: pinned,
    );
    return switch (result) {
      ProjectStoreResult.saved => true,
      ProjectStoreResult.unchanged => false,
      _ => null,
    };
  }

  /// Closes every tab of the project context at [directory] of server
  /// [host], and their live views; the sessions stay on the server. The
  /// tabs are chosen at the store's turn, so a tab opened meanwhile closes
  /// too.
  Future<bool> closeContext(String host, String directory) async {
    if (_disposed) return false;
    var matched = false;
    bool inContext(SessionRef ref, ProjectRef? project) =>
        ref.host.value == host && project?.canonicalDirectory == directory;
    _fallbacks.remove((host, directory));
    _reopened.remove((host, directory));
    final (:removed, selectedAfter: _, indices: _, failed: _) = await _remove(
      const {},
      where: (tab) {
        final closes = inContext(tab.ref, tab.project);
        matched |= closes;
        return closes;
      },
      // A project opened again starts afresh.
      forget: (entry) => inContext(entry.ref, entry.project),
    );
    // Unreadable tabs are neither known nor closed.
    if (_store.unreadable) return false;
    // Glyph cleanup is best effort: the project is closed either way, and an
    // unreadable glyph record stays untouched. A glyph saved before its tab
    // learned its project still leaves with the tab.
    final closed = {for (final tab in removed) tab.ref};
    await _icons?.removeWhere(
      (ref, project) => closed.contains(ref) || inContext(ref, project),
    );
    // Nothing of the project was open, or every tab of it closed.
    return !matched || removed.isNotEmpty;
  }

  /// Puts the closed [tab] back at [index] of the strip; [select] makes it
  /// the selected tab of its server again, and [pin] pins it again first.
  /// False when it is open again already, the tabs are full, another close
  /// or undo of it is running or nothing was saved; a pin put back for it
  /// is then taken back.
  Future<bool> reopen(
    SessionTab tab, {
    required int index,
    required bool select,
    bool pin = false,
  }) async {
    final project = tab.project;
    if (_disposed || parentOf(tab.ref) != null || !_frozen.add(tab.ref)) {
      return false;
    }
    try {
      final at = pin && project != null
          ? (profile: tab.ref.host.value, directory: project.canonicalDirectory)
          : null;
      var pinned = false;
      if (at != null) {
        final result = await _setPin(at, tab.ref, pinned: true);
        if (result == null) return false;
        pinned = result;
      }
      final saved = await _store.update((state) {
        state = _withoutChildren(state);
        if (state.tabs.any((other) => other.ref == tab.ref)) return null;
        if (state.tabs.length >= SessionTabsStore.maxTabs) return null;
        final next = [...state.tabs];
        next.insert(index.clamp(0, next.length), tab);
        return state
            .unsuppressing(tab.ref)
            .copyWith(
              tabs: next,
              selected: select
                  ? {...state.selected, tab.ref.host: tab.ref}
                  : state.selected,
            );
      });
      if (!saved) {
        if (pinned) await _setPin(at!, tab.ref, pinned: false);
        return false;
      }
      // A tab back in the strip is checked against its server again, now:
      // an answer that came while it was closed dropped nothing.
      _checked.remove(tab.ref);
      _deleted.remove(tab.ref);
      _validate();
      return true;
    } finally {
      _frozen.remove(tab.ref);
      _scheduleReconcile();
    }
  }

  /// Chooses in the same grouped order the strip displays, without changing
  /// the durable order used by Undo.
  SessionRef? _neighbour(
    SessionTabsState state,
    SessionRef ref,
    bool Function(SessionTab)? pinned,
  ) {
    final projection = SessionTabProjection(
      tabs: state.tabs.where((tab) => parentOf(tab.ref) == null),
      host: ref.host,
      isPinned: pinned ?? isPinned,
    );
    return parentOf(ref) == null
        ? projection.neighbour(ref)
        : projection.ordered.firstOrNull?.ref;
  }

  // Retry failed child cleanup in the same transaction as an explicit open,
  // so invisible legacy tabs cannot consume capacity or become selected.
  // A pin left by failed cleanup stays inert: child rows and tabs exclude it.
  SessionTabsState _withoutChildren(SessionTabsState state) {
    final kept = [
      for (final tab in state.tabs)
        if (parentOf(tab.ref) == null) tab,
    ];
    if (kept.length == state.tabs.length) return state;
    final selected = {...state.selected};
    for (final entry in state.selected.entries) {
      if (parentOf(entry.value) == null) continue;
      final next = kept.where((tab) => tab.ref.host == entry.key).firstOrNull;
      if (next == null) {
        selected.remove(entry.key);
      } else {
        selected[entry.key] = next.ref;
      }
    }
    return state.copyWith(tabs: kept, selected: selected);
  }

  /// Removes the tabs of [refs], or the tabs [where] picks, at the store's
  /// turn, recording each as closed when [suppress] is given; the closed
  /// records [forget] picks are dropped in the same write. A removed
  /// selected tab hands its selection to its neighbour. The removed tabs,
  /// empty when nothing was saved, and the tab each removed selected tab
  /// handed its selection to. [keepWarm] leaves the live views of the
  /// removed tabs open, for a removal that must not end an open route.
  Future<
    ({
      List<SessionTab> removed,
      Map<SessionRef, SessionRef?> selectedAfter,
      Map<SessionRef, int> indices,
      bool failed,
    })
  >
  _remove(
    Set<SessionRef> refs, {
    bool Function()? isCurrent,
    bool Function(SessionTab tab)? where,
    SessionTabSuppression Function(SessionTab tab)? suppress,
    bool Function(SessionTabSuppression entry)? forget,
    bool Function(SessionTab)? pinned,
    SessionRef? preferredNext,
    bool keepWarm = false,
  }) async {
    var removed = <SessionTab>[];
    var attempted = false;
    final selectedAfter = <SessionRef, SessionRef?>{};
    final indices = <SessionRef, int>{};
    final saved = await _store.update((state) {
      if (isCurrent?.call() == false) return null;
      indices.clear();
      var primaryIndex = 0;
      for (final tab in state.tabs) {
        if (parentOf(tab.ref) == null) {
          indices[tab.ref] = primaryIndex;
          primaryIndex += 1;
        }
      }
      removed = [
        for (final tab in state.tabs)
          if (where?.call(tab) ?? refs.contains(tab.ref)) tab,
      ];
      final kept = [
        for (final entry in state.suppressed)
          if (forget?.call(entry) != true) entry,
      ];
      if (removed.isEmpty && kept.length == state.suppressed.length) {
        return null;
      }
      attempted = true;
      selectedAfter.clear();
      var current = state.copyWith(suppressed: kept);
      for (final tab in removed) {
        final ref = tab.ref;
        final selected = {...current.selected};
        if (selected[ref.host] == ref) {
          final next = _neighbour(current, ref, pinned);
          selectedAfter[ref] = next;
          if (next == null) {
            selected.remove(ref.host);
          } else {
            selected[ref.host] = next;
          }
        }
        current = current.copyWith(
          tabs: [
            for (final other in current.tabs)
              if (other.ref != ref) other,
          ],
          selected: selected,
        );
        if (suppress != null) current = current.suppressing(suppress(tab));
      }
      if (preferredNext != null) {
        final selected = {...current.selected};
        for (final ref in selectedAfter.keys.toList()) {
          final next =
              preferredNext.host == ref.host &&
                  current.tabs.any((tab) => tab.ref == preferredNext)
              ? preferredNext
              : current.selected[ref.host];
          selectedAfter[ref] = next;
          if (next == null) {
            selected.remove(ref.host);
          } else {
            selected[ref.host] = next;
          }
        }
        current = current.copyWith(selected: selected);
      }
      return current;
    });
    if (!saved) {
      return (
        removed: const <SessionTab>[],
        selectedAfter: const <SessionRef, SessionRef?>{},
        indices: const <SessionRef, int>{},
        failed: attempted,
      );
    }
    if (!keepWarm) {
      for (final tab in removed) {
        _release(_warm.remove(tab.ref));
      }
    }
    return (
      removed: removed,
      selectedAfter: selectedAfter,
      indices: indices,
      failed: false,
    );
  }

  /// The live view of [ref], kept open while other tabs are shown. [create]
  /// makes it the first time. Opening a tab of another server closes the
  /// views of the previous one; beyond [maxWarm], the least recently shown
  /// view is closed and its tab reopens it when shown again.
  SessionLiveController live(
    SessionRef ref,
    SessionLiveController Function() create,
  ) {
    var existing = _warm.remove(ref);
    final hosts = _catalog?.hosts;
    final saved = hosts?.profiles
        .where((profile) => profile.id == ref.host.value)
        .firstOrNull;
    if (existing != null &&
        (existing.disposed ||
            hosts?.pendingBindingChange == ref.host.value ||
            (hosts?.loaded == true &&
                hosts?.loading == false &&
                (saved == null || !saved.sameBinding(existing.profile))))) {
      _release(existing);
      existing = null;
    }
    final live = existing ?? create();
    for (final other in _warm.keys.toList()) {
      if (other.host != ref.host) _release(_warm.remove(other));
    }
    while (_warm.length >= maxWarm) {
      _release(_warm.remove(_warm.keys.first));
    }
    _warm[ref] = live;
    if (existing == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _notify());
    }
    return live;
  }

  /// Whether the live view of [ref] is open.
  bool isWarm(SessionRef ref) => _warm.containsKey(ref);

  /// Observing these views never opens a lease or changes their warm order.
  List<SessionLiveController> get warmViews => List.unmodifiable(_warm.values);

  /// A prompt was recorded for [ref] from elsewhere, as by a forward
  /// (#542): its warm conversation reads its outbox again, so the prompt
  /// shows there with what can be done about it.
  void outboxChanged(SessionRef ref) {
    final live = _warm[ref];
    if (live != null && !live.disposed) unawaited(live.composer.reload());
  }

  /// Disposes a view after the frame, once the page that showed it is gone.
  void _release(SessionLiveController? live) {
    if (live == null) return;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        live.dispose();
        _notify();
      })
      // An idle app draws no frame on its own; the lease closes now.
      ..ensureVisualUpdate();
  }

  /// Checks the tabs of the server the list shows. A tab whose session is not
  /// in the loaded rows is read once; only a server that answers that the
  /// session does not exist drops it. Rows the list did not load or could not
  /// read prove nothing.
  void _validate() {
    final catalog = _catalog;
    if (_disposed || catalog == null || !_store.loaded || _store.unreadable) {
      return;
    }
    final hosts = catalog.hosts;
    final retired = <String>{?hosts.pendingBindingChange};
    if (hosts.complete) {
      final current = {
        for (final profile in hosts.profiles) profile.id: profile,
      };
      for (final entry in _bindings.entries) {
        if (current[entry.key]?.sameBinding(entry.value) != true) {
          retired.add(entry.key);
        }
      }
      _bindings
        ..clear()
        ..addAll(current);
      // A removed server's tabs can never be shown or closed again.
      final saved = {for (final p in hosts.profiles) HostId(p.id)};
      final orphans = {
        for (final tab in tabs)
          if (!saved.contains(tab.ref.host)) tab.ref,
      };
      bool orphaned(SessionTabSuppression entry) =>
          !saved.contains(entry.ref.host);
      bool orphanIcon(SessionRef ref, ProjectRef? _) =>
          hosts.complete && !hosts.profiles.any((p) => p.id == ref.host.value);
      if (_icons?.anyWhere(orphanIcon) ?? false) {
        unawaited(_icons?.removeWhere(orphanIcon));
      }
      if (orphans.isNotEmpty || _store.state.suppressed.any(orphaned)) {
        unawaited(_remove(orphans, forget: orphaned));
      }
      _fallbacks.removeWhere((entry) => !saved.contains(HostId(entry.$1)));
      _reopened.removeWhere((entry) => !saved.contains(HostId(entry.$1)));
    }
    for (final ref in _reads.keys.toList()) {
      if (retired.contains(ref.host.value)) _reads.remove(ref)?.cancel();
    }
    _checked.removeWhere((ref) => retired.contains(ref.host.value));
    _childParents.removeWhere((ref, _) => retired.contains(ref.host.value));
    _deleted.removeWhere((ref) => retired.contains(ref.host.value));
    for (final ref in _warm.keys.toList()) {
      if (retired.contains(ref.host.value)) _release(_warm.remove(ref));
    }
    if (hosts.loading || hosts.storageError) return;
    final profile = catalog.selectedProfile;
    if (profile == null ||
        hosts.pendingBindingChange == profile.id ||
        !catalog.loaded ||
        catalog.failure != null) {
      return;
    }
    // A tab an older build saved for a child leaves here, whatever else
    // the rows prove.
    unawaited(_evictChildTabs(profile));
    final host = HostId(profile.id);
    final rows = {for (final row in catalog.sessions) row.info.ref: row};
    // A row of another open project counts once it was read in this run.
    SessionSummary? rowOf(SessionRef ref) {
      if (rows[ref] case final shown?) return shown;
      final row = catalog.findSession(ref);
      final directory = row?.info.project?.canonicalDirectory;
      return row != null &&
              isPrimarySummary(row) &&
              directory != null &&
              catalog.contextRead(directory)
          ? row
          : null;
    }

    // A listed tab takes its row's newer title and project, without
    // counting as opened.
    final stale = {
      for (final tab in tabs)
        if (rowOf(tab.ref) case final row? when _snapshot(tab, row) != tab)
          tab.ref: _snapshot(tab, row),
    };
    if (stale.isNotEmpty) {
      unawaited(
        _store.update(
          (state) => !_currentBinding(profile)
              ? null
              : state.copyWith(
                  tabs: [for (final tab in state.tabs) stale[tab.ref] ?? tab],
                ),
        ),
      );
    }
    for (final tab in tabs) {
      if (tab.ref.host != host) continue;
      if (catalog.findSession(tab.ref) != null) {
        // Listed: when its row leaves, the server is asked again.
        _checked.remove(tab.ref);
        continue;
      }
      // A read still in flight answers for a tab closed and reopened since.
      if (_reads.containsKey(tab.ref)) continue;
      if (!_checked.add(tab.ref)) continue;
      final task = catalog.read(tab.ref);
      if (task == null) {
        _checked.remove(tab.ref);
        continue;
      }
      _reads[tab.ref] = task;
      // Only the read still registered for its tab may settle it.
      bool settle() {
        if (!identical(_reads[tab.ref], task)) return false;
        _reads.remove(tab.ref);
        if (!_currentBinding(profile)) {
          _checked.remove(tab.ref);
          return false;
        }
        return true;
      }

      task.result.then(
        (row) {
          if (!settle() || _disposed || row.info.ref != tab.ref) return;
          if (row.info.lineage.parent case final parent?) {
            _childParents[tab.ref] = parent;
            unawaited(_evictChildTabs(profile));
          } else {
            _childParents.remove(tab.ref);
            // A read that proves the session archived ends its tab (#609).
            if (row.archivedAt != null) {
              unawaited(_remove({tab.ref}, keepWarm: true));
            }
          }
          _notify();
        },
        onError: (Object error) {
          if (!settle() || _disposed) return;
          if (error case SessionCatalogException(
            failure: SessionCatalogFailure.notFound,
          )) {
            _drop(tab.ref, profile);
          } else {
            _notify();
          }
        },
      );
    }
  }

  /// [tab] with the title, project and update of its [row].
  static SessionTab _snapshot(SessionTab tab, SessionSummary row) {
    final project = row.info.project;
    return SessionTab(
      ref: tab.ref,
      project: project?.host == tab.ref.host ? project : null,
      title: SessionTabsStore.boundTitle(row.info.title),
      lastOpenedAtMs: tab.lastOpenedAtMs,
      updatedAtMs: _latest(
        tab.updatedAtMs,
        row.updatedAt?.millisecondsSinceEpoch,
      ),
    );
  }

  bool _currentBinding(EndpointProfile profile) {
    final hosts = _catalog?.hosts;
    return hosts != null &&
        !hosts.loading &&
        !hosts.storageError &&
        hosts.pendingBindingChange != profile.id &&
        hosts.isCurrentProfile(profile);
  }

  /// Drops the tabs of [profile] whose loaded row proves a child session. A
  /// tab an older build saved for a child leaves without the removal notice
  /// and without ending an open route: the child's live view stays warm,
  /// because the user may be inside it, and the least-recently-shown release
  /// still bounds the cache.
  Future<void> _evictChildTabs(EndpointProfile profile) async {
    if (!_currentBinding(profile)) return;
    final host = HostId(profile.id);
    final children = <SessionTab>[];
    for (final tab in _store.state.tabs) {
      if (tab.ref.host != host) continue;
      if (parentOf(tab.ref) != null) children.add(tab);
    }
    if (children.isEmpty) return;
    // A pin can never keep a child: it is lifted first, best-effort, so the
    // neighbour the selection hands to is chosen among the primary tabs.
    final unpinned = <SessionRef>{};
    for (final tab in children) {
      final pin = _pinOf(tab);
      if (pin == null) continue;
      final lifted = await _setPin(pin, tab.ref, pinned: false);
      if (lifted ?? false) unpinned.add(tab.ref);
    }
    await _remove(
      {for (final tab in children) tab.ref},
      isCurrent: () => _currentBinding(profile),
      pinned: (tab) => unpinned.contains(tab.ref) || isPinned(tab),
      keepWarm: true,
    );
  }

  Future<void> _drop(SessionRef ref, EndpointProfile profile) async {
    if (!_currentBinding(profile)) return;
    // Record the authoritative absence before the removal notifies listeners:
    // a queued reconciliation may still hold an older project snapshot.
    final newlyDeleted = _deleted.add(ref);
    final (:removed, selectedAfter: _, indices: _, failed: _) = await _remove(
      {ref},
      isCurrent: () => _currentBinding(profile),
      forget: (entry) => entry.ref == ref,
    );
    if (_disposed || !_currentBinding(profile)) return;
    // A route can keep its view after its local tab was closed. It still
    // loses the lease when the server subsequently confirms its absence.
    _release(_warm.remove(ref));
    unawaited(
      _icons?.removeWhere(
        (iconRef, _) => _currentBinding(profile) && iconRef == ref,
      ),
    );
    if (removed.isNotEmpty) {
      _removed.add(removed.single.title);
    }
    if (newlyDeleted || removed.isNotEmpty) _notify();
  }

  /// Gives the project at [directory] of server [profile], just opened, one
  /// tab once its sessions are read: its most recent visible session, when
  /// no tab of it stays.
  void requestFallback(String profile, String directory) {
    if (_disposed) return;
    _fallbacks.add((profile, directory));
    _scheduleReconcile();
  }

  /// Lists the project at [directory] of server [profile] anew once its
  /// sessions are read: its last opened tab and its sessions of the last
  /// hour, or its most recent visible session when no tab of it stays
  /// (#609).
  void requestReopen(String profile, String directory) {
    if (_disposed) return;
    _reopened.add((profile, directory));
    // Its one fallback tab does not wait for the pass to settle.
    _fallbacks.add((profile, directory));
    _scheduleReconcile();
  }

  /// A persistence-error notification changes no state and must not retry
  /// the same automatic write. A later catalog, pin or tab change can retry.
  void _tabsChanged() {
    final changed =
        !identical(_lastTabState, _store.state) ||
        _tabsWereLoaded != _store.loaded;
    _lastTabState = _store.state;
    _tabsWereLoaded = _store.loaded;
    if (changed) {
      _scheduleReconcile();
      _followIcons();
    }
  }

  /// A glyph follows its tab to the project the server attributes the
  /// session to, so that project's closure finds it.
  void _followIcons() {
    final icons = _icons;
    if (_disposed || icons == null || icons.unreadable) return;
    final projects = {for (final tab in tabs) tab.ref: ?tab.project};
    if (icons.differs(projects)) unawaited(icons.follow(projects));
  }

  /// Reconciles once after the current changes settle.
  void _scheduleReconcile() {
    if (_disposed || _reconcileScheduled) return;
    _reconcileScheduled = true;
    scheduleMicrotask(_reconcile);
  }

  /// Brings the tabs of the selected server in line with its loaded
  /// sessions, its pins and the time. It runs only while the tabs, the
  /// pins and the server's binding are known, and never opens a view or
  /// navigates.
  void _reconcile() {
    _reconcileScheduled = false;
    final catalog = _catalog;
    final workspace = _workspace;
    final profile = catalog?.selectedProfile;
    if (_disposed ||
        catalog == null ||
        workspace == null ||
        profile == null ||
        !_store.loaded ||
        _store.unreadable ||
        !workspace.loaded ||
        workspace.unreadable ||
        !_currentBinding(profile)) {
      return;
    }
    final host = HostId(profile.id);
    final contexts = workspace.workspace(profile.id);
    // The project shown as the app starts is reopened with it.
    final shown = contexts.active;
    if (shown != null && _started.add(profile.id)) {
      _reopened.add((profile.id, shown));
    }
    final candidates = <SessionRef, SessionTabCandidate>{};
    final known = <String>{};
    for (final directory in contexts.open) {
      final rows = catalog.contextRows(directory);
      // Rows of an earlier run open and choose no tab (#452).
      if (rows == null || !catalog.contextRead(directory)) continue;
      known.add(directory);
      for (final row in rows) {
        final ref = row.info.ref;
        if (ref.host != host) continue;
        candidates.putIfAbsent(
          ref,
          () => SessionTabCandidate(
            row: row,
            pinned: contexts.isPinned(directory, ref.storageKey),
            // A project not shown has no waiting read; its running state
            // still lets its tabs leave on time instead of all at once when
            // it is shown (#608). The shown project's unknown stays unknown.
            busy: catalog.busy(row) ?? catalog.runs(row),
          ),
        );
      }
    }
    final fallbacks = {
      for (final (server, directory) in _fallbacks)
        if (server == profile.id) directory,
    };
    final reopened = {
      for (final (server, directory) in _reopened)
        if (server == profile.id) directory,
    };
    final now = _now().millisecondsSinceEpoch;
    SessionTabReconciliation? result;
    unawaited(
      _store
          .update((state) {
            if (!_currentBinding(profile)) return null;
            result = reconcileSessionTabs(
              state: state,
              host: host,
              nowMs: now,
              candidates: {
                for (final entry in candidates.entries)
                  if (!_deleted.contains(entry.key)) entry.key: entry.value,
              },
              fallbacks: fallbacks,
              reopened: reopened,
              knownDirectories: known,
              frozen: {..._frozen},
              children: {
                for (final tab in state.tabs)
                  if (parentOf(tab.ref) != null) tab.ref,
              },
            );
            return result!.state;
          })
          .then((saved) {
            final settled = result;
            if (_disposed ||
                settled == null ||
                !_currentBinding(profile) ||
                catalog.selectedProfile?.id != profile.id ||
                (!saved && settled.state != null)) {
              return;
            }
            for (final directory in settled.consumed) {
              _fallbacks.remove((profile.id, directory));
            }
            for (final directory in settled.reopened) {
              _reopened.remove((profile.id, directory));
            }
            _expiry?.cancel();
            final next = settled.nextExpiryMs;
            _expiry = next == null
                ? null
                : Timer(
                    Duration(
                      milliseconds: next - _now().millisecondsSinceEpoch,
                    ),
                    _scheduleReconcile,
                  );
          }),
    );
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _expiry?.cancel();
    _store
      ..removeListener(_notify)
      ..removeListener(_tabsChanged);
    _catalog?.removeListener(_validate);
    _catalog?.removeListener(_scheduleReconcile);
    _catalog?.hosts.removeListener(_validate);
    _workspace?.removeListener(_scheduleReconcile);
    _workspace?.removeListener(_notify);
    _icons?.removeListener(_notify);
    _icons?.removeListener(_followIcons);
    for (final task in _reads.values) {
      task.cancel();
    }
    _reads.clear();
    for (final live in _warm.values) {
      live.dispose();
    }
    _warm.clear();
    super.dispose();
  }
}
