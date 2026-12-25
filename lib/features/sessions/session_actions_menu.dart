import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../app/attention_controller.dart';
import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/session_actions.dart';
import '../../shared/sessions/session_catalog_source.dart';
import '../../shared/sessions/session_title.dart';
import '../../shared/widgets/app_snack_bar.dart';
import 'project_contexts_controller.dart';
import 'session_move.dart';
import 'session_mute.dart';
import 'session_tabs_controller.dart';
import 'sessions_controller.dart';
import 'sessions_page.dart' show sessionCatalogFailureText;

/// The actions one session row offers.
enum SessionRowAction {
  history,
  pin,
  unpin,
  mute,
  unmute,
  markViewed,
  rename,
  suggestTitle,
  fork,
  move,
  delete,
  changeIcon,
  closeProject,
}

/// The overflow control of a session row.
///
/// The native entries follow the harness's own capabilities: an action it
/// lacks is left out, and one it has but cannot run now, or that the current
/// rows cannot answer for, is disabled with its reason.
class SessionActionsMenu extends StatefulWidget {
  const SessionActionsMenu({
    required this.controller,
    required this.row,
    this.menuKey,
    this.menuController,
    this.menuFocusNode,
    this.anchorBeforeCloseProject = const [],
    this.onHistory,
    this.historyEnabled = true,
    this.pinned = false,
    this.onPin,
    this.onChangeIcon,
    this.onCloseProject,
    this.closeProjectLabel,
    this.closeProjectReason,
    this.child,
    this.offset = Offset.zero,
    this.commands = true,
    this.buttonSize,
    this.containerKey,
    super.key,
  });

  final SessionsController controller;
  final SessionSummary row;

  /// The key of the popup, so the row's own gestures open the same menu.
  final GlobalKey<PopupMenuButtonState>? menuKey;

  /// When present, renders the same entries as a Material cascading menu.
  final MenuController? menuController;

  /// Focus node attached to [MenuAnchor.childFocusNode] so keyboard dismissal
  /// and traversal work without autofocusing a [MenuItemButton] (whose focus
  /// loss on submenu open calls `closeChildren()`).
  final FocusNode? menuFocusNode;

  /// Extra cascading entries inserted before the destructive project action.
  final List<Widget> anchorBeforeCloseProject;

  /// Opens the session's read-only history, the entry the row offers beside
  /// opening the session itself. Null leaves the entry out.
  final VoidCallback? onHistory;
  final bool historyEnabled;

  /// Whether the row is pinned in its project, and the local pin toggle;
  /// a null [onPin] leaves the entry out, as a row outside a project
  /// context has nothing to be pinned in.
  final bool pinned;
  final ValueChanged<bool>? onPin;
  final VoidCallback? onChangeIcon;
  final VoidCallback? onCloseProject;
  final String? closeProjectLabel;
  final String? closeProjectReason;
  final Widget? child;
  final Offset offset;

  /// A square button of this size instead of the default 48 dp, as the
  /// project row's menu: 40 on a phone and 32 beside the chat (#534).
  final double? buttonSize;

  /// Overrides the outer key when another visible surface can already own the
  /// session-row key, such as the tabs-off toolbar title beside the sidebar.
  final Key? containerKey;

  /// Whether the server commands are offered; without them the menu holds
  /// only its local entries. Each runs only while the row is current; see
  /// [SessionsController.rowCurrent].
  final bool commands;

  @override
  State<SessionActionsMenu> createState() => _SessionActionsMenuState();
}

class _SessionActionsMenuState extends State<SessionActionsMenu> {
  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final controller = widget.controller;
    final row = widget.row;
    final support = controller.actionSupport;
    final pending = controller.actionPending(row.info.ref);
    final listCurrent = controller.rowCurrent(row.info.ref);
    // The menu stays usable while a re-read is pending; the dispatch refuses
    // a row that a pending change may have outdated.
    final enabled = support.available && listCurrent && !pending;
    final reason = _reasonText(
      l10n,
      support.reason,
      listCurrent: listCurrent,
      pending: pending,
      failure: controller.lists(row.info.ref)
          ? controller.failure
          : controller.contextsFailing
          ? SessionCatalogFailure.unavailable
          : null,
    );
    final unread = controller.viewState(row) == SessionViewState.unread;
    // A sub-agent follows its conversation, which is what is muted.
    final muted = row.info.lineage.parent == null
        ? watchSessionMuted(context, row.info.ref)
        : null;
    final entries = _entries(
      l10n,
      row: row,
      muted: muted,
      unread: unread,
      enabled: enabled,
      reason: reason,
    );
    final menuController = widget.menuController;
    final Widget menu;
    if (menuController != null) {
      final children = <Widget>[];
      var hasCloseProject = false;
      for (final entry in entries) {
        switch (entry) {
          case _ActionDivider():
            children.add(const Divider(height: 1));
          case _ActionItem():
            if (entry.action == SessionRowAction.closeProject) {
              hasCloseProject = true;
              children.addAll(widget.anchorBeforeCloseProject);
            }
            children.add(
              MenuItemButton(
                key: entry.key,
                onPressed: entry.enabled
                    ? () => unawaited(_run(context, entry.action))
                    : null,
                child: _item(
                  entry.icon,
                  entry.label,
                  destructive: entry.destructive,
                ),
              ),
            );
        }
      }
      if (!hasCloseProject) {
        children.addAll(widget.anchorBeforeCloseProject);
      }
      menu = MenuAnchor(
        controller: menuController,
        childFocusNode: widget.menuFocusNode,
        consumeOutsideTap: true,
        crossAxisUnconstrained: false,
        menuChildren: children,
        child: widget.child,
      );
    } else {
      menu = PopupMenuButton<SessionRowAction>(
        key: widget.menuKey,
        icon: widget.child == null ? const Icon(Symbols.more_vert) : null,
        offset: widget.offset,
        padding: widget.buttonSize == null
            ? const EdgeInsets.all(8)
            : EdgeInsets.zero,
        style: switch (widget.buttonSize) {
          final size? => IconButton.styleFrom(
            fixedSize: Size.square(size),
            minimumSize: Size.square(size),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          null => null,
        },
        iconSize: switch (widget.buttonSize) {
          final size? => size >= 40 ? 22 : 18,
          null => null,
        },
        tooltip: l10n.sessionsActionsMenu,
        enabled: !pending || widget.onChangeIcon != null || muted != null,
        onSelected: (action) => _run(context, action),
        itemBuilder: (context) => [
          for (final entry in entries)
            switch (entry) {
              _ActionDivider() => const PopupMenuDivider(),
              _ActionItem() => PopupMenuItem<SessionRowAction>(
                key: entry.key,
                value: entry.action,
                enabled: entry.enabled,
                child: _item(
                  entry.icon,
                  entry.label,
                  destructive: entry.destructive,
                ),
              ),
            },
        ],
        child: widget.child,
      );
    }
    return KeyedSubtree(
      key:
          widget.containerKey ??
          ValueKey('session-actions-${row.info.ref.storageKey}'),
      child: menu,
    );
  }

  List<_ActionEntry> _entries(
    V2Localizations l10n, {
    required SessionSummary row,
    required bool? muted,
    required bool unread,
    required bool enabled,
    required String? reason,
  }) => [
    if (widget.onHistory != null)
      _ActionItem(
        key: ValueKey('history-open-${row.info.ref.storageKey}'),
        action: SessionRowAction.history,
        icon: Symbols.history,
        label: Text(l10n.historyOpen),
        enabled: widget.historyEnabled,
      ),
    if (widget.onPin != null)
      _ActionItem(
        key: ValueKey('session-pin-${row.info.ref.storageKey}'),
        action: widget.pinned ? SessionRowAction.unpin : SessionRowAction.pin,
        icon: Symbols.push_pin,
        label: Text(widget.pinned ? l10n.sessionUnpin : l10n.sessionPin),
      ),
    if (muted != null)
      _ActionItem(
        key: ValueKey('session-mute-${row.info.ref.storageKey}'),
        action: muted ? SessionRowAction.unmute : SessionRowAction.mute,
        icon: muted ? Symbols.notifications : Symbols.notifications_off,
        label: Text(
          muted
              ? l10n.sessionUnmuteNotifications
              : l10n.sessionMuteNotifications,
        ),
      ),
    if (unread && widget.commands)
      _ActionItem(
        action: SessionRowAction.markViewed,
        icon: Symbols.visibility,
        label: _label(l10n.sessionsActionMarkViewed, reason),
        enabled: enabled,
      ),
    if (widget.commands) ...[
      if (widget.controller.offersAction(SessionActionCapabilities.rename))
        _ActionItem(
          action: SessionRowAction.rename,
          icon: Symbols.edit,
          label: _label(l10n.sessionsActionRename, reason),
          enabled: enabled,
        ),
      if (widget.controller.offersAction(SessionTitleCapabilities.regenerate))
        if (widget.controller.titles.suggesting(row.info.ref))
          _ActionItem(
            key: ValueKey('session-suggest-title-${row.info.ref.storageKey}'),
            action: SessionRowAction.suggestTitle,
            icon: Symbols.auto_awesome,
            label: Text(l10n.sessionsActionSuggestingTitle),
            enabled: false,
          )
        else
          _ActionItem(
            key: ValueKey('session-suggest-title-${row.info.ref.storageKey}'),
            action: SessionRowAction.suggestTitle,
            icon: Symbols.auto_awesome,
            label: _label(l10n.sessionsActionSuggestTitle, reason),
            enabled: enabled,
          ),
      _ActionItem(
        action: SessionRowAction.fork,
        icon: Symbols.call_split,
        label: _label(l10n.sessionsActionFork, reason),
        enabled: enabled,
      ),
      if (row.info.lineage.parent == null &&
          offersSessionMove(
            widget.controller,
            context.read<ProjectContextsController?>(),
            row.info.ref,
          ))
        _ActionItem(
          key: ValueKey('session-move-${row.info.ref.storageKey}'),
          action: SessionRowAction.move,
          icon: Symbols.drive_file_move,
          label: _label(
            l10n.sessionMoveAction,
            widget.controller.moves.moving(row.info.ref)
                ? l10n.sessionMoveMoving
                : reason,
          ),
          enabled: enabled && !widget.controller.moves.moving(row.info.ref),
        ),
      if (widget.controller.offersAction(SessionActionCapabilities.delete))
        _ActionItem(
          action: SessionRowAction.delete,
          icon: Symbols.delete,
          label: _label(l10n.sessionsActionDelete, reason, destructive: true),
          enabled: enabled,
          destructive: true,
        ),
    ],
    if (widget.onChangeIcon != null) ...[
      const _ActionDivider(),
      _ActionItem(
        action: SessionRowAction.changeIcon,
        icon: Symbols.category,
        label: Text(l10n.sessionTabChangeIconAction),
      ),
    ],
    if (widget.closeProjectLabel case final label?)
      _ActionItem(
        action: SessionRowAction.closeProject,
        icon: Symbols.close,
        label: _label(label, widget.closeProjectReason, destructive: true),
        enabled:
            widget.onCloseProject != null && widget.closeProjectReason == null,
        destructive: true,
      ),
  ];

  /// The reason an entry is not available, as the plan's controls say.
  String? _reasonText(
    V2Localizations l10n,
    SessionActionReason reason, {
    required bool listCurrent,
    required bool pending,
    SessionCatalogFailure? failure,
  }) {
    // A failed read says what failed; only a list that is catching up
    // promises the sync (#532).
    if (!listCurrent) {
      return failure == null
          ? l10n.sessionsActionUnavailableList
          : sessionCatalogFailureText(l10n, failure);
    }
    if (pending) return l10n.sessionsActionUnavailableBusy;
    return switch (reason) {
      SessionActionReason.none => null,
      SessionActionReason.versionUnverified =>
        l10n.sessionsActionUnavailableVersion,
      SessionActionReason.unsupportedPlatform =>
        l10n.sessionsActionUnavailablePlatform,
      SessionActionReason.authenticationRequired =>
        l10n.sessionsActionUnavailableAuth,
      SessionActionReason.unavailable => l10n.sessionsActionUnavailableServer,
      SessionActionReason.listNotCurrent => l10n.sessionsActionUnavailableList,
      SessionActionReason.commandInFlight => l10n.sessionsActionUnavailableBusy,
      SessionActionReason.noIdleMarker => l10n.sessionsActionUnavailableMarker,
    };
  }

  /// The glyph of an entry comes first, in the destructive color when it
  /// removes something, as the legacy menu shows it.
  Widget _item(IconData icon, Widget label, {bool destructive = false}) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(
        icon,
        color: destructive ? Theme.of(context).colorScheme.error : null,
      ),
      const SizedBox(width: 8),
      Flexible(child: label),
    ],
  );

  Widget _label(String title, String? reason, {bool destructive = false}) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: destructive
                ? Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  )
                : null,
          ),
          if (reason != null)
            Text(
              reason,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      );

  Future<void> _run(BuildContext context, SessionRowAction action) async {
    final controller = widget.controller;
    final row = widget.row;
    // Taken before any wait: a deleted row's menu leaves with it.
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.v2L10n;
    final failed = l10n.sessionsActionFailed;
    SessionActionOutcome? outcome;
    switch (action) {
      case SessionRowAction.history:
        widget.onHistory?.call();
      case SessionRowAction.pin:
        widget.onPin?.call(true);
      case SessionRowAction.unpin:
        widget.onPin?.call(false);
      case SessionRowAction.mute:
        await setSessionMuted(context, row.info.ref, muted: true);
      case SessionRowAction.unmute:
        await setSessionMuted(context, row.info.ref, muted: false);
      case SessionRowAction.markViewed:
        outcome = await controller.markViewed(row);
      case SessionRowAction.rename:
        final title = await _askTitle(context);
        if (title == null) return;
        // The title can have been renewed while the dialog was open.
        final info = (controller.findSession(row.info.ref) ?? row).info;
        // Saved as it was, it is no rename, but it is now a chosen title, also
        // while the last renewal is under way.
        if (title == info.title.trim() && !(info.titleMark?.renews ?? false)) {
          return;
        }
        outcome = await controller.rename(row, title);
      case SessionRowAction.suggestTitle:
        // A new title just appears; only an answer without one is told.
        showAppSnackBar(messenger, l10n.sessionsActionSuggestingTitle);
        switch (await controller.titles.suggest(row)) {
          case SessionTitleOutcome.changed:
            break;
          case SessionTitleOutcome.unchanged:
            showAppSnackBar(messenger, l10n.sessionsTitleUnchanged);
          case SessionTitleOutcome.uncertain:
            showAppSnackBar(messenger, l10n.sessionsTitleUncertain);
          case SessionTitleOutcome.rejected ||
              SessionTitleOutcome.closed ||
              SessionTitleOutcome.unavailable:
            showAppSnackBar(messenger, failed);
        }
      case SessionRowAction.fork:
        outcome = await controller.fork(row);
      case SessionRowAction.move:
        // It says how it ended by itself.
        await moveSession(
          context,
          catalog: controller,
          contexts: context.read<ProjectContextsController>(),
          ref: row.info.ref,
          from: row.info.project?.canonicalDirectory,
        );
      case SessionRowAction.delete:
        final tabs = context.read<SessionTabsController?>();
        final contexts = context.read<ProjectContextsController?>();
        final attention = context.read<AttentionController?>();
        final confirmed = await _confirmDelete(context);
        if (!confirmed) return;
        // An accepted deletion drops the session's tab glyph even when it has
        // no open tab to learn of the deletion.
        outcome = await controller.delete(row);
        if (outcome == SessionActionOutcome.accepted) {
          contexts?.forgetView(row.info.ref);
          await tabs?.forgetIcon(row.info.ref);
          await attention?.forget(row.info.ref);
        }
      case SessionRowAction.changeIcon:
        widget.onChangeIcon?.call();
      case SessionRowAction.closeProject:
        widget.onCloseProject?.call();
    }
    if (outcome == SessionActionOutcome.rejected ||
        outcome == SessionActionOutcome.unavailable) {
      // A tab's or the title's menu opens while the list, which keeps its own
      // notice, is closed.
      showAppSnackBar(messenger, failed);
    }
  }

  /// Asks for the new title. An empty or whitespace title is refused
  /// locally: an endpoint may take it as a request to write one itself.
  Future<String?> _askTitle(BuildContext context) async {
    final title = await showDialog<String>(
      context: context,
      builder: (context) => _RenameDialog(
        row: widget.row,
        previous: widget.controller.titles.previous(widget.row),
      ),
    );
    return title;
  }

  Future<bool> _confirmDelete(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) =>
          _DeleteDialog(controller: widget.controller, row: widget.row),
    );
    return confirmed ?? false;
  }
}

sealed class _ActionEntry {
  const _ActionEntry();
}

final class _ActionDivider extends _ActionEntry {
  const _ActionDivider();
}

final class _ActionItem extends _ActionEntry {
  const _ActionItem({
    required this.action,
    required this.icon,
    required this.label,
    this.key,
    this.enabled = true,
    this.destructive = false,
  });

  final Key? key;
  final SessionRowAction action;
  final IconData icon;
  final Widget label;
  final bool enabled;
  final bool destructive;
}

/// The dialog that asks for a session's new title.
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.row, this.previous});

  final SessionSummary row;

  /// The title before the current one, restored with one tap (#670).
  final String? previous;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _text = TextEditingController(
    text: widget.row.info.title.trim().isEmpty ? '' : widget.row.info.title,
  );

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _text.text.trim();
    if (trimmed.isEmpty) return;
    Navigator.of(context).pop(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.sessionsActionRenameTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _text,
            autofocus: true,
            decoration: InputDecoration(
              labelText: l10n.sessionsActionRenameLabel,
            ),
            onSubmitted: (_) => _submit(),
          ),
          if (widget.previous case final previous?) ...[
            const SizedBox(height: 8),
            Semantics(
              button: true,
              label: l10n.sessionsActionRenameRestore(previous),
              excludeSemantics: true,
              onTap: () => Navigator.of(context).pop(previous),
              child: ListTile(
                key: const ValueKey('session-rename-previous'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Symbols.history),
                title: Text(l10n.sessionsActionRenamePrevious),
                subtitle: Text(
                  previous,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.of(context).pop(previous),
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonCancel),
        ),
        TextButton(
          onPressed: _submit,
          child: Text(l10n.sessionsActionRenameSave),
        ),
      ],
    );
  }
}

/// The confirmation of a delete.
///
/// Where the harness counts the direct children, the cascade warning carries
/// the real number and the delete stays disabled until it is known: the count
/// is not a lock, but the user is told what the endpoint will delete. Where
/// the harness deletes without counting, the warning has no number and nothing
/// is waited for.
class _DeleteDialog extends StatefulWidget {
  const _DeleteDialog({required this.controller, required this.row});

  final SessionsController controller;
  final SessionSummary row;

  @override
  State<_DeleteDialog> createState() => _DeleteDialogState();
}

class _DeleteDialogState extends State<_DeleteDialog> {
  // Read once: a server change under the open dialog must not turn a failed
  // count into one that was never expected. A source that does not say it
  // deletes keeps the strict confirmation.
  late final bool _counts;
  late final bool _stopsTurn;
  int? _children;
  bool _counted = false;

  @override
  void initState() {
    super.initState();
    final offers = widget.controller.offersAction;
    final deletes = offers(SessionActionCapabilities.delete);
    _counts = !deletes || offers(SessionActionCapabilities.countChildren);
    _stopsTurn = !deletes || offers(SessionActionCapabilities.deleteRunning);
    if (_counts) _count();
  }

  Future<void> _count() async {
    final count = await widget.controller.childCount(widget.row);
    if (!mounted) return;
    setState(() {
      _children = count;
      _counted = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final title = widget.row.info.title.trim().isEmpty
        ? l10n.sessionExportUntitled
        : widget.row.info.title;
    final children = _children;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.sessionsActionDeleteTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _stopsTurn
                ? l10n.sessionsActionDeleteBody(title)
                : l10n.sessionsActionDeleteBodyInUse(title),
          ),
          const SizedBox(height: 8),
          if (_counts && !_counted)
            Text(l10n.sessionsActionDeleteCounting)
          else if (children == null)
            Text(l10n.sessionsActionDeleteChildrenUnknown)
          else if (children > 0)
            Text(
              children >= 50
                  ? l10n.sessionsActionDeleteChildrenAtLeast(children)
                  : l10n.sessionsActionDeleteChildren(children),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.commonCancel),
        ),
        TextButton(
          onPressed: !_counts || children != null
              ? () => Navigator.of(context).pop(true)
              : null,
          child: Text(l10n.commonDelete),
        ),
        if (_counts && _counted && children == null)
          TextButton(
            onPressed: () {
              setState(() {
                _counted = false;
                _children = null;
              });
              _count();
            },
            child: Text(l10n.chatRetry),
          ),
      ],
    );
  }
}
