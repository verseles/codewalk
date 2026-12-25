import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/server_path.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import 'project_context_list.dart';
import 'project_contexts_controller.dart';

/// The menu entry that opens the worktrees of the project [directory], or
/// null when it has none that can be removed.
ProjectRowAction? worktreesAction(
  BuildContext context,
  ProjectContextsController contexts,
  String directory,
) {
  final profile = contexts.catalog.selectedProfile;
  if (profile == null ||
      contexts.worktrees.removable(profile.id, directory).isEmpty) {
    return null;
  }
  return (
    key: 'worktrees',
    icon: Symbols.account_tree,
    label: context.v2L10n.worktreesTitle,
    onTap: () {
      if (!context.mounted) return;
      unawaited(
        showDialog<void>(
          context: context,
          builder: (_) => WorktreesDialog(
            contexts: contexts,
            profile: profile,
            directory: directory,
          ),
        ),
      );
    },
  );
}

/// The worktrees of one project (#699), to be removed one at a time. Removing
/// deletes the folder on the server, so it is asked first, and once more when
/// only a forced removal would do.
class WorktreesDialog extends StatefulWidget {
  const WorktreesDialog({
    required this.contexts,
    required this.profile,
    required this.directory,
    super.key,
  });

  final ProjectContextsController contexts;
  final EndpointProfile profile;
  final String directory;

  @override
  State<WorktreesDialog> createState() => _WorktreesDialogState();
}

class _WorktreesDialogState extends State<WorktreesDialog> {
  bool _reading = false;
  bool _failed = false;
  String? _removing;
  String? _message;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  bool get _busy => _reading || _removing != null;

  /// The dialog tells of one server; with another selected it does nothing.
  bool get _current =>
      mounted &&
      widget.contexts.catalog.selectedProfile?.sameBinding(widget.profile) ==
          true;

  Future<void> _read({bool rescan = false}) async {
    if (_reading) return;
    setState(() {
      _reading = true;
      _failed = false;
      if (rescan) _message = null;
    });
    final worktrees = widget.contexts.worktrees;
    if (rescan) {
      // Only finds the ones made outside the server; the list is read anyway.
      final id = worktrees.projectId(widget.directory);
      if (id != null && _current) {
        try {
          await worktrees.source?.refreshWorktrees(id);
        } on Object {
          // The list below says whether the server answers.
        }
      }
      if (!mounted) return;
    }
    final read =
        _current &&
        await worktrees.refresh(widget.profile.id, widget.directory);
    if (!mounted) return;
    setState(() {
      _reading = false;
      _failed = !read;
    });
  }

  Future<void> _remove(Worktree tree) async {
    final l10n = context.v2L10n;
    final worktrees = widget.contexts.worktrees;
    final source = worktrees.source;
    final id = worktrees.projectId(widget.directory);
    if (_busy || source == null || id == null || !_current) return;
    final name = serverPathName(tree.directory);
    setState(() {
      _removing = tree.directory;
      _message = null;
    });
    var asked = false;
    String? message;
    try {
      // Read again after each question: a turn can begin while it is open.
      Future<WorktreeUse?> idle() async {
        final use = await source.worktreeUse(tree.directory);
        if (!_current) return null;
        if (use.running == false) return use;
        message = use.running == null
            ? l10n.worktreeRemoveUnchecked
            : l10n.worktreeRemoveRunning;
        return null;
      }

      final use = await idle();
      if (use == null) return;
      if (!await _confirm(
        title: l10n.worktreeRemoveTitle(name),
        body: [
          l10n.worktreeRemoveBody,
          if (use.branch == null) l10n.worktreeRemoveDetached,
          if (use.conversations > 0)
            use.complete
                ? l10n.projectsSessionCount(use.conversations)
                : l10n.projectsSessionCountAtLeast(use.conversations),
        ].join('\n\n'),
        action: l10n.worktreeRemove,
      )) {
        return;
      }
      if (await idle() == null) return;
      asked = true;
      var answer = await source.removeWorktree(
        projectId: id,
        directory: tree.directory,
        force: false,
      );
      if (answer.needsForce) {
        if (!await _confirm(
          title: l10n.worktreeForceTitle,
          body: l10n.worktreeForceBody,
          action: l10n.worktreeForce,
        )) {
          return;
        }
        asked = false;
        if (await idle() == null) return;
        asked = true;
        answer = await source.removeWorktree(
          projectId: id,
          directory: tree.directory,
          force: true,
        );
      }
      if (answer.outcome == WorktreeOutcome.refused) {
        message = [l10n.worktreeRemoveRefused, ?answer.reason].join('\n');
      } else if (answer.outcome == WorktreeOutcome.unavailable) {
        message = l10n.composerNoticeUnavailable;
      } else {
        // Another server answers for nothing here.
        if (!_current) return;
        // The list is the proof, also of a removal whose answer was lost.
        final read = await worktrees.refresh(
          widget.profile.id,
          widget.directory,
        );
        message = !read && answer.outcome != WorktreeOutcome.done
            ? l10n.worktreeRemoveUnconfirmed
            : read && !worktrees.removed(widget.directory, tree.directory)
            ? l10n.worktreeRemoveUnconfirmed
            : l10n.worktreeRemoved(name);
        if (mounted) setState(() => _failed = !read);
      }
    } on Object {
      message = asked
          ? l10n.worktreeRemoveUnconfirmed
          : l10n.worktreeRemoveUnchecked;
    } finally {
      if (mounted) {
        setState(() {
          _removing = null;
          _message = message;
        });
      }
    }
  }

  Future<bool> _confirm({
    required String title,
    required String body,
    required String action,
  }) async {
    if (!_current) return false;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('worktree-confirm'),
        scrollable: true,
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.v2L10n.commonCancel),
          ),
          TextButton(
            key: const ValueKey('worktree-confirm-yes'),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(action),
          ),
        ],
      ),
    );
    return yes == true && _current;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    return ListenableBuilder(
      listenable: Listenable.merge([widget.contexts, widget.contexts.catalog]),
      builder: (context, _) {
        final trees = widget.contexts.worktrees.removable(
          widget.profile.id,
          widget.directory,
        );
        final ready =
            _current && widget.contexts.catalog.actionSupport.available;
        return AlertDialog(
          key: const ValueKey('worktrees-dialog'),
          scrollable: true,
          title: Text(l10n.worktreesTitle),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_busy) const AppIndeterminateBar(),
                if (_message case final message?)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        message,
                        key: const ValueKey('worktrees-message'),
                      ),
                    ),
                  ),
                if (_failed)
                  Text(l10n.worktreesFailed)
                else if (trees.isEmpty && !_busy)
                  Text(l10n.worktreesEmpty),
                for (final tree in trees)
                  ListTile(
                    key: ValueKey('worktree-${tree.directory}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(serverPathName(tree.directory)),
                    subtitle: Text(
                      tree.directory,
                      textDirection: TextDirection.ltr,
                    ),
                    trailing: IconButton(
                      key: ValueKey('worktree-remove-${tree.directory}'),
                      tooltip: l10n.worktreeRemove,
                      icon: const Icon(Symbols.delete),
                      onPressed: ready && !_busy
                          ? () => unawaited(_remove(tree))
                          : null,
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              key: const ValueKey('worktrees-refresh'),
              onPressed: _busy || !ready
                  ? null
                  : () => unawaited(_read(rescan: true)),
              child: Text(_failed ? l10n.chatRetry : l10n.chatRefresh),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.chatClose),
            ),
          ],
        );
      },
    );
  }
}
