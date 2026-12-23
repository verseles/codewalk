import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/session_activity.dart';

/// A row's state as one icon before its title (#614): of [marks], each from
/// its own observed source (a pending permission request or form, the
/// endpoint's active map, its unread marker), the one that asks most of the
/// user shows, and a screen reader hears them all.
class SessionStateIcon extends StatelessWidget {
  const SessionStateIcon({
    super.key,
    required this.row,
    required this.marks,
    this.keyPrefix = 'session',
  });

  final SessionSummary row;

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
      ])
        if (marks.contains(kind)) kind,
    ].first;
    final (icon, size, color, id) = switch (shown) {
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
    };
    final label = [
      for (final kind in marks)
        switch (kind) {
          SessionActivityMark.needsYou => l10n.liveNeedsYou,
          SessionActivityMark.running => l10n.liveRunning,
          SessionActivityMark.unread => l10n.sessionsActionUnread,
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
              key: ValueKey('$keyPrefix-$id-${row.info.ref.storageKey}'),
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
