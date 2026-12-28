import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/media/pinned_media.dart';
import 'session_live_scroll.dart';
import 'session_pinned_prompt.dart';
import 'session_timeline_controls.dart';
import 'session_timeline_place.dart';
import 'session_timeline_projection.dart';

export '../../shared/media/pinned_media.dart' show PinnedMediaOwnerScope;

/// The audio or video that plays in one timeline, and the way back to its card.
final class TimelinePinnedMedia {
  TimelinePinnedMedia({
    required this.scroll,
    required this.places,
    required this.rows,
  }) {
    controller.addListener(_changed);
  }

  final SessionLiveScroll Function() scroll;
  final TimelineRowPlaces places;

  /// The rows shown now; empty once the timeline is gone.
  final List<SessionTimelineRow> Function() rows;

  final controller = PinnedMediaController();

  void _changed() => scroll().pinnedMediaTop = controller.shown == null
      ? 0
      : SessionPinnedMedia.height;

  /// The timeline has another scroll than [old] now.
  void leave(SessionLiveScroll old) {
    old.pinnedMediaTop = 0;
    _changed();
  }

  void dispose() {
    scroll().pinnedMediaTop = 0;
    controller.dispose();
  }

  /// Around the list whose cards may be pinned.
  Widget scope({required Widget child}) =>
      PinnedMediaScope(controller: controller, child: child);

  /// Brings the media that plays back into view. The list may be far from
  /// it, with the row kept alive out of the list, so it pages toward the row
  /// until it lays it out. The reader's own scroll stops it.
  Future<void> reveal() async {
    final media = controller.shown;
    if (media == null) return;
    // Paging to the end on the way is no wish to follow what is new.
    final scroll = this.scroll()
      ..markUserIntent()
      ..holdFollow();
    final moves = scroll.readerMoves;
    // Only a safety net: it ends when the row is laid out or the list cannot
    // move toward it.
    for (var pass = 0; pass < 10000; pass++) {
      final rows = this.rows();
      final index = rows.indexWhere((row) => row.key == media.ownerKey);
      if (index < 0 ||
          scroll.readerMoves != moves ||
          scroll.following ||
          controller.current?.id != media.id) {
        return;
      }
      final card = media.card();
      if (card != null && card.mounted && places.lays(rows[index])) {
        // The card, not the row: its message may be longer than the screen.
        return scroll.runProgrammatic(
          () => Scrollable.ensureVisible(
            card,
            alignment: 0.25,
            duration: Duration.zero,
          ),
        );
      }
      if (!places.pageToward(scroll, rows, index)) return;
      await WidgetsBinding.instance.endOfFrame;
    }
  }
}

/// What stays over the top of the timeline: the last prompt (#731), the media
/// that plays (#750), each while it is not on the screen, and the loading of
/// older messages.
class SessionPinnedBars extends StatelessWidget {
  const SessionPinnedBars({
    super.key,
    required this.prompt,
    required this.promptAway,
    required this.onShowPrompt,
    required this.media,
    required this.olderLoading,
  });

  final UserInput? prompt;
  final ValueListenable<bool> promptAway;
  final VoidCallback? onShowPrompt;
  final TimelinePinnedMedia media;
  final bool olderLoading;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (prompt case final prompt?)
        SessionPinnedPrompt(
          prompt: prompt,
          shown: promptAway,
          onTap: onShowPrompt,
        ),
      SessionPinnedMedia(
        controller: media.controller,
        onJump: () => unawaited(media.reveal()),
      ),
      if (olderLoading)
        ValueListenableBuilder(
          valueListenable: promptAway,
          // Its place does not depend on whether the prompt shows.
          builder: (_, away, _) => Padding(
            padding: EdgeInsets.only(
              top:
                  8 + (prompt != null && away ? 0 : SessionPinnedPrompt.height),
            ),
            child: const Center(child: SessionOlderPill()),
          ),
        ),
    ],
  );
}

/// The active inline audio or video of the timeline, pinned on one line at the
/// top while its player card is scrolled out of view (#750).
class SessionPinnedMedia extends StatelessWidget {
  const SessionPinnedMedia({
    super.key,
    required this.controller,
    required this.onJump,
  });

  /// What it covers of the timeline.
  static const double height = 40;

  final PinnedMediaController controller;

  /// Goes back to the player.
  final VoidCallback onJump;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final item = controller.shown;
        if (item == null) return const SizedBox.shrink();
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final l10n = context.v2L10n;
        final toggleTooltip = item.isVideo
            ? (item.playing
                  ? l10n.markdownVideoPause
                  : l10n.outputMediaPlayVideo)
            : (item.playing
                  ? l10n.attachmentPauseAudio
                  : l10n.attachmentPlayAudio);
        final buttonStyle = IconButton.styleFrom(
          visualDensity: VisualDensity.standard,
          padding: EdgeInsets.zero,
          minimumSize: const Size(36, height),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        );
        return Material(
          key: const ValueKey('pinned-media'),
          color: scheme.surfaceContainerHigh,
          elevation: 1,
          borderRadius: const BorderRadius.vertical(
            bottom: Radius.circular(12),
          ),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            height: height,
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    key: const ValueKey('pinned-media-jump'),
                    onTap: onJump,
                    child: SizedBox(
                      height: height,
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(
                          start: 12,
                          end: 4,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              item.isVideo
                                  ? Symbols.videocam
                                  : Symbols.music_note,
                              size: 18,
                              color: item.playing
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                item.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textScaler: MediaQuery.textScalerOf(
                                  context,
                                ).clamp(maxScaleFactor: 1.5),
                                style: theme.textTheme.bodyMedium,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('pinned-media-toggle'),
                  tooltip: toggleTooltip,
                  style: buttonStyle,
                  onPressed: controller.toggleFromBar,
                  icon: Icon(
                    item.playing ? Symbols.pause : Symbols.play_arrow,
                    size: 20,
                  ),
                ),
                IconButton(
                  key: const ValueKey('pinned-media-close'),
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  style: buttonStyle,
                  onPressed: controller.stopFromBar,
                  icon: const Icon(Symbols.close, size: 18),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
