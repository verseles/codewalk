import 'package:codewalk/app/app_dependencies.dart';
import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/sessions/session_composer_controller.dart';
import 'package:codewalk/platform/sessions/session_draft_store.dart';
import 'package:codewalk/platform/sessions/workspace_draft_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../hosts/fakes.dart';
import '../storage/storage_fakes.dart';
import 'composer_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';

typedef _App = ({
  AppDependencies dependencies,
  V2Localizations l10n,
  CatalogRig rig,
  LiveDirectory directory,
});

void _useMemoryPreferences() {
  final platform = SharedPreferencesAsyncPlatform.instance;
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  addTearDown(() => SharedPreferencesAsyncPlatform.instance = platform);
}

/// Launches the app on a session of `profile_a` with the rows of two
/// projects, `/work/a` (one, two, three) and `/work/b` (other).
Future<_App> _launch(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  FakeMetadataBackend? backend,
  SessionActionSource? actions,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final rig = CatalogRig();
  addTearDown(rig.dispose);
  await rig.save('a');
  final directory = LiveDirectory();
  // Drafts are read in fake time: no file I/O.
  final metadata = V2MetadataStore(backend: backend ?? FakeMetadataBackend());
  final payloads = PreferencesPayloadStore(metadata);
  final dependencies = createAppDependencies(
    initialLink: Uri.parse('/s/profile_a/ses_one'),
    metadataStore: metadata,
    profileRepository: rig.repository,
    endpointProber: FakeProber(),
    sessionCatalogFactory: rig.create,
    sessionLiveDirectory: () => directory,
    sessionActionFactory: actions == null ? null : (_, _) => actions,
    draftStore: SessionDraftStore(payloads: payloads, index: metadata),
    workspaceDraftStore: WorkspaceDraftStore(
      payloads: payloads,
      index: metadata,
    ),
  );
  // Tests run as a phone, whose new install starts without tabs.
  await dependencies.preferences.initialize();
  dependencies.preferences.setShowSessionTabs(true);
  // The same root as the relaunches with another text scale, so those keep
  // the app's controllers.
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData.fromView(tester.view),
      child: CodeWalkV2Bootstrap(dependencies: dependencies),
    ),
  );
  await _settle(tester);
  final source = rig.sources.single;
  source.respond([
    source.row('one', title: 'One', directory: '/work/a'),
    source.row('two', title: 'Two', directory: '/work/a'),
    source.row('three', title: 'Three', directory: '/work/a'),
    source.row('other', title: 'Other', directory: '/work/b'),
  ]);
  await _settle(tester);
  return (
    dependencies: dependencies,
    l10n: dependencies.localizations.current,
    rig: rig,
    directory: directory,
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

final class _Mover implements SessionMoveSource {
  SessionMoveReadiness state = SessionMoveReadiness.ready;
  final sent = <String>[];
  SessionActionOutcome answer = SessionActionOutcome.accepted;

  @override
  Future<SessionMoveReadiness> readiness(SessionSummary row) async => state;

  @override
  Future<SessionActionOutcome> move(SessionSummary row, String to) async {
    sent.add(to);
    return answer;
  }
}

FakeActionSource _actions(_Mover mover) => FakeActionSource(
  harness: const HarnessRef(
    HostId('profile_a'),
    HarnessInstanceId('profile_a'),
  ),
  offers: const [
    ...SessionActionCapabilities.keys,
    ...SessionMoveCapabilities.keys,
  ],
)..moveSource = mover;

/// Answers every read of the record, which names [folder].
Future<void> _record(WidgetTester tester, _App app, String folder) async {
  final source = app.rig.sources.single;
  for (final (ref, task) in source.reads.toList()) {
    if (task.completion.isCompleted) continue;
    expect(ref.nativeId, 'ses_one');
    task.completion.complete(
      source.row('one', title: 'One', directory: folder),
    );
  }
  await _settle(tester);
}

Future<void> _openMenu(WidgetTester tester, _App app) async {
  final ref = app.rig.sources.single.row('one').info.ref;
  final button = find.descendant(
    of: find.byKey(ValueKey('session-actions-${ref.storageKey}')),
    matching: find.byIcon(Symbols.more_vert),
  );
  await tester.tap(button.first);
  await _settle(tester);
}

Future<void> _choose(WidgetTester tester, _App app, String folder) async {
  await tester.enterText(
    find.byKey(const ValueKey('project-picker-field')),
    folder,
  );
  await _settle(tester);
  await tester.tap(find.byKey(const ValueKey('project-picker-open-folder')));
  await _settle(tester);
  app.rig.sources.single.locationReads.last.$2.completion.complete(
    ProjectRef(const HostId('profile_a'), folder),
  );
  await _settle(tester);
}

void main() {
  testWidgets('a confirmed move takes the pin and the project along', (
    tester,
  ) async {
    _useMemoryPreferences();
    final mover = _Mover();
    final app = await _launch(tester, actions: _actions(mover));
    final contexts = app.dependencies.projectContexts!;
    final row = app.rig.sources.single.row('one', directory: '/work/a');
    expect(await contexts.setPinned(row, pinned: true), isTrue);
    await _settle(tester);

    await _openMenu(tester, app);
    await tester.tap(find.text(app.l10n.sessionMoveAction));
    await _settle(tester);
    // The folder it is in cannot be chosen.
    await _choose(tester, app, '/work/a');
    expect(find.text(app.l10n.sessionMoveSame), findsOneWidget);
    await _choose(tester, app, '/work/b');
    expect(find.byKey(const ValueKey('session-move-confirm')), findsOneWidget);
    expect(mover.sent, isEmpty);

    await tester.tap(find.text(app.l10n.sessionMoveConfirm));
    await _settle(tester);
    await _record(tester, app, '/work/a');
    expect(mover.sent, ['/work/b']);
    // Taken, and not said to be done until the record says so.
    expect(contexts.open, ['/work/a']);
    await _record(tester, app, '/work/a');
    await tester.pump(const Duration(seconds: 1));
    await _record(tester, app, '/work/b');
    expect(contexts.open, containsAll(['/work/a', '/work/b']));
    expect(contexts.active, '/work/b');
    expect(
      contexts.workspace.isPinned('/work/b', row.info.ref.storageKey),
      isTrue,
    );
    expect(
      contexts.workspace.isPinned('/work/a', row.info.ref.storageKey),
      isFalse,
    );
    expect(mover.sent, hasLength(1));
    // Its tab went along: closing the old project keeps it.
    final tabs = app.dependencies.sessionTabs!;
    expect(
      tabs.tabs
          .singleWhere((tab) => tab.ref == row.info.ref)
          .project
          ?.canonicalDirectory,
      '/work/b',
    );
    expect(await contexts.close('/work/a'), isTrue);
    await _settle(tester);
    expect(tabs.tabs.any((tab) => tab.ref == row.info.ref), isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('a running conversation says why it was not moved', (
    tester,
  ) async {
    _useMemoryPreferences();
    final mover = _Mover()..state = SessionMoveReadiness.busy;
    final app = await _launch(tester, actions: _actions(mover));
    await _openMenu(tester, app);
    await tester.tap(find.text(app.l10n.sessionMoveAction));
    await _settle(tester);
    await _choose(tester, app, '/work/b');
    await tester.tap(find.text(app.l10n.sessionMoveConfirm));
    await _settle(tester);
    await _record(tester, app, '/work/a');
    expect(find.text(app.l10n.sessionMoveBusy), findsOneWidget);
    expect(mover.sent, isEmpty);
    expect(app.dependencies.projectContexts!.open, ['/work/a']);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('a missing folder offers the way out and keeps the text', (
    tester,
  ) async {
    _useMemoryPreferences();
    final mover = _Mover();
    final app = await _launch(tester, actions: _actions(mover));
    final ref = app.rig.sources.single.row('one').info.ref;
    final handle = app.directory.grant(
      ref,
      outbox: FakeOutbox()
        ..submitState = SubmissionKind.rejected
        ..submitReason = 'LocationNotFoundError',
    );
    await tester.pump();
    handle.emit(
      SessionLiveView(
        session: ref,
        phase: SessionLivePhase.live,
        lastSyncedAt: DateTime.utc(2026, 10, 15),
        state: liveState(ref),
      ),
    );
    await _settle(tester);
    final live = app.dependencies.sessionTabs!.warmViews.single;
    live.draft.text = 'kept';
    final button = find.byKey(const ValueKey('live-composer-move'));
    expect(button, findsNothing);
    expect(await live.composer.send('kept'), isFalse);
    expect(live.composer.notice, ComposerNotice.folderMissing);
    await _settle(tester);
    expect(button, findsOneWidget);
    await tester.tap(button);
    await _settle(tester);
    await _choose(tester, app, '/work/b');
    await tester.tap(find.text(app.l10n.sessionMoveConfirm));
    await _settle(tester);
    await _record(tester, app, '/work/a');
    await _record(tester, app, '/work/b');
    expect(mover.sent, ['/work/b']);
    expect(button, findsNothing);
    expect(live.composer.notice, ComposerNotice.none);
    expect(live.draft.text, 'kept');
    expect(
      find.text(app.l10n.sessionMoveDone('\u2066/work/b\u2069')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('a harness that cannot move offers nothing', (tester) async {
    _useMemoryPreferences();
    final app = await _launch(
      tester,
      actions: FakeActionSource(
        harness: const HarnessRef(
          HostId('profile_a'),
          HarnessInstanceId('profile_a'),
        ),
      ),
    );
    await _openMenu(tester, app);
    expect(find.text(app.l10n.sessionsActionFork), findsOneWidget);
    expect(find.text(app.l10n.sessionMoveAction), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });
}
