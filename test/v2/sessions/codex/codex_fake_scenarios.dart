import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/features/sessions/session_stopped_prompt.dart';
import 'package:codewalk/features/sessions/workspace_draft_controller.dart';
import 'package:codewalk/features/sessions/workspace_first_prompt.dart';
import 'package:codewalk/platform/quotas/codex_quota_source.dart';
import 'package:codewalk/platform/sessions/codex/codex_action_source.dart';
import 'package:codewalk/platform/sessions/codex/codex_catalog_source.dart';
import 'package:codewalk/platform/sessions/codex/codex_history_source.dart';
import 'package:codewalk/platform/sessions/codex/codex_live_directory.dart';
import 'package:codewalk/platform/sessions/codex/codex_live_handle.dart';
import 'package:codewalk/platform/sessions/codex/codex_servers.dart';
import 'package:codewalk/platform/sessions/codex/codex_slot.dart';
import 'package:codewalk/platform/sessions/routed_live_directory.dart';
import 'package:codewalk/platform/sessions/workspace_draft_store.dart';
import 'package:codewalk/platform/storage/attachment_blob_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/quotas/provider_quota_source.dart';
import 'package:codewalk/shared/sessions/command_ids.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/prompt_outbox.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_attachments.dart';
import 'package:codewalk/shared/sessions/session_catalog_changes.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk/shared/sessions/session_goal.dart';
import 'package:codewalk/shared/sessions/session_history_source.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_project_changes.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk/shared/sessions/session_selection.dart';
import 'package:codewalk/shared/sessions/session_shells.dart';
import 'package:codewalk/shared/sessions/session_side_question.dart';
import 'package:codewalk/shared/sessions/session_terminal.dart';
import 'package:codewalk/shared/sessions/session_title.dart';
import 'package:codewalk/shared/sessions/session_turn_actions.dart';
import 'package:codewalk/shared/sessions/session_unrestricted.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../../packages/harness_codex/test/support/replay.dart'
    show rowText;
import '../../storage/storage_fakes.dart';
import '../fakes.dart';
import 'codex_rig.dart';
import 'codex_target.dart';
import 'fake_codex.dart';

part 'codex_fake_scenarios_basics.dart';
part 'codex_fake_scenarios_surface.dart';
part 'codex_fake_scenarios_tools.dart';
part 'codex_fake_scenarios_regression.dart';
part 'codex_fake_scenarios_regression2.dart';
part 'codex_fake_scenarios_unrestricted.dart';

typedef OutboxResult = ({CommandId id, SubmissionKind? state});

final class _Rig {
  _Rig(this.fake, {PayloadStore? payloads, AttachmentBlobRepository? blobs})
    : payloads =
          payloads ??
          PreferencesPayloadStore(
            V2MetadataStore(backend: FakeMetadataBackend()),
          ),
      blobs = blobs ?? MemoryAttachmentBlobStore() {
    servers = serversOf(fake);
    mode = FixedMode(PermissionMode.ask);
    directory = CodexLiveDirectory(
      servers: servers,
      permissionModes: mode,
      payloads: this.payloads,
      blobs: this.blobs,
      now: fake.now,
    );
    catalog = CodexCatalogSource(
      codexProfile,
      codexCredential,
      servers: servers,
      now: fake.now,
    );
    actions = CodexActionSource(
      codexProfile,
      codexCredential,
      servers: servers,
    );
  }

  final FakeCodex fake;
  final PayloadStore payloads;
  final AttachmentBlobRepository blobs;
  late final CodexServers servers;
  late final FixedMode mode;
  late final CodexLiveDirectory directory;
  late final CodexCatalogSource catalog;
  late final CodexActionSource actions;

  Future<void> close() async {
    catalog.close();
    actions.close();
    await directory.close();
  }
}

Future<CodexLiveHandle> _open(_Rig rig, SessionRef ref) async =>
    await rig.directory.open(
          profile: codexProfile,
          credential: codexCredential,
          session: ref,
        )
        as CodexLiveHandle;

Future<CodexLiveHandle> _create(_Rig rig, {String? title}) async {
  final made = await rig.actions.create(
    directory: rig.fake.project,
    title: title,
  );
  expect(made.outcome, SessionActionOutcome.accepted);
  final handle = await _open(rig, made.session!);
  await until(() => handle.current.phase == SessionLivePhase.live, 'live');
  return handle;
}

List<String> _rows(CodexLiveHandle handle) =>
    handle.current.state!.timeline.map(rowText).toList();

Future<OutboxResult> _send(
  CodexLiveHandle handle,
  String text, {
  Delivery delivery = Delivery.immediate,
}) async {
  final id = mintCommandId();
  final sent = await handle.outbox!.submit(
    session: handle.session,
    commandId: id,
    draft: PromptDraft(text: text),
    delivery: delivery,
  );
  return (id: id, state: sent.entry?.state);
}

Future<void> _waitFor(bool Function() test, [String what = '']) async {
  for (var i = 0; i < 400 && !test(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(test(), isTrue, reason: what);
}

void defineFakeCodexScenarios() {
  _fakeCodexBasics();
  _fakeCodexSurfaces();
  _fakeCodexTools();
  _fakeCodexRegression();
  _fakeCodexRegression2();
  _fakeCodexUnrestricted();
}

final class _SpyDirectory
    implements SessionLiveDirectory, SessionSnapshotSource {
  final reconciledProfiles = <List<String>>[];
  final opened = <String>[];
  final catalogued = <String>[];
  final keptProfiles = <String>[];
  final wakes = <bool>[];
  int closed = 0;

  @override
  void reconcileProfiles({
    required List<EndpointProfile> profiles,
    required Map<String, EndpointCredential> credentials,
    required bool available,
    bool complete = true,
    String? changingProfile,
  }) {
    reconciledProfiles.add([for (final profile in profiles) profile.id]);
  }

  @override
  Future<SessionLiveHandle> open({
    required EndpointProfile profile,
    required EndpointCredential credential,
    required SessionRef session,
    bool watching = true,
  }) async {
    opened.add(profile.id);
    throw StateError('spy');
  }

  @override
  Future<SessionLiveView?> kept({
    required EndpointProfile profile,
    required SessionRef session,
  }) async {
    keptProfiles.add(profile.id);
    return null;
  }

  @override
  Future<SessionCatalogChanges> catalogChanges({
    required EndpointProfile profile,
    required EndpointCredential credential,
  }) async {
    catalogued.add(profile.id);
    throw StateError('spy');
  }

  @override
  void wake({bool resumed = false}) => wakes.add(resumed);

  @override
  Future<void> close() async {
    closed++;
  }
}
