import 'package:codewalk_core/codewalk_core.dart';

import '../../platform/sessions/session_tabs_store.dart';

enum SessionTabCloseScope { toRight, othersInProject, others }

/// Render-only grouping. Neither grouping nor pinning rewrites saved tab order,
/// and selecting a tab never moves it inside its project group.
final class SessionTabProjection {
  SessionTabProjection({
    required Iterable<SessionTab> tabs,
    required HostId host,
    required bool Function(SessionTab) isPinned,
  }) {
    for (final tab in tabs) {
      if (tab.ref.host != host) continue;
      if (isPinned(tab)) {
        pinned.add(tab);
      } else {
        groups.putIfAbsent(tab.project, () => []).add(tab);
      }
    }
  }

  final pinned = <SessionTab>[];
  final groups = <ProjectRef?, List<SessionTab>>{};
  List<SessionTab> get ordered => [
    ...pinned,
    ...groups.values.expand((v) => v),
  ];

  /// Local bulk-close candidates in displayed order. Pinned tabs and the
  /// anchor always survive; [anchor] must belong to this projection.
  List<SessionTab> closeTargets(SessionTab anchor, SessionTabCloseScope scope) {
    final tabs = ordered;
    final anchorIndex = tabs.indexWhere((tab) => tab.ref == anchor.ref);
    if (anchorIndex < 0) return const [];
    final pinnedRefs = {for (final tab in pinned) tab.ref};
    bool candidate(SessionTab tab) =>
        tab.ref != anchor.ref && !pinnedRefs.contains(tab.ref);
    return List.unmodifiable(switch (scope) {
      SessionTabCloseScope.toRight =>
        tabs.skip(anchorIndex + 1).where(candidate),
      SessionTabCloseScope.othersInProject =>
        anchor.project == null
            ? const <SessionTab>[]
            : tabs.where(
                (tab) => candidate(tab) && tab.project == anchor.project,
              ),
      SessionTabCloseScope.others => tabs.where(candidate),
    });
  }

  SessionRef? neighbour(SessionRef ref) {
    final tabs = ordered;
    final index = tabs.indexWhere((tab) => tab.ref == ref);
    if (index < 0) return null;
    if (index + 1 < tabs.length) return tabs[index + 1].ref;
    return index > 0 ? tabs[index - 1].ref : null;
  }
}
