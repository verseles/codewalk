import 'dart:async';

import 'package:codewalk/features/hosts/endpoint_health_controller.dart';
import 'package:codewalk/features/sessions/composer_input.dart';
import 'package:codewalk/features/sessions/session_agent_color.dart';
import 'package:codewalk/features/sessions/session_composer_controls.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/features/sessions/session_selection_chip.dart';
import 'package:codewalk/features/sessions/session_variant_menu.dart';
import 'package:codewalk/platform/sessions/permission_mode_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_selection.dart';
import 'package:codewalk/shared/sessions/session_unrestricted.dart';
import 'package:codewalk/shared/widgets/app_indeterminate_progress.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';

final _alpha = ModelEntry(
  id: 'alpha',
  providerId: 'prov',
  label: 'Alpha',
  variants: ['low', 'high'],
);
final _build = CatalogEntry(
  id: 'build',
  kind: const OpenValue.known(CatalogKind.agent),
  label: 'Build',
);
final _plan = CatalogEntry(
  id: 'plan',
  kind: const OpenValue.known(CatalogKind.agent),
  label: 'Plan',
);

InteractionRequest _permission(SessionRef ref, String id) => InteractionRequest(
  id: InteractionId(id),
  owner: SessionOwner(ref),
  kind: const OpenValue.known(InteractionKind.permission),
  title: 'Run a command',
  autoApprovable: false,
  choices: [
    ApprovalChoice(
      id: 'once',
      label: 'Allow once',
      allows: true,
      scope: const OpenValue.known(ApprovalScope.once),
      resolutionScope: const OpenValue.known(ResolutionScope.request),
    ),
  ],
);

void main() {
  late CatalogRig rig;
  late LiveDirectory directory;
  late PermissionModeStore policy;

  setUp(() async {
    rig = CatalogRig();
    await rig.save('a');
    await rig.sessions.initialize();
    directory = LiveDirectory();
    policy = PermissionModeStore(
      store: V2MetadataStore(backend: FakeMetadataBackend()),
    );
    await policy.initialize();
  });

  tearDown(() {
    policy.dispose();
    rig.dispose();
  });

  /// A live session showing [selection], with [permissions] waiting, under
  /// the composer's controls.
  Future<(SessionLiveController, LiveHandle)> open(
    WidgetTester tester, {
    String id = 'one',
    String? parent,
    int permissions = 0,
    Size size = const Size(800, 900),
    double keyboard = 0,
    bool nestedNavigator = false,
    Alignment alignment = Alignment.bottomCenter,
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) async {
    final source = CatalogSource(profile('a'));
    final summary = source.row(id, parent: parent);
    final ref = summary.info.ref;
    final live = SessionLiveController(
      hosts: rig.hosts,
      profile: profile('a'),
      summary: summary,
      directory: directory,
      permissionModes: policy,
    );
    addTearDown(live.dispose);
    final opening = live.start();
    final handle = directory.grant(ref)
      ..selectionAvailable = true
      ..selectionState = SessionSelectionState(
        selection: const Selection(
          modelId: 'alpha',
          modelProviderId: 'prov',
          modelVariant: 'high',
          agentId: 'build',
        ),
        models: [_alpha],
        agents: [_build, _plan],
      );
    await opening;
    handle.emit(
      SessionLiveView(
        session: ref,
        phase: SessionLivePhase.live,
        state: liveState(
          ref,
          interactions: [
            for (var i = 0; i < permissions; i++) _permission(ref, 'p$i'),
          ],
        ),
      ),
    );
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
    addTearDown(tester.view.reset);
    final controls = Align(
      alignment: alignment,
      child: SessionModelChip(live: live),
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: nestedNavigator
              ? Row(
                  children: [
                    const SizedBox(width: 260),
                    Expanded(
                      child: Navigator(
                        onGenerateRoute: (_) =>
                            MaterialPageRoute<void>(builder: (_) => controls),
                      ),
                    ),
                  ],
                )
              : controls,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (live, handle);
  }

  Finder chip(String key, String text) =>
      find.descendant(of: find.byKey(ValueKey(key)), matching: find.text(text));

  final modelChip = find.byKey(const ValueKey('live-model-chip'));

  final autoApprove = find.byKey(const ValueKey('live-auto-approve'));
  final pickOpen = find.byKey(const ValueKey('live-selection-search'));

  /// Scrolls the pick's list until [target] is built and shown.
  Future<void> reach(WidgetTester tester, Finder target) async {
    await tester.scrollUntilVisible(
      target,
      80,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('live-selection-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
  }

  /// Opens the one pick as the chip, `/model` and `/agent` open it (#485).
  Future<void> openPick(WidgetTester tester, SessionLiveController live) async {
    unawaited(showSessionSelection(tester.element(modelChip), live));
    await tester.pumpAndSettle();
  }

  Color chipColor(WidgetTester tester) =>
      tester.widget<Material>(modelChip).color!;

  /// The chip shows a wash of the agent's color over the surface.
  Color washed(WidgetTester tester, Color agent) => sessionAgentWash(
    agent,
    Theme.of(tester.element(modelChip)).colorScheme.surface,
  );

  testWidgets('one chip shows the model and variant on the agent color', (
    tester,
  ) async {
    await open(tester, permissions: 2);
    expect(chip('live-model-picker-trigger', 'Alpha'), findsOneWidget);
    expect(chip('live-model-effort-trigger', 'high'), findsOneWidget);
    expect(find.byKey(const ValueKey('live-agent-chip')), findsNothing);
    expect(find.byKey(const ValueKey('live-variant-chip')), findsNothing);
    // Build without a color of its own is green.
    expect(chipColor(tester), washed(tester, sessionDefaultAgentColor));
    // The pending permissions moved into the pick (#485).
    expect(find.byType(Badge), findsNothing);
  });

  testWidgets('the chip takes the agent color: own, plan, or the palette', (
    tester,
  ) async {
    final (_, handle) = await open(tester);
    Future<void> pick(String agent, List<CatalogEntry> agents) async {
      handle.selectionState = SessionSelectionState(
        selection: Selection(
          modelId: 'alpha',
          modelProviderId: 'prov',
          agentId: agent,
        ),
        models: [_alpha],
        agents: agents,
      );
      handle.emit(handle.current);
      await tester.pump();
      await tester.pump();
    }

    await pick('plan', [_build, _plan]);
    expect(chipColor(tester), washed(tester, sessionPlanAgentColor));
    final review = CatalogEntry(
      id: 'review',
      kind: const OpenValue.known(CatalogKind.agent),
      label: 'Review',
      color: '#123456',
    );
    await pick('review', [_build, _plan, review]);
    expect(chipColor(tester), washed(tester, const Color(0xFF123456)));
    final docs = CatalogEntry(
      id: 'docs',
      kind: const OpenValue.known(CatalogKind.agent),
      label: 'Docs',
    );
    await pick('docs', [_build, _plan, review, docs]);
    final docsColor = chipColor(tester);
    expect([
      for (final color in sessionAgentPalette) washed(tester, color),
    ], contains(docsColor));
    // The palette color follows the id alone, never the roster.
    await pick('docs', [docs]);
    expect(chipColor(tester), docsColor);
    expect(
      washed(tester, sessionAgentColor([_build, review, docs], 'docs')),
      docsColor,
    );
    // The label reads on any of them.
    expect(sessionAgentForeground(sessionPlanAgentColor), Colors.black);
    expect(sessionAgentForeground(sessionDefaultAgentColor), Colors.white);
  });

  testWidgets('the chip opens the pick of agent, model and variant', (
    tester,
  ) async {
    final (_, handle) = await open(tester);
    await tester.tap(find.byKey(const ValueKey('live-model-picker-trigger')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('live-selection-agent-plan')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('live-selection-agent-plan')));
    await tester.pumpAndSettle();
    expect(handle.selectionCalls, contains('agent:plan'));
  });

  testWidgets(
    'the pick\'s footer switches Ask or Allow all and picks an agent',
    (tester) async {
      final (live, handle) = await open(tester, permissions: 2);
      final l10n = V2Localizations.of(
        tester.element(find.byType(SessionModelChip)),
      );
      await openPick(tester, live);
      // The requests waiting for the user are counted beside the switch.
      expect(
        find.text(l10n.liveSelectionPermissionsWaiting(2)),
        findsOneWidget,
      );
      // The switch starts on the acknowledged default (auto-approve), turns it
      // off for this session and keeps the pick open.
      expect(tester.widget<SwitchListTile>(autoApprove).value, isTrue);
      // The title only names the switch; its state says on or off (#518).
      expect(find.text(l10n.livePermissionAutoApprove), findsOneWidget);
      await tester.tap(autoApprove);
      await tester.pumpAndSettle();
      expect(live.permissionModeState.mode, PermissionMode.ask);
      expect(tester.widget<SwitchListTile>(autoApprove).value, isFalse);
      expect(find.text(l10n.livePermissionAutoApprove), findsOneWidget);
      expect(pickOpen, findsOneWidget);
      await tester.tap(autoApprove);
      await tester.pumpAndSettle();
      expect(live.permissionModeState.mode, PermissionMode.allowAll);
      // Each agent shows its color.
      final dot = tester.widget<CircleAvatar>(
        find.descendant(
          of: find.byKey(const ValueKey('live-selection-agent-plan')),
          matching: find.byType(CircleAvatar),
        ),
      );
      expect(dot.backgroundColor, sessionPlanAgentColor);
      // The current agent sends nothing; another sends one switch and closes.
      await tester.tap(
        find.byKey(const ValueKey('live-selection-agent-build')),
      );
      await tester.pumpAndSettle();
      expect(pickOpen, findsNothing);
      expect(
        handle.selectionCalls.where((c) => c.startsWith('agent')),
        isEmpty,
      );
      await openPick(tester, live);
      await tester.tap(find.byKey(const ValueKey('live-selection-agent-plan')));
      await tester.pumpAndSettle();
      expect(handle.selectionCalls, contains('agent:plan'));
      expect(pickOpen, findsNothing);
    },
  );

  testWidgets('a pick the session can no longer take is said (#431)', (
    tester,
  ) async {
    final (live, handle) = await open(tester);
    final l10n = V2Localizations.of(
      tester.element(find.byType(SessionModelChip)),
    );
    await openPick(tester, live);
    // The server took an earlier switch and has not reported it yet.
    handle.awaitingEcho = true;
    await tester.tap(find.byKey(const ValueKey('live-selection-agent-plan')));
    await tester.pumpAndSettle();
    expect(handle.selectionCalls.where((c) => c.startsWith('agent')), isEmpty);
    expect(find.text(l10n.liveSelectionNotApplied), findsOneWidget);
  });

  testWidgets('a sub-conversation keeps its parent\'s choice', (tester) async {
    await open(tester, id: 'child', parent: 'one');
    expect(
      tester
          .widget<InkWell>(
            find.byKey(const ValueKey('live-model-picker-trigger')),
          )
          .onTap,
      isNull,
    );
    expect(
      find.byKey(const ValueKey('live-model-effort-trigger')),
      findsNothing,
    );
  });

  testWidgets('a short keyboard viewport keeps the footer reachable', (
    tester,
  ) async {
    final (live, handle) = await open(
      tester,
      size: const Size(800, 240),
      keyboard: 100,
    );
    await openPick(tester, live);
    // Too short for a fixed footer: it ends the list instead.
    await reach(tester, autoApprove);
    expect(autoApprove.hitTestable(), findsOneWidget);
    await tester.tap(autoApprove);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(autoApprove).value, isFalse);
    final plan = find.byKey(const ValueKey('live-selection-agent-plan'));
    await reach(tester, plan);
    expect(plan.hitTestable(), findsOneWidget);
    await tester.tap(plan);
    await tester.pumpAndSettle();
    expect(handle.selectionCalls, contains('agent:plan'));
    expect(tester.takeException(), isNull);
  });

  for (final (size, keyboard, locale) in [
    (const Size(390, 844), 350.0, const Locale('ar')),
    (const Size(800, 360), 140.0, const Locale('en')),
  ]) {
    testWidgets('the pick stays usable at 2x text: $size/$locale', (
      tester,
    ) async {
      final (live, _) = await open(
        tester,
        size: size,
        keyboard: keyboard,
        locale: locale,
        textScale: 2,
      );
      await openPick(tester, live);
      await reach(tester, autoApprove);
      await tester.ensureVisible(autoApprove);
      await tester.pumpAndSettle();
      // Shown above the keyboard and really reachable, inside the list's
      // clip.
      expect(autoApprove.hitTestable(), findsOneWidget);
      expect(
        tester.getCenter(autoApprove).dy,
        lessThanOrEqualTo(size.height - keyboard),
      );
      await tester.tap(autoApprove);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(autoApprove).value, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('an unset session selection is presented as the server default', (
    tester,
  ) async {
    final (_, handle) = await open(tester);
    handle.selectionState = SessionSelectionState(
      selection: const Selection(),
      models: [_alpha],
      agents: [_build],
    );
    handle.emit(handle.current);
    await tester.pump();
    await tester.pump();
    expect(chip('live-model-chip', 'Default'), findsOneWidget);
    // The server's default agent is green.
    expect(chipColor(tester), washed(tester, sessionDefaultAgentColor));
  });

  testWidgets('a selection still loading over known models shows the ring', (
    tester,
  ) async {
    final (_, handle) = await open(tester);
    final initial = handle.selectionState;
    final ring = find.descendant(
      of: modelChip,
      matching: find.byType(AppIndeterminateRing),
    );
    expect(ring, findsNothing);
    handle.selectionState = SessionSelectionState(
      selection: initial.selection,
      models: initial.models,
      agents: initial.agents,
      loading: true,
    );
    handle.emit(handle.current);
    await tester.pump();
    await tester.pump();
    expect(ring, findsOneWidget);
  });

  testWidgets('the model chip retains selection status in its semantics', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final (_, handle) = await open(tester);
    final l10n = V2Localizations.of(
      tester.element(find.byType(SessionModelChip)),
    );
    final initial = handle.selectionState;
    for (final (phase, notice, expected) in [
      (
        SessionSelectionPhase.pending,
        SessionSelectionNotice.none,
        l10n.liveSelectionPending,
      ),
      (
        SessionSelectionPhase.unconfirmed,
        SessionSelectionNotice.none,
        l10n.liveSelectionUnconfirmed,
      ),
      (
        initial.phase,
        SessionSelectionNotice.changedElsewhere,
        l10n.liveSelectionChangedElsewhere,
      ),
    ]) {
      handle.selectionState = SessionSelectionState(
        selection: initial.selection,
        models: initial.models,
        agents: initial.agents,
        phase: phase,
        notice: notice,
      );
      handle.emit(handle.current);
      // The fake broadcasts asynchronously; deliver the update before the
      // frame that rebuilds the chips (pending has a repeating spinner).
      await tester.pump();
      await tester.pump();
      expect(
        find.bySemanticsLabel(RegExp(RegExp.escape(expected))),
        findsOneWidget,
      );
      final tooltip = tester.widget<Tooltip>(
        find
            .ancestor(
              of: find.byKey(const ValueKey('live-model-picker-trigger')),
              matching: find.byType(Tooltip),
            )
            .first,
      );
      expect(tooltip.message, contains(expected));
      expect(tooltip.message, contains('Alpha#high'));
    }
    // A switch the server took and has not reported yet says why the chip
    // waits (#431).
    handle.selectionState = SessionSelectionState(
      selection: initial.selection,
      models: initial.models,
      agents: initial.agents,
      awaitingReport: true,
    );
    handle.emit(handle.current);
    await tester.pump();
    await tester.pump();
    expect(
      tester
          .widget<Tooltip>(
            find
                .ancestor(
                  of: find.byKey(const ValueKey('live-model-picker-trigger')),
                  matching: find.byType(Tooltip),
                )
                .first,
          )
          .message,
      contains(l10n.liveSelectionAwaitingReport),
    );
    semantics.dispose();
  });

  testWidgets('a locked chip opens only for a change to be checked', (
    tester,
  ) async {
    for (final (index, parent) in [null, 'parent'].indexed) {
      final (live, handle) = await open(tester, id: 's$index', parent: parent);
      final initial = handle.selectionState;
      for (final (phase, awaiting, opens) in [
        (SessionSelectionPhase.idle, true, false),
        (SessionSelectionPhase.unconfirmed, false, false),
        (SessionSelectionPhase.unconfirmed, true, parent == null),
      ]) {
        handle
          ..awaitingEcho = true
          ..selectionState = SessionSelectionState(
            selection: initial.selection,
            models: initial.models,
            agents: initial.agents,
            phase: phase,
            awaitingReport: awaiting,
          )
          ..emit(handle.current);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<InkWell>(
                find.byKey(const ValueKey('live-model-picker-trigger')),
              )
              .onTap,
          opens ? isNotNull : isNull,
          reason: '$phase $awaiting $parent',
        );
        expect(canShowSessionSelection(live), opens);
        expect(
          find.byKey(const ValueKey('live-model-effort-trigger')),
          findsNothing,
        );
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a failed permission write is said inside the pick', (
    tester,
  ) async {
    final backend = FakeMetadataBackend()
      ..failWrite = PermissionModeStore.overridesKey;
    policy.dispose();
    policy = PermissionModeStore(store: V2MetadataStore(backend: backend));
    await policy.initialize();
    final (live, _) = await open(tester);
    final l10n = V2Localizations.of(
      tester.element(find.byType(SessionModelChip)),
    );
    await openPick(tester, live);
    await tester.tap(autoApprove);
    await tester.pumpAndSettle();
    // The sheet would cover a snack bar, so the switch itself says it.
    expect(
      find.descendant(
        of: autoApprove,
        matching: find.text(l10n.livePermissionModeFailed),
      ),
      findsOneWidget,
    );
    expect(tester.widget<SwitchListTile>(autoApprove).value, isTrue);
    expect(pickOpen, findsOneWidget);
    // The next attempt clears it.
    backend.failWrite = null;
    await tester.tap(autoApprove);
    await tester.pumpAndSettle();
    expect(find.text(l10n.livePermissionModeFailed), findsNothing);
    expect(live.permissionModeState.mode, PermissionMode.ask);
  });

  testWidgets('a failure is red, the requests waiting keep their color', (
    tester,
  ) async {
    final backend = FakeMetadataBackend()
      ..failWrite = PermissionModeStore.overridesKey;
    policy.dispose();
    policy = PermissionModeStore(store: V2MetadataStore(backend: backend));
    await policy.initialize();
    final (live, _) = await open(tester, permissions: 2);
    final l10n = V2Localizations.of(
      tester.element(find.byType(SessionModelChip)),
    );
    await openPick(tester, live);
    await tester.tap(autoApprove);
    await tester.pumpAndSettle();
    final subtitle =
        tester.widget<SwitchListTile>(autoApprove).subtitle! as Text;
    final spans = (subtitle.textSpan! as TextSpan).children!.cast<TextSpan>();
    final error = Theme.of(tester.element(autoApprove)).colorScheme.error;
    expect(spans.first.text, l10n.livePermissionModeFailed);
    expect(spans.first.style?.color, error);
    expect(spans.last.text, l10n.liveSelectionPermissionsWaiting(2));
    expect(spans.last.style?.color, isNot(error));
  });

  testWidgets('the switch is the server\'s allow-everything rule (#494)', (
    tester,
  ) async {
    final (live, handle) = await open(tester);
    final l10n = V2Localizations.of(
      tester.element(find.byType(SessionModelChip)),
    );
    const off = SessionUnrestrictedState(phase: SessionUnrestrictedPhase.off);
    const on = SessionUnrestrictedState(
      phase: SessionUnrestrictedPhase.on,
      inEffect: true,
    );
    handle
      ..unrestrictedAvailable = true
      ..unrestrictedState = off
      ..unrestrictedAction = (change) => switch (change) {
        'enable' => on,
        'disable' => off,
        _ => handle.unrestrictedState,
      };
    handle.emit(handle.current);
    await tester.pump();
    await openPick(tester, live);
    // Opening the pick reads the rules again.
    expect(handle.unrestrictedCalls, ['refresh']);
    // The local default is Allow all, yet the server says OFF.
    expect(live.permissionModeState.mode, PermissionMode.allowAll);
    expect(tester.widget<SwitchListTile>(autoApprove).value, isFalse);
    await tester.tap(autoApprove);
    await tester.pumpAndSettle();
    expect(handle.unrestrictedCalls.last, 'enable');
    expect(tester.widget<SwitchListTile>(autoApprove).value, isTrue);
    // No line explains the server's rule any more (#518).
    expect(tester.widget<SwitchListTile>(autoApprove).subtitle, isNull);
    await tester.tap(autoApprove);
    await tester.pumpAndSettle();
    expect(handle.unrestrictedCalls.last, 'disable');
    expect(tester.widget<SwitchListTile>(autoApprove).value, isFalse);
    // The local mode is never the switch while the server has spoken.
    expect(live.permissionModeState.mode, PermissionMode.allowAll);

    // A rule another client added reads ON and can be removed.
    handle.unrestrictedState = const SessionUnrestrictedState(
      phase: SessionUnrestrictedPhase.elsewhere,
      inEffect: true,
    );
    handle.emit(handle.current);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(autoApprove).value, isTrue);
    await tester.tap(autoApprove);
    await tester.pumpAndSettle();
    expect(handle.unrestrictedCalls.last, 'disable');
    expect(tester.widget<SwitchListTile>(autoApprove).value, isFalse);

    // A rule that is no longer last is not in effect: OFF, and ON adds it.
    handle.unrestrictedState = const SessionUnrestrictedState(
      phase: SessionUnrestrictedPhase.conflict,
    );
    handle.emit(handle.current);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(autoApprove).value, isFalse);
    await tester.tap(autoApprove);
    await tester.pumpAndSettle();
    expect(handle.unrestrictedCalls.last, 'enable');

    // A refused write is said inside the pick, in the error color.
    handle.unrestrictedState = const SessionUnrestrictedState(
      phase: SessionUnrestrictedPhase.off,
      notice: SessionUnrestrictedNotice.refused,
    );
    handle.emit(handle.current);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: autoApprove,
        matching: find.text(l10n.liveUnrestrictedRefused),
      ),
      findsOneWidget,
    );

    // While the rules are unread, the local default is the switch.
    handle.unrestrictedState = const SessionUnrestrictedState();
    handle.emit(handle.current);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(autoApprove).value, isTrue);
    final calls = handle.unrestrictedCalls.length;
    await tester.tap(autoApprove);
    await tester.pumpAndSettle();
    expect(live.permissionModeState.mode, PermissionMode.ask);
    expect(handle.unrestrictedCalls, hasLength(calls));
  });

  testWidgets('separate Unrestricted confirms only when enabling', (
    tester,
  ) async {
    final (live, handle) = await open(tester);
    final l10n = V2Localizations.of(
      tester.element(find.byType(SessionModelChip)),
    );
    const off = SessionUnrestrictedState(phase: SessionUnrestrictedPhase.off);
    const on = SessionUnrestrictedState(
      phase: SessionUnrestrictedPhase.on,
      inEffect: true,
    );
    handle
      ..unrestrictedControl = SessionUnrestrictedControl.separateWithoutSandbox
      ..unrestrictedAvailable = true
      ..unrestrictedState = off
      ..unrestrictedAction = (change) => switch (change) {
        'enable' => on,
        'disable' => off,
        _ => handle.unrestrictedState,
      };
    handle.emit(handle.current);
    await tester.pump();
    await openPick(tester, live);
    final unrestricted = find.byKey(const ValueKey('live-unrestricted'));
    final warning = find.text(l10n.liveUnrestrictedWarning);
    expect(autoApprove, findsOneWidget);
    expect(unrestricted, findsOneWidget);
    expect(find.text(l10n.liveUnrestrictedTitle), findsOneWidget);
    expect(warning, findsOneWidget);
    expect(
      tester.widget<Text>(warning).style?.color,
      Theme.of(tester.element(warning)).colorScheme.error,
    );
    expect(tester.widget<SwitchListTile>(autoApprove).value, isTrue);
    expect(tester.widget<SwitchListTile>(unrestricted).value, isFalse);
    final initialCalls = List.of(handle.unrestrictedCalls);

    await tester.ensureVisible(unrestricted);
    await tester.tap(unrestricted);
    await tester.pumpAndSettle();
    expect(find.text(l10n.liveUnrestrictedConfirmTitle), findsOneWidget);
    expect(find.text(l10n.liveUnrestrictedConfirmBody), findsOneWidget);
    await tester.tap(find.text(l10n.commonCancel));
    await tester.pumpAndSettle();
    expect(handle.unrestrictedCalls, initialCalls);

    await tester.tap(unrestricted);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.liveUnrestrictedConfirmAction));
    await tester.pumpAndSettle();
    expect(handle.unrestrictedCalls, [...initialCalls, 'enable']);
    expect(tester.widget<SwitchListTile>(unrestricted).value, isTrue);

    await tester.tap(unrestricted);
    await tester.pumpAndSettle();
    expect(find.text(l10n.liveUnrestrictedConfirmTitle), findsNothing);
    expect(handle.unrestrictedCalls, [...initialCalls, 'enable', 'disable']);
    expect(tester.widget<SwitchListTile>(unrestricted).value, isFalse);

    await tester.ensureVisible(autoApprove);
    await tester.tap(autoApprove);
    await tester.pumpAndSettle();
    expect(live.permissionModeState.mode, PermissionMode.ask);
    expect(handle.unrestrictedCalls, [...initialCalls, 'enable', 'disable']);

    handle.unrestrictedAvailable = false;
    handle.emit(handle.current);
    await tester.pumpAndSettle();
    expect(unrestricted, findsNothing);
    expect(autoApprove, findsOneWidget);

    handle
      ..unrestrictedAvailable = true
      ..unrestrictedControl = SessionUnrestrictedControl.autoApprove;
    handle.emit(handle.current);
    await tester.pumpAndSettle();
    expect(unrestricted, findsNothing);
    expect(autoApprove, findsOneWidget);
  });

  testWidgets('an unreadable permission policy is unavailable, not off', (
    tester,
  ) async {
    policy.dispose();
    policy = PermissionModeStore(
      store: V2MetadataStore(backend: FakeMetadataBackend()..failRead = true),
    );
    await policy.initialize();
    final (live, _) = await open(tester);
    final l10n = V2Localizations.of(
      tester.element(find.byType(SessionModelChip)),
    );
    await openPick(tester, live);
    expect(find.text(l10n.livePermissionModeUnavailable), findsOneWidget);
    expect(find.text(l10n.livePermissionAutoApprove), findsNothing);
    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(const ValueKey('live-auto-approve')),
          )
          .onChanged,
      isNull,
    );
  });

  testWidgets(
    'tapping effort opens effort menu directly, picks variant or Auto, and no-ops on same value (#583)',
    (tester) async {
      final (_, handle) = await open(tester);
      final effort = find.byKey(const ValueKey('live-model-effort-trigger'));
      expect(effort, findsOneWidget);

      // Tapping effort opens the effort menu directly, not the full picker.
      await tester.tap(effort);
      await tester.pumpAndSettle();
      expect(pickOpen, findsNothing);
      expect(
        find.byKey(const ValueKey('live-selection-auto-prov/alpha')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('live-selection-variant-prov/alpha#low')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('live-selection-variant-prov/alpha#high')),
        findsOneWidget,
      );

      // Picking the already-active variant sends nothing.
      await tester.tap(
        find.byKey(const ValueKey('live-selection-variant-prov/alpha#high')),
      );
      await tester.pumpAndSettle();
      expect(handle.selectionCalls, isEmpty);

      // Picking another variant sends exactly one model switch.
      await tester.tap(effort);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('live-selection-variant-prov/alpha#low')),
      );
      await tester.pumpAndSettle();
      expect(handle.selectionCalls, ['model:prov/alpha:low']);

      // Picking Auto clears the variant (null).
      await tester.tap(effort);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('live-selection-auto-prov/alpha')),
      );
      await tester.pumpAndSettle();
      expect(handle.selectionCalls, [
        'model:prov/alpha:low',
        'model:prov/alpha',
      ]);
    },
  );

  testWidgets(
    'effort menu handles unlisted variant, stale change while open, unconfirmed, and non-actionable states (#583)',
    (tester) async {
      final (_, handle) = await open(tester);
      final l10n = V2Localizations.of(
        tester.element(find.byType(SessionModelChip)),
      );
      final effort = find.byKey(const ValueKey('live-model-effort-trigger'));

      // Unlisted current variant stays clearable via Auto.
      handle.selectionState = SessionSelectionState(
        selection: const Selection(
          modelId: 'alpha',
          modelProviderId: 'prov',
          modelVariant: 'legacy-effort',
          agentId: 'build',
        ),
        models: [ModelEntry(id: 'alpha', providerId: 'prov', label: 'Alpha')],
        agents: [_build],
      );
      handle.emit(handle.current);
      await tester.pump();
      await tester.pump();
      expect(
        chip('live-model-effort-trigger', 'legacy-effort'),
        findsOneWidget,
      );
      await tester.tap(effort);
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey('live-selection-variant-prov/alpha#legacy-effort'),
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('live-selection-auto-prov/alpha')),
      );
      await tester.pumpAndSettle();
      expect(handle.selectionCalls, ['model:prov/alpha']);

      // Restore Alpha#high for stale-menu test (away-and-back invalidates too).
      handle.selectionCalls.clear();
      final highState = SessionSelectionState(
        selection: const Selection(
          modelId: 'alpha',
          modelProviderId: 'prov',
          modelVariant: 'high',
          agentId: 'build',
        ),
        models: [_alpha],
        agents: [_build],
      );
      handle.selectionState = highState;
      handle.emit(handle.current);
      await tester.pump();
      await tester.pump();

      await tester.tap(effort);
      await tester.pumpAndSettle();
      // Competing switch changes away and back while menu is open.
      handle.selectionState = SessionSelectionState(
        selection: const Selection(
          modelId: 'alpha',
          modelProviderId: 'prov',
          modelVariant: 'low',
          agentId: 'build',
        ),
        models: [_alpha],
        agents: [_build],
      );
      handle.emit(handle.current);
      await tester.pump();
      handle.selectionState = highState;
      handle.emit(handle.current);
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('live-selection-variant-prov/alpha#low')),
      );
      await tester.pumpAndSettle();
      expect(handle.selectionCalls, isEmpty);
      expect(find.text(l10n.liveSelectionNotApplied), findsOneWidget);
      ScaffoldMessenger.of(tester.element(effort)).clearSnackBars();
      await tester.pumpAndSettle();

      // A non-identical Selection with equal fields (e.g. snapshot rehydration)
      // while the effort menu is open does not spuriously invalidate the pick.
      await tester.tap(effort);
      await tester.pumpAndSettle();
      handle.selectionState = SessionSelectionState(
        selection: Selection(
          modelId: String.fromCharCodes('alpha'.codeUnits),
          modelProviderId: String.fromCharCodes('prov'.codeUnits),
          modelVariant: String.fromCharCodes('high'.codeUnits),
          agentId: String.fromCharCodes('build'.codeUnits),
        ),
        models: [_alpha],
        agents: [_build],
      );
      handle.emit(handle.current);
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('live-selection-variant-prov/alpha#low')),
      );
      await tester.pumpAndSettle();
      expect(handle.selectionCalls, ['model:prov/alpha:low']);
      handle.selectionCalls.clear();

      // Unconfirmed state still allows superseding via the effort shortcut.
      handle.selectionState = SessionSelectionState(
        selection: highState.selection,
        models: [_alpha],
        agents: [_build],
        phase: SessionSelectionPhase.unconfirmed,
      );
      handle.emit(handle.current);
      await tester.pump();
      await tester.pump();
      expect(effort, findsOneWidget);
      await tester.tap(effort);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('live-selection-variant-prov/alpha#low')),
      );
      await tester.pumpAndSettle();
      expect(handle.selectionCalls, ['model:prov/alpha:low']);

      // Non-actionable cases show no effort trigger: Auto (null variant),
      // pending, missing catalog, and defaultModel#variant.
      for (final (reason, state) in [
        (
          'auto',
          SessionSelectionState(
            selection: const Selection(
              modelId: 'alpha',
              modelProviderId: 'prov',
              agentId: 'build',
            ),
            models: [_alpha],
            agents: [_build],
          ),
        ),
        (
          'pending',
          SessionSelectionState(
            selection: highState.selection,
            models: [_alpha],
            agents: [_build],
            phase: SessionSelectionPhase.pending,
          ),
        ),
        (
          'catalog-missing',
          SessionSelectionState(
            selection: highState.selection,
            models: const [],
            agents: [_build],
          ),
        ),
        (
          'default-model-variant',
          SessionSelectionState(
            selection: const Selection(agentId: 'build'),
            models: [_alpha],
            agents: [_build],
            defaultModel: 'Alpha#high',
          ),
        ),
      ]) {
        handle.selectionState = state;
        handle.emit(handle.current);
        await tester.pump();
        await tester.pump();
        expect(effort, findsNothing, reason: reason);
      }
    },
  );

  testWidgets(
    'effort trigger exposes semantic tap actions, visible split divider, keyboard activation, and narrow ComposerFrame support (#583)',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final (_, handle) = await open(tester);
      final l10n = V2Localizations.of(
        tester.element(find.byType(SessionModelChip)),
      );
      final pickerFinder = find.byKey(
        const ValueKey('live-model-picker-trigger'),
      );
      final effortFinder = find.byKey(
        const ValueKey('live-model-effort-trigger'),
      );
      final dividerFinder = find.byKey(
        const ValueKey('live-model-split-divider'),
      );

      // Split divider ColoredBox spans the pill height cleanly (non-zero painted height).
      final dividerSize = tester.getSize(dividerFinder);
      expect(dividerSize.width, 1.0);
      expect(dividerSize.height, greaterThan(0));
      expect(tester.widget<ColoredBox>(dividerFinder), isA<ColoredBox>());

      // Blank current variant normalizes to Auto without emitting duplicate keys.
      expect(sessionVariantValues(const ['low', 'high'], ''), [
        '',
        'low',
        'high',
      ]);

      // Both triggers expose SemanticsAction.tap without duplicate tooltip text.
      final pickerSemantics = tester.getSemantics(pickerFinder);
      final effortSemantics = tester.getSemantics(effortFinder);
      expect(
        pickerSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
        isTrue,
      );
      expect(
        effortSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
        isTrue,
      );
      expect(effortSemantics.label, l10n.liveSelectionChangeEffort('high'));

      // Screen-reader semantic tap activates the effort menu directly.
      tester.semantics.tap(find.semantics.byLabel(effortSemantics.label));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('live-selection-variant-prov/alpha#low')),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // Screen-reader semantic tap activates the full picker on the model half.
      tester.semantics.tap(find.semantics.byLabel(pickerSemantics.label));
      await tester.pumpAndSettle();
      expect(pickOpen, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      handle.selectionCalls.clear();

      // Traverse via Tab to the effort InkWell, activate via Enter, dismiss via Escape.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('live-selection-variant-prov/alpha#low')),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(handle.selectionCalls, isEmpty);

      // Locked sub-conversation omits SemanticsAction.tap.
      await open(tester, id: 'child', parent: 'one');
      final lockedSemantics = tester.getSemantics(pickerFinder);
      expect(
        lockedSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
        isFalse,
      );
      semantics.dispose();

      // Constrained ComposerFrame on a narrow 320px phone at 2x text scale
      // keeps the independent effort trigger tappable (both LTR and RTL ar).
      for (final locale in const [Locale('en'), Locale('ar')]) {
        final (narrowLive, narrowHandle) = await open(
          tester,
          size: const Size(320, 640),
          locale: locale,
          textScale: 2.0,
        );
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 640),
              textScaler: TextScaler.linear(2.0),
            ),
            child: MaterialApp(
              localizationsDelegates: V2Localizations.localizationsDelegates,
              supportedLocales: V2Localizations.supportedLocales,
              locale: locale,
              home: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: ComposerFrame(
                    attachTooltip: 'Attach',
                    voiceTooltip: 'Voice',
                    action: const SizedBox(width: 40, height: 40),
                    chipBuilder: (_, open) =>
                        SessionModelChip(live: narrowLive, active: open),
                    field: (_, _) =>
                        const TextField(key: ValueKey('narrow-field')),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const ValueKey('narrow-field')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$locale');
        expect(effortFinder, findsOneWidget, reason: '$locale');
        await tester.tap(effortFinder);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('live-selection-variant-prov/alpha#low')),
          findsOneWidget,
          reason: '$locale',
        );
        await tester.tap(
          find.byKey(const ValueKey('live-selection-variant-prov/alpha#low')),
        );
        await tester.pumpAndSettle();
        expect(narrowHandle.selectionCalls, ['model:prov/alpha:low']);
      }

      // Impossibly narrow box falls back without showing variant text inside
      // the full-picker trigger.
      final (tinyLive, _) = await open(tester);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 70,
                child: SessionModelChip(live: tinyLive),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(effortFinder, findsNothing);
      expect(find.textContaining('high'), findsNothing);
    },
  );

  testWidgets(
    'effort pick queued during resume grace does not overwrite a newer model on reconnect (#583)',
    (tester) async {
      final clock = DateTime.utc(2026, 12, 7, 12, 0);
      final health = EndpointHealthController(
        hosts: rig.hosts,
        now: () => clock,
      );
      health.start(foreground: true);
      addTearDown(health.dispose);
      final beta = ModelEntry(
        id: 'beta',
        providerId: 'prov',
        label: 'Beta',
        variants: const ['low', 'high'],
      );
      final source = CatalogSource(profile('a'));
      final summary = source.row('grace');
      final ref = summary.info.ref;
      final live = SessionLiveController(
        hosts: rig.hosts,
        profile: profile('a'),
        summary: summary,
        directory: directory,
        health: health,
        now: () => clock,
      );
      addTearDown(live.dispose);
      final opening = live.start();
      final handle = directory.grant(ref)
        ..selectionAvailable = true
        ..selectionState = SessionSelectionState(
          selection: const Selection(
            modelId: 'alpha',
            modelProviderId: 'prov',
            modelVariant: 'high',
            agentId: 'build',
          ),
          models: [_alpha, beta],
          agents: [_build],
        );
      await opening;
      handle.emit(
        SessionLiveView(
          session: ref,
          phase: SessionLivePhase.live,
          state: liveState(ref),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: Center(child: SessionModelChip(live: live)),
          ),
        ),
      );
      await tester.pump();

      // Enter resume grace while reconnecting.
      health.setForeground(false);
      health.setForeground(true);
      handle.emit(
        SessionLiveView(session: ref, phase: SessionLivePhase.reconnecting),
      );
      await tester.pump();
      expect(live.resumeGrace, isTrue);

      // User picks 'low' on Alpha during grace -> deferred until live.
      await tester.tap(find.byKey(const ValueKey('live-model-effort-trigger')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('live-selection-variant-prov/alpha#low')),
      );
      await tester.pumpAndSettle();
      expect(live.selectionDeferred, isTrue);
      expect(handle.selectionCalls, isEmpty);

      // Server reconnects reporting that another client switched to Beta.
      handle.selectionState = SessionSelectionState(
        selection: const Selection(
          modelId: 'beta',
          modelProviderId: 'prov',
          modelVariant: 'high',
          agentId: 'build',
        ),
        models: [_alpha, beta],
        agents: [_build],
      );
      handle.emit(
        SessionLiveView(
          session: ref,
          phase: SessionLivePhase.live,
          state: liveState(ref),
        ),
      );
      await tester.pumpAndSettle();
      final l10n = V2Localizations.of(
        tester.element(find.byType(SessionModelChip)),
      );
      expect(live.selectionDeferred, isFalse);
      expect(live.canChangeSelection, isTrue);
      expect(handle.selectionCalls, isEmpty);
      expect(find.text(l10n.liveSelectionNotApplied), findsOneWidget);
    },
  );

  testWidgets(
    'switching from DeepSeek to non-DeepSeek while effort menu is open still shows not-applied snackbar (#583, #576)',
    (tester) async {
      final deepSeek = ModelEntry(
        id: 'deepseek-v4.1-flash',
        providerId: 'deepseek',
        label: 'DeepSeek V4.1 Flash',
        variants: const ['low', 'high'],
      );
      final (_, handle) = await open(tester);
      handle.selectionState = SessionSelectionState(
        selection: const Selection(
          modelId: 'deepseek-v4.1-flash',
          modelProviderId: 'deepseek',
          modelVariant: 'high',
          agentId: 'build',
        ),
        models: [deepSeek, _alpha],
        agents: [_build],
      );
      handle.emit(handle.current);
      await tester.pump();
      await tester.pump();

      final l10n = V2Localizations.of(
        tester.element(find.byType(SessionModelChip)),
      );
      final signal = find.byKey(const ValueKey('composer-deepseek-pricing'));
      expect(signal, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('live-model-effort-trigger')));
      await tester.pumpAndSettle();

      // Switch to non-DeepSeek while popup is open -> showDeepSeek flips true -> false.
      handle.selectionState = SessionSelectionState(
        selection: const Selection(
          modelId: 'alpha',
          modelProviderId: 'prov',
          modelVariant: 'high',
          agentId: 'build',
        ),
        models: [deepSeek, _alpha],
        agents: [_build],
      );
      handle.emit(handle.current);
      await tester.pump();
      await tester.pump();
      expect(signal, findsNothing);

      await tester.tap(
        find.byKey(
          const ValueKey(
            'live-selection-variant-deepseek/deepseek-v4.1-flash#low',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(handle.selectionCalls, isEmpty);
      expect(find.text(l10n.liveSelectionNotApplied), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
