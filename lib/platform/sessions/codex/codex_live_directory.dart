import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../shared/sessions/permission_mode.dart';
import '../../../shared/sessions/session_attachments.dart';
import '../../../shared/sessions/session_catalog_changes.dart';
import '../../../shared/sessions/session_live_source.dart';
import '../../storage/payload_store.dart';
import 'codex_servers.dart';
import 'codex_slot.dart';

/// The live conversations of the Codex servers.
final class CodexLiveDirectory implements SessionLiveDirectory {
  CodexLiveDirectory({
    CodexServers? servers,
    this.payloads,
    this.blobs,
    this.permissionModes,
    this.now,
  }) : _servers = servers ?? CodexServers.shared;

  final CodexServers _servers;
  final PayloadStore? payloads;
  final AttachmentBlobRepository? blobs;
  final PermissionModePolicy? permissionModes;
  final DateTime Function()? now;

  final _slots = <String, CodexSlot>{};
  final _profiles = <String, EndpointProfile>{};
  final _credentials = <String, EndpointCredential>{};
  bool _managed = false;
  bool _available = true;
  String? _changing;
  bool _closed = false;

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
      // Servers a partial read left out may come back: they are kept.
      if (complete) {
        _profiles.clear();
        _credentials.clear();
      }
      for (final profile in profiles) {
        _profiles[profile.id] = profile;
        _credentials.remove(profile.id);
      }
      _credentials.addAll({
        for (final MapEntry(key: id, value: credential) in credentials.entries)
          if (_profiles.containsKey(id)) id: credential,
      });
    }
    for (final slot in _slots.values.toList()) {
      if (slot.profile.id == changingProfile ||
          (available && !_current(slot.profile, slot.credential))) {
        _drop(slot);
      }
    }
  }

  void _drop(CodexSlot slot) {
    if (identical(_slots[slot.profile.id], slot)) {
      _slots.remove(slot.profile.id);
    }
    unawaited(slot.close());
  }

  Future<CodexSlot> _slot(
    EndpointProfile profile,
    EndpointCredential credential,
  ) async {
    if (_closed) throw const SessionLiveException(SessionLiveFailure.cancelled);
    if (!_current(profile, credential)) {
      throw const SessionLiveException(SessionLiveFailure.sourceChanged);
    }
    var slot = _slots[profile.id];
    if (slot != null &&
        (!slot.profile.sameBinding(profile) ||
            !slot.credential.matches(credential))) {
      _drop(slot);
      slot = null;
    }
    if (slot == null) {
      final CodexLease lease;
      try {
        lease = _servers.acquire(profile, credential);
      } on FormatException {
        throw const SessionLiveException(
          SessionLiveFailure.authenticationRequired,
        );
      }
      slot = _slots[profile.id] = CodexSlot(
        lease,
        credential: credential,
        permissionModes: permissionModes,
        payloads: payloads,
        blobs: blobs,
        now: now,
        onIdle: _drop,
      );
    }
    return slot;
  }

  /// Waits for the first connection, so a server that is down says so where
  /// the conversation was opened.
  /// [attach] runs before anyone else can leave the slot unused.
  Future<T> _ready<T>(CodexSlot slot, T Function() attach) async {
    slot.opening++;
    try {
      await slot.server.link.ready();
      if (slot.isClosed) {
        throw const SessionLiveException(SessionLiveFailure.sourceChanged);
      }
      return attach();
    } on CodexCallException {
      final failure = switch (slot.server.link.phase) {
        CodexLinkPhase.refused => codexRefusal(slot.server.link.assessment).$2,
        CodexLinkPhase.closed => SessionLiveFailure.sourceChanged,
        _ => SessionLiveFailure.connection,
      };
      if (slot.opening == 1 && slot.handles.isEmpty && !slot.hasFeeds) {
        _drop(slot);
      }
      throw SessionLiveException(failure);
    } finally {
      slot.opening--;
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
    final slot = await _slot(profile, credential);
    return _ready(slot, () => slot.lease(session, watching: watching));
  }

  @override
  Future<SessionCatalogChanges> catalogChanges({
    required EndpointProfile profile,
    required EndpointCredential credential,
  }) async {
    final slot = await _slot(profile, credential);
    return _ready(slot, slot.feed);
  }

  @override
  void wake({bool resumed = false}) {
    if (!_closed) _servers.wake(resumed: resumed);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final slots = _slots.values.toList();
    _slots.clear();
    await Future.wait([for (final slot in slots) slot.close()]);
  }
}
