import 'dart:convert';

import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/hosts/hosts_page.dart';
import 'package:codewalk/features/sessions/session_live_page.dart';
import 'package:codewalk/platform/sessions/session_draft_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk/shared/sessions/session_selection.dart';
import 'package:codewalk/shared/sessions/session_stop.dart';
import 'package:codewalk/shared/voice/speech_dictation.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import '../hosts/fakes.dart';
import '../storage/storage_fakes.dart';
import 'composer_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';
import 'workspace_support.dart';

void main() {
  testWidgets('the app bar fits a session page beside the list', (
    tester,
  ) async {
    // 600 dp puts the list beside a page narrower than the window.
    tester.view.physicalSize = const Size(600, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final rig = CatalogRig();
    await rig.save('a');
    final directory = LiveDirectory();
    final dependencies = createAppDependencies(
      initialLink: Uri(path: '/sessions'),
      profileRepository: rig.repository,
      endpointProber: FakeProber(),
      sessionCatalogFactory: rig.create,
      sessionLiveDirectory: () => directory,
    );
    await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
    await showSessionList(tester);
    final read = dependencies.sessions!.selectProfile('profile_a');
    final catalog = rig.sources.single;
    final row = catalog.row('one');
    catalog.respond([row]);
    await read;
    await tester.pumpAndSettle();
    final button = find.byKey(ValueKey('live-open-${row.info.ref.storageKey}'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
    await tester.pump();
    final ref = row.info.ref;
    final handle = directory.grant(ref, outbox: FakeOutbox())
      ..selectionAvailable = true
      ..selectionState = const SessionSelectionState(
        selection: Selection(modelId: 'a-long-model-name', agentId: 'build'),
      );
    await tester.pump();
    handle.emit(
      SessionLiveView(
        session: ref,
        phase: SessionLivePhase.live,
        state: liveState(ref),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // The model and agent are the composer's chips, not the app bar's.
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byKey(const ValueKey('live-model-chip')),
      ),
      findsNothing,
    );
    // On a phone the composer opens with focus, and only then shows its one
    // chip (#484).
    expect(find.byKey(const ValueKey('live-model-chip')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('live-composer-input')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('live-model-chip')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-agent-chip')), findsNothing);
    final l10n = dependencies.localizations.current;
    expect(find.text(l10n.composerLiveSession), findsNothing);
    // The conversation's state lives only in the status bar (#468).
    expect(find.byKey(const ValueKey('live-status')), findsNothing);
    expect(find.text(l10n.liveLive), findsNothing);
    final hosts = dependencies.hosts;
    final selected = hosts.profiles.single;
    hosts.observeAssessment(
      selected,
      hosts.credentialFor(selected)!,
      const EndpointAssessment(EndpointStatus.unreachable),
    );
    await tester.pump();
    final status = find.byKey(const ValueKey('composer-status'));
    expect(
      find.descendant(of: status, matching: find.text(l10n.statusOffline)),
      findsOneWidget,
    );
    expect(find.text(l10n.liveLive), findsNothing);
    hosts.observeAssessment(
      selected,
      hosts.credentialFor(selected)!,
      const EndpointAssessment(EndpointStatus.compatible),
    );
    await tester.pump();
    expect(
      find.descendant(of: status, matching: find.text(l10n.statusOffline)),
      findsNothing,
    );
    for (final assessment in [
      EndpointStatus.authenticationRequired,
      EndpointStatus.belowMinimum,
      EndpointStatus.legacyServer,
      EndpointStatus.unrecognized,
      EndpointStatus.unsupportedPlatform,
    ]) {
      hosts.observeAssessment(
        selected,
        hosts.credentialFor(selected)!,
        EndpointAssessment(assessment),
      );
      await tester.pump();
      // The bar never argues about server versions: an unusable server
      // reads as offline (#468).
      expect(
        find.descendant(
          of: status,
          matching: find.text(
            assessment == EndpointStatus.authenticationRequired
                ? l10n.hostsAuthRequired
                : l10n.statusOffline,
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: status, matching: find.text(l10n.liveIncompatible)),
        findsNothing,
      );
    }
    hosts.observeAssessment(
      selected,
      hosts.credentialFor(selected)!,
      const EndpointAssessment(EndpointStatus.unreachable),
    );
    handle.emit(
      SessionLiveView(
        session: ref,
        phase: SessionLivePhase.authRequired,
        state: liveState(ref),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: status, matching: find.text(l10n.hostsAuthRequired)),
      findsOneWidget,
    );
    hosts.observeAssessment(
      selected,
      hosts.credentialFor(selected)!,
      const EndpointAssessment(EndpointStatus.compatible),
    );
    handle.emit(
      SessionLiveView(
        session: ref,
        phase: SessionLivePhase.live,
        stale: true,
        state: liveState(ref),
      ),
    );
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.text(l10n.composerLiveSession), findsNothing);
    expect(
      find.descendant(of: status, matching: find.text(l10n.liveStale)),
      findsOneWidget,
    );
  });

  testWidgets('a failed turn\'s error card opens its one recovery (V2-055A)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final rig = CatalogRig();
    await rig.save('a');
    final directory = LiveDirectory();
    final dependencies = createAppDependencies(
      initialLink: Uri(path: '/sessions'),
      profileRepository: rig.repository,
      endpointProber: FakeProber(),
      sessionCatalogFactory: rig.create,
      sessionLiveDirectory: () => directory,
    );
    await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
    await showSessionList(tester);
    final l10n = dependencies.localizations.current;
    final read = dependencies.sessions!.selectProfile('profile_a');
    final catalog = rig.sources.single;
    final row = catalog.row('one');
    catalog.respond([row]);
    await read;
    await tester.pumpAndSettle();
    final button = find.byKey(ValueKey('live-open-${row.info.ref.storageKey}'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
    await tester.pump();
    final ref = row.info.ref;
    final handle = directory.grant(ref)
      ..selectionAvailable = true
      ..selectionState = SessionSelectionState(
        selection: const Selection(modelId: 'alpha', agentId: 'build'),
        models: [ModelEntry(id: 'alpha', providerId: 'prov', label: 'Alpha')],
        agents: [
          CatalogEntry(
            id: 'build',
            kind: const OpenValue.known(CatalogKind.agent),
            label: 'Build',
          ),
        ],
      );
    await tester.pump();
    void failWith(ErrorKind kind, ErrorAction action) => handle.emit(
      SessionLiveView(
        session: ref,
        phase: SessionLivePhase.live,
        state: liveState(
          ref,
          items: [
            TurnOutcome(
              meta: liveMeta(ref, 'o1'),
              kind: const OpenValue.known(OutcomeKind.failed),
              error: ErrorInfo(
                kind: OpenValue.known(kind),
                rawType: 'provider.auth',
                rawMessage: 'Denied by the provider.',
                action: OpenValue.known(action),
              ),
            ),
          ],
        ),
      ),
    );
    failWith(ErrorKind.auth, ErrorAction.changeModel);
    await tester.pumpAndSettle();
    expect(find.text(l10n.liveErrorAuth), findsOneWidget);
    expect(find.text('Denied by the provider.'), findsOneWidget);
    final action = find.byKey(const ValueKey('live-error-action'));
    expect(find.text(l10n.liveErrorChooseModel), findsOneWidget);
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('live-selection-agent-build')),
      findsOneWidget,
    );
    await tester.tapAt(const Offset(195, 20));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('live-selection-agent-build')),
      findsNothing,
    );
    expect(handle.selectionCalls, ['refresh']);
    // Without the model and agent sheet, the card keeps no button.
    handle.selectionAvailable = false;
    failWith(ErrorKind.auth, ErrorAction.changeModel);
    await tester.pumpAndSettle();
    expect(find.text(l10n.liveErrorAuth), findsOneWidget);
    expect(action, findsNothing);
    // An unsupported version opens the servers page.
    failWith(ErrorKind.versionUnsupported, ErrorAction.upgrade);
    await tester.pumpAndSettle();
    expect(find.text(l10n.liveErrorOpenServers), findsOneWidget);
    await tester.ensureVisible(action);
    expect(find.byType(HostsPage), findsNothing);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(find.byType(HostsPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(390, 844), const Size(1280, 800)]) {
    for (final locale in V2Localizations.supportedLocales) {
      testWidgets(
        'live read-only view from the catalog $size/${locale.languageCode}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final rig = CatalogRig();
          await rig.save('a');
          final directory = LiveDirectory();
          final dependencies = createAppDependencies(
            initialLink: Uri(path: '/sessions'),
            profileRepository: rig.repository,
            endpointProber: FakeProber(),
            sessionCatalogFactory: rig.create,
            sessionLiveDirectory: () => directory,
          );
          dependencies.preferences.setLocale(locale);
          await tester.pumpWidget(
            CodeWalkV2Bootstrap(dependencies: dependencies),
          );
          await showSessionList(tester);
          final l10n = dependencies.localizations.current;
          final read = dependencies.sessions!.selectProfile('profile_a');
          final catalog = rig.sources.single;
          final row = catalog.row('one', title: '<b>Plain title</b>');
          catalog.respond([row]);
          await read;
          await tester.pumpAndSettle();
          final button = find.byKey(
            ValueKey('live-open-${row.info.ref.storageKey}'),
          );
          await tester.ensureVisible(button);
          await tester.tap(button);
          await tester.pump();
          await tester.pump();
          expect(find.byType(SessionLivePage), findsOneWidget);
          await tester.pump(const Duration(seconds: 7));
          expect(find.text(l10n.liveConnecting), findsWidgets);
          final ref = row.info.ref;
          final handle = directory.grant(ref)
            ..selectionAvailable = true
            ..selectionState = const SessionSelectionState(
              selection: Selection(
                modelId: 'a-long-model-name',
                agentId: 'build',
              ),
            );
          await tester.pump();
          handle.emit(
            SessionLiveView(
              session: ref,
              phase: SessionLivePhase.live,
              lastSyncedAt: DateTime.utc(2026, 10, 15, 12),
              state: liveState(
                ref,
                hasMore: true,
                // More history the lease cannot page in: the limit shows.
                cursor: 'older',
                execution: const ExecutionState(
                  kind: OpenValue.known(ExecutionKind.interruptedPendingResume),
                  lastOutcome: ExecutionOutcome(
                    OpenValue.known(ExecutionOutcomeKind.failed),
                  ),
                ),
                interactions: [
                  InteractionRequest(
                    id: const InteractionId('perm'),
                    owner: SessionOwner(ref),
                    kind: const OpenValue.known(InteractionKind.permission),
                    title: 'do-not-answer',
                  ),
                ],
                items: [
                  AssistantText(
                    meta: liveMeta(ref, 'a1'),
                    text: '<b>Bold body</b>',
                    complete: false,
                    prefixMissing: true,
                  ),
                  ToolCall(
                    meta: liveMeta(ref, 't1'),
                    kind: const OpenValue.known(ToolKind.read),
                    rawName: 'read',
                    output: CanonicalValue({'private': 'do-not-render'}),
                  ),
                  TurnOutcome(
                    meta: liveMeta(ref, 'o1'),
                    kind: const OpenValue.known(OutcomeKind.interrupted),
                  ),
                ],
              ),
            ),
          );
          await tester.pumpAndSettle();
          final status = find.byKey(const ValueKey('composer-status'));
          expect(find.text(l10n.liveLive), findsNothing);
          // A wait for the user outranks the interruption (#468).
          expect(
            find.descendant(of: status, matching: find.text(l10n.liveNeedsYou)),
            findsOneWidget,
          );
          expect(find.text(l10n.liveResuming), findsNothing);
          // The earlier turn's result is not the interrupted turn's (#423).
          expect(find.text(l10n.liveOutcomeFailed), findsNothing);
          expect(find.text(l10n.liveOutcomeInterrupted), findsOneWidget);
          await tester.scrollUntilVisible(
            find.byKey(const ValueKey('live-history-limit')),
            -120,
            scrollable: find
                .descendant(
                  of: find.byType(SessionLivePage),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          expect(find.text(l10n.historyLimit), findsOneWidget);
          expect(find.textContaining(l10n.liveLastSynced), findsNothing);
          // V2-071A: <b> renders rich (bold) with … prefix, not literal tags.
          expect(find.textContaining('Bold body'), findsWidgets);
          expect(find.text('…<b>Bold body</b>'), findsNothing);
          expect(find.textContaining('do-not-render'), findsNothing);
          expect(find.textContaining('do-not-answer'), findsNothing);
          expect(find.byType(TextField), findsNothing);
          expect(find.byKey(const ValueKey('live-composer')), findsOneWidget);
          expect(find.byKey(const ValueKey('live-retry')), findsNothing);
          // Without prompt sending there is no next prompt to pick a model
          // or agent for: the composer's chips are absent.
          expect(find.byKey(const ValueKey('live-model-chip')), findsNothing);
          // A wait for the user is announced to screen readers.
          expect(
            tester.getSemantics(find.text(l10n.liveNeedsYou)),
            matchesSemantics(label: l10n.liveNeedsYou, isLiveRegion: true),
          );

          // Stop does not depend on a prompt ledger, and shutdown-resuming
          // above never offered it. Keep the projected partial output.
          expect(find.byKey(const ValueKey('live-stop')), findsNothing);
          handle.stopAvailable = true;
          handle.stopAction = (_) async =>
              const SessionStopState(phase: SessionStopPhase.idle);
          handle.emit(
            SessionLiveView(
              session: ref,
              phase: SessionLivePhase.live,
              state: liveState(
                ref,
                items: handle.current.state!.timeline,
                execution: const ExecutionState(
                  kind: OpenValue.known(ExecutionKind.running),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final stop = find.byKey(const ValueKey('live-stop'));
          expect(stop, findsOneWidget);
          await tester.tap(stop);
          await tester.pumpAndSettle();
          expect(handle.stops, hasLength(1));
          expect(find.text(l10n.liveStopIdle), findsOneWidget);
          expect(
            tester.getSemantics(find.text(l10n.liveStopIdle)),
            matchesSemantics(label: l10n.liveStopIdle, isLiveRegion: true),
          );
          expect(find.textContaining('Bold body'), findsWidgets);

          // A set-aside session keeps its resident state visible, marked stale.
          handle.emit(
            SessionLiveView(
              session: ref,
              phase: SessionLivePhase.degraded,
              failure: SessionLiveFailure.unavailable,
              stale: true,
              lastSyncedAt: DateTime.utc(2026, 10, 15, 12),
              state: handle.current.state,
            ),
          );
          await tester.pumpAndSettle();
          // One line: the phase says more than staleness does.
          expect(find.text(l10n.liveStale), findsNothing);
          // A session set aside says so, not that it never opened.
          expect(
            find.descendant(of: status, matching: find.text(l10n.liveDegraded)),
            findsOneWidget,
          );
          expect(find.text(l10n.liveUnavailable), findsNothing);
          expect(find.textContaining('Bold body'), findsWidgets);
          final retry = find.byKey(const ValueKey('live-retry'));
          expect(retry, findsOneWidget);
          await tester.tap(retry);
          await tester.pump();
          expect(directory.opens, hasLength(2));
          expect(handle.closes, 1);
          directory.fail(SessionLiveFailure.sourceChanged);
          await tester.pumpAndSettle();
          expect(find.text(l10n.liveSourceChanged), findsOneWidget);
          expect(find.text(l10n.liveUnavailable), findsNothing);
          await tester.tap(find.byKey(const ValueKey('live-retry')));
          await tester.pump();
          await tester.pump();
          expect(directory.opens, hasLength(3));
          final again = directory.grant(ref);

          final context = tester.element(find.byType(SessionLivePage));
          expect(
            Directionality.of(context),
            {'ar', 'ur'}.contains(locale.languageCode)
                ? TextDirection.rtl
                : TextDirection.ltr,
          );
          // The system back at a root session opens the list drawer of a
          // compact window and, without one, leaves the app; the open tab
          // keeps the lease until the tab or the app closes.
          final pops = recordSystemPops(tester);
          expect(await tester.binding.handlePopRoute(), isTrue);
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(find.byType(SessionLivePage), findsOneWidget);
          expect(again.closes, 0);
          expect(
            dependencies.router.routeInformationProvider.value.uri.path,
            '/s/profile_a/${ref.nativeId}',
          );
          if (size.width < 600) {
            expect(sessionListDrawerOpen(tester), isTrue);
            expect(pops, isEmpty);
          } else {
            expect(pops, ['SystemNavigator.pop']);
          }
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          expect(again.closes, 1);
          expect(directory.closes, 1);
          rig.dispose();
        },
      );
    }
  }
  for (final size in [
    const Size(390, 844),
    const Size(844, 390),
    const Size(1280, 800),
  ]) {
    for (final locale in V2Localizations.supportedLocales) {
      testWidgets('live composer $size/${locale.languageCode}', (tester) async {
        // The catalog is reached upright; the live screen is checked at
        // [size].
        tester.view.physicalSize = size.width > size.height
            ? size.flipped
            : size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        // Waiting prompts breathe until delivered (#502); held still, the
        // screen can settle.
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        final rig = CatalogRig();
        await rig.save('a');
        final directory = LiveDirectory();
        final dependencies = createAppDependencies(
          initialLink: Uri(path: '/sessions'),
          profileRepository: rig.repository,
          endpointProber: FakeProber(),
          sessionCatalogFactory: rig.create,
          sessionLiveDirectory: () => directory,
        );
        dependencies.preferences.setLocale(locale);
        await tester.pumpWidget(
          CodeWalkV2Bootstrap(dependencies: dependencies),
        );
        await showSessionList(tester);
        final l10n = dependencies.localizations.current;
        final read = dependencies.sessions!.selectProfile('profile_a');
        final catalog = rig.sources.single;
        final row = catalog.row('one');
        catalog.respond([row]);
        await read;
        await tester.pumpAndSettle();
        final button = find.byKey(
          ValueKey('live-open-${row.info.ref.storageKey}'),
        );
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pump();
        await tester.pump();
        tester.view.physicalSize = size;
        final ref = row.info.ref;
        final long = 'A long queued message ' * 20;
        final outbox = FakeOutbox()
          ..list.addAll([
            entryOf(
              ref,
              'mine',
              'msg_0001',
              long,
              Delivery.queue,
              SubmissionKind.admitted,
            ),
            entryOf(
              ref,
              'lost',
              'msg_0003',
              'Lost',
              Delivery.steer,
              SubmissionKind.uncertain,
            ),
          ]);
        final handle = directory.grant(ref, outbox: outbox);
        await tester.pump();
        handle.emit(
          SessionLiveView(
            session: ref,
            phase: SessionLivePhase.live,
            lastSyncedAt: DateTime.utc(2026, 10, 15, 12),
            state: liveState(
              ref,
              pending: [
                pendingRow(ref, 'msg_0001', long),
                pendingRow(ref, 'msg_0002', 'Theirs', delivery: Delivery.steer),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (size.width > size.height) {
          // A keyboard over a landscape phone leaves the body little room.
          tester.view.viewInsets = const FakeViewPadding(bottom: 200);
          addTearDown(tester.view.resetViewInsets);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          // The field and its send button stay whole above the keyboard.
          final visible = Rect.fromLTRB(0, 0, size.width, size.height - 200);
          for (final key in ['live-composer-input', 'live-composer-send']) {
            final box = tester.getRect(find.byKey(ValueKey(key)));
            expect(visible.contains(box.topLeft), isTrue, reason: key);
            expect(
              visible.contains(box.bottomRight - const Offset(1, 1)),
              isTrue,
              reason: key,
            );
            expect(box.height, greaterThanOrEqualTo(40), reason: key);
          }
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
        }
        expect(find.text(l10n.composerLiveSession), findsNothing);
        expect(find.text(l10n.liveSendUnavailable), findsNothing);
        expect(find.byKey(const ValueKey('live-composer')), findsOneWidget);
        // Waiting messages, this device's and another client's, are pinned
        // at the end of the timeline as bubbles with no actions; none waits
        // above the composer (#502).
        expect(find.byKey(const ValueKey('live-waiting')), findsNothing);
        expect(
          find.textContaining('Theirs', findRichText: true),
          findsOneWidget,
        );
        expect(
          find.textContaining('A long queued message', findRichText: true),
          findsOneWidget,
        );
        expect(find.byTooltip(l10n.composerCancel), findsNothing);
        expect(
          find.byKey(const ValueKey('live-row-check-lost')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('live-row-again-lost')),
          findsOneWidget,
        );
        expect(
          Directionality.of(tester.element(find.byType(TextField))),
          locale.languageCode == 'ar' || locale.languageCode == 'ur'
              ? TextDirection.rtl
              : TextDirection.ltr,
        );
        final send = find.byKey(const ValueKey('live-composer-send'));
        // Holding Send makes queue the default (#470).
        await tester.longPress(send);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('live-delivery-queue')));
        await tester.pumpAndSettle();
        expect(dependencies.preferences.composerQueue, isTrue);
        await tester.enterText(find.byType(TextField), 'Hello');
        await tester.pump();
        await tester.tap(send);
        await tester.pumpAndSettle();
        expect(
          outbox.calls.where((c) => c.startsWith('submit')).single,
          endsWith(' queue Hello'),
        );
        expect(find.text('Hello'), findsNothing);
        expect(tester.takeException(), isNull);

        // All 14 locales and three layouts exercise the v1-style Send/Stop
        // slot swap, without changing draft text or canonical execution.
        handle.stopAvailable = true;
        handle.stopAction = (_) async =>
            const SessionStopState(phase: SessionStopPhase.idle);
        handle.emit(
          SessionLiveView(
            session: ref,
            phase: SessionLivePhase.live,
            state: liveState(
              ref,
              execution: const ExecutionState(
                kind: OpenValue.known(ExecutionKind.running),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('live-stop')), findsOneWidget);
        expect(find.byKey(const ValueKey('live-composer-send')), findsNothing);
        await tester.enterText(find.byType(TextField), 'Keep');
        await tester.pump();
        expect(find.byKey(const ValueKey('live-stop')), findsNothing);
        expect(
          find.byKey(const ValueKey('live-composer-send')),
          findsOneWidget,
        );
        await tester.enterText(find.byType(TextField), '');
        // Focus scrolls the field into view asynchronously. Let that scroll
        // settle before hit-testing the replacement trailing action.
        await tester.pumpAndSettle();
        final stopRect = tester.getRect(
          find.byKey(const ValueKey('live-stop')),
        );
        expect((Offset.zero & size).contains(stopRect.center), isTrue);
        await tester.tap(find.byKey(const ValueKey('live-stop')));
        await tester.pumpAndSettle();
        expect(handle.stops, hasLength(1));
        expect(find.text(l10n.liveStopIdle), findsOneWidget);
        // Running shows as the work in the status bar, not as a label.
        expect(find.text(l10n.liveRunning), findsNothing);
        expect(find.byKey(const ValueKey('composer-status')), findsOneWidget);
        expect(tester.takeException(), isNull);
        if (locale.languageCode != 'en') return;
        await tester.enterText(find.byType(TextField), 'Keep');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(find.text(l10n.liveStopEscapeHint), findsOneWidget);
        expect(handle.stops, hasLength(1));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(handle.stops, hasLength(2));
        expect(find.text('Keep'), findsOneWidget);
        // Dispatch a backlog of presses together. Only the last pair was
        // actually typed within 500 ms; sendKeyEvent can't set timestamps.
        final focus = Focus.of(tester.element(find.byType(TextField)));
        void escapeAt(int milliseconds) {
          focus.onKeyEvent!(
            focus,
            KeyDownEvent(
              physicalKey: PhysicalKeyboardKey.escape,
              logicalKey: LogicalKeyboardKey.escape,
              // As the engine sends it: Android puts milliseconds where
              // dart:ui reads microseconds.
              timeStamp: defaultTargetPlatform == TargetPlatform.android
                  ? Duration(microseconds: milliseconds)
                  : Duration(milliseconds: milliseconds),
            ),
          );
        }

        escapeAt(1000);
        escapeAt(1501);
        await tester.pump();
        expect(handle.stops, hasLength(2));
        escapeAt(2001);
        await tester.pumpAndSettle();
        expect(handle.stops, hasLength(3));
        expect(find.text('Keep'), findsOneWidget);
        // A draft survives a reopened lease.
        await tester.enterText(find.byType(TextField), 'Draft');
        handle.emit(
          SessionLiveView(
            session: ref,
            phase: SessionLivePhase.degraded,
            failure: SessionLiveFailure.unavailable,
          ),
        );
        await tester.pumpAndSettle();
        final retry = find.byKey(const ValueKey('live-retry'));
        await tester.ensureVisible(retry);
        await tester.tap(retry);
        await tester.pump();
        expect(find.byType(TextField), findsNothing);
        final again = directory.grant(ref, outbox: outbox);
        await tester.pump();
        again.emit(
          SessionLiveView(
            session: ref,
            phase: SessionLivePhase.live,
            lastSyncedAt: DateTime.utc(2026, 10, 15, 12),
            state: liveState(ref),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Draft'), findsOneWidget);
      });
    }
  }

  testWidgets('live timeline renders local project Markdown images (#561)', (
    tester,
  ) async {
    final png1x1 = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
    );
    final rig = CatalogRig();
    await rig.save('a');
    final directory = LiveDirectory();
    final dependencies = createAppDependencies(
      initialLink: Uri(path: '/sessions'),
      profileRepository: rig.repository,
      endpointProber: FakeProber(),
      sessionCatalogFactory: rig.create,
      sessionLiveDirectory: () => directory,
    );
    addTearDown(dependencies.dispose);
    await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
    await showSessionList(tester);
    final read = dependencies.sessions!.selectProfile('profile_a');
    final catalog = rig.sources.single;
    final row = catalog.row('img-session', directory: '/repo');
    catalog.respond([row]);
    await read;
    await tester.pumpAndSettle();
    final openButton = find.byKey(
      ValueKey('live-open-${row.info.ref.storageKey}'),
    );
    await tester.ensureVisible(openButton);
    await tester.tap(openButton);
    await tester.pump();
    await tester.pump();

    final ref = row.info.ref;
    final reads = <String>[];
    final files = _StubLiveProjectFiles('/repo', (path) {
      reads.add(path);
      return ProjectFileBytes(bytes: png1x1);
    });
    final handle = directory.grant(ref, outbox: FakeOutbox())
      ..projectFilesPort = files;
    await tester.pump();
    handle.emit(
      SessionLiveView(
        session: ref,
        phase: SessionLivePhase.live,
        state: liveState(
          ref,
          items: [
            AssistantText(
              meta: ItemMeta(
                id: const ItemId('a-img'),
                generation: 'live',
                status: OpenValue.unknown('done'),
                source: SourceProvenance(
                  harness: HarnessRef(ref.host, ref.harness),
                  version: '2.4.2',
                  nativeType: 'assistant',
                ),
              ),
              text: '![Diagram](docs/diagram.png)',
              complete: true,
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(reads, ['docs/diagram.png']);
    expect(
      find.byKey(const ValueKey('markdown-image-loaded-docs/diagram.png')),
      findsOneWidget,
    );
  });

  testWidgets(
    'live timeline quotes into composer and widens only the timeline at full width',
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final rig = CatalogRig();
      await rig.save('a');
      final directory = LiveDirectory();
      final dependencies = createAppDependencies(
        initialLink: Uri(path: '/sessions'),
        profileRepository: rig.repository,
        endpointProber: FakeProber(),
        sessionCatalogFactory: rig.create,
        sessionLiveDirectory: () => directory,
      );
      dependencies.preferences.setTimelineWidth(1.0);
      addTearDown(dependencies.dispose);
      await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
      await showSessionList(tester);

      final read = dependencies.sessions!.selectProfile('profile_a');
      final catalog = rig.sources.single;
      final row = catalog.row('quote-session', directory: '/repo');
      catalog.respond([row]);
      await read;
      await tester.pumpAndSettle();
      final openButton = find.byKey(
        ValueKey('live-open-${row.info.ref.storageKey}'),
      );
      await tester.ensureVisible(openButton);
      await tester.tap(openButton);
      await tester.pump();
      await tester.pump();

      final ref = row.info.ref;
      final handle = directory.grant(ref, outbox: FakeOutbox());
      await tester.pump();
      handle.emit(
        SessionLiveView(
          session: ref,
          phase: SessionLivePhase.live,
          state: liveState(
            ref,
            items: [
              AssistantText(
                meta: ItemMeta(
                  id: const ItemId('a-quote'),
                  generation: 'live',
                  status: OpenValue.unknown('done'),
                  source: SourceProvenance(
                    harness: HarnessRef(ref.host, ref.harness),
                    version: '2.4.2',
                    nativeType: 'assistant',
                  ),
                ),
                text: 'Quotable answer',
                complete: true,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Timeline expands beyond 960 while the composer stays anchored at <= 960.
      final bubbleRect = tester.getRect(
        find.byKey(const ValueKey('message-bubble-a-quote')),
      );
      final composerRect = tester.getRect(
        find.byKey(const ValueKey('live-composer-input')),
      );
      expect(bubbleRect.width, greaterThan(960));
      expect(composerRect.width, lessThanOrEqualTo(960));
    },
  );

  for (final (speaking, refused) in [
    (false, false),
    (true, false),
    (true, true),
  ]) {
    testWidgets(
      refused
          ? 'live timeline Quote speaking falls back to focus when refused'
          : speaking
          ? 'live timeline Quote speaking quotes, then dictates (#621)'
          : 'live timeline Quote inserts blockquote into composer draft',
      (tester) async {
        final dictation = FakeDictation(
          startsWith: refused ? SpeechDictationEnd.denied : null,
        );
        final rig = CatalogRig();
        await rig.save('a');
        final directory = LiveDirectory();
        final metadata = V2MetadataStore(backend: FakeMetadataBackend());
        final payloads = PreferencesPayloadStore(metadata);
        final dependencies = createAppDependencies(
          initialLink: Uri(path: '/sessions'),
          metadataStore: metadata,
          profileRepository: rig.repository,
          endpointProber: FakeProber(),
          sessionCatalogFactory: rig.create,
          sessionLiveDirectory: () => directory,
          speechDictation: dictation,
          draftStore: SessionDraftStore(payloads: payloads, index: metadata),
        );
        addTearDown(dependencies.dispose);
        await tester.pumpWidget(
          CodeWalkV2Bootstrap(dependencies: dependencies),
        );
        await showSessionList(tester);

        final read = dependencies.sessions!.selectProfile('profile_a');
        final catalog = rig.sources.single;
        final row = catalog.row('quote-mobile', directory: '/repo');
        catalog.respond([row]);
        await read;
        await tester.pumpAndSettle();
        final openButton = find.byKey(
          ValueKey('live-open-${row.info.ref.storageKey}'),
        );
        await tester.ensureVisible(openButton);
        await tester.tap(openButton);
        await tester.pump();
        await tester.pump();

        final ref = row.info.ref;
        final handle = directory.grant(ref, outbox: FakeOutbox());
        await tester.pump();
        handle.emit(
          SessionLiveView(
            session: ref,
            phase: SessionLivePhase.live,
            state: liveState(
              ref,
              items: [
                AssistantText(
                  meta: ItemMeta(
                    id: const ItemId('a-quote-m'),
                    generation: 'live',
                    status: OpenValue.unknown('done'),
                    source: SourceProvenance(
                      harness: HarnessRef(ref.host, ref.harness),
                      version: '2.4.2',
                      nativeType: 'assistant',
                    ),
                  ),
                  text: 'Quotable',
                  complete: true,
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.longPress(find.text('Quotable'));
        await tester.pumpAndSettle();
        final quote = find.byKey(
          ValueKey(
            speaking
                ? 'timeline-selection-quote-speaking'
                : 'timeline-selection-quote',
          ),
        );
        expect(quote, findsOneWidget);
        await tester.tap(quote);
        // The mic breathes while it listens, so time moves by hand.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        final field = tester.widget<TextField>(
          find.byKey(const ValueKey('live-composer-input')),
        );
        expect(field.controller?.text, startsWith('> Quotable\n\n'));
        // Quote focuses the field for typing; Quote speaking listens instead,
        // the keyboard left closed, and the words go after the quote; a mic
        // the device refuses falls back to the field's focus.
        await tester.pump();
        expect(field.focusNode?.hasFocus, !speaking || refused);
        expect(dictation.starts, speaking ? 1 : 0);
        if (speaking && !refused) {
          dictation.words!('my answer', false);
          await tester.pump();
          expect(field.controller?.text, '> Quotable\n\nmy answer');
          // Quote speaking while dictating ends that dictation first and
          // starts a new one after the new quote, the keyboard still closed.
          await tester.longPress(find.text('Quotable'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          await tester.tap(quote);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(dictation.cancels, 1);
          expect(dictation.starts, 2);
          expect('> Quotable'.allMatches(field.controller!.text).length, 2);
          expect(field.focusNode?.hasFocus, isFalse);
          // A browser that refuses the mic after it began falls back to the
          // field's focus.
          dictation.end!(SpeechDictationEnd.denied);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(field.focusNode?.hasFocus, isTrue);
          await tester.pumpAndSettle();
        }
      },
    );
  }
}

class _StubLiveProjectFiles implements ProjectFiles {
  _StubLiveProjectFiles(this.root, this._read);

  @override
  final String root;
  @override
  bool get canFind => false;
  final ProjectFileBytes Function(String path) _read;

  @override
  ProjectFileRead<List<FileEntry>> list({String? path}) =>
      throw UnimplementedError();
  @override
  ProjectFileRead<List<FileEntry>> find(String query) =>
      throw UnimplementedError();
  @override
  ProjectFileRead<ProjectFileBytes> read(
    String path, {
    required int maxBytes,
  }) => _ImmediateLiveFileRead(_read(path));
}

class _ImmediateLiveFileRead implements ProjectFileRead<ProjectFileBytes> {
  _ImmediateLiveFileRead(ProjectFileBytes value) : result = Future.value(value);

  @override
  final Future<ProjectFileBytes> result;

  @override
  void cancel() {}
}
