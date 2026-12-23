import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/platform/sessions/codex/codex_action_source.dart';
import 'package:codewalk/platform/sessions/codex/codex_live_directory.dart';
import 'package:codewalk/platform/sessions/codex/codex_live_handle.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/sessions/command_ids.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../storage/storage_fakes.dart';
import '../fakes.dart';
import '../live_fakes.dart';
import 'codex_rig.dart';
import 'fake_codex.dart';

void defineCodexTurnControllerScenario() {
  const slow = 'SCRIPT:slow', steered = 'SCRIPT:text steered';
  for (final (name, first, steer, dictated) in [
    ('typed', slow, steered, false),
    ('with a dictated steer', slow, '🎙️ $steered', true),
    ('dictated twice', '🎙️ $slow', '🎙️ $steered', true),
  ]) {
    _stageUndo(name, first, steer, dictated);
  }
}

void _stageUndo(String name, String first, String steer, bool dictated) {
  test('stageUndo puts the whole restored turn in the draft: $name', () async {
    final codex = FakeCodex();
    addTearDown(codex.stop);
    final servers = serversOf(codex);
    final directory = CodexLiveDirectory(
      servers: servers,
      permissionModes: FixedMode(PermissionMode.ask),
      payloads: PreferencesPayloadStore(
        V2MetadataStore(backend: FakeMetadataBackend()),
      ),
      now: codex.now,
    );
    final actions = CodexActionSource(
      codexProfile,
      codexCredential,
      servers: servers,
    );
    addTearDown(() async {
      actions.close();
      await directory.close();
    });
    final made = await actions.create(directory: codex.project);
    final handle =
        await directory.open(
              profile: codexProfile,
              credential: codexCredential,
              session: made.session!,
            )
            as CodexLiveHandle;
    await until(() => handle.current.phase == SessionLivePhase.live, 'live');
    for (final (text, delivery) in [
      (first, Delivery.immediate),
      (steer, Delivery.steer),
    ]) {
      await handle.outbox!.submit(
        session: handle.session,
        commandId: mintCommandId(),
        draft: PromptDraft(text: text),
        delivery: delivery,
      );
      if (delivery == Delivery.immediate) {
        await until(
          () =>
              handle.current.state!.timeline.whereType<UserInput>().isNotEmpty,
          'answering',
        );
      }
    }
    await until(
      () => handle.current.state!.timeline.whereType<UserInput>().length == 2,
      'steered',
    );
    await handle.stop(id: mintCommandId());
    await until(
      () =>
          handle.current.state!.timeline.whereType<TurnOutcome>().isNotEmpty &&
          !handle.canStop,
      'stopped',
    );
    final target = handle.current.state!.timeline.whereType<UserInput>().first;

    final rig = CatalogRig();
    await rig.save('a');
    await rig.sessions.initialize();
    addTearDown(rig.dispose);
    final liveDirectory = LiveDirectory();
    final summary = CatalogSource(profile('a')).row('one');
    final live = SessionLiveController(
      hosts: rig.hosts,
      profile: profile('a'),
      summary: summary,
      directory: liveDirectory,
    );
    addTearDown(live.dispose);
    final opening = live.start();
    final lease = liveDirectory.grant(
      summary.info.ref,
      turnActions: handle.turnActions,
    );
    await opening;
    lease.emit(
      SessionLiveView(
        session: summary.info.ref,
        phase: SessionLivePhase.live,
        state: handle.current.state,
      ),
    );
    await pumpEventQueue();
    final restored = await live.turn.stageUndo(target: target);
    expect(restored.applied, isTrue);
    // One prompt again: its mark, if any, comes back with the next send.
    expect(live.draft.text, 'SCRIPT:slow\n\nSCRIPT:text steered');
    expect(live.draft.dictated, dictated);
  });
}
