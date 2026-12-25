import 'package:codewalk/features/quotas/provider_quota_controller.dart';
import 'package:codewalk/features/sessions/session_context_usage.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/features/sessions/session_timeline_tile.dart';
import 'package:codewalk/features/sessions/session_turn_controller.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_turn_actions.dart';
import 'package:codewalk/shared/sessions/session_work_stop.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../fakes.dart';
import '../live_fakes.dart';
import '../subagent_capsule_support.dart';

final class _WorkPort implements SessionWorkStopPort {
  final stops = <WorkId>[];
  final stopping = <WorkId>{};
  SessionWorkStopOutcome outcome = SessionWorkStopOutcome.accepted;

  @override
  bool isStopping(WorkId work) => stopping.contains(work);

  @override
  Future<SessionWorkStopOutcome> stop(WorkId work, {CommandId? id}) async {
    stops.add(work);
    return outcome;
  }
}

final class _TurnPort implements SessionTurnActionPort {
  @override
  SessionTurnState get state => const SessionTurnState();
  @override
  SessionTurnUnavailable? unavailable(SessionTurnAction action) => null;
  @override
  Future<SessionTurnResult> compact({required CommandId id}) async =>
      const SessionTurnResult(applied: true);
  @override
  Future<SessionTurnResult> redoAll({required CommandId id}) async =>
      const SessionTurnResult();
  @override
  Future<SessionTurnResult> redoNext({required CommandId id}) async =>
      const SessionTurnResult();
  @override
  Future<void> refresh() async {}
  @override
  Future<SessionTurnResult> stage(
    ItemId boundary, {
    required CommandId id,
  }) async => const SessionTurnResult(applied: true);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Widget _localized(Widget home, {Locale locale = const Locale('en')}) {
  final scheme = ColorScheme.fromSeed(seedColor: Colors.blue);
  return MaterialApp(
    locale: locale,
    theme: ThemeData(useMaterial3: true, colorScheme: scheme),
    localizationsDelegates: V2Localizations.localizationsDelegates,
    supportedLocales: V2Localizations.supportedLocales,
    home: home,
  );
}

void main() {
  testWidgets('message info marks an estimated cost', (tester) async {
    final created = DateTime.utc(2026, 10, 27, 12);
    final meta = ItemMeta(
      id: const ItemId('test/1'),
      generation: 'test',
      status: const OpenValue.known(ItemStatus.completed),
      source: SourceProvenance(
        harness: const HarnessRef(HostId('h'), HarnessInstanceId('test')),
        version: '2.1.350',
        nativeType: 'assistant',
      ),
      message: MessageContext(
        message: MessageRef('msg_a'),
        created: created,
        completed: created.add(const Duration(seconds: 3)),
        tokens: TokenBreakdown(input: 10, output: 5),
        cost: Cost(amount: 0.25, currency: 'USD', estimated: true),
        finish: 'stop',
      ),
    );
    await tester.pumpWidget(
      _localized(
        Scaffold(
          body: SingleChildScrollView(
            child: SessionTimelineTile(
              item: AssistantText(meta: meta, text: 'Body', complete: true),
              messageHeader: true,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('message-elapsed-msg_a')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Estimated'), findsWidgets);
    expect(find.textContaining(r'$0.250000'), findsWidgets);
  });

  testWidgets('context usage labels an estimated cost', (tester) async {
    final catalog = CatalogRig();
    addTearDown(catalog.dispose);
    await catalog.save('a');
    await catalog.sessions.initialize();
    final directory = LiveDirectory();
    final summary = CatalogSource(profile('a')).row('one');
    final live = SessionLiveController(
      hosts: catalog.hosts,
      profile: profile('a'),
      summary: summary,
      directory: directory,
    );
    addTearDown(live.dispose);
    final opening = live.start();
    final handle = directory.grant(
      live.session,
      turnActions: _TurnPort(),
      usageCapabilities: {
        for (final key in const [
          UsageCapabilities.tokens,
          UsageCapabilities.cost,
          UsageCapabilities.context,
        ])
          key: Capability(
            support: const OpenValue.known(Support.native),
            verified: true,
          ),
      },
    );
    await opening;
    final ref = live.session;
    final state = reduce(
      liveState(
        ref,
        execution: const ExecutionState(
          kind: OpenValue.known(ExecutionKind.idle),
        ),
      ),
      UsageObserved(
        meta: EventMeta(
          owner: SessionOwner(ref),
          position: StreamPosition(id: 'stream', epoch: 'e', seq: BigInt.two),
          receivedAt: DateTime.utc(2026, 12, 18),
          source: SourceProvenance(
            harness: ref.harnessRef,
            version: '2.1.350',
            nativeType: 'result',
          ),
        ),
        observation: UsageObservation(
          id: 'turn-1',
          owner: SessionOwner(ref),
          scope: const OpenValue.known(UsageScope.turn),
          source: const OpenValue.known(UsageSource.native),
          observedAt: DateTime.utc(2026, 12, 18),
          tokens: TokenBreakdown(input: 1000, output: 50),
          cost: Cost(amount: 0.0025, currency: 'USD', estimated: true),
        ),
      ),
    ).state;
    await tester.pumpWidget(
      ChangeNotifierProvider<ProviderQuotaController?>.value(
        value: null,
        child: _localized(
          Scaffold(
            body: Builder(
              builder: (context) => ContextUsagePanel(
                live: live,
                actionContext: context,
                onDismiss: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    handle.emit(
      SessionLiveView(session: ref, phase: SessionLivePhase.live, state: state),
    );
    await tester.pump();
    await tester.pump();
    expect(live.usageView.cost?.estimated, isTrue);
    final costTile = find.byKey(const ValueKey('context-usage-metric-cost'));
    expect(costTile, findsOneWidget);
    expect(
      find.descendant(of: costTile, matching: find.text('Estimated')),
      findsOneWidget,
    );
  });

  testWidgets('a running background work item can be stopped', (tester) async {
    final rig = await SubagentCapsuleRig.mount(tester);
    final port = _WorkPort();
    rig.handle.workStop = port;
    final work = WorkItem(
      id: const WorkId('bg'),
      owner: SessionOwner(rig.parent),
      parent: rig.parent,
      status: const OpenValue.known(WorkStatus.running),
      completionScope: const OpenValue.known(CompletionScope.work),
      title: 'Background job',
      canStop: true,
    );
    rig.emit([work]);
    await _settle(tester);
    expect(find.byKey(const ValueKey('subagent-capsule')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('subagent-capsule')));
    await _settle(tester);
    final stop = find.byKey(const ValueKey('work-stop-bg'));
    expect(stop, findsOneWidget);
    await tester.tap(stop);
    await tester.pump();
    expect(port.stops, [const WorkId('bg')]);
  });

  testWidgets('without a work port no stop control is shown', (tester) async {
    final rig = await SubagentCapsuleRig.mount(tester);
    rig.handle.workStop = null;
    rig.emit([
      WorkItem(
        id: const WorkId('bg'),
        owner: SessionOwner(rig.parent),
        parent: rig.parent,
        status: const OpenValue.known(WorkStatus.running),
        completionScope: const OpenValue.known(CompletionScope.work),
        title: 'Background job',
        canStop: true,
      ),
    ]);
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('subagent-capsule')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('work-stop-bg')), findsNothing);
  });

  testWidgets('file-only undo confirms what it restores and keeps', (
    tester,
  ) async {
    bool? answer;
    await tester.pumpWidget(
      _localized(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                answer = await confirmRewindFilesDialog(context);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Restore files?'), findsOneWidget);
    expect(find.textContaining('conversation stays as it is'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('turn-rewind-files-confirm')));
    await tester.pumpAndSettle();
    expect(answer, isTrue);
  });

  testWidgets('undo of files and conversation says what redo returns (#724)', (
    tester,
  ) async {
    await tester.pumpWidget(
      _localized(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  confirmRewindFilesDialog(context, conversation: true),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Undo from here?'), findsOneWidget);
    expect(find.textContaining('cannot be redone'), findsOneWidget);
    expect(find.textContaining('stays as it is'), findsNothing);
  });
}
