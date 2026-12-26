@Timeout(Duration(minutes: 3))
library;

import 'package:codewalk/features/hosts/endpoint_health_controller.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/platform/sessions/codex/codex_action_source.dart';
import 'package:codewalk/platform/sessions/codex/codex_live_directory.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_turn_actions.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';
import 'claude/claude_rig.dart' as claude;
import 'claude/claude_target.dart';
import 'codex/codex_rig.dart' as codex;
import 'codex/fake_codex.dart';
import 'fakes.dart' show CatalogRig;
import 'live_fakes.dart';

/// What each harness's own turn port tells the composer and the menus, with a
/// real conversation behind it (#644). Antigravity's is in its live app test.
void main() {
  test('Codex: no redo, and a send during the resume grace goes out', () async {
    final fake = FakeCodex();
    addTearDown(fake.stop);
    final servers = codex.serversOf(fake);
    final directory = CodexLiveDirectory(
      servers: servers,
      permissionModes: codex.FixedMode(PermissionMode.ask),
      payloads: PreferencesPayloadStore(
        V2MetadataStore(backend: FakeMetadataBackend()),
      ),
      now: fake.now,
    );
    final actions = CodexActionSource(
      codex.codexProfile,
      codex.codexCredential,
      servers: servers,
    );
    addTearDown(() async {
      actions.close();
      await directory.close();
    });
    final made = await actions.create(directory: fake.project);
    final handle = await directory.open(
      profile: codex.codexProfile,
      credential: codex.codexCredential,
      session: made.session!,
    );
    addTearDown(handle.close);

    await _sendsInGrace(handle, codex.codexProfile, codex.codexCredential);
    expect(handle.turnActions!.state.redoSupported, isFalse);
  });

  test('Claude Code: a send during the resume grace goes out', () async {
    final target = await FakeClaudeTarget.start();
    addTearDown(target.stop);
    final directory = claude.directoryOf(
      target: target,
      servers: claude.serversOf(target),
      mode: claude.ClaudeFixedMode(PermissionMode.ask),
      payloads: claude.ClaudeMemoryStore(),
    );
    addTearDown(directory.close);
    final made = await directory
        .creationFor(claude.claudeProfile, claude.claudeCredential)
        .create(directory: target.project);
    final handle = await directory.open(
      profile: claude.claudeProfile,
      credential: claude.claudeCredential,
      session: made.session!,
    );
    addTearDown(handle.close);

    await _sendsInGrace(handle, claude.claudeProfile, claude.claudeCredential);
    // Redo exists here: it returns the conversation an undo cut (#724).
    expect(handle.turnActions!.state.redoSupported, isTrue);
  });
}

/// Sends through [handle]'s own ports while its view, as the app sees it,
/// comes back from the background.
Future<void> _sendsInGrace(
  SessionLiveHandle handle,
  EndpointProfile profile,
  EndpointCredential credential,
) async {
  await claude.until(
    () => handle.current.phase == SessionLivePhase.live,
    'live',
  );
  final rig = CatalogRig();
  addTearDown(rig.dispose);
  await rig.repository.saveCredential(profile, credential);
  await rig.hosts.load();
  final clock = DateTime.utc(2026, 12, 26);
  final health = EndpointHealthController(hosts: rig.hosts, now: () => clock);
  addTearDown(health.dispose);
  health.start(foreground: true);
  final views = LiveDirectory();
  final live = SessionLiveController(
    hosts: rig.hosts,
    health: health,
    profile: profile,
    summary: SessionSummary(info: handle.current.state!.info!),
    directory: views,
    now: () => clock,
  );
  addTearDown(live.dispose);
  final opening = live.start();
  await claude.until(() => views.opens.isNotEmpty, 'opened');
  final lease = views.grant(
    handle.session,
    outbox: handle.outbox,
    turnActions: handle.turnActions,
  );
  await opening;
  void show(SessionLivePhase phase) => lease.emit(
    SessionLiveView(
      session: handle.session,
      phase: phase,
      state: handle.current.state,
    ),
  );
  show(SessionLivePhase.live);
  await claude.until(() => live.composer.canSend, 'sends when live');

  health.setForeground(false);
  health.setForeground(true);
  show(SessionLivePhase.reconnecting);
  await claude.until(
    () => live.phase == SessionLivePhase.reconnecting,
    'reconnecting',
  );
  expect(live.resumeGrace, isTrue);
  expect(live.composer.canSend, isTrue);
  expect(live.turn.port!.state.revert?.kind.known, RevertKind.none);
  final sending = live.composer.send('SCRIPT:text');
  await pumpEventQueue();
  expect(live.composer.sending, isTrue);
  show(SessionLivePhase.live);
  expect(await sending, isTrue);
  await claude.until(
    () =>
        handle.current.state!.timeline.whereType<UserInput>().any(
          (input) => input.text == 'SCRIPT:text',
        ) &&
        !handle.canStop,
    'delivered',
  );
}
