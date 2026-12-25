import 'package:codewalk/features/sessions/session_plan_row.dart';
import 'package:codewalk/features/sessions/session_timeline_projection.dart';
import 'package:codewalk/features/sessions/session_timeline_tile.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
import 'package:codewalk/shared/rendering/canonical_message_body.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ToolCall _call(ItemStatus status, {ProposedPlan? proposal}) => ToolCall(
  meta: ItemMeta(
    id: const ItemId('p'),
    generation: 'g',
    status: OpenValue.known(status),
    source: SourceProvenance(
      harness: const HarnessRef(HostId('h'), HarnessInstanceId('i')),
      version: '1',
      nativeType: 'assistant',
    ),
    anchor: MessageAnchor(message: MessageRef('m'), orderKey: 'm'),
  ),
  kind: const OpenValue.known(ToolKind.plan),
  rawName: 'NativeToolName',
  proposal: proposal,
);

void main() {
  final l10n = V2LocalizationsEn();
  const text = '1. Append **a line**';

  test('a plan has a row only once it no longer waits (#657)', () {
    const plan = ProposedPlan(text);
    expect(
      sessionTimelineItems([_call(ItemStatus.pending, proposal: plan)]),
      isEmpty,
    );
    for (final status in [ItemStatus.completed, ItemStatus.failed]) {
      expect(
        sessionTimelineItems([_call(status, proposal: plan)]),
        hasLength(1),
      );
    }
    expect(sessionTimelineItems([_call(ItemStatus.completed)]), isEmpty);
  });

  for (final (decision, note, title) in [
    (PlanDecision.approved, null, l10n.livePlanApproved),
    (PlanDecision.refused, 'Add tests first', l10n.livePlanSentBack),
    (null, null, l10n.livePlanProposed),
  ]) {
    testWidgets('the row reads "$title" and opens the plan', (tester) async {
      tester.view
        ..physicalSize = const Size(360, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: SessionTimelineTile(
              item: _call(
                ItemStatus.completed,
                proposal: ProposedPlan(text, decision: decision, note: note),
              ),
            ),
          ),
        ),
      );
      expect(find.text(title), findsOneWidget);
      expect(find.text('NativeToolName'), findsNothing);
      if (note != null) expect(find.text(note), findsOneWidget);
      await tester.tap(find.byType(SessionPlanRow));
      await tester.pumpAndSettle();
      expect(find.byType(CanonicalMessageBody), findsOneWidget);
      expect(find.textContaining('Append'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
