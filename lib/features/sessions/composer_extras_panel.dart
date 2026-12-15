import 'dart:math';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/layout/window_size_class.dart';
import '../../shared/sessions/quick_reply.dart';
import 'composer_extras.dart';

enum ComposerAttachChoice { image, file, audio, location }

/// What the panel shows of the user's quick replies, and what it asks for.
final class QuickRepliesView {
  const QuickRepliesView({
    required this.replies,
    required this.shown,
    required this.onShown,
    required this.onUse,
    required this.onEdit,
    required this.onNew,
    this.unreadable = false,
    this.full = false,
    this.busy = false,
    this.canSwitch = true,
  });

  /// Those of this project and of every project, in the order made.
  final List<QuickReply> replies;
  final bool shown;
  final ValueChanged<bool> onShown;
  final ValueChanged<QuickReply> onUse;
  final ValueChanged<QuickReply> onEdit;
  final VoidCallback onNew;
  final bool unreadable;
  final bool full;
  final bool busy;

  /// Whether this conversation can change its agent and model.
  final bool canSwitch;
}

/// The + panel (#620): what can be attached and, beside it, the quick
/// replies once the user shows them. On a compact window the attachments
/// then shrink to their icons, which leaves the replies the width.
class ComposerExtrasPanel extends StatelessWidget {
  const ComposerExtrasPanel({
    super.key,
    required this.controller,
    required this.room,
    required this.onAttach,
    this.supportsAudio = true,
    this.replies,
  });

  final ComposerExtrasController controller;
  final Size room;
  final ValueChanged<ComposerAttachChoice> onAttach;
  final bool supportsAudio;

  /// Null where quick replies are not kept: attachments only.
  final QuickRepliesView? replies;

  static const maxWidth = 560.0;

  /// The list is searched only once it is longer than this.
  static const searchAbove = 8;

  /// Between the sharp corners of a menu and the round ones of a card.
  static const radius = BorderRadius.all(Radius.circular(10));
  static const itemRadius = BorderRadius.all(Radius.circular(8));

  static const _rail = 56.0;
  static const _row = 48.0;
  static const _pad = 6.0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final scheme = Theme.of(context).colorScheme;
    final replies = this.replies;
    final shown = replies?.shown ?? false;
    final attach = [
      (ComposerAttachChoice.image, Symbols.image, l10n.composerAttachImage),
      (ComposerAttachChoice.file, Symbols.draft, l10n.composerAttachFile),
      if (supportsAudio)
        (
          ComposerAttachChoice.audio,
          Symbols.audio_file,
          l10n.composerAttachAudio,
        ),
      (
        ComposerAttachChoice.location,
        Symbols.location_on,
        l10n.composerAttachLocation,
      ),
    ];
    final labels = min(
      room.width,
      64 + MediaQuery.textScalerOf(context).scale(164),
    );
    final narrow =
        shown &&
        (context.windowSizeClass.isCompact || room.width < labels + 240);
    final column = narrow ? _rail : labels;
    final width = !shown
        ? column
        : narrow
        ? room.width
        : min(maxWidth, room.width);

    final matches = [
      if (replies != null && shown)
        for (final reply in replies.replies)
          if (reply.matchesQuery(controller.query)) reply,
    ];
    final searches = (replies?.replies.length ?? 0) > searchAbove;
    final canAdd = replies != null && !replies.unreadable && !replies.full;
    controller.entries = shown
        ? [
            for (final reply in matches) () => replies!.onUse(reply),
            if (canAdd) replies.onNew,
          ]
        : [
            for (final (choice, _, _) in attach) () => onAttach(choice),
            if (replies != null) () => replies.onShown(true),
          ];

    final left =
        attach.length * _row + (replies == null ? 0 : _row + 9) + 2 * _pad;
    final right = !shown
        ? 0.0
        : (searches ? 56 : 0) +
              max(1, replies!.replies.length) * _row +
              9 +
              _row +
              2 * _pad;
    final height = min(room.height, max(left, right));

    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Material(
        key: const ValueKey('composer-extras'),
        color: scheme.surfaceContainer,
        elevation: 3,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: scheme.outlineVariant),
        ),
        child: SizedBox(
          width: width,
          height: height,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: _pad),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: shown ? column : width - 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: ListView(
                          padding: const EdgeInsets.symmetric(horizontal: _pad),
                          children: [
                            for (final (i, (choice, icon, label))
                                in attach.indexed)
                              _Tile(
                                key: ValueKey('composer-attach-${choice.name}'),
                                icon: icon,
                                label: label,
                                iconOnly: narrow,
                                active: !shown && controller.active == i,
                                onHover: shown
                                    ? null
                                    : (over) =>
                                          controller.hover(over ? i : null),
                                onTap: () => onAttach(choice),
                              ),
                          ],
                        ),
                      ),
                      if (replies != null) ...[
                        const Divider(height: 9, indent: 10, endIndent: 10),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: _pad),
                          child: _Tile(
                            key: const ValueKey('composer-quick-replies'),
                            icon: Symbols.bolt,
                            label: l10n.quickReplies,
                            iconOnly: narrow,
                            selected: shown,
                            active:
                                !shown && controller.active == attach.length,
                            onHover: shown
                                ? null
                                : (over) => controller.hover(
                                    over ? attach.length : null,
                                  ),
                            onTap: () => replies.onShown(!shown),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (shown) ...[
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: _Replies(
                      controller: controller,
                      view: replies!,
                      matches: matches,
                      searches: searches,
                      canAdd: canAdd,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One thing to attach, or the switch of the list.
class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.icon,
    required this.label,
    required this.iconOnly,
    required this.active,
    required this.onTap,
    this.onHover,
    this.selected,
  });

  final IconData icon;
  final String label;
  final bool iconOnly;
  final bool active;

  /// Set for a switch: whether it is on.
  final bool? selected;
  final VoidCallback onTap;
  final ValueChanged<bool>? onHover;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final on = selected ?? false;
    final color = on ? scheme.onPrimary : scheme.onSurface;
    final tile = Semantics(
      button: true,
      toggled: selected,
      label: iconOnly ? label : null,
      child: Material(
        color: on
            ? scheme.primary
            : selected != null || active
            ? scheme.secondaryContainer
            : Colors.transparent,
        borderRadius: ComposerExtrasPanel.itemRadius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onHover: onHover,
          child: SizedBox(
            height: ComposerExtrasPanel._row,
            child: iconOnly
                ? Icon(icon, size: 22, color: color)
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        Icon(
                          icon,
                          size: 22,
                          color: on ? color : scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(
                              context,
                            ).textTheme.bodyLarge?.copyWith(color: color),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
    return iconOnly
        ? Tooltip(message: label, excludeFromSemantics: true, child: tile)
        : tile;
  }
}

class _Replies extends StatefulWidget {
  const _Replies({
    required this.controller,
    required this.view,
    required this.matches,
    required this.searches,
    required this.canAdd,
  });

  final ComposerExtrasController controller;
  final QuickRepliesView view;
  final List<QuickReply> matches;
  final bool searches;
  final bool canAdd;

  @override
  State<_Replies> createState() => _RepliesState();
}

class _RepliesState extends State<_Replies> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(_Replies old) {
    super.didUpdateWidget(old);
    final active = widget.controller.active;
    if (!widget.controller.byKey ||
        active == null ||
        active >= widget.matches.length) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      // Only as far as the row needs to be whole in view.
      const row = ComposerExtrasPanel._row;
      final top = active * row;
      final lowest = top + row - position.viewportDimension;
      final wanted = min(top, max(position.pixels, lowest));
      _scroll.jumpTo(min(max(0.0, wanted), position.maxScrollExtent));
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final controller = widget.controller;
    final view = widget.view;
    final matches = widget.matches;
    final note = view.unreadable
        ? l10n.quickRepliesUnreadable
        : view.replies.isEmpty
        ? l10n.quickRepliesEmpty
        : matches.isEmpty
        ? l10n.searchableDropdownEmptyText
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.searches)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
            child: SizedBox(
              height: 48,
              child: TextField(
                key: const ValueKey('quick-replies-search'),
                focusNode: controller.search,
                onChanged: controller.searchFor,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: l10n.quickRepliesSearch,
                  prefixIcon: const Icon(Symbols.search, size: 20),
                  border: const OutlineInputBorder(
                    borderRadius: ComposerExtrasPanel.itemRadius,
                  ),
                ),
              ),
            ),
          ),
        Expanded(
          child: note != null
              ? Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      note,
                      key: const ValueKey('quick-replies-note'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.symmetric(
                    horizontal: ComposerExtrasPanel._pad,
                  ),
                  itemExtent: ComposerExtrasPanel._row,
                  itemCount: matches.length,
                  itemBuilder: (context, index) => _ReplyRow(
                    key: ValueKey('quick-reply-${matches[index].id}'),
                    reply: matches[index],
                    active: controller.active == index,
                    canSwitch: view.canSwitch,
                    onHover: (over) => controller.hover(over ? index : null),
                    onTap: view.busy ? null : () => view.onUse(matches[index]),
                    onEdit: () => view.onEdit(matches[index]),
                  ),
                ),
        ),
        const Divider(height: 9, indent: 10, endIndent: 10),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: ComposerExtrasPanel._pad,
          ),
          child: Tooltip(
            message: view.full ? l10n.quickRepliesFull : '',
            child: Material(
              color: widget.canAdd && controller.active == matches.length
                  ? theme.colorScheme.secondaryContainer
                  : Colors.transparent,
              borderRadius: ComposerExtrasPanel.itemRadius,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const ValueKey('quick-replies-new'),
                onTap: widget.canAdd ? view.onNew : null,
                child: SizedBox(
                  height: ComposerExtrasPanel._row,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(
                      children: [
                        Icon(
                          Symbols.add,
                          size: 20,
                          color: widget.canAdd
                              ? theme.colorScheme.primary
                              : theme.disabledColor,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            l10n.quickRepliesNew,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: widget.canAdd
                                  ? theme.colorScheme.primary
                                  : theme.disabledColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// One reply on one line. Its icons say what a tap does in this conversation.
class _ReplyRow extends StatelessWidget {
  const _ReplyRow({
    super.key,
    required this.reply,
    required this.active,
    required this.canSwitch,
    required this.onHover,
    required this.onTap,
    required this.onEdit,
  });

  final QuickReply reply;
  final bool active;
  final bool canSwitch;
  final ValueChanged<bool> onHover;
  final VoidCallback? onTap;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final switches = reply.selection != null;
    final insertsOnly = switches && !canSwitch;
    Widget mark(IconData icon, String meaning, {Color? color}) => Padding(
      padding: const EdgeInsetsDirectional.only(start: 8),
      child: Tooltip(
        message: meaning,
        child: Icon(
          icon,
          size: 18,
          color: color ?? scheme.onSurfaceVariant,
          semanticLabel: meaning,
        ),
      ),
    );
    return Semantics(
      button: true,
      customSemanticsActions: {
        CustomSemanticsAction(label: l10n.quickReplyEdit): onEdit,
      },
      child: Material(
        color: active ? scheme.secondaryContainer : Colors.transparent,
        borderRadius: ComposerExtrasPanel.itemRadius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onEdit,
          onHover: onHover,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                if (reply.project == null)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: Icon(
                      Symbols.public,
                      size: 16,
                      color: scheme.onSurfaceVariant,
                      semanticLabel: l10n.quickReplyAllProjects,
                    ),
                  ),
                Expanded(
                  child: Text(
                    reply.label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge,
                  ),
                ),
                if (switches)
                  mark(
                    Symbols.tune,
                    insertsOnly
                        ? l10n.quickReplyInsertsOnly
                        : l10n.quickReplySwitches,
                    color: insertsOnly ? theme.disabledColor : null,
                  ),
                if (reply.sendsItself && !insertsOnly)
                  mark(
                    Symbols.send,
                    l10n.quickReplySendsItself,
                    color: scheme.primary,
                  ),
                if (active)
                  IconButton(
                    key: const ValueKey('quick-reply-edit'),
                    tooltip: l10n.quickReplyEdit,
                    visualDensity: VisualDensity.compact,
                    onPressed: onEdit,
                    icon: const Icon(Symbols.edit, size: 18),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
