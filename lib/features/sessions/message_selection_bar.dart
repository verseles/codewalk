import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import 'message_forward.dart';
import 'message_selection_controller.dart';

/// The bar shown in place of the composer while messages are selected to
/// forward (#555): how many, Forward and Cancel.
class MessageSelectionBar extends StatelessWidget {
  const MessageSelectionBar({
    super.key,
    required this.selection,
    required this.onForward,
    required this.focusNode,
  });

  final MessageSelectionController selection;
  final VoidCallback onForward;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    return ListenableBuilder(
      listenable: selection,
      builder: (context, _) => Focus(
        focusNode: focusNode,
        child: Padding(
          key: const ValueKey('message-selection-bar'),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              IconButton(
                tooltip: l10n.messageSelectionCancel,
                icon: const Icon(Symbols.close),
                onPressed: selection.clear,
              ),
              Expanded(
                child: Text(
                  l10n.messageForwardSelected(selection.count),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              FilledButton.icon(
                key: const ValueKey('message-selection-forward'),
                onPressed: selection.active ? onForward : null,
                icon: const Icon(Symbols.forward),
                label: Text(l10n.messageForward),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// [tile] with a checkbox before it while [selection] is active (#555);
/// [tile] alone otherwise, so the timeline is unchanged outside the mode.
class SelectableMessage extends StatelessWidget {
  const SelectableMessage({
    super.key,
    required this.selection,
    required this.item,
    required this.tile,
  });

  final MessageSelectionController selection;
  final TimelineItem item;
  final Widget tile;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: selection,
    child: tile,
    builder: (context, tile) {
      if (!selection.active) return tile!;
      final selectable = forwardableText(item) != null;
      return InkWell(
        onTap: selectable ? () => selection.toggle(item) : null,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Checkbox(
              value: selection.contains(item.id),
              onChanged: selectable ? (_) => selection.toggle(item) : null,
            ),
            Expanded(child: AbsorbPointer(child: tile!)),
          ],
        ),
      );
    },
  );
}
