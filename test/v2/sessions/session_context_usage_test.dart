import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/app/workspace_chrome.dart';
import 'package:codewalk/app/workspace_chrome_controller.dart';
import 'package:codewalk/features/hosts/endpoint_health_controller.dart';
import 'package:codewalk/features/quotas/provider_quota_controller.dart';
import 'package:codewalk/features/quotas/quota_bar.dart';
import 'package:codewalk/features/sessions/session_context_usage.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/features/sessions/session_tabs_controller.dart';
import 'package:codewalk/features/sessions/sessions_controller.dart';
import 'package:codewalk/platform/sessions/session_tabs_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
import 'package:codewalk/shared/quotas/provider_quota_source.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_selection.dart';
import 'package:codewalk/shared/sessions/session_turn_actions.dart';
import 'package:codewalk/shared/theme/app_surface_tokens.dart';
import 'package:codewalk/shared/widgets/app_indeterminate_progress.dart';
import 'package:codewalk/shared/widgets/usage_ring.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:provider/provider.dart';

import '../storage/storage_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';

final class _FakeTurnPort implements SessionTurnActionPort {
  _FakeTurnPort({this.canCompactFlag = true, bool compacting = false})
    : state = SessionTurnState(compacting: compacting);

  bool canCompactFlag;
  bool canRedoFlag = true;
  int compactCalls = 0;

  @override
  SessionTurnState state;

  @override
  SessionTurnUnavailable? unavailable(SessionTurnAction action) {
    if (!canRedoFlag &&
        (action == SessionTurnAction.redoNext ||
            action == SessionTurnAction.redoAll)) {
      return SessionTurnUnavailable.noRevert;
    }
    if (action == SessionTurnAction.compact) {
      if (state.compacting || !canCompactFlag) {
        return SessionTurnUnavailable.busy;
      }
    }
    return null;
  }

  @override
  Future<SessionTurnResult> compact({required CommandId id}) async {
    compactCalls++;
    return const SessionTurnResult(applied: true);
  }

  @override
  Future<SessionTurnResult> redoAll({required CommandId id}) async =>
      const SessionTurnResult(applied: true);

  @override
  Future<SessionTurnResult> redoNext({required CommandId id}) async =>
      const SessionTurnResult(applied: true);

  @override
  Future<SessionTurnResult> stage(
    ItemId boundary, {
    required CommandId id,
  }) async => const SessionTurnResult(applied: true);

  @override
  Future<void> refresh() async {}
}

/// Claude Code with two windows.
final class _QuotaSource implements ProviderQuotaSource {
  @override
  ProviderQuotaTask read(
    Set<QuotaProvider> enabled, {
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
  }) => _QuotaTask();

  @override
  Future<ProviderDetection> detect() async =>
      ProviderDetection(availability: ProviderLoginAvailability.available);

  @override
  void close() {}
}

final class _QuotaTask implements ProviderQuotaTask {
  @override
  Future<ProviderQuotaFetch> get result async => ProviderQuotaFetch(
    availability: ProviderLoginAvailability.available,
    fetchedAt: DateTime.now(),
    reports: [
      ProviderQuotaReport(
        provider: QuotaProvider.anthropic,
        status: ProviderQuotaStatus.ok,
        observedAt: DateTime.now(),
        windows: [
          ProviderQuotaWindow(kind: QuotaWindowKind.weekly, usedPercent: 71),
          ProviderQuotaWindow(
            kind: QuotaWindowKind.rolling,
            length: const Duration(hours: 5),
            usedPercent: 12,
          ),
        ],
      ),
    ],
  );
  @override
  Stream<ProviderQuotaReport> get reports => const Stream.empty();
  @override
  void cancel() {}
}

final class _UsageRig {
  _UsageRig(
    this.tester, {
    required this.usageCapabilities,
    bool canCompact = true,
    bool compacting = false,
  }) : port = _FakeTurnPort(canCompactFlag: canCompact, compacting: compacting);

  final WidgetTester tester;
  final Map<String, Capability> usageCapabilities;
  final _FakeTurnPort port;

  late final CatalogRig catalog;
  late final LiveDirectory directory;
  late final EndpointHealthController health;
  late final SessionTabsController tabs;
  late final WorkspaceChromeController chrome;
  late final AppPreferencesController preferences;
  late final SessionLiveController live;
  late final LiveHandle handle;
  late final SessionRef ref;

  /// Provider quotas (#558), when the test gives the app a reader.
  ProviderQuotaController? quotas;

  Future<void> start({bool attachSession = true}) async {
    catalog = CatalogRig();
    directory = LiveDirectory();
    await catalog.save('a');
    await catalog.sessions.initialize();
    final selecting = catalog.sessions.selectProfile('profile_a');
    final source = catalog.sources.single;
    final row = source.row('current', directory: '/work/a');
    ref = row.info.ref;
    source.respond([row]);
    await selecting;
    catalog.sessions.selectProject(row.info.project!);

    preferences = AppPreferencesController(
      store: V2MetadataStore(backend: FakeMetadataBackend()),
    );
    await preferences.initialize();

    health = EndpointHealthController(
      hosts: catalog.hosts,
      now: () => tester.binding.clock.now().toUtc(),
    );
    tabs = SessionTabsController(
      catalog: catalog.sessions,
      store: SessionTabsStore(
        store: V2MetadataStore(backend: FakeMetadataBackend()),
      ),
    );
    await tabs.initialize();
    chrome = WorkspaceChromeController(
      health: health,
      catalog: catalog.sessions,
      tabs: tabs,
    );

    live = SessionLiveController(
      hosts: catalog.hosts,
      profile: profile('a'),
      summary: row,
      directory: directory,
    );
    final startFuture = live.start();
    handle = directory.grant(
      ref,
      turnActions: port,
      usageCapabilities: usageCapabilities,
    );
    await startFuture;

    if (attachSession) {
      tabs.live(ref, () => live);
      chrome.locationChanged('/s/${ref.host.value}/${ref.nativeId}');
    } else {
      chrome.locationChanged('/sessions');
    }
  }

  void emitState({
    List<TimelineItem> timeline = const [],
    List<UsageObservation> usage = const [],
    List<ModelEntry> models = const [],
    Selection? selection,
    int? defaultModelContextLimit,
  }) {
    handle.selectionState = SessionSelectionState(
      selection: selection,
      models: models,
      defaultModelContextLimit: defaultModelContextLimit,
    );
    final readStart = StreamPosition(id: 's', epoch: 'e1', seq: BigInt.zero);
    final baseState = beginHydration(
      SessionState(ref, streamPosition: readStart),
      generation: 'g1',
      readStart: readStart,
    );
    final snap = SessionSnapshot(
      ref: ref,
      hydrationGeneration: 'g1',
      timeline: SnapshotCollection(
        values: timeline,
        boundary: SnapshotBoundary(
          owner: SessionOwner(ref),
          hydrationGeneration: 'g1',
          readStart: StreamPosition(id: 's', epoch: 'e1', seq: BigInt.zero),
          readStartedAt: DateTime.utc(2026, 11, 21, 12, 0),
          readCompletedAt: DateTime.utc(2026, 11, 21, 12, 0, 1),
          authority: const OpenValue.known(SnapshotAuthority.authoritative),
        ),
        complete: true,
      ),
      usage: SnapshotCollection(
        values: usage,
        boundary: SnapshotBoundary(
          owner: SessionOwner(ref),
          hydrationGeneration: 'g1',
          readStart: StreamPosition(id: 's', epoch: 'e1', seq: BigInt.zero),
          readStartedAt: DateTime.utc(2026, 11, 21, 12, 0),
          readCompletedAt: DateTime.utc(2026, 11, 21, 12, 0, 1),
          authority: const OpenValue.known(SnapshotAuthority.authoritative),
        ),
        complete: true,
      ),
    );
    final hydrated = hydrate(baseState, snap).state;
    handle.emit(
      SessionLiveView(
        session: ref,
        phase: SessionLivePhase.live,
        state: hydrated,
      ),
    );
  }

  Widget buildApp({required double width, Locale locale = const Locale('en')}) {
    final compact = width < 600;
    final scheme = ColorScheme.fromSeed(seedColor: Colors.blue);
    // Above the app, as the bootstrap provides it, so dialogs see it.
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<ProviderQuotaController?>.value(value: quotas),
        ChangeNotifierProvider<AppPreferencesController?>.value(
          value: preferences,
        ),
      ],
      child: MaterialApp(
        locale: locale,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: scheme,
          extensions: [AppSurfaceTokens.fromScheme(scheme, Brightness.light)],
        ),
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: MultiProvider(
          providers: [
            ChangeNotifierProvider<SessionsController?>.value(
              value: catalog.sessions,
            ),
            ChangeNotifierProvider<WorkspaceChromeController?>.value(
              value: chrome,
            ),
          ],
          child: Scaffold(
            appBar: AppBar(actions: [WorkspaceAppBarActions(compact: compact)]),
            body: const SizedBox.expand(),
          ),
        ),
      ),
    );
  }

  void dispose() {
    live.dispose();
    chrome.dispose();
    tabs.dispose();
    health.dispose();
    preferences.dispose();
    catalog.dispose();
  }
}

AssistantText _assistantStep(
  SessionRef ref, {
  required String msgId,
  required num input,
  required num output,
  required num reasoning,
  required num cacheRead,
  required num cacheWrite,
  required num cost,
  String modelId = 'm1',
  String providerId = 'p1',
}) => AssistantText(
  meta: ItemMeta(
    id: ItemId('$msgId:0'),
    anchor: MessageAnchor(message: MessageRef(msgId), orderKey: msgId),
    generation: 'g1',
    status: const OpenValue.known(ItemStatus.completed),
    source: SourceProvenance(
      harness: ref.harnessRef,
      version: '2.0.22',
      nativeType: 'session.message.list',
    ),
    message: MessageContext(
      message: MessageRef(msgId),
      modelId: modelId,
      modelProviderId: providerId,
      tokens: TokenBreakdown(
        input: input,
        output: output,
        reasoning: reasoning,
        cacheRead: cacheRead,
        cacheWrite: cacheWrite,
      ),
      cost: Cost(amount: cost, currency: 'USD'),
    ),
  ),
  text: 'reply',
  complete: true,
);

void main() {
  test(
    'formatUsageCost handles USD, other currencies, and unknown currency',
    () {
      final l10n = V2LocalizationsEn();
      expect(
        formatUsageCost(
          Cost(amount: 0.0425, currency: 'USD'),
          const Locale('en'),
          l10n,
        ),
        r'$0.0425',
      );
      expect(
        formatUsageCost(
          Cost(amount: 12.5, currency: 'USD'),
          const Locale('en'),
          l10n,
        ),
        r'$12.50',
      );
      expect(
        formatUsageCost(
          Cost(amount: 3.25, currency: 'EUR'),
          const Locale('en'),
          l10n,
        ),
        'EUR 3.25',
      );
      expect(
        formatUsageCost(Cost(amount: 1.5), const Locale('en'), l10n),
        '1.50 (Unknown currency)',
      );
      expect(formatUsageCost(Cost(), const Locale('en'), l10n), '—');
    },
  );

  testWidgets(
    'knob is hidden without active session while overflow row keeps pin toggle active',
    (tester) async {
      final rig = _UsageRig(
        tester,
        usageCapabilities: openCodeUsageCapabilities('2.0.22'),
      );
      addTearDown(rig.dispose);
      await rig.start(attachSession: false);
      tester.view.physicalSize = const Size(900, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(rig.buildApp(width: 900));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('workspace-pinned-contextUsage')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('workspace-pinned-newChat')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('workspace-actions')));
      await tester.pumpAndSettle();
      final menuRow = tester.widget<MenuItemButton>(
        find.byKey(const ValueKey('workspace-menu-contextUsage')),
      );
      expect(menuRow.onPressed, isNull);

      await tester.tap(
        find.byKey(const ValueKey('workspace-pin-contextUsage')),
      );
      await tester.pump();
      expect(
        rig.preferences.appBarPins,
        isNot(contains(WorkspacePinnedAction.contextUsage)),
      );
    },
  );

  testWidgets('knob is hidden when harness exposes zero usage capabilities', (
    tester,
  ) async {
    final rig = _UsageRig(tester, usageCapabilities: const {});
    addTearDown(rig.dispose);
    await rig.start();
    rig.emitState();
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(rig.buildApp(width: 900));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('workspace-pinned-contextUsage')),
      findsNothing,
    );
  });

  testWidgets(
    'knob renders left of New Chat with neutral dash before usage, then updates and opens wide popover with Compact now',
    (tester) async {
      final rig = _UsageRig(
        tester,
        usageCapabilities: openCodeUsageCapabilities('2.0.22'),
      );
      addTearDown(rig.dispose);
      await rig.start();
      rig.emitState(
        models: [
          ModelEntry(
            id: 'm1',
            providerId: 'p1',
            label: 'Model 1',
            contextLimit: 100000,
          ),
        ],
        defaultModelContextLimit: 100000,
      );
      tester.view.physicalSize = const Size(900, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(rig.buildApp(width: 900));
      await tester.pumpAndSettle();

      final knobFinder = find.byKey(
        const ValueKey('workspace-pinned-contextUsage'),
      );
      final newChatFinder = find.byKey(
        const ValueKey('workspace-pinned-newChat'),
      );
      expect(knobFinder, findsOneWidget);
      expect(newChatFinder, findsOneWidget);
      // Positioned immediately to the left of New Chat.
      expect(
        tester.getTopLeft(knobFinder).dx,
        lessThan(tester.getTopLeft(newChatFinder).dx),
      );
      // Neutral dash before any reported usage (never 0%).
      expect(
        find.descendant(of: knobFinder, matching: find.text('—')),
        findsOneWidget,
      );
      expect(find.text('0%'), findsNothing);

      // Emit measured usage (88% -> error color band).
      rig.emitState(
        models: [
          ModelEntry(
            id: 'm1',
            providerId: 'p1',
            label: 'Model 1',
            contextLimit: 100000,
          ),
        ],
        timeline: [
          _assistantStep(
            rig.ref,
            msgId: 'msg_1',
            input: 70000,
            output: 8000,
            reasoning: 2000,
            cacheRead: 6000,
            cacheWrite: 2000,
            cost: 0.42,
          ),
        ],
        usage: [
          UsageObservation(
            id: 'session-total',
            owner: SessionOwner(rig.ref),
            scope: const OpenValue.known(UsageScope.session),
            source: const OpenValue.known(UsageSource.native),
            observedAt: DateTime.utc(2026, 11, 21, 12, 1),
            cumulative: true,
            aggregationKey: 'session-total',
            cost: Cost(amount: 0.42, currency: 'USD', cumulative: true),
          ),
        ],
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: knobFinder, matching: find.text('88')),
        findsOneWidget,
      );
      final ring = tester.widget<UsageRing>(
        find.descendant(of: knobFinder, matching: find.byType(UsageRing)),
      );
      final theme = Theme.of(tester.element(knobFinder));
      expect(ring.color, theme.colorScheme.error);

      // Open anchored wide popover.
      await tester.tap(knobFinder);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('context-usage-popover')),
        findsOneWidget,
      );
      // 6,000 of the 78,000 tokens of input came from the cache (#696).
      expect(find.text('Input from cache'), findsOneWidget);
      expect(find.text('8%'), findsOneWidget);
      expect(find.text('88%'), findsOneWidget);
      expect(find.text('88,000'), findsOneWidget);
      expect(find.text(r'$0.4200'), findsOneWidget);
      expect(find.text('100,000'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('context-usage-breakdown')),
        findsOneWidget,
      );
      expect(
        find.text('Quota is not exposed by this harness.'),
        findsOneWidget,
      );

      // Trigger Compact now inside popover.
      await tester.tap(find.byKey(const ValueKey('context-usage-compact-now')));
      await tester.pumpAndSettle();
      expect(rig.port.compactCalls, 1);

      rig.handle.turnActions = null;
      await tester.tap(knobFinder);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('context-usage-popover')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('context-usage-compact-now')),
        findsNothing,
      );
    },
  );

  testWidgets('redo is hidden only when the turn port lacks it', (
    tester,
  ) async {
    final rig = _UsageRig(
      tester,
      usageCapabilities: openCodeUsageCapabilities('2.0.22'),
    );
    addTearDown(rig.dispose);
    await rig.start();
    for (final action in [
      WorkspacePinnedAction.redoNext,
      WorkspacePinnedAction.redoAll,
    ]) {
      rig.preferences.setAppBarPinned(action, true);
    }
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    rig.port.canRedoFlag = false;
    for (final redoSupported in [true, false]) {
      rig.port.state = SessionTurnState(redoSupported: redoSupported);
      rig.emitState();
      await tester.pumpWidget(rig.buildApp(width: 900));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('turn-menu-redo-next')),
        redoSupported ? findsOneWidget : findsNothing,
      );
      expect(
        find.byKey(const ValueKey('turn-menu-redo-all')),
        redoSupported ? findsOneWidget : findsNothing,
      );
      if (redoSupported) {
        final redo = tester.widget<IconButton>(
          find.byKey(const ValueKey('turn-menu-redo-next')),
        );
        expect(redo.onPressed, isNull);
      }
      expect(find.byKey(const ValueKey('turn-menu-compact')), findsOneWidget);
    }
  });

  testWidgets('the cost of the sub-agents is read as the panel opens (#696)', (
    tester,
  ) async {
    final rig = _UsageRig(
      tester,
      usageCapabilities: openCodeUsageCapabilities('2.0.22'),
    );
    addTearDown(rig.dispose);
    await rig.start();
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(rig.buildApp(width: 900));
    final knob = find.byKey(const ValueKey('workspace-pinned-contextUsage'));
    final line = find.byKey(const ValueKey('context-usage-subagent-cost'));
    Future<void> toggle() async {
      await tester.tap(knob);
      await tester.pumpAndSettle();
    }

    void work(List<WorkItem> items) => rig.handle.emit(
      SessionLiveView(
        session: rig.ref,
        phase: SessionLivePhase.live,
        state: liveState(rig.ref, work: items),
      ),
    );
    final reads = rig.handle.subagentCosts;

    // Without a sub-agent there is nothing to ask.
    work(const []);
    await tester.pumpAndSettle();
    await toggle();
    expect(reads, isEmpty);
    await toggle();

    final child = SessionRef(rig.ref.host, rig.ref.harness, 'ses_child');
    work([
      WorkItem(
        id: const WorkId('w'),
        owner: SessionOwner(child, origin: rig.ref),
        child: child,
        parent: rig.ref,
        status: const OpenValue.known(WorkStatus.running),
        completionScope: const OpenValue.known(CompletionScope.child),
      ),
    ]);
    await tester.pumpAndSettle();
    await toggle();
    expect(reads, hasLength(1));
    expect(line, findsNothing);
    // Closed before the answer: it is dropped, and the next opening asks.
    await toggle();
    expect(reads.single.wanted(), isFalse);
    await toggle();
    expect(reads, hasLength(2));
    reads.first.answer.complete(Cost(amount: 9, currency: 'USD'));
    await tester.pumpAndSettle();
    expect(line, findsNothing);
    // Nothing but a part that adds up to zero is no value either.
    reads.last.answer.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(line, findsNothing);
    await toggle();
    await toggle();
    reads.last.answer.complete(
      Cost(amount: 0.0123, currency: 'USD', partial: true),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: line, matching: find.text('Sub-agents (Partial)')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: line, matching: find.text(r'$0.0123')),
      findsOneWidget,
    );
    // The session's own cost stays as it was.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('context-usage-metric-cost')),
        matching: find.text('—'),
      ),
      findsOneWidget,
    );
    // A moment later the value is still good.
    await toggle();
    await toggle();
    expect(line, findsOneWidget);
    expect(reads, hasLength(3));
  });

  testWidgets('unpinned wide overflow action opens bounded dialog', (
    tester,
  ) async {
    final rig = _UsageRig(
      tester,
      usageCapabilities: openCodeUsageCapabilities('2.0.22'),
    );
    addTearDown(rig.dispose);
    await rig.start();
    rig.preferences.setAppBarPinned(WorkspacePinnedAction.contextUsage, false);
    rig.emitState();
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(rig.buildApp(width: 900));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('workspace-pinned-contextUsage')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('workspace-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace-menu-contextUsage')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('context-usage-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('context-usage-dialog-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('context-usage-dialog')), findsNothing);
  });

  testWidgets('a server that hands out logins shows provider quotas', (
    tester,
  ) async {
    final rig = _UsageRig(
      tester,
      usageCapabilities: openCodeUsageCapabilities('2.0.22'),
    );
    addTearDown(rig.dispose);
    await rig.start();
    final quotas = rig.quotas = ProviderQuotaController(
      hosts: rig.catalog.hosts,
      store: V2MetadataStore(backend: FakeMetadataBackend()),
      factory: (_, _) => null,
    );
    addTearDown(quotas.dispose);
    rig.preferences.setAppBarPinned(WorkspacePinnedAction.contextUsage, false);
    rig.emitState();
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(rig.buildApp(width: 900));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace-menu-contextUsage')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('provider-quota-section')),
      findsOneWidget,
    );
    expect(find.text('Quota is not exposed by this harness.'), findsNothing);
    expect(
      find.text('Provider quotas are off for this server.'),
      findsOneWidget,
    );
  });

  testWidgets('quota bars fit the popover and leave the sheet a margin', (
    tester,
  ) async {
    final rig = _UsageRig(
      tester,
      usageCapabilities: openCodeUsageCapabilities('2.0.22'),
    );
    addTearDown(rig.dispose);
    await rig.start();
    final quotas = rig.quotas = ProviderQuotaController(
      hosts: rig.catalog.hosts,
      store: V2MetadataStore(backend: FakeMetadataBackend()),
      factory: (_, _) => _QuotaSource(),
      foreground: () => true,
    );
    addTearDown(quotas.dispose);
    await quotas.setEnabled('profile_a', QuotaProvider.anthropic, true);
    rig.emitState();
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    for (final (width, surface, margin) in [
      (900.0, 'context-usage-popover', 14.0),
      (360.0, 'context-usage-sheet', 16.0),
    ]) {
      tester.view.physicalSize = Size(width, 700);
      await tester.pumpWidget(rig.buildApp(width: width));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('workspace-pinned-contextUsage')),
      );
      await tester.pumpAndSettle();
      // The popover takes its width from its content.
      expect(tester.takeException(), isNull);
      final bars = find.descendant(
        of: find.byKey(ValueKey(surface)),
        matching: find.byType(QuotaBar),
      );
      expect(bars, findsNWidgets(2));
      final bar = tester.getRect(bars.first);
      expect(bar.width, greaterThan(100));
      if (width < 600) {
        expect(bar.left, greaterThanOrEqualTo(margin));
        expect(width - bar.right, greaterThanOrEqualTo(margin));
      }
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets(
    'compact 360dp opens bottom sheet with full-width Compact now and supports RTL & quota windows',
    (tester) async {
      final capsWithQuota = {
        ...openCodeUsageCapabilities('2.0.22'),
        UsageCapabilities.quota: Capability(
          support: const OpenValue.known(Support.native),
          verified: true,
        ),
      };
      final rig = _UsageRig(
        tester,
        usageCapabilities: capsWithQuota,
        compacting: true,
      );
      addTearDown(rig.dispose);
      await rig.start();
      rig.emitState(
        usage: [
          UsageObservation(
            id: 'quota-1',
            owner: SessionOwner(rig.ref),
            scope: const OpenValue.known(UsageScope.account),
            source: const OpenValue.known(UsageSource.native),
            observedAt: DateTime.utc(2026, 11, 21, 12, 0),
            quotas: [
              QuotaWindow(
                id: 'w1',
                label: 'Weekly',
                source: const OpenValue.known(UsageSource.native),
                usedPercent: 120,
              ),
              QuotaWindow(
                id: 'w2',
                label: 'Rolling',
                source: const OpenValue.known(UsageSource.native),
              ),
            ],
          ),
        ],
      );
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        rig.buildApp(width: 360, locale: const Locale('ar')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final knobFinder = find.byKey(
        const ValueKey('workspace-pinned-contextUsage'),
      );
      expect(
        find.descendant(
          of: knobFinder,
          matching: find.byType(AppIndeterminateRing),
        ),
        findsOneWidget,
      );

      await tester.tap(knobFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const ValueKey('context-usage-sheet')), findsOneWidget);
      expect(find.text('Weekly'), findsOneWidget);
      expect(find.text('120%'), findsOneWidget);
      expect(find.text('Rolling'), findsOneWidget);
      // What is left instead, when the user chose so (#665); unknown stays.
      rig.preferences.setQuotaShowRemaining(true);
      await tester.pump();
      expect(find.text('متبقٍ 0%'), findsOneWidget);
      expect(find.text('120%'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('context-usage-quota-footer')),
          matching: find.text('—'),
        ),
        findsOneWidget,
      );

      // Compact row is disabled while compacting and at least 48dp tall.
      final compactFinder = find.byKey(
        const ValueKey('context-usage-compact-now'),
      );
      expect(tester.getSize(compactFinder).height, greaterThanOrEqualTo(48));
      expect(tester.widget<InkWell>(compactFinder).onTap, isNull);
    },
  );

  testWidgets(
    'both rings take the width counted for a toolbar button (#777)',
    (tester) async {
      final rig = _UsageRig(
        tester,
        usageCapabilities: {
          for (final key in [
            UsageCapabilities.context,
            UsageCapabilities.tokens,
          ])
            key: Capability(
              support: const OpenValue.known(Support.native),
              verified: true,
            ),
        },
      );
      addTearDown(rig.dispose);
      await rig.start();
      rig.emitState(
        usage: [
          UsageObservation(
            id: 'turn-1',
            owner: SessionOwner(rig.ref),
            scope: const OpenValue.known(UsageScope.turn),
            source: const OpenValue.known(UsageSource.native),
            observedAt: DateTime.utc(2026, 12, 29, 12),
            tokens: TokenBreakdown(input: 10, cacheRead: 990, cacheWrite: 0),
          ),
        ],
      );
      rig.preferences.setAppBarPinned(WorkspacePinnedAction.cacheUsage, true);
      await tester.pumpWidget(rig.buildApp(width: 400));
      final bar = find.byType(WorkspaceAppBarActions);
      Future<void> expectWidth(double width, int pins) async {
        await tester.pumpAndSettle();
        for (final pin in ['contextUsage', 'cacheUsage']) {
          expect(find.byKey(ValueKey('workspace-pinned-$pin')), findsOneWidget);
        }
        final buttons = find.descendant(
          of: bar,
          matching: find.byType(IconButton),
        );
        expect(
          [for (final button in buttons.evaluate()) button.size!.width],
          List.filled(pins + 1, width),
        );
      }

      await expectWidth(
        WorkspaceAppBarActions.slotWidth(tester.element(bar)),
        3,
      );
      rig.preferences.setAppBarPinned(WorkspacePinnedAction.servers, true);
      await expectWidth(WorkspaceAppBarActions.tightSlotWidth, 4);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.linux,
    }),
  );

  testWidgets(
    'CacheUsageButton works without usage.context and shows cold-start 0% and whole conversation (#762)',
    (tester) async {
      final rig = _UsageRig(
        tester,
        usageCapabilities: {
          UsageCapabilities.tokens: Capability(
            support: const OpenValue.known(Support.native),
            verified: true,
          ),
        },
      );
      addTearDown(rig.dispose);
      await rig.start();
      rig.preferences.setAppBarPinned(WorkspacePinnedAction.cacheUsage, true);
      rig.emitState(
        usage: [
          UsageObservation(
            id: 'turn-1',
            owner: SessionOwner(rig.ref),
            scope: const OpenValue.known(UsageScope.turn),
            source: const OpenValue.known(UsageSource.native),
            observedAt: DateTime.utc(2026, 12, 29, 12, 0),
            tokens: TokenBreakdown(input: 1000, cacheRead: 0, cacheWrite: 500),
          ),
          UsageObservation(
            id: 'session-total',
            owner: SessionOwner(rig.ref),
            scope: const OpenValue.known(UsageScope.session),
            source: const OpenValue.known(UsageSource.native),
            observedAt: DateTime.utc(2026, 12, 29, 12, 1),
            cumulative: true,
            tokens: TokenBreakdown(input: 200, cacheRead: 800, cacheWrite: 0),
          ),
        ],
      );
      await tester.pumpWidget(rig.buildApp(width: 900));
      await tester.pumpAndSettle();

      final cacheKnob = find.byKey(
        const ValueKey('workspace-pinned-cacheUsage'),
      );
      expect(cacheKnob, findsOneWidget);
      final ring = tester.widget<UsageRing>(
        find.descendant(of: cacheKnob, matching: find.byType(UsageRing)),
      );
      final theme = Theme.of(tester.element(cacheKnob));
      // Cold-start 0% with positive cacheWrite renders error color (inverted).
      expect(ring.state, UsageRingState.ok);
      expect(ring.fraction, 0.0);
      expect(ring.color, theme.colorScheme.error);
      final shown = find.byKey(const ValueKey('cache-usage-percent'));
      expect(tester.widget<Text>(shown).data, '0%');

      await tester.tap(cacheKnob);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('context-usage-cache-primary')),
        findsOneWidget,
      );
      // On the button and in the details.
      expect(find.text('0%'), findsNWidgets(2));
      expect(
        find.byKey(const ValueKey('context-usage-cache-session')),
        findsOneWidget,
      );
      expect(find.text('80%'), findsOneWidget);

      // Almost full is not full.
      rig.emitState(
        usage: [
          UsageObservation(
            id: 'turn-2',
            owner: SessionOwner(rig.ref),
            scope: const OpenValue.known(UsageScope.turn),
            source: const OpenValue.known(UsageSource.native),
            observedAt: DateTime.utc(2026, 12, 29, 12, 2),
            tokens: TokenBreakdown(input: 4, cacheRead: 996, cacheWrite: 0),
          ),
        ],
      );
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(shown).data, '99%');
      Color at(num? percent) => cacheHitColor(
        tester.element(cacheKnob),
        hitPercent: percent,
        available: percent != null,
      );
      final (green, yellow, red) = (at(100), at(94), at(49));
      expect({green, yellow, red, at(null)}, hasLength(4));
      expect([at(95), at(50), at(0)], [green, yellow, red]);
    },
  );

  testWidgets(
    'wide overflow Cache action closes menu and opens bounded popover (#762)',
    (tester) async {
      final rig = _UsageRig(
        tester,
        usageCapabilities: {
          UsageCapabilities.tokens: Capability(
            support: const OpenValue.known(Support.native),
            verified: true,
          ),
        },
      );
      addTearDown(rig.dispose);
      await rig.start();
      rig.emitState(
        usage: [
          UsageObservation(
            id: 'turn-1',
            owner: SessionOwner(rig.ref),
            scope: const OpenValue.known(UsageScope.turn),
            source: const OpenValue.known(UsageSource.native),
            observedAt: DateTime.utc(2026, 12, 29, 12, 0),
            tokens: TokenBreakdown(input: 100, cacheRead: 900, cacheWrite: 0),
          ),
        ],
      );
      await tester.pumpWidget(rig.buildApp(width: 900));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('workspace-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace-menu-cacheUsage')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('workspace-menu-cacheUsage')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('context-usage-popover')),
        findsOneWidget,
      );
      expect(find.text('90%'), findsOneWidget);
    },
  );
}
