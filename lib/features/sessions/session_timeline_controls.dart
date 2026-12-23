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

/// The height one floating control and its gap take at the bottom.
const double sessionControlRoom = 56;

/// Whether a timeline of [height] shows its jump controls and [controls]
/// floating ones side by side: stacked, a short one could not hold them.
bool sessionControlsSideBySide(double height, {required int controls}) =>
    controls > 0 && height < 100 + sessionControlRoom * controls;

/// The room the last message leaves for [controls] floating ones in a
/// timeline of [height].
double sessionControlsRoom(double height, {required int controls}) =>
    sessionControlRoom *
    (sessionControlsSideBySide(height, controls: controls) ? 1 : controls);

/// The jump controls and the floating actions above the footer, in the space
/// the timeline leaves them.
class SessionTimelineControls extends StatelessWidget {
  const SessionTimelineControls({
    super.key,
    required this.overlay,
    required this.overlayShown,
    this.action,
    this.balloon,
    required this.unread,
    required this.onJumpToFirst,
    required this.onJumpToLatest,
  });

  /// The floating action, and whether it shows now.
  final Widget? overlay;
  final bool overlayShown;

  /// A control right above the floating action, or in its place while that
  /// one does not show (#667).
  final Widget? action;

  /// What [action] has to say (#667): it takes the place of the jump
  /// controls, above it, and scrolls where it does not fit.
  final Widget? balloon;

  /// The least height a balloon is worth showing in.
  static const _balloonRoom = 120.0;

  /// Whether content arrived below the reader.
  final bool unread;

  /// Null hides the control.
  final VoidCallback? onJumpToFirst;
  final VoidCallback? onJumpToLatest;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Short timelines keep all controls reachable side by side.
      final horizontal = sessionControlsSideBySide(
        constraints.maxHeight,
        controls: (overlayShown ? 1 : 0) + (action == null ? 0 : 1),
      );
      final gap = SizedBox(
        height: horizontal ? 0 : 8,
        width: horizontal ? 8 : 0,
      );
      return Align(
        alignment: AlignmentDirectional.bottomEnd,
        widthFactor: 1,
        child: Flex(
          direction: horizontal ? Axis.horizontal : Axis.vertical,
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (balloon case final balloon?
                when constraints.maxHeight >= _balloonRoom) ...[
              Flexible(child: SingleChildScrollView(child: balloon)),
              if (!horizontal) ...[
                if (action case final action?) ...[gap, action],
                if (overlay case final overlay?) ...[
                  if (overlayShown) gap,
                  overlay,
                ],
              ],
            ] else ...[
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
              if (action case final action?) ...[
                if (onJumpToFirst != null || onJumpToLatest != null) gap,
                action,
              ],
              if (overlay case final overlay?) ...[
                if (overlayShown &&
                    (onJumpToFirst != null ||
                        onJumpToLatest != null ||
                        action != null))
                  gap,
                overlay,
              ],
            ],
          ],
        ),
      );
    },
  );
}
