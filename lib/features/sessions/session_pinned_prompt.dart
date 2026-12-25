import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/dictation_mark.dart';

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

/// The last message the person sent, on one line over the top of the timeline
/// while its row is not on the screen (#731). A tap goes to it.
class SessionPinnedPrompt extends StatelessWidget {
  const SessionPinnedPrompt({
    super.key,
    required this.prompt,
    required this.shown,
    required this.onTap,
  });

  /// What it covers of the timeline.
  static const double height = 40;

  final UserInput prompt;
  final ValueListenable<bool> shown;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: shown,
    builder: (context, shown, _) {
      final line = promptLine(prompt).replaceAll(RegExp(r'\s+'), ' ');
      if (!shown || line.isEmpty) return const SizedBox.shrink();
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
            onTap: onTap,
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
