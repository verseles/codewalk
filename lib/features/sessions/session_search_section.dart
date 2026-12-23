import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/session_visibility.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import 'recent_sessions_section.dart';
import 'session_server_search.dart';
import 'session_state_icon.dart';
import 'session_tabs_controller.dart';
import 'sessions_controller.dart';

/// What the search of the session list finds on the rest of the server: the
/// unarchived top-level conversations that are not rows of the list already.
/// Without the native search capability it shows nothing.
class SessionSearchSection extends StatefulWidget {
  const SessionSearchSection({
    super.key,
    required this.controller,
    required this.query,
    required this.listed,
    required this.noneListed,
    required this.onOpen,
  });

  final SessionsController controller;
  final String query;

  /// The rows the list shows around this section.
  final List<SessionSummary> listed;

  /// The shown project was read and has no match, so a search that finds
  /// nothing either says so.
  final bool noneListed;

  /// Opens a match, which the list may not hold; null while none can open.
  final ValueChanged<SessionSummary>? onOpen;

  @override
  State<SessionSearchSection> createState() => _SessionSearchSectionState();
}

class _SessionSearchSectionState extends State<SessionSearchSection>
    with AutomaticKeepAliveClientMixin {
  late final _search = SessionServerSearch(
    source: () => widget.controller.directorySourceForBuild,
    allowed: (row) =>
        row.info.ref.host.value == widget.controller.selectedProfile?.id &&
        row.archivedAt == null &&
        isPrimarySummary(row),
  );

  /// Scrolled out of sight, it keeps what it found.
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _search
      ..update(widget.query)
      ..addListener(_changed);
  }

  @override
  void didUpdateWidget(SessionSearchSection old) {
    super.didUpdateWidget(old);
    // The list rebuilds with every change of the text and of the server.
    _search.update(widget.query);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final controller = widget.controller;
    if (widget.query.trim().isEmpty ||
        !sessionSearchSupported(controller.directorySourceForBuild)) {
      return const SizedBox.shrink();
    }
    final l10n = context.v2L10n;
    if (_search.loading) {
      return Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 8),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: AppIndeterminateRing(
            key: const ValueKey('sessions-search-loading'),
            size: 18,
            semanticsLabel: l10n.sessionsSearchElsewhereLoading,
          ),
        ),
      );
    }
    if (_search.failed) {
      return Padding(
        padding: const EdgeInsetsDirectional.only(start: 12),
        child: Row(
          children: [
            Expanded(child: _line(context, l10n.sessionsSearchElsewhereFailed)),
            TextButton(
              key: const ValueKey('sessions-search-retry'),
              onPressed: _search.retry,
              child: Text(l10n.chatRetry),
            ),
          ],
        ),
      );
    }
    final rows = _search.others(widget.listed);
    if (rows.isEmpty) {
      return widget.noneListed && _search.matches.isEmpty
          ? Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 8),
              child: _line(context, l10n.messageForwardNoMatch),
            )
          : const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SessionSectionTitle(l10n.sessionsSearchElsewhere),
        for (final row in rows)
          RecentSessionRow(
            keyPrefix: 'found',
            row: row,
            state: switch (controller.listMarks(
              row,
              live: context.read<SessionTabsController?>()?.liveExecution(
                row.info.ref,
              ),
            )) {
              [] => null,
              final marks => SessionStateIcon(row: row, marks: marks),
            },
            onTap: widget.onOpen == null ? null : () => widget.onOpen!(row),
          ),
      ],
    );
  }

  Widget _line(BuildContext context, String text) => Semantics(
    liveRegion: true,
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}
