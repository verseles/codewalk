// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';

/// The pill shown while an older page is read, like the retained
/// reference's.
class SessionOlderPill extends StatelessWidget {
  const SessionOlderPill({super.key});

  @override
  Widget build(BuildContext context) => Material(
    key: const ValueKey('live-older-loading'),
    color: Theme.of(context).colorScheme.surfaceContainerHigh,
    shape: const StadiumBorder(),
    elevation: 2,
    child: Padding(
      padding: const EdgeInsets.all(8),
      child: AppIndeterminateRing(
        size: 20,
        strokeWidth: 2.5,
        semanticsLabel: context.v2L10n.liveOlderLoading,
      ),
    ),
  );
}

/// The control that returns to the first message the window holds.
class SessionJumpToFirst extends StatelessWidget {
  const SessionJumpToFirst({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FloatingActionButton.small(
      key: const ValueKey('live-jump-first'),
      heroTag: 'live-jump-first',
      tooltip: context.v2L10n.chatGoToFirst,
      onPressed: onPressed,
      backgroundColor: scheme.surfaceContainerHigh,
      foregroundColor: scheme.onSurfaceVariant,
      child: const Icon(Symbols.arrow_upward_rounded),
    );
  }
}

/// The control that returns to the newest content, marked when content
/// arrived below the reader.
class SessionJumpToLatest extends StatelessWidget {
  const SessionJumpToLatest({
    super.key,
    required this.unread,
    required this.onPressed,
  });

  final bool unread;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FloatingActionButton.small(
      key: const ValueKey('live-jump-latest'),
      heroTag: 'live-jump-latest',
      tooltip: context.v2L10n.chatGoToLatest,
      onPressed: onPressed,
      backgroundColor: unread ? scheme.primary : scheme.surfaceContainerHigh,
      foregroundColor: unread ? scheme.onPrimary : scheme.onSurfaceVariant,
      child: Icon(
        unread ? Symbols.mark_chat_unread : Symbols.arrow_downward_rounded,
      ),
    );
  }
}

/// The jump controls and the floating action above the footer, in the space
/// the timeline leaves them.
class SessionTimelineControls extends StatelessWidget {
  const SessionTimelineControls({
    super.key,
    required this.overlay,
    required this.overlayShown,
    required this.unread,
    required this.onJumpToFirst,
    required this.onJumpToLatest,
  });

  /// The floating action, and whether it shows now.
  final Widget? overlay;
  final bool overlayShown;

  /// Whether content arrived below the reader.
  final bool unread;

  /// Null hides the control.
  final VoidCallback? onJumpToFirst;
  final VoidCallback? onJumpToLatest;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Short timelines keep all controls reachable side by side.
      final horizontal = overlayShown && constraints.maxHeight < 156;
      return Align(
        alignment: AlignmentDirectional.bottomEnd,
        widthFactor: 1,
        child: Flex(
          direction: horizontal ? Axis.horizontal : Axis.vertical,
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (onJumpToFirst case final onPressed?)
              Padding(
                padding: EdgeInsetsDirectional.only(
                  bottom: horizontal ? 0 : 8,
                  end: horizontal ? 8 : 0,
                ),
                child: SessionJumpToFirst(onPressed: onPressed),
              ),
            if (onJumpToLatest case final onPressed?)
              SessionJumpToLatest(unread: unread, onPressed: onPressed),
            if (overlay case final overlay?) ...[
              if (overlayShown &&
                  (onJumpToFirst != null || onJumpToLatest != null))
                SizedBox(height: horizontal ? 0 : 8, width: horizontal ? 8 : 0),
              overlay,
            ],
          ],
        ),
      );
    },
  );
}
