// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/server_path.dart';
import 'project_icon_view.dart';
import 'session_state_icon.dart';

/// The width of the accent that marks the selected project or highlighted row.
const _accentWidth = 3.0;

/// Below this width a project row drops its folder, so the name
/// and the path keep the space that is left.
const _iconsMinWidth = 48.0;

/// The width a needs-you mark takes before the name.
const _markWidth = 20.0;

/// Below this row width a count is capped, and leaves for a needs-you mark.
const _countMinWidth = 200.0;

/// Below this row width the chevron goes too, leaving the name, the count
/// and the menu.
const _chevronMinWidth = 160.0;

/// A row of the session list's continuous surface: no card or row-wide
/// fill, only a thin accent along the start edge while [selected].
class AccentedRow extends StatelessWidget {
  const AccentedRow({super.key, required this.selected, required this.child});

  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: BorderDirectional(
        start: BorderSide(
          width: _accentWidth,
          color: selected
              ? Theme.of(context).colorScheme.primary
              : Colors.transparent,
        ),
      ),
    ),
    child: child,
  );
}

/// A server path on one line that keeps its trailing folders: a path too
/// long for the row loses its start behind an ellipsis. Paths are always
/// left to right, so their separators do not reorder in a right-to-left
/// locale; a screen reader reads the whole path.
class StartEllipsisPath extends StatelessWidget {
  const StartEllipsisPath(this.path, {super.key, this.style});

  final String path;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(this.style);
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        bool fits(String text) {
          final painter = TextPainter(
            text: TextSpan(text: text, style: style),
            textDirection: TextDirection.ltr,
            textScaler: scaler,
            maxLines: 1,
          )..layout();
          final fit = painter.width <= width;
          painter.dispose();
          return fit;
        }

        var shown = path;
        if (width.isFinite && !fits(path)) {
          final characters = path.characters.toList();
          // The fewest leading characters to drop for the rest to fit.
          var low = 1;
          var high = characters.length;
          while (low < high) {
            final middle = (low + high) ~/ 2;
            if (fits('…${characters.sublist(middle).join()}')) {
              high = middle;
            } else {
              low = middle + 1;
            }
          }
          shown = '…${characters.sublist(low).join()}';
        }
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            shown,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.clip,
            textDirection: TextDirection.ltr,
            style: style,
            semanticsLabel: path,
          ),
        );
      },
    );
  }
}

/// An entry of a project's menu, above the one that closes the project.
typedef ProjectRowAction = ({
  String key,
  IconData icon,
  String label,
  VoidCallback onTap,
});

/// One open project of the server: its name, its path, how many
/// conversations it holds and the menu that manages and closes it.
///
/// A tap shows the project; on the shown project it folds and unfolds its
/// conversations instead. The menu, its trailing button, a long press, a
/// secondary click, the Menu key, Shift+F10 or the semantic action only
/// open the menu; they never switch to the project.
class ProjectContextRow extends StatefulWidget {
  const ProjectContextRow({
    super.key,
    required this.directory,
    this.icon,
    required this.active,
    required this.count,
    required this.complete,
    this.needsYou = false,
    required this.compact,
    required this.onTap,
    required this.onClose,
    this.actions = const [],
    bool? expanded,
  }) : expanded = expanded ?? active;

  final String directory;
  final Uri? icon;
  final bool active;

  /// Whether the project's conversations show below it, which points its
  /// chevron up.
  final bool expanded;

  /// The conversations last read for the project, or null before a read.
  final int? count;

  /// Whether [count] is all of them, not only the first page.
  final bool complete;

  /// Whether a conversation of the project waits for the user and no row says
  /// so (#687).
  final bool needsYou;

  /// Touch spacing for a compact window, denser rows beside the chat.
  final bool compact;
  final VoidCallback? onTap;
  final VoidCallback? onClose;

  /// What the server lets the user manage for the project (#680).
  final List<ProjectRowAction> actions;

  @override
  State<ProjectContextRow> createState() => _ProjectContextRowState();
}

class _ProjectContextRowState extends State<ProjectContextRow> {
  final _menu = GlobalKey<PopupMenuButtonState<VoidCallback>>();

  void _openMenu() => _menu.currentState?.showButtonMenu();

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final directory = widget.directory;
    final name = serverPathName(directory);
    final count = widget.count;
    final menuSize = widget.compact ? 40.0 : 32.0;
    return AccentedRow(
      selected: widget.active,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapUp: (_) => _openMenu(),
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.contextMenu): _openMenu,
            const SingleActivator(LogicalKeyboardKey.f10, shift: true):
                _openMenu,
          },
          child: Semantics(
            selected: widget.active,
            // Only the shown project folds; the others never claim a state.
            expanded: widget.active ? widget.expanded : null,
            // Each entry of the menu, so the action does what it says.
            customSemanticsActions: {
              for (final action in widget.actions)
                CustomSemanticsAction(label: action.label): action.onTap,
              CustomSemanticsAction(label: l10n.chatCloseProject(name)):
                  ?widget.onClose,
            },
            child: InkWell(
              key: ValueKey('project-context-$directory'),
              onTap: widget.onTap,
              onLongPress: _openMenu,
              child: LayoutBuilder(
                builder: (context, rowConstraints) => Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    12,
                    widget.compact ? 10 : 6,
                    4,
                    widget.compact ? 10 : 6,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // v1: chat_page_scaffold.dart project group row
                            // (folder beside the name); the path keeps the full
                            // width below, so its trailing folders stay visible.
                            LayoutBuilder(
                              builder: (context, constraints) => Row(
                                children: [
                                  if (constraints.maxWidth >=
                                      _iconsMinWidth +
                                          (widget.needsYou
                                              ? _markWidth
                                              : 0)) ...[
                                    ProjectIconView(
                                      source: widget.icon,
                                      color: widget.active
                                          ? theme.colorScheme.primary
                                          : null,
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                  if (widget.needsYou)
                                    SessionStateIcon.project(directory),
                                  Expanded(
                                    child: Text(
                                      name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                            color: widget.active
                                                ? theme.colorScheme.primary
                                                : null,
                                            fontWeight: widget.active
                                                ? FontWeight.w600
                                                : null,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            StartEllipsisPath(
                              directory,
                              key: ValueKey('project-path-$directory'),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (count != null &&
                          !(widget.needsYou &&
                              rowConstraints.maxWidth < _countMinWidth))
                        Padding(
                          padding: const EdgeInsetsDirectional.only(start: 8),
                          child: ConstrainedBox(
                            // A narrow row caps the count, so three digits at 2x
                            // cannot push the menu out; wider rows keep it whole.
                            // A marked row leaves the name room for the mark.
                            constraints: BoxConstraints(
                              maxWidth: widget.needsYou
                                  ? rowConstraints.maxWidth - _chevronMinWidth
                                  : rowConstraints.maxWidth < _countMinWidth
                                  ? 40
                                  : double.infinity,
                            ),
                            child: Text(
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              widget.complete ? '$count' : '$count+',
                              key: ValueKey('project-count-$directory'),
                              semanticsLabel: widget.complete
                                  ? l10n.projectsSessionCount(count)
                                  : l10n.projectsSessionCountAtLeast(count),
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      // Centered on the whole row, beside the count; up while
                      // the conversations show below.
                      if (rowConstraints.maxWidth >= _chevronMinWidth)
                        Icon(
                          widget.expanded
                              ? Symbols.expand_less
                              : Symbols.expand_more,
                          key: ValueKey('project-chevron-$directory'),
                        ),
                      PopupMenuButton<VoidCallback>(
                        key: _menu,
                        tooltip: widget.actions.isEmpty
                            ? l10n.chatCloseProject(name)
                            : l10n.sessionsActionsMenu,
                        padding: EdgeInsets.zero,
                        style: IconButton.styleFrom(
                          fixedSize: Size.square(menuSize),
                          minimumSize: Size.square(menuSize),
                          padding: EdgeInsets.zero,
                        ),
                        iconSize: widget.compact ? 22 : 18,
                        icon: const Icon(Symbols.more_vert),
                        onSelected: (chosen) => chosen(),
                        itemBuilder: (context) => [
                          for (final action in widget.actions)
                            PopupMenuItem<VoidCallback>(
                              key: ValueKey('project-${action.key}-$directory'),
                              value: action.onTap,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(action.icon, size: 18),
                                  const SizedBox(width: 8),
                                  Flexible(child: Text(action.label)),
                                ],
                              ),
                            ),
                          PopupMenuItem<VoidCallback>(
                            key: ValueKey('project-close-$directory'),
                            value: () => widget.onClose?.call(),
                            enabled: widget.onClose != null,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Symbols.close,
                                  size: 18,
                                  color: theme.colorScheme.error,
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    l10n.chatCloseProject(name),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: theme.colorScheme.error,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
