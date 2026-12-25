import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../platform/sessions/session_tabs_store.dart';

import '../../shared/sessions/session_visibility.dart';

/// What the tabs know of one loaded session of the selected server.
@immutable
final class SessionTabCandidate {
  const SessionTabCandidate({
    required this.row,
    this.pinned = false,
    this.busy,
  });

  final SessionSummary row;

  /// Pinned in its project context.
  final bool pinned;

  /// Running or waiting for the user; null while the endpoint's activity is
  /// not known, which is not idle.
  final bool? busy;

  int? get updatedAtMs => row.updatedAt?.millisecondsSinceEpoch;
}

/// The result of one reconciliation.
@immutable
final class SessionTabReconciliation {
  const SessionTabReconciliation({
    required this.state,
    required this.nextExpiryMs,
  });

  /// The new state, or null when nothing changed.
  final SessionTabsState? state;

  /// When a tab kept only by its recency leaves next, if any.
  final int? nextExpiryMs;
}

/// How long a tab stays open after its session's last update or its last
/// open by the user, whichever is later (#668).
const sessionTabWindow = Duration(hours: 24);

/// How recent a session's update must be for Recent to list it (#610), a
/// project's last showing for it to count as open there, and the last open of
/// the one more tab an app start keeps (#668).
const sessionTabReopenWindow = Duration(hours: 1);

/// Keeps what an app start brings back of the saved tabs (#668), for each
/// server on its own and all its projects together: its last tab (the
/// selected one, else the one opened last), at most one more, the one the
/// user opened last within [sessionTabReopenWindow], and every pinned tab.
/// Each keeps its place, and every other tab closes.
///
/// It reads only what is saved here, so it runs before the strip first shows.
/// A tab never opened, which earlier versions added by themselves, is kept
/// only when it is selected or pinned. Null when nothing changes.
SessionTabsState? trimSessionTabsAtStart({
  required SessionTabsState state,
  required int nowMs,
  required bool Function(SessionTab tab) isPinned,
}) {
  /// The tab opened last of [tabs]; a tie keeps the strip's order.
  SessionTab? latest(Iterable<SessionTab> tabs) {
    SessionTab? last;
    for (final tab in tabs) {
      if (tab.lastOpenedAtMs > (last?.lastOpenedAtMs ?? 0)) last = tab;
    }
    return last;
  }

  final reopenStart = nowMs - sessionTabReopenWindow.inMilliseconds;
  final kept = <SessionRef>{
    for (final tab in state.tabs)
      if (isPinned(tab)) tab.ref,
  };
  for (final host in {for (final tab in state.tabs) tab.ref.host}) {
    final own = [
      for (final tab in state.tabs)
        if (tab.ref.host == host) tab,
    ];
    final last = state.selected[host] ?? latest(own)?.ref;
    final more = latest([
      for (final tab in own)
        if (tab.ref != last &&
            !isPinned(tab) &&
            tab.lastOpenedAtMs > reopenStart)
          tab,
    ]);
    kept.addAll([?last, ?more?.ref]);
  }
  final tabs = [
    for (final tab in state.tabs)
      if (kept.contains(tab.ref)) tab,
  ];
  return tabs.length == state.tabs.length ? null : state.copyWith(tabs: tabs);
}

/// Reconciles the tabs of [host] with its loaded sessions, the [candidates].
///
/// A tab holds a root session the user opened or pinned; no session becomes a
/// tab by itself, so only a pinned one without a tab gets one here (#668).
/// A tab idle for [sessionTabWindow] leaves; the selected tab, a pinned one
/// and one whose session runs, waits for the user or has an unknown activity
/// stay whatever their age. Child sessions are never added, and a child tab
/// never stays either: it leaves even when selected, pinned, busy or recent,
/// and a dropped selection moves to the next kept tab of its server, in the
/// strip's stored order. An archived session is never tabbed either: its tab
/// leaves as a child's does (#609). A session absent from the rows keeps its
/// tab unless [children] carries direct-read proof of parentage. Tabs keep
/// their order and new ones follow, the most recent first, while
/// [SessionTabsStore.maxTabs] allows: a full strip never drops a tab to make
/// room. Tabs of other servers are left as they are. [frozen] protects
/// primary or unproven tabs; a proven child leaves even while frozen.
SessionTabReconciliation reconcileSessionTabs({
  required SessionTabsState state,
  required HostId host,
  required int nowMs,
  required Map<SessionRef, SessionTabCandidate> candidates,
  Set<SessionRef> frozen = const {},
  Set<SessionRef> children = const {},
  ProjectRef? Function(SessionSummary row)? projectOf,
}) {
  // A session is recent while strictly inside the window, so a tab leaves
  // exactly at its expiry.
  final windowStart = nowMs - sessionTabWindow.inMilliseconds;
  final selected = state.selected[host];
  int? nextExpiry;
  void expiresAt(int ms) {
    final at = ms + sessionTabWindow.inMilliseconds;
    if (nextExpiry == null || at < nextExpiry!) nextExpiry = at;
  }

  int? latest(int? a, int? b) => a == null || (b != null && b > a) ? b : a;

  var changed = false;
  var droppedSelected = false;
  final tabs = <SessionTab>[];
  for (final tab in state.tabs) {
    final candidate = candidates[tab.ref];
    if (tab.ref.host != host) {
      tabs.add(tab);
      continue;
    }
    // A child is visited from its parent, never tabbed: whatever else keeps
    // a tab - the selection, a pin, a busy run, its recency - does not apply.
    // An archived session is not tabbed either.
    if (children.contains(tab.ref) ||
        candidate != null &&
            (!isPrimarySummary(candidate.row) ||
                candidate.row.archivedAt != null)) {
      changed = true;
      if (tab.ref == selected) droppedSelected = true;
      continue;
    }
    if (frozen.contains(tab.ref) || candidate == null) {
      tabs.add(tab);
      continue;
    }
    final updated = latest(tab.updatedAtMs, candidate.updatedAtMs);
    final recent = latest(updated, tab.lastOpenedAtMs)!;
    final held =
        tab.ref == selected || candidate.pinned || candidate.busy != false;
    if (!held) {
      if (recent <= windowStart) {
        changed = true;
        continue;
      }
      expiresAt(recent);
    }
    if (updated != tab.updatedAtMs) {
      changed = true;
      tabs.add(tab.copyWith(updatedAtMs: updated));
    } else {
      tabs.add(tab);
    }
  }

  final open = {for (final tab in tabs) tab.ref};
  final added = <SessionTab>[];
  final pinned = [
    for (final candidate in candidates.values)
      if (candidate.pinned &&
          candidate.row.info.ref.host == host &&
          !open.contains(candidate.row.info.ref) &&
          !frozen.contains(candidate.row.info.ref) &&
          !children.contains(candidate.row.info.ref) &&
          isPrimarySummary(candidate.row) &&
          candidate.row.archivedAt == null)
        candidate,
  ]..sort(_mostRecentFirst);
  for (final candidate in pinned) {
    if (tabs.length + added.length >= SessionTabsStore.maxTabs) break;
    final info = candidate.row.info;
    final project = projectOf?.call(candidate.row) ?? info.project;
    added.add(
      SessionTab(
        ref: info.ref,
        project: project?.host == host ? project : null,
        title: SessionTabsStore.boundTitle(info.title),
        // Pinned, not opened.
        lastOpenedAtMs: 0,
        updatedAtMs: candidate.updatedAtMs,
      ),
    );
    changed = true;
  }

  // The dropped child that was the selection hands it to the next kept tab
  // of its server, in the strip's stored order, or clears the selection.
  final nextSelected = <HostId, SessionRef>{...state.selected};
  if (droppedSelected) {
    // The stored order first: a kept tab of the server, else a fresh one.
    SessionRef? next;
    for (final tab in [...tabs, ...added]) {
      if (tab.ref.host == host) {
        next = tab.ref;
        break;
      }
    }
    if (next == null) {
      nextSelected.remove(host);
    } else {
      nextSelected[host] = next;
    }
  }

  return SessionTabReconciliation(
    state: changed
        ? state.copyWith(
            tabs: [...tabs, ...added],
            selected: droppedSelected ? nextSelected : null,
          )
        : null,
    nextExpiryMs: nextExpiry,
  );
}

/// The most recently updated first; ties, and sessions without an update,
/// by their storage key.
int _mostRecentFirst(SessionTabCandidate a, SessionTabCandidate b) {
  final byUpdate = (b.updatedAtMs ?? -1).compareTo(a.updatedAtMs ?? -1);
  if (byUpdate != 0) return byUpdate;
  return a.row.info.ref.storageKey.compareTo(b.row.info.ref.storageKey);
}
