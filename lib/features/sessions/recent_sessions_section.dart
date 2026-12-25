import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/layout/window_size_class.dart';
import '../../shared/sessions/server_path.dart';
import '../../shared/sessions/session_visibility.dart';
import '../../shared/theme/app_surface_tokens.dart';
import 'project_icon_view.dart';
import 'session_mute.dart';
import 'session_tab_reconciler.dart';
import 'sessions_controller.dart';
import 'worktree_mark.dart';

/// The most rows the Recent section lists, unless more wait for the user.
const recentSessionsLimit = 5;

/// The sessions of the Recent section (#610): of [rows], the root sessions
/// that are not archived and are the session on screen, [current], one of
/// [lastViews] (the session last shown in each project open in the last hour),
/// wait for the user, as [waiting] tells (#668), or were updated within
/// [sessionTabReopenWindow]. The waiting ones come first, then those
/// [needsAttention] names, each band by its last update. At most
/// [recentSessionsLimit] are listed, but never cut are [current] (#666) and
/// the ones waiting, however many.
List<SessionSummary> recentSessionsOf(
  Iterable<SessionSummary> rows, {
  required DateTime now,
  Set<SessionRef> lastViews = const {},
  SessionRef? current,
  bool Function(SessionSummary row)? needsAttention,
  bool Function(SessionSummary row)? waiting,
}) {
  final start = now.subtract(sessionTabReopenWindow);
  final seen = <SessionRef>{};
  final waits = {
    if (waiting != null)
      for (final row in rows)
        if (waiting(row)) row.info.ref,
  };
  final listed = <SessionSummary>[
    for (final row in rows)
      if (isPrimarySummary(row) &&
          row.archivedAt == null &&
          (row.info.ref == current ||
              waits.contains(row.info.ref) ||
              lastViews.contains(row.info.ref) ||
              (row.updatedAt?.isAfter(start) ?? false)) &&
          seen.add(row.info.ref))
        row,
  ];
  int band(SessionSummary row) => waits.contains(row.info.ref)
      ? 0
      : (needsAttention?.call(row) ?? false)
      ? 1
      : 2;
  final order = {for (final (i, row) in listed.indexed) row.info.ref: i};
  listed.sort((a, b) {
    final byBand = band(a) - band(b);
    if (byBand != 0) return byBand;
    final at = a.updatedAt, bt = b.updatedAt;
    final byUpdate = at == null || bt == null
        ? (bt == null ? 0 : 1) - (at == null ? 0 : 1)
        : bt.compareTo(at);
    return byUpdate != 0
        ? byUpdate
        : order[a.info.ref]!.compareTo(order[b.info.ref]!);
  });
  bool never(SessionSummary row) =>
      row.info.ref == current || waits.contains(row.info.ref);
  // The others take the places these leave.
  var left = recentSessionsLimit - listed.where(never).length;
  return [
    for (final row in listed)
      if (never(row) || left-- > 0) row,
  ];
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

/// One quick-access row of Recent: the session's state, its title on one line
/// and its project. It is at least 48 dp tall on a compact window, a whole
/// touch target, and 40 beside the chat (#666).
class RecentSessionRow extends StatelessWidget {
  const RecentSessionRow({
    super.key,
    required this.row,
    this.selected = false,
    this.emphasized = false,
    required this.onTap,
    this.projectIcon,
    this.state,
    this.keyPrefix = 'recent',
  });

  final SessionSummary row;

  /// The session on screen, filled as in its project's list.
  final bool selected;

  /// The project's icon, shown in place of its name's chip (#613).
  final Uri? projectIcon;

  /// The row's state, before its title.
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
    final directory =
        context.read<SessionsController?>()?.families.home(row) ??
        row.info.project?.canonicalDirectory;
    final title = row.info.title.trim().isEmpty
        ? l10n.sessionExportUntitled
        : row.info.title;
    const radius = BorderRadius.all(Radius.circular(8));
    return Semantics(
      selected: selected,
      child: Material(
        key: ValueKey('$keyPrefix-surface-${row.info.ref.storageKey}'),
        color: selected
            ? theme.surfaceTokens.selectedSurface
            : Colors.transparent,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('$keyPrefix-${row.info.ref.storageKey}'),
          borderRadius: radius,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: context.windowSizeClass.isCompact ? 48 : 40,
            ),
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
                        color: selected || emphasized ? scheme.primary : null,
                        fontWeight: selected || emphasized
                            ? FontWeight.w600
                            : null,
                      ),
                    ),
                  ),
                  SessionMutedIcon(
                    session: row.info.ref,
                    padding: const EdgeInsetsDirectional.only(start: 6),
                  ),
                  if (directory != null && projectIcon != null)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(start: 6),
                      // The icon stands for the project's name, which a hover
                      // shows; a long press belongs to the whole row.
                      child: Semantics(
                        label: serverPathName(directory),
                        child: Tooltip(
                          message: serverPathName(directory),
                          triggerMode: TooltipTriggerMode.manual,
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
                  Flexible(
                    flex: 0,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 110),
                      child: WorktreeMark(row: row),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
