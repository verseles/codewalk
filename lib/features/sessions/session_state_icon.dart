import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../platform/sessions/session_draft_store.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/session_activity.dart';
import 'session_tabs_controller.dart';
import 'sessions_controller.dart';

/// Whether [session] shows the mark of an unsent text (#684): this device
/// keeps one, and the session is not the one [onScreen], whose own field
/// shows it.
bool sessionDraftMarked(
  BuildContext context,
  SessionRef session, {
  required bool onScreen,
}) =>
    (context.watch<SessionDraftStore?>()?.hasDraft(session) ?? false) &&
    !onScreen;

/// The state every list of the drawer shows of [row].
List<SessionActivityMark> sessionRowMarks(
  BuildContext context,
  SessionsController controller,
  SessionSummary row, {
  required bool onScreen,
}) => controller.listMarks(
  row,
  live: context.read<SessionTabsController?>()?.liveExecution(row.info.ref),
  drafted: sessionDraftMarked(context, row.info.ref, onScreen: onScreen),
);

/// A row's state as one icon before its title (#614): of [marks], each from
/// its own observed source (a pending permission request or form, the
/// endpoint's active map, its unread marker, this device's draft), the one
/// that asks most of the user shows, and a screen reader hears them all.
class SessionStateIcon extends StatelessWidget {
  SessionStateIcon({
    super.key,
    required SessionSummary row,
    required this.marks,
    this.keyPrefix = 'session',
  }) : id = row.info.ref.storageKey;

  /// A project with a conversation that waits for the user (#687).
  const SessionStateIcon.project(String directory, {super.key})
    : id = directory,
      marks = const [SessionActivityMark.needsYou],
      keyPrefix = 'project';

  /// What the icon's key names.
  final String id;

  /// At least one.
  final List<SessionActivityMark> marks;

  /// Names the icon's key, for a session that two lists show at once.
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final scheme = Theme.of(context).colorScheme;
    final shown = [
      for (final kind in const [
        SessionActivityMark.needsYou,
        SessionActivityMark.running,
        SessionActivityMark.unread,
        SessionActivityMark.draft,
      ])
        if (marks.contains(kind)) kind,
    ].first;
    final (icon, size, color, name) = switch (shown) {
      SessionActivityMark.needsYou => (
        Symbols.help_outline,
        14.0,
        scheme.tertiary,
        'needs-you',
      ),
      SessionActivityMark.running => (
        Symbols.sync,
        14.0,
        scheme.secondary,
        'running',
      ),
      SessionActivityMark.unread => (
        Symbols.circle,
        10.0,
        scheme.primary,
        'unread',
      ),
      SessionActivityMark.draft => (
        Symbols.edit,
        14.0,
        scheme.onSurfaceVariant,
        'draft',
      ),
    };
    final label = [
      for (final kind in marks)
        switch (kind) {
          SessionActivityMark.needsYou => l10n.liveNeedsYou,
          SessionActivityMark.running => l10n.liveRunning,
          SessionActivityMark.unread => l10n.sessionsActionUnread,
          SessionActivityMark.draft => l10n.sessionsDraftMark,
        },
    ].join(', ');
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 6),
      child: Semantics(
        label: label,
        child: SizedBox.square(
          dimension: 14,
          child: Center(
            child: Icon(
              icon,
              key: ValueKey('$keyPrefix-$name-$id'),
              size: size,
              fill: shown == SessionActivityMark.unread ? 1 : 0,
              color: color,
            ),
          ),
        ),
      ),
    );
  }
}
