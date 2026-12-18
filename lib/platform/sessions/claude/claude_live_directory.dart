import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import '../../../shared/sessions/permission_mode.dart';
import '../../../shared/sessions/project_trust.dart';
import '../../../shared/sessions/session_actions.dart';
import '../../../shared/sessions/session_attachments.dart';
import '../../../shared/sessions/session_catalog_changes.dart';
import '../../../shared/sessions/session_live_source.dart';
import '../../storage/payload_store.dart';
import '../../storage/storage_support.dart';
import 'claude_action_source.dart';
import 'claude_files.dart';
import 'claude_project_trust.dart';
import 'claude_servers.dart';
import 'claude_slot.dart';
import 'claude_support.dart';
import 'claude_workspace.dart';

/// One mutable session coordinator per saved Claude Code server.
final class ClaudeLiveDirectory
    implements SessionLiveDirectory, SessionCreationDirectory {
  ClaudeLiveDirectory({
    ClaudeServers? servers,
    this.files = openClaudeSftpFiles,
    this.payloads,
    this.blobs,
    this.permissionModes,
    DateTime Function()? now,
    this.workspace = const ClaudeWorkspaceHooks(),
  }) : _servers = servers ?? ClaudeServers.shared,
       _trust = ClaudeProjectTrust(payloads),
       _now = now ?? DateTime.now;

  final ClaudeServers _servers;
  final ClaudeProjectTrust _trust;
  final ClaudeFilesOpener files;
  final PayloadStore? payloads;
  final AttachmentBlobRepository? blobs;
  final PermissionModePolicy? permissionModes;
  final ClaudeWorkspaceHooks workspace;
  final DateTime Function() _now;
  final _queue = KeySerialExecutor();
  final _slots = <String, ClaudeSlot>{};
  final _profiles = <String, EndpointProfile>{};
  final _credentials = <String, EndpointCredential>{};
  final _retiring = <ClaudeSlot, Future<void>>{};
  bool _managed = false;
  bool _available = true;
  bool _closed = false;
  String? _changing;

  bool _current(EndpointProfile profile, EndpointCredential credential) =>
      !_closed &&
      _available &&
      _changing != profile.id &&
      (!_managed ||
          (_profiles[profile.id]?.sameBinding(profile) == true &&
              credential.matches(_credentials[profile.id])));

  @override
  void reconcileProfiles({
    required List<EndpointProfile> profiles,
    required Map<String, EndpointCredential> credentials,
    required bool available,
    bool complete = true,
    String? changingProfile,
  }) {
    if (_closed) return;
    _managed = true;
    _available = available;
    _changing = changingProfile;
    if (available) {
      if (complete) {
        _profiles.clear();
        _credentials.clear();
      }
      for (final profile in profiles) {
        _profiles[profile.id] = profile;
        _credentials.remove(profile.id);
      }
      for (final id in _profiles.keys) {
        if (credentials[id] case final credential?) {
          _credentials[id] = credential;
        }
      }
      if (complete) {
        unawaited(
          _trust.retain(_profiles.keys.toSet()).catchError((Object _) {}),
        );
      }
    }
    for (final slot in _slots.values.toList()) {
      if (slot.profile.id == changingProfile ||
          (available && !_current(slot.profile, slot.credential))) {
        _drop(slot);
      }
    }
  }

  void _drop(ClaudeSlot slot) {
    if (!identical(_slots[slot.profile.id], slot)) return;
    _slots.remove(slot.profile.id);
    final done = slot.close();
    _retiring[slot] = done;
    unawaited(
      done.then<void>((_) => _retiring.remove(slot), onError: (Object _) {}),
    );
  }

  Future<T> _with<T>(
    EndpointProfile profile,
    EndpointCredential credential,
    FutureOr<T> Function(ClaudeSlot) use, {
    Object Function(ClaudeServer server, Object error)? onFailure,
  }) async {
    if (!_current(profile, credential)) {
      throw const SessionLiveException(SessionLiveFailure.sourceChanged);
    }
    final old = _slots[profile.id];
    if (old != null &&
        (!old.profile.sameBinding(profile) ||
            !old.credential.matches(credential))) {
      _drop(old);
    }
    await Future.wait([
      for (final entry in _retiring.entries)
        if (entry.key.profile.id == profile.id) entry.value,
    ]);
    if (!_current(profile, credential)) {
      throw const SessionLiveException(SessionLiveFailure.sourceChanged);
    }
    final slot = _slots.putIfAbsent(profile.id, () {
      final ClaudeLease lease;
      try {
        lease = _servers.acquire(profile, credential);
      } on FormatException {
        throw const SessionLiveException(
          SessionLiveFailure.authenticationRequired,
        );
      }
      late final ClaudeSlot slot;
      slot = ClaudeSlot(
        lease: lease,
        profile: profile,
        credential: credential,
        trust: _trust,
        files: files,
        current: () =>
            _current(profile, credential) &&
            identical(_slots[profile.id], slot),
        onIdle: () {
          if (slot.idle) _drop(slot);
        },
        permissionModes: permissionModes,
        payloads: payloads,
        queue: _queue,
        now: _now,
        blobs: blobs,
        workspace: workspace,
      );
      return slot;
    });
    if (!slot.profile.sameBinding(profile) ||
        !slot.credential.matches(credential)) {
      throw const SessionLiveException(SessionLiveFailure.sourceChanged);
    }
    slot.opening++;
    try {
      await slot.ready();
      if (!_current(profile, credential) || slot.closed) {
        throw const SessionLiveException(SessionLiveFailure.sourceChanged);
      }
      return await use(slot);
    } on SessionLiveException {
      rethrow;
    } on Object catch (error) {
      if (onFailure != null) throw onFailure(slot.server, error);
      throw SessionLiveException(
        slot.server.phase == ClaudeServerPhase.refused
            ? claudeLiveRefusal(slot.server)
            : claudeLiveFailure(claudeFailureKind(error, slot.server)),
      );
    } finally {
      --slot.opening;
      if (slot.idle) _drop(slot);
    }
  }

  @override
  Future<SessionLiveHandle> open({
    required EndpointProfile profile,
    required EndpointCredential credential,
    required SessionRef session,
    bool watching = true,
  }) async {
    if (session.harnessRef !=
        HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id))) {
      throw const SessionLiveException(SessionLiveFailure.incompatibleResponse);
    }
    return _with(
      profile,
      credential,
      (slot) => slot.open(session, watching: watching),
    );
  }

  @override
  Future<SessionCatalogChanges> catalogChanges({
    required EndpointProfile profile,
    required EndpointCredential credential,
  }) => _with(profile, credential, (slot) => slot.feed());

  @override
  SessionCreationPort creationFor(
    EndpointProfile profile,
    EndpointCredential credential,
  ) => _ClaudeCreation(this, profile, credential);

  @override
  void wake({bool resumed = false}) {
    if (_closed) return;
    _servers.wake(resumed: resumed);
    for (final slot in _slots.values) {
      slot.wake();
    }
  }

  /// Whether a new session can be created on this server and, if not, the
  /// fitting refusal reason from its observed assessment.
  Future<SessionActionReason> creationReason(
    EndpointProfile profile,
    EndpointCredential credential,
  ) async {
    try {
      await _with(
        profile,
        credential,
        (_) {},
        onFailure: (server, error) => _ClaudeCreationFailure(
          claudeCreationReason(
            server.assessment?.status,
            server.phase == ClaudeServerPhase.refused
                ? claudeLiveRefusal(server)
                : claudeLiveFailure(claudeFailureKind(error, server)),
          ),
        ),
      );
      return SessionActionReason.none;
    } on _ClaudeCreationFailure catch (failure) {
      return failure.reason;
    } on SessionLiveException catch (error) {
      return claudeCreationReason(null, error.failure);
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final slot in _slots.values.toList()) {
      _drop(slot);
    }
    await Future.wait(_retiring.values.toList());
  }
}

final class _ClaudeCreationFailure implements Exception {
  const _ClaudeCreationFailure(this.reason);
  final SessionActionReason reason;
}

final class _ClaudeCreation implements SessionCreationPort {
  const _ClaudeCreation(this._directory, this._profile, this._credential);
  final ClaudeLiveDirectory _directory;
  final EndpointProfile _profile;
  final EndpointCredential _credential;

  @override
  Future<SessionActionReason> createReason() =>
      _directory.creationReason(_profile, _credential);

  @override
  Future<ProjectTrustGate?> projectTrust({String? directory}) async {
    if (directory == null) {
      throw const SessionLiveException(SessionLiveFailure.unavailable);
    }
    final gate = await _directory._with(
      _profile,
      _credential,
      (slot) => slot.projectTrust(directory, () => true),
    );
    if (gate == null) return null;
    return ProjectTrustGate(
      directory: gate.directory,
      approve: () => _directory._with(_profile, _credential, (slot) async {
        final current = await slot.projectTrust(directory, () => true);
        if (current == null) return true;
        return current.directory == gate.directory && await current.approve();
      }),
    );
  }

  @override
  Future<SessionCreateResult> create({
    required String directory,
    String? title,
    Selection? initialSelection,
  }) async {
    try {
      return await _directory._with(
        _profile,
        _credential,
        (slot) => slot.create(directory, title, initialSelection),
      );
    } on SessionLiveException {
      return const SessionCreateResult(SessionActionOutcome.unavailable);
    }
  }
}
