import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import 'session_plan_card.dart' show showProposedPlan;
import 'session_request_details.dart' show requestText;

/// Whether [item] is a proposed plan that no longer waits (#657): until then
/// its card shows it, and it is never shown twice.
bool isAnsweredPlan(TimelineItem item) =>
    item is ToolCall &&
    item.proposal != null &&
    const {
      ItemStatus.completed,
      ItemStatus.failed,
      ItemStatus.interrupted,
    }.contains(item.status.known);

/// One line for a plan the agent proposed, with what the person made of it.
/// A tap opens the plan.
class SessionPlanRow extends StatelessWidget {
  SessionPlanRow({required this.id, required this.plan, this.onTapFilePath})
    : super(key: ValueKey('plan-row-${id.value}'));

  final ItemId id;
  final ProposedPlan plan;
  final void Function(String path, int? line, int? column)? onTapFilePath;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final (title, icon) = switch (plan.decision) {
      PlanDecision.approved => (l10n.livePlanApproved, Symbols.task_alt),
      PlanDecision.refused => (l10n.livePlanSentBack, Symbols.undo),
      null => (l10n.livePlanProposed, Symbols.checklist),
    };
    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => unawaited(
          showProposedPlan(
            context,
            plan: plan.text,
            title: title,
            onTapFilePath: onTapFilePath,
          ),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(8, 6, 8, 6),
            child: Row(
              children: [
                Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.bodyMedium),
                      if (plan.note case final note?)
                        Text(
                          requestText(note, prose: true),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      if (plan.partial)
                        Text(
                          l10n.livePermissionPartial,
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
