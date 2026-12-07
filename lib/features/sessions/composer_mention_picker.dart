import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../shared/l10n/l10n_context.dart';
import 'composer_completion_controller.dart';
import 'session_command_picker.dart';

/// Bounded `@` mention autocomplete picker above the composer field (#292).
///
/// Displays available file, subagent, and skill suggestions gated by the
/// active harness's capabilities.
class ComposerMentionPicker extends StatefulWidget {
  const ComposerMentionPicker({
    super.key,
    required this.completion,
    this.maxHeight = double.infinity,
  });

  final ComposerCompletionController completion;
  final double maxHeight;

  @override
  State<ComposerMentionPicker> createState() => _ComposerMentionPickerState();
}

class _ComposerMentionPickerState extends State<ComposerMentionPicker> {
  final _scroll = ScrollController();
  final _tileKeys = <String, GlobalKey>{};

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  GlobalKey _keyFor(ComposerMentionSuggestion item) =>
      _tileKeys.putIfAbsent(item.key, GlobalKey.new);

  void _reveal(ComposerMentionSuggestion item) {
    final box = _tileKeys[item.key]?.currentContext?.findRenderObject();
    if (box == null || !_scroll.hasClients) return;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return;
    final position = _scroll.position;
    final top = viewport.getOffsetToReveal(box, 0).offset;
    final bottom = viewport.getOffsetToReveal(box, 1).offset;
    final target = position.pixels
        .clamp(min(bottom, top), max(bottom, top))
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (target != position.pixels) _scroll.jumpTo(target);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.completion,
    builder: (context, _) {
      final items = widget.completion.mentionSuggestions;
      final height = sessionCommandPickerHeight(context, widget.maxHeight);
      if (widget.completion.mentionTrigger == null ||
          items.isEmpty ||
          height == 0) {
        return const SizedBox.shrink();
      }
      final activeIndex = min(
        widget.completion.activeMention,
        items.length - 1,
      );
      final active = items[activeIndex];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reveal(active);
      });
      final l10n = context.v2L10n;
      final scheme = Theme.of(context).colorScheme;
      final textTheme = Theme.of(context).textTheme;
      return TextFieldTapRegion(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Semantics(
            container: true,
            label: l10n.composerMentionsTitle,
            child: Material(
              key: const ValueKey('composer-mention-picker'),
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: height),
                child: ListView(
                  controller: _scroll,
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  children: [
                    for (final item in items)
                      KeyedSubtree(
                        key: _keyFor(item),
                        child: ListTile(
                          key: ValueKey('composer-mention-${item.key}'),
                          dense: true,
                          selected: item.key == active.key,
                          selectedTileColor: scheme.secondaryContainer,
                          contentPadding: const EdgeInsetsDirectional.only(
                            start: 12,
                            end: 8,
                          ),
                          visualDensity: VisualDensity.compact,
                          leading: Icon(
                            switch (item.kind) {
                              MentionKind.file => Icons.description_outlined,
                              MentionKind.agent => Icons.smart_toy_outlined,
                              MentionKind.skill => Icons.auto_awesome_outlined,
                              _ => Icons.alternate_email,
                            },
                            size: 18,
                            color: scheme.onSurfaceVariant,
                          ),
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '@${item.label}',
                                  textDirection: TextDirection.ltr,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                switch (item.kind) {
                                  MentionKind.file =>
                                    l10n.composerMentionsFiles,
                                  MentionKind.agent =>
                                    l10n.composerMentionsAgents,
                                  MentionKind.skill =>
                                    l10n.composerMentionsSkills,
                                  _ => '',
                                },
                                style: textTheme.labelSmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                          subtitle:
                              item.description != null &&
                                  item.description!.isNotEmpty
                              ? Text(
                                  item.description!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                )
                              : null,
                          onTap: () => widget.completion.selectMention(item),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
