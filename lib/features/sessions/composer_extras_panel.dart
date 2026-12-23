import 'dart:math';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/layout/window_size_class.dart';
import '../../shared/sessions/quick_reply.dart';
import 'composer_extras.dart';
import 'composer_goal.dart';
import 'composer_goal_pane.dart';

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
    this.insertOnly = false,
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

  /// The field holds a shell command: every reply only adds to it.
  final bool insertOnly;
}

/// The + panel (#620): what can be attached and, beside it, the quick
/// replies or the conversation's goal (#641), one at a time, once the user
/// shows them. On a compact window the attachments then shrink to their icons,
/// which leaves them the width.
class ComposerExtrasPanel extends StatelessWidget {
  const ComposerExtrasPanel({
    super.key,
    required this.controller,
    required this.room,
    required this.onAttach,
    this.supportsAudio = true,
    this.supportsAttachments = true,
    this.replies,
    this.goal,
    this.goalOnly = false,
    this.onEarlierPrompts,
  });

  final ComposerExtrasController controller;
  final Size room;
  final ValueChanged<ComposerAttachChoice> onAttach;
  final bool supportsAudio;
  final bool supportsAttachments;

  /// Null where quick replies are not kept: attachments only.
  final QuickRepliesView? replies;

  /// Null where the conversation can have no goal.
  final ComposerGoal? goal;

  /// Nothing can be attached or sent now: the goal alone, to read.
  final bool goalOnly;

  /// Opens the list of the prompts sent before (#676); null with none.
  final VoidCallback? onEarlierPrompts;

  static const maxWidth = 560.0;

  /// The list is searched only once it is longer than this.
  static const searchAbove = 8;

  /// Between the sharp corners of a menu and the round ones of a card.
  static const radius = BorderRadius.all(Radius.circular(10));
  static const itemRadius = BorderRadius.all(Radius.circular(8));

  static const _rail = 56.0;
  static const _row = 48.0;
  static const _pad = 6.0;

  /// What a goal gets to show in before it scrolls.
  static const _goalHeight = 320.0;

  /// What the list needs around its rows: the search, New reply and padding.
  static double _chrome(bool searches) =>
      (searches ? 56 : 0) + 9 + _row + 2 * _pad;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final scheme = Theme.of(context).colorScheme;
    final replies = this.replies;
    final goal = this.goal;
    final goalShown = goal != null && (goalOnly || controller.goalShown);
    final repliesShown = !goalShown && (replies?.shown ?? false);
    final shown = goalShown || repliesShown;
    final attach = supportsAttachments
        ? [
            (
              ComposerAttachChoice.image,
              Symbols.image,
              l10n.composerAttachImage,
            ),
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
          ]
        : const <(ComposerAttachChoice, IconData, String)>[];
    final labels = min(
      room.width,
      64 + MediaQuery.textScalerOf(context).scale(164),
    );
    final narrow =
        shown &&
        (context.windowSizeClass.isCompact || room.width < labels + 240);
    final column = goalOnly
        ? 0.0
        : narrow
        ? _rail
        : labels;
    final width = !shown
        ? column
        : narrow
        ? room.width
        : min(maxWidth, room.width);

    final searches = (replies?.replies.length ?? 0) > searchAbove;
    final matches = [
      if (replies != null && repliesShown)
        for (final reply in replies.replies)
          if (!searches || reply.matchesQuery(controller.query)) reply,
    ];
    final canAdd = replies != null && !replies.unreadable && !replies.full;
    // The replies come first while they show; the rest follows them.
    final tiles = repliesShown ? matches.length + (canAdd ? 1 : 0) : 0;
    void showReplies() {
      controller.showGoal(false);
      if (!replies!.shown || repliesShown) replies.onShown(!repliesShown);
    }

    final switches = [
      if (replies != null)
        (
          key: 'composer-quick-replies',
          icon: Symbols.bolt,
          label: l10n.quickReplies,
          on: repliesShown,
          onTap: showReplies,
        ),
      if (goal != null)
        (
          key: 'composer-goal',
          icon: Symbols.target,
          label: l10n.goalTitle,
          on: goalShown,
          onTap: () => controller.showGoal(!goalShown),
        ),
      if (onEarlierPrompts case final open?)
        (
          key: 'composer-earlier-prompts',
          icon: Symbols.history,
          label: l10n.earlierPrompts,
          // It opens a dialog, so it is never on.
          on: null,
          onTap: open,
        ),
    ];
    controller.entries = [
      if (repliesShown) ...[
        for (final reply in matches) () => replies!.onUse(reply),
        if (canAdd) replies.onNew,
      ],
      if (!goalOnly) ...[
        for (final (choice, _, _) in attach) () => onAttach(choice),
        for (final side in switches) side.onTap,
      ],
    ];

    final left = goalOnly
        ? 0.0
        : attach.length * _row +
              (switches.isEmpty ? 0 : switches.length * _row + 9) +
              2 * _pad;
    final right = goalShown
        ? _goalHeight
        : !shown
        ? 0.0
        : _chrome(searches) + max(1, replies!.replies.length) * _row;
    final height = min(room.height, max(left, right));

    _Tile tile(
      int index, {
      required Key key,
      required IconData icon,
      required String label,
      required VoidCallback onTap,
      bool? selected,
    }) => _Tile(
      key: key,
      icon: icon,
      label: label,
      iconOnly: narrow,
      selected: selected,
      active: controller.active == tiles + index,
      onHover: (over) => controller.hover(over ? tiles + index : null),
      onTap: onTap,
    );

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
                if (!goalOnly)
                  SizedBox(
                    width: shown ? column : width - 2,
                    child: _Ends(
                      // Whole, or scrolled with its end on a short screen.
                      tight: height < left,
                      active: controller.byKey ? controller.active : null,
                      before: tiles,
                      end: [
                        for (final (i, side) in switches.indexed)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: _pad,
                            ),
                            child: tile(
                              attach.length + i,
                              key: ValueKey(side.key),
                              icon: side.icon,
                              label: side.label,
                              selected: side.on,
                              onTap: side.onTap,
                            ),
                          ),
                      ],
                      children: [
                        for (final (i, (choice, icon, label)) in attach.indexed)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: _pad,
                            ),
                            child: tile(
                              i,
                              key: ValueKey('composer-attach-${choice.name}'),
                              icon: icon,
                              label: label,
                              onTap: () => onAttach(choice),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (shown && !goalOnly) const VerticalDivider(width: 1),
                if (goalShown)
                  Expanded(
                    child: ComposerGoalPane(
                      goal: goal,
                      focus: controller.objective,
                      readOnly: goalOnly,
                    ),
                  ),
                if (repliesShown) ...[
                  Expanded(
                    child: _Replies(
                      controller: controller,
                      view: replies!,
                      matches: matches,
                      searches: searches,
                      canAdd: canAdd,
                      tight: height < _chrome(searches) + 2 * _row,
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

/// Rows with [end] kept below them, or all in one scroll when [tight].
class _Ends extends StatefulWidget {
  const _Ends({
    required this.tight,
    required this.active,
    required this.before,
    required this.end,
    required this.children,
  });

  final bool tight;

  /// What the keys are on, counted from the [before] entries listed first.
  final int? active;
  final int before;
  final List<Widget> end;
  final List<Widget> children;

  @override
  State<_Ends> createState() => _EndsState();
}

class _EndsState extends State<_Ends> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(_Ends old) {
    super.didUpdateWidget(old);
    final index = (widget.active ?? -1) - widget.before;
    if (index < 0 || !widget.tight) return;
    _reveal(
      this,
      _scroll,
      index * ComposerExtrasPanel._row +
          (index < widget.children.length ? 0 : 9),
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = [
      ...widget.children,
      if (!widget.tight) const Spacer(),
      if (widget.end.isNotEmpty) ...[
        const Divider(height: 9, indent: 10, endIndent: 10),
        ...widget.end,
      ],
    ];
    return widget.tight
        ? ListView(
            controller: _scroll,
            padding: EdgeInsets.zero,
            children: rows,
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: rows,
          );
  }
}

/// Scrolls, once laid out, only as far as the row at [top] needs to be whole
/// in view.
void _reveal(State state, ScrollController scroll, double top) =>
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!state.mounted || !scroll.hasClients) return;
      final position = scroll.position;
      final lowest =
          top + ComposerExtrasPanel._row - position.viewportDimension;
      final wanted = min(top, max(position.pixels, lowest));
      scroll.jumpTo(min(max(0.0, wanted), position.maxScrollExtent));
    });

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
    required this.tight,
  });

  final ComposerExtrasController controller;
  final QuickRepliesView view;
  final List<QuickReply> matches;
  final bool searches;
  final bool canAdd;

  /// Too short for the search and New reply to stay in place: everything
  /// scrolls together.
  final bool tight;

  @override
  State<_Replies> createState() => _RepliesState();
}

class _RepliesState extends State<_Replies> {
  final _scroll = ScrollController();

  // The search keeps its text, its keyboard and its place as the keyboard it
  // opens takes the room of the list.
  final _searchKey = GlobalKey();
  late final _search = TextEditingController(text: widget.controller.query);

  @override
  void didUpdateWidget(_Replies old) {
    super.didUpdateWidget(old);
    final active = widget.controller.active;
    if (!widget.controller.byKey || active == null) return;
    final count = widget.matches.length;
    // New reply is below the rows; it scrolls only where they all do.
    if (active > count || (active == count && !widget.tight)) return;
    _reveal(
      this,
      _scroll,
      active * ComposerExtrasPanel._row +
          (widget.tight && widget.searches ? 56 : 0) +
          (active == count ? 9 : 0),
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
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
    final search = !widget.searches
        ? null
        : Padding(
            key: _searchKey,
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
            child: SizedBox(
              height: 48,
              child: TextField(
                key: const ValueKey('quick-replies-search'),
                controller: _search,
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
          );
    final message = note == null
        ? null
        : Center(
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
          );
    Widget rowAt(int index) => _ReplyRow(
      key: ValueKey('quick-reply-${matches[index].id}'),
      reply: matches[index],
      active: controller.active == index,
      canSwitch: view.canSwitch,
      insertOnly: view.insertOnly,
      onHover: (over) => controller.hover(over ? index : null),
      onTap: view.busy ? null : () => view.onUse(matches[index]),
      onEdit: () => view.onEdit(matches[index]),
    );
    const divider = Divider(height: 9, indent: 10, endIndent: 10);
    final add = Padding(
      padding: const EdgeInsets.symmetric(horizontal: ComposerExtrasPanel._pad),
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
    );
    const inset = EdgeInsets.symmetric(horizontal: ComposerExtrasPanel._pad);
    const extent = ComposerExtrasPanel._row;
    if (widget.tight) {
      return SingleChildScrollView(
        controller: _scroll,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?search,
            if (message != null)
              SizedBox(height: extent, child: message)
            else
              for (var i = 0; i < matches.length; i++)
                Padding(
                  padding: inset,
                  child: SizedBox(height: extent, child: rowAt(i)),
                ),
            divider,
            add,
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?search,
        Expanded(
          child:
              message ??
              ListView.builder(
                controller: _scroll,
                padding: inset,
                itemExtent: extent,
                itemCount: matches.length,
                itemBuilder: (context, index) => rowAt(index),
              ),
        ),
        divider,
        add,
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
    required this.insertOnly,
    required this.onHover,
    required this.onTap,
    required this.onEdit,
  });

  final QuickReply reply;
  final bool active;
  final bool canSwitch;
  final bool insertOnly;
  final ValueChanged<bool> onHover;
  final VoidCallback? onTap;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final switches = reply.selection != null;
    final insertsOnly = insertOnly || (switches && !canSwitch);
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
                if (reply.sendsItself)
                  mark(
                    Symbols.send,
                    insertsOnly
                        ? l10n.quickReplyInsertsOnly
                        : l10n.quickReplySendsItself,
                    color: insertsOnly ? theme.disabledColor : scheme.primary,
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
