import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../platform/sessions/workspace_draft_store.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/server_path.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../../shared/widgets/searchable_picker.dart';
import 'workspace_draft_controller.dart';
import 'workspace_draft_worktree_flow.dart';

/// Lets a new conversation start in a worktree of its own (#699): the choice,
/// where it starts, and what became of it. Nothing where the server or the
/// folder cannot have one.
class WorkspaceDraftWorktree extends StatelessWidget {
  const WorkspaceDraftWorktree({required this.controller, super.key});

  final WorkspaceDraftController controller;

  @override
  Widget build(BuildContext context) {
    final flow = controller.worktree;
    final tree = flow.choice;
    final l10n = context.v2L10n;
    final preparing = flow.preparing(controller.currentKey);
    if (tree == null && flow.offered == DraftWorktreeOffer.none) {
      return const SizedBox.shrink();
    }
    final settled =
        !controller.sending &&
        !controller.endpointOffline &&
        controller.status == WorkspaceDraftStatus.ready;
    final made = tree?.directory;
    final text = switch (flow) {
      _ when preparing => l10n.worktreePreparing,
      _ when made != null => l10n.worktreeReady(serverPathName(made)),
      _ when tree?.unsettled ?? false => switch (flow.check) {
        DraftWorktreeCheck.checking || null => null,
        DraftWorktreeCheck.found => l10n.worktreeFound(tree!.name!),
        DraftWorktreeCheck.missing => l10n.worktreeMissing(tree!.name!),
        DraftWorktreeCheck.unread => l10n.worktreeUnread(tree!.name!),
      },
      _ => null,
    };
    final notice = switch (flow.notice) {
      DraftWorktreeNotice.none => null,
      DraftWorktreeNotice.noCommits => l10n.worktreeNoCommits,
      DraftWorktreeNotice.branchesUnread => l10n.worktreeBranchesFailed,
      DraftWorktreeNotice.refused => [
        l10n.worktreeRefused,
        ?flow.reason,
      ].join('\n'),
      DraftWorktreeNotice.gone => l10n.worktreeGone,
      DraftWorktreeNotice.unavailable => l10n.composerNoticeUnavailable,
      DraftWorktreeNotice.notSaved => l10n.composerNoticeNotSaved,
    };
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (tree == null && flow.offered == DraftWorktreeOffer.unread)
            Row(
              children: [
                Flexible(child: Text(l10n.worktreeCheckFailed)),
                TextButton(
                  key: const ValueKey('draft-worktree-retry'),
                  onPressed: controller.endpointOffline
                      ? null
                      : () => unawaited(flow.read()),
                  child: Text(l10n.chatRetry),
                ),
              ],
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilterChip(
                  key: const ValueKey('draft-worktree'),
                  avatar: const Icon(Symbols.account_tree, size: 18),
                  showCheckmark: false,
                  label: Text(l10n.worktreeNew),
                  selected: tree != null || flow.enabling,
                  // One that may exist is settled below first.
                  onSelected: settled && !flow.blocksSend
                      ? (on) => unawaited(on ? flow.enable() : flow.disable())
                      : null,
                ),
                if (tree != null && tree.name == null)
                  ActionChip(
                    key: const ValueKey('draft-worktree-branch'),
                    label: Text(
                      tree.branch == null
                          ? l10n.worktreeStartCommit
                          : l10n.worktreeStart(tree.branch!),
                      overflow: TextOverflow.ellipsis,
                    ),
                    onPressed: settled
                        ? () => unawaited(_pickBranch(context, tree.branch))
                        : null,
                  ),
              ],
            ),
          if (preparing ||
              flow.enabling ||
              flow.check == DraftWorktreeCheck.checking)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: AppIndeterminateBar(
                key: ValueKey('draft-worktree-progress'),
              ),
            ),
          for (final (line, key) in [
            (text, 'draft-worktree-state'),
            (notice, 'draft-worktree-notice'),
          ])
            if (line != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(line, key: ValueKey(key)),
                ),
              ),
          if (!preparing && (tree?.unsettled ?? false))
            Wrap(
              spacing: 8,
              children: [
                if (flow.check == DraftWorktreeCheck.found)
                  TextButton(
                    key: const ValueKey('draft-worktree-use'),
                    onPressed: () => unawaited(flow.useFound()),
                    child: Text(l10n.worktreeUse),
                  ),
                TextButton(
                  key: const ValueKey('draft-worktree-check'),
                  onPressed:
                      controller.endpointOffline ||
                          flow.check == DraftWorktreeCheck.checking
                      ? null
                      : () => unawaited(flow.checkAgain()),
                  child: Text(l10n.worktreeCheckAgain),
                ),
                TextButton(
                  key: const ValueKey('draft-worktree-discard'),
                  onPressed: flow.check == DraftWorktreeCheck.checking
                      ? null
                      : () => unawaited(flow.discard()),
                  child: Text(l10n.worktreeDiscard),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _pickBranch(BuildContext context, String? current) async {
    final flow = controller.worktree;
    final key = controller.currentKey;
    final picked = await showSearchablePicker<String>(
      context,
      title: context.v2L10n.worktreePickBranch,
      options: const {},
      selected: current,
      autofocus: false,
      search: (query) async => {
        for (final branch in await flow.branches(query)) branch: branch,
      },
    );
    if (picked != null && controller.currentKey == key) {
      await flow.pick(picked);
    }
  }
}
