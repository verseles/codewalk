@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:codewalk/features/sessions/session_composer_controls.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/features/sessions/session_selection_chip.dart';
import 'package:codewalk/features/sessions/session_variant_menu.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_live_directory.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_models.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/command_ids.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_selection.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

import '../fakes.dart';
import '../live_fakes.dart';
import 'antigravity_rig.dart';

/// Opens the conversations of the test server, whatever server is asked for.
final class _TestServer extends LiveDirectory {
  _TestServer(this.inner);
  final AntigravityLiveDirectory inner;

  @override
  Future<SessionLiveHandle> open({
    required EndpointProfile profile,
    required EndpointCredential credential,
    required SessionRef session,
    bool watching = true,
  }) => inner.open(
    profile: antigravityProfile,
    credential: antigravityCredential,
    session: session,
  );
}

void main() {
  testWidgets('a reopened conversation offers to check a pick that has no '
      'answer', (tester) async {
    late AgyHarness harness;
    late AntigravityRuns runs;
    late GatedAgyShell shell;
    late SessionRef ref;
    late SessionLiveController live;
    final rig = CatalogRig();
    addTearDown(rig.dispose);

    await tester.runAsync(() async {
      harness = AgyHarness();
      addTearDown(harness.dispose);
      runs = AntigravityRuns(shell: harness.shell);
      shell = GatedAgyShell(harness.shell);
      final directory = directoryOf(
        servers: serversFor(harness, shell: shell),
        mode: AgyFixedMode(PermissionMode.ask),
        payloads: AgyMemoryStore(),
      );
      addTearDown(directory.close);
      ref =
          (await directory
                  .creationFor(antigravityProfile, antigravityCredential)
                  .create(directory: harness.project))
              .session!;
      final first = await directory.open(
        profile: antigravityProfile,
        credential: antigravityCredential,
        session: ref,
      );
      await until(() => first.current.phase == SessionLivePhase.live, 'live');
      File('${harness.fakeState}/hold').writeAsStringSync('claude-sonnet-5-5');
      final picking = first.selectModel(
        modelId: 'claude-sonnet-5-5',
        providerId: antigravityProvider,
        variant: 'high',
        id: mintCommandId(),
      );
      await until(
        File('${harness.fakeState}/holding').existsSync,
        'held reply',
      );
      final run = (await runs.listRuns(ref.nativeId)).single;
      await (await runs.open(
        sessionId: ref.nativeId,
        runId: run.runId,
      )).yieldExchange();
      await picking;
      first.close();

      await rig.save('a');
      await rig.sessions.initialize();
      live = SessionLiveController(
        hosts: rig.hosts,
        profile: profile('a'),
        summary: SessionSummary(
          info: SessionInfo(
            ref: ref,
            title: 'Reopened',
            ownership: const OwnershipInfo.unknown(reason: 'not observed'),
          ),
          updatedAt: DateTime.utc(2026, 12, 22),
        ),
        directory: _TestServer(directory),
      );
      addTearDown(live.dispose);
      await live.start();
      await until(
        () =>
            live.view?.phase == SessionLivePhase.live &&
            live.selectionState.phase == SessionSelectionPhase.unconfirmed,
        'reopened conversation',
      );
    });
    Future<bool> running() async => (await tester.runAsync(
      () async => (await runs.listRuns(ref.nativeId)).any((run) => run.alive),
    ))!;

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          appBar: AppBar(actions: [SessionSelectionChip(live: live)]),
          body: SessionModelChip(live: live),
        ),
      ),
    );
    expect(live.canChangeSelection, isFalse);
    expect(
      tester
          .widget<ActionChip>(find.byKey(const ValueKey('live-selection')))
          .onPressed,
      isNotNull,
    );
    expect(
      find.byKey(const ValueKey('live-model-effort-trigger')),
      findsNothing,
    );
    int reads() => shell.scripts
        .where((script) => script == antigravityOneshotScript)
        .length;
    final before = reads();
    await tester.tap(find.byKey(const ValueKey('live-model-picker-trigger')));
    await tester.pumpAndSettle();
    final notice = find.byKey(const ValueKey('live-selection-notice'));
    expect(notice, findsOneWidget);

    ListTile row() => tester.widget<ListTile>(
      find.byKey(
        ValueKey(
          'live-selection-model-${SessionLiveController.modelKey(live.selectionState.models.last)}',
        ),
      ),
    );
    ChoiceChip mode() => tester.widget<ChoiceChip>(
      find.byKey(const ValueKey('live-selection-agent-plan')),
    );
    // Whatever opening it started had time to run.
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    expect(reads(), before);
    expect(await running(), isTrue);
    expect(notice, findsOneWidget);
    expect(row().enabled, isFalse);
    expect(mode().onSelected, isNull);
    expect(
      tester
          .widgetList<SessionVariantMenu>(find.byType(SessionVariantMenu))
          .map((menu) => menu.enabled),
      everyElement(isFalse),
    );

    final check = tester.widget<TextButton>(
      find.descendant(of: notice, matching: find.byType(TextButton)),
    );
    await tester.runAsync(() async {
      check.onPressed!();
      await until(() => live.canChangeSelection, 'settled pick');
    });
    await tester.pumpAndSettle();
    expect(await running(), isFalse);
    expect(live.selectionState.selection?.modelId, 'gemini-4-neon');
    // The panel is still open, and works.
    expect(notice, findsNothing);
    expect(row().enabled, isTrue);
    expect(mode().onSelected, isNotNull);
  });
}
