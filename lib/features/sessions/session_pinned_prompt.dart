import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/dictation_mark.dart';

import 'session_timeline_place.dart';
import 'session_timeline_projection.dart';
import 'session_timeline_window.dart';

/// What a list shows of [prompt]: its text, or else the names of its files;
/// empty when it has neither.
String promptLine(UserInput prompt) {
  final text = splitDictated(prompt.text).text.trim();
  return text.isNotEmpty
      ? text
      : [
          for (final file in prompt.attachments) file.name ?? file.mimeType,
        ].join(', ');
}

/// Whether the person wrote [prompt] and it has text or files to show.
bool isPinnablePrompt(UserInput prompt) =>
    !prompt.automatic && promptLine(prompt).isNotEmpty;

/// The person's prompt that originated what shows at the top of the viewport
/// (#757): walks back from the first laid-out row intersecting [from]..[to]
/// through [rows] and earlier resident [items]. Returns null when that prompt
/// itself is visible on screen. Falls back to [fallback] only when [fallback]
/// is outside [items] (for example, a resident window cut mid-turn).
UserInput? pinnedPromptForViewport({
  required List<SessionTimelineRow> rows,
  required List<TimelineItem> items,
  required TimelineRowPlaces places,
  required int center,
  required double from,
  required double to,
  required UserInput? fallback,
}) {
  int? first;
  for (final (index, row) in rows.indexed) {
    final place = places.placeOf(row, older: index < center);
    if (place != null && place.end > from && place.offset < to) {
      first = index;
      break;
    }
  }
  if (first == null) return null;
  for (var index = first; index >= 0; index--) {
    for (final item in rows[index].items.reversed) {
      if (item is UserInput && isPinnablePrompt(item)) {
        return index == first ? null : item;
      }
    }
  }
  final head = rows.firstOrNull?.items.firstOrNull?.id;
  final cut = head == null ? items.length : timelineIndexOf(items, head);
  if (cut > 0) {
    for (var index = cut - 1; index >= 0; index--) {
      final item = items[index];
      if (item is UserInput && isPinnablePrompt(item)) return item;
    }
  }
  if (fallback == null || timelineIndexOf(items, fallback.id) >= 0) {
    return null;
  }
  return places.away(rows, fallback.id, center: center, from: from, to: to)
      ? fallback
      : null;
}

/// Tracks the pinned prompt for a timeline viewport (#731, #757).
final class TimelinePinnedPrompt {
  final prompt = ValueNotifier<UserInput?>(null);
  final away = ValueNotifier(false);

  void sync({
    required ScrollController controller,
    required List<SessionTimelineRow> rows,
    required List<TimelineItem> items,
    required TimelineRowPlaces places,
    required int center,
    required double to,
    required UserInput? fallback,
    required bool enabled,
    required bool busy,
    required VoidCallback onShown,
  }) {
    if (!enabled) {
      prompt.value = null;
      away.value = false;
      return;
    }
    if (busy || !controller.hasClients) return;
    final before = away.value;
    final next = pinnedPromptForViewport(
      rows: rows,
      items: items,
      places: places,
      center: center,
      from: controller.position.pixels,
      to: to,
      fallback: fallback,
    );
    prompt.value = next;
    away.value = next != null;
    if (!before && next != null) onShown();
  }

  void dispose() {
    prompt.dispose();
    away.dispose();
  }
}

/// The message the person sent that originated what shows at the top of the
/// timeline, on one line while its row is not on the screen (#731, #757). A tap
/// goes to it.
class SessionPinnedPrompt extends StatelessWidget {
  const SessionPinnedPrompt({
    super.key,
    required this.prompt,
    required this.onTap,
  });

  /// What it covers of the timeline.
  static const double height = 40;

  final ValueListenable<UserInput?> prompt;
  final ValueChanged<UserInput>? onTap;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: prompt,
    builder: (context, prompt, _) {
      if (prompt == null) return const SizedBox.shrink();
      final line = promptLine(prompt).replaceAll(RegExp(r'\s+'), ' ');
      if (line.isEmpty) return const SizedBox.shrink();
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      return Semantics(
        container: true,
        button: true,
        label: context.v2L10n.myMessagesPinned(
          line.characters.take(200).toString(),
        ),
        child: Material(
          key: const ValueKey('pinned-prompt'),
          color: scheme.surfaceContainerHigh,
          elevation: 1,
          borderRadius: const BorderRadius.vertical(
            bottom: Radius.circular(12),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap == null ? null : () => onTap!(prompt),
            child: SizedBox(
              height: height,
              child: ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      Icon(
                        Symbols.person,
                        size: 18,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          line,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          // The height is fixed: larger text stays inside it.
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
        ),
      );
    },
  );
}
