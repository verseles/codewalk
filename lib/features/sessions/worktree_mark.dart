import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/server_path.dart';
import 'project_contexts_controller.dart';

/// The worktree [row] works in, saying whether the server no longer has it;
/// null for a conversation of the project's own folder.
String? worktreeName(BuildContext context, SessionSummary? row) {
  final contexts = context.watch<ProjectContextsController?>();
  final directory = row?.info.project?.canonicalDirectory;
  if (contexts == null || directory == null) return null;
  final home = contexts.homeOf(directory);
  if (home == directory) return null;
  final name = serverPathName(directory);
  return contexts.worktrees.removed(home, directory)
      ? context.v2L10n.worktreeMarkRemoved(name)
      : name;
}

/// Says that a conversation works in a worktree of its project (#699), by the
/// worktree's name, and whether the server no longer has it. Nothing for any
/// other conversation.
class WorktreeMark extends StatelessWidget {
  const WorktreeMark({required this.row, super.key});

  final SessionSummary row;

  @override
  Widget build(BuildContext context) {
    final text = worktreeName(context, row);
    if (text == null) return const SizedBox.shrink();
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return Semantics(
      label: l10n.worktreeMarkLabel(text),
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Symbols.account_tree, size: 14, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              text,
              key: ValueKey('worktree-mark-${row.info.ref.storageKey}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}
