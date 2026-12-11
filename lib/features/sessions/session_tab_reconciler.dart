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
    required this.consumed,
    required this.nextExpiryMs,
    this.reopened = const {},
  });

  /// The new state, or null when nothing changed.
  final SessionTabsState? state;

  /// The fallback directories this pass settled: their rows were known.
  final Set<String> consumed;

  /// When a tab kept only by its recency leaves next, if any.
  final int? nextExpiryMs;

  /// The reopened directories this pass settled: their rows and activity
  /// were known.
  final Set<String> reopened;
}

/// How long a session stays among the recent tabs after its last update or
/// its last open.
const sessionTabWindow = Duration(hours: 3);

/// How recent a session's update or open must be for it to be listed when
/// its project is reopened (#609).
const sessionTabReopenWindow = Duration(hours: 1);

/// Reconciles the tabs of [host] with its loaded sessions, the [candidates].
///
/// A tab normally holds a recent root session: one updated or opened within
/// [sessionTabWindow]. The selected tab, a busy session and a pinned one stay
/// whatever their age. A closed session is suppressed: it comes back when
/// the user opens it, when it is pinned, or when the server reports an
/// update strictly newer than the one known at its close; the first update
/// seen for a closed session without one only sets it. Child sessions are
/// never added, and a child tab never stays either: it leaves
/// even when selected, pinned, busy or recent, and a dropped selection moves
/// to the next kept tab of its server, in the strip's stored order. A
/// session absent from the rows keeps its tab unless [children] carries
/// direct-read proof of parentage. Tabs keep their order and new ones follow,
/// the most recent first, while [SessionTabsStore.maxTabs] allows: a full
/// strip never drops a tab to make room. Each directory of [fallbacks] whose
/// rows are known and that holds no tab gets its most recent visible
/// session once, which counts as opened now so it stays its window. Tabs of
/// other servers are left as they are. [frozen] protects primary or unproven
/// tabs; a proven child leaves even while frozen. An archived session is
/// never tabbed either: its tab leaves as a child's does (#609).
///
/// Each directory of [reopened] (the project shown as the app starts, one
/// opened again, or one shown after more than [sessionTabReopenWindow] away)
/// is listed anew once, when its rows and the activity of the sessions it
/// would judge are known (an unknown activity is not idle, so the pass
/// waits, and meanwhile only the sessions it would hold back are not added): it
/// keeps its last opened tab, which counts as opened now, and the sessions
/// updated or opened within [sessionTabReopenWindow]; the selected tab, a
/// pinned one and a busy one stay as always. Every other tab of it is closed
/// as the user would close it, and its other recent sessions are held back
/// the same way, so each comes back only with a newer update (#609).
SessionTabReconciliation reconcileSessionTabs({
  required SessionTabsState state,
  required HostId host,
  required int nowMs,
  required Map<SessionRef, SessionTabCandidate> candidates,
  Set<String> fallbacks = const {},
  Set<String> reopened = const {},
  Set<String> knownDirectories = const {},
  Set<SessionRef> frozen = const {},
  Set<SessionRef> children = const {},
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
  final suppressed = {for (final entry in state.suppressed) entry.ref: entry};

  /// Closes [ref] as the user would: only a newer update brings it back.
  void suppress(SessionRef ref, ProjectRef? project, int? updatedAtMs) {
    suppressed.remove(ref);
    suppressed[ref] = SessionTabSuppression(
      ref: ref,
      project: project,
      closedAtMs: nowMs,
      updatedAtMs: updatedAtMs,
    );
    changed = true;
  }

  String? directoryOf(SessionTabCandidate candidate) {
    final project = candidate.row.info.project;
    return project?.host == host ? project?.canonicalDirectory : null;
  }

  bool listable(SessionTab tab) {
    final candidate = candidates[tab.ref];
    return tab.ref.host == host &&
        candidate != null &&
        !frozen.contains(tab.ref) &&
        !children.contains(tab.ref) &&
        isPrimarySummary(candidate.row) &&
        candidate.row.archivedAt == null;
  }

  // A reopened directory is listed anew only once what keeps a tab is
  // known: an unknown activity is not idle, so the pass waits for it.
  final reopenStart = nowMs - sessionTabReopenWindow.inMilliseconds;
  final tabbed = {for (final tab in state.tabs) tab.ref};
  // The sessions the pass would judge: the directory's tabs and its other
  // sessions of the window, which it would hold back.
  bool unknownActivity(String directory) => candidates.values.any(
    (candidate) =>
        candidate.busy == null &&
        !candidate.pinned &&
        directoryOf(candidate) == directory &&
        isPrimarySummary(candidate.row) &&
        candidate.row.archivedAt == null &&
        !frozen.contains(candidate.row.info.ref) &&
        !children.contains(candidate.row.info.ref) &&
        (tabbed.contains(candidate.row.info.ref) ||
            (candidate.updatedAtMs ?? 0) > windowStart),
  );
  final reopening = <String>{
    for (final directory in reopened)
      if (knownDirectories.contains(directory) && !unknownActivity(directory))
        directory,
  };
  // The last opened tab of each such directory: the selected one, else the
  // most recently opened, else the most recently updated.
  final lastTabs = <String, SessionRef>{};
  for (final directory in reopening) {
    SessionTab? last;
    for (final tab in state.tabs) {
      if (!listable(tab) || directoryOf(candidates[tab.ref]!) != directory) {
        continue;
      }
      if (tab.ref == selected) {
        last = tab;
        break;
      }
      int updatedOf(SessionTab t) =>
          latest(t.updatedAtMs, candidates[t.ref]!.updatedAtMs) ?? 0;
      if (last == null ||
          tab.lastOpenedAtMs > last.lastOpenedAtMs ||
          (tab.lastOpenedAtMs == last.lastOpenedAtMs &&
              updatedOf(tab) > updatedOf(last))) {
        last = tab;
      }
    }
    if (last != null) lastTabs[directory] = last.ref;
  }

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
    final directory = directoryOf(candidate);
    final relisted = directory != null && reopening.contains(directory);
    final held =
        tab.ref == selected || candidate.pinned || candidate.busy != false;
    final isLast = relisted && lastTabs[directory] == tab.ref;
    final keep =
        held ||
        (relisted ? isLast || recent > reopenStart : recent > windowStart);
    if (!keep) {
      if (relisted) suppress(tab.ref, tab.project, updated);
      changed = true;
      continue;
    }
    // The last tab of a reopened project stays its window from now, also
    // once it stops being selected, pinned or busy.
    if (!held) expiresAt(isLast ? nowMs : recent);
    if (isLast || updated != tab.updatedAtMs) {
      changed = true;
      tabs.add(
        tab.copyWith(
          updatedAtMs: updated,
          lastOpenedAtMs: isLast ? nowMs : null,
        ),
      );
    } else {
      tabs.add(tab);
    }
  }

  final open = {for (final tab in tabs) tab.ref};
  final added = <SessionTab>[];
  final fresh = [
    for (final candidate in candidates.values)
      if (candidate.row.info.ref.host == host &&
          !open.contains(candidate.row.info.ref) &&
          !frozen.contains(candidate.row.info.ref) &&
          !children.contains(candidate.row.info.ref) &&
          candidate.row.info.lineage.parent == null &&
          candidate.row.archivedAt == null)
        candidate,
  ]..sort(_mostRecentFirst);

  /// Whether [candidate] is free of its close: never closed, pinned, or
  /// updated since. A first update seen sets the close's baseline.
  bool released(SessionTabCandidate candidate) {
    final ref = candidate.row.info.ref;
    final entry = suppressed[ref];
    if (entry == null) return true;
    final updated = candidate.updatedAtMs;
    if (candidate.pinned ||
        (updated != null &&
            entry.updatedAtMs != null &&
            updated > entry.updatedAtMs!)) {
      suppressed.remove(ref);
      changed = true;
      return true;
    }
    if (updated != null && entry.updatedAtMs == null) {
      suppressed[ref] = entry.withUpdatedAt(updated);
      changed = true;
    }
    return false;
  }

  SessionTab tabOf(SessionTabCandidate candidate, {int openedAtMs = 0}) {
    final info = candidate.row.info;
    return SessionTab(
      ref: info.ref,
      project: info.project?.host == host ? info.project : null,
      title: SessionTabsStore.boundTitle(info.title),
      // Unless shown as a project opens, only its update keeps it recent.
      lastOpenedAtMs: openedAtMs,
      updatedAtMs: candidate.updatedAtMs,
    );
  }

  bool room() => tabs.length + added.length < SessionTabsStore.maxTabs;

  // The recent sessions a reopened project does not list: held back after
  // the project's one fallback is chosen, so it can still be one of them.
  final heldBack = <SessionTabCandidate>[];
  // A project whose pass still waits does not add meanwhile the sessions
  // the pass would hold back, so no tab shows only to leave when it settles;
  // those of the last hour, which the pass keeps anyway, are added as ever.
  final waiting = reopened.difference(reopening);
  for (final candidate in fresh) {
    if (!released(candidate)) continue;
    final updated = candidate.updatedAtMs;
    final relisted = reopening.contains(directoryOf(candidate));
    if (waiting.contains(directoryOf(candidate)) &&
        !candidate.pinned &&
        candidate.busy != true &&
        !(updated != null && updated > reopenStart)) {
      continue;
    }
    final eligible =
        candidate.pinned ||
        candidate.busy == true ||
        (updated != null && updated > (relisted ? reopenStart : windowStart));
    if (!eligible) {
      if (relisted && updated != null && updated > windowStart) {
        heldBack.add(candidate);
      }
      continue;
    }
    if (!room()) continue;
    if (!candidate.pinned && candidate.busy != true) expiresAt(updated!);
    added.add(tabOf(candidate));
    open.add(candidate.row.info.ref);
    changed = true;
  }

  final consumed = <String>{};
  // A reopened project without a tab gets its latest session as well, once:
  // by the fallback asked for with the reopen, or as its pass settles.
  for (final directory in {...fallbacks, ...reopening}) {
    if (!knownDirectories.contains(directory)) continue;
    if (fallbacks.contains(directory)) consumed.add(directory);
    bool inDirectory(SessionTabCandidate c) =>
        c.row.info.project?.host == host &&
        c.row.info.project?.canonicalDirectory == directory;
    final present = [...tabs, ...added].any(
      (tab) =>
          tab.ref.host == host && tab.project?.canonicalDirectory == directory,
    );
    if (present || !room()) continue;
    final choice = fresh
        .where(
          (c) =>
              inDirectory(c) &&
              !open.contains(c.row.info.ref) &&
              !suppressed.containsKey(c.row.info.ref),
        )
        .firstOrNull;
    if (choice == null) continue;
    added.add(tabOf(choice, openedAtMs: nowMs));
    if (choice.busy != true) expiresAt(nowMs);
    open.add(choice.row.info.ref);
    changed = true;
  }

  for (final candidate in heldBack) {
    final ref = candidate.row.info.ref;
    if (open.contains(ref)) continue;
    final project = candidate.row.info.project;
    suppress(
      ref,
      project?.host == host ? project : null,
      candidate.updatedAtMs,
    );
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
            // A tab open again is not closed; the oldest records leave
            // beyond the store's bound.
            suppressed: _bounded([
              for (final entry in suppressed.values)
                if (!open.contains(entry.ref)) entry,
            ]),
          )
        : null,
    consumed: consumed,
    nextExpiryMs: nextExpiry,
    reopened: reopening,
  );
}

List<SessionTabSuppression> _bounded(List<SessionTabSuppression> entries) {
  final overflow = entries.length - SessionTabsStore.maxSuppressed;
  return overflow > 0 ? entries.sublist(overflow) : entries;
}

/// The most recently updated first; ties, and sessions without an update,
/// by their storage key.
int _mostRecentFirst(SessionTabCandidate a, SessionTabCandidate b) {
  final byUpdate = (b.updatedAtMs ?? -1).compareTo(a.updatedAtMs ?? -1);
  if (byUpdate != 0) return byUpdate;
  return a.row.info.ref.storageKey.compareTo(b.row.info.ref.storageKey);
}
