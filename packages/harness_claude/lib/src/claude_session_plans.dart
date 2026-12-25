import 'package:codewalk_core/codewalk_core.dart';

import 'claude_items.dart' show claudeToolInterrupted;
import 'claude_session_core.dart';
import 'claude_session_engine.dart';

extension ClaudeSessionPlans on ClaudeSessionEngine {
  /// A plan still waiting when nothing runs the conversation any more gets no
  /// answer: it stops waiting, so that it is still found there (#657).
  void endWaitingPlans(SessionRef ref, ClaudeWatch watch) {
    if (watch.run != null || watch.readOnly || watch.ownershipUnknown) return;
    final items = store.peek(ref)?.timeline ?? const <TimelineItem>[];
    for (final item in items.toList()) {
      if (item is ToolCall &&
          item.proposal != null &&
          item.status.known == ItemStatus.streaming) {
        reduceEvent(
          ref,
          ItemUpserted(
            meta: meta(ref, 'plan.ended'),
            item: claudeToolInterrupted(item),
          ),
        );
      }
    }
  }
}
