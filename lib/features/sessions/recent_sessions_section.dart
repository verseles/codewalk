import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/server_path.dart';
import '../../shared/sessions/session_visibility.dart';
import 'project_icon_view.dart';
import 'session_tab_reconciler.dart';

/// The most rows the Recent section lists.
const recentSessionsLimit = 5;

/// The sessions of the Recent section, by the rule the tabs of a reopened
/// project follow (#609, #610): of [rows], the root sessions that are not
/// archived and are either one of [lastViews] (the session last shown in
/// each project open in the last hour) or were updated within
/// [sessionTabReopenWindow]. The session on screen, [current], is left out.
/// Those [needsAttention] names come first, each band by its last update,
/// and at most [recentSessionsLimit] are listed.
List<SessionSummary> recentSessionsOf(
  Iterable<SessionSummary> rows, {
  required DateTime now,
  Set<SessionRef> lastViews = const {},
  SessionRef? current,
  bool Function(SessionSummary row)? needsAttention,
}) {
  final start = now.subtract(sessionTabReopenWindow);
  final seen = <SessionRef>{};
  final listed = <SessionSummary>[
    for (final row in rows)
      if (isPrimarySummary(row) &&
          row.archivedAt == null &&
          row.info.ref != current &&
          (lastViews.contains(row.info.ref) ||
              (row.updatedAt?.isAfter(start) ?? false)) &&
          seen.add(row.info.ref))
        row,
  ];
  bool attention(SessionSummary row) => needsAttention?.call(row) ?? false;
  final order = {for (final (i, row) in listed.indexed) row.info.ref: i};
  listed.sort((a, b) {
    final byAttention = (attention(b) ? 1 : 0) - (attention(a) ? 1 : 0);
    if (byAttention != 0) return byAttention;
    final at = a.updatedAt, bt = b.updatedAt;
    final byUpdate = at == null || bt == null
        ? (bt == null ? 0 : 1) - (at == null ? 0 : 1)
        : bt.compareTo(at);
    return byUpdate != 0
        ? byUpdate
        : order[a.info.ref]!.compareTo(order[b.info.ref]!);
  });
  return listed.length > recentSessionsLimit
      ? listed.sublist(0, recentSessionsLimit)
      : listed;
}

/// How long until the first of [listed] leaves Recent by its age, or null
/// when none is listed for its last update.
Duration? nextRecentEnd(
  Iterable<SessionSummary> listed, {
  required DateTime now,
}) {
  Duration? next;
  for (final row in listed) {
    final left = row.updatedAt?.add(sessionTabReopenWindow).difference(now);
    if (left == null || left <= Duration.zero) continue;
    if (next == null || left < next) next = left;
  }
  return next;
}

/// The title of a section of the session list, a header for screen readers.
class SessionSectionTitle extends StatelessWidget {
  const SessionSectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 4),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    ),
  );
}

/// One quick-access row of Recent: the session title on one line, a running
/// mark while it works and a chip with its project.
class RecentSessionRow extends StatelessWidget {
  const RecentSessionRow({
    super.key,
    required this.row,
    this.running = false,
    this.emphasized = false,
    required this.onTap,
    this.projectIcon,
    this.state,
    this.keyPrefix = 'recent',
  });

  final SessionSummary row;
  final bool running;

  /// The project's icon, shown in place of its name's chip (#613).
  final Uri? projectIcon;

  /// The row's state before its title, where [running] alone does not tell.
  final Widget? state;

  /// Names the row's key, for a list that also has a Recent section.
  final String keyPrefix;

  /// A completed reply not seen yet, within its hour of emphasis.
  final bool emphasized;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final directory = row.info.project?.canonicalDirectory;
    final title = row.info.title.trim().isEmpty
        ? l10n.sessionExportUntitled
        : row.info.title;
    const radius = BorderRadius.all(Radius.circular(8));
    return Material(
      color: Colors.transparent,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('$keyPrefix-${row.info.ref.storageKey}'),
        borderRadius: radius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 8, 6),
          child: Row(
            children: [
              ?state,
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: emphasized ? scheme.primary : null,
                    fontWeight: emphasized ? FontWeight.w600 : null,
                  ),
                ),
              ),
              if (running)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 6),
                  child: Icon(
                    Symbols.sync,
                    key: ValueKey('recent-running-${row.info.ref.storageKey}'),
                    size: 14,
                    color: scheme.secondary,
                    semanticLabel: l10n.liveRunning,
                  ),
                ),
              if (directory != null && projectIcon != null)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 6),
                  // The icon stands for the project's name, which a hover
                  // or long press shows.
                  child: Semantics(
                    label: serverPathName(directory),
                    child: Tooltip(
                      message: serverPathName(directory),
                      excludeFromSemantics: true,
                      child: ProjectIconView(
                        key: ValueKey(
                          'recent-project-icon-${row.info.ref.storageKey}',
                        ),
                        source: projectIcon,
                        size: 18,
                      ),
                    ),
                  ),
                )
              else if (directory != null)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 6),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 96),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(color: scheme.outlineVariant),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Text(
                          serverPathName(directory),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
