import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../shared/sessions/session_unrestricted.dart';
import 'codex_receipt.dart';
import 'codex_servers.dart';

/// What the Unrestricted switch needs from the slot that owns it.
abstract interface class CodexUnrestrictedHost {
  CodexServer get server;
  CodexSessions get sessions;
  bool get isClosed;

  /// The conversations some handle shows now.
  Iterable<SessionRef> get watchedSessions;
  bool isLive(SessionRef ref);
  void publish(SessionRef ref);

  /// Lets the slot close when nothing uses it any more.
  void checkIdle();
}

const _fullAccess = {
  'approvalPolicy': 'never',
  'sandboxPolicy': {'type': 'dangerFullAccess'},
};
const _restrictedDefaults = {
  'approvalPolicy': 'on-request',
  'sandboxPolicy': {'type': 'workspaceWrite'},
};

final class CodexUnrestricted {
  CodexUnrestricted(this._slot);

  final CodexUnrestrictedHost _slot;
  final _writing = <SessionRef>{};
  final _receipts = <SessionRef, CommandReceipt>{};
  int? _allowedGeneration;

  CodexServer get _server => _slot.server;
  bool get writing => _writing.isNotEmpty;
  bool get supported => _allowedGeneration == _server.link.generation;

  Future<void> readRequirements() async {
    final generation = _server.link.generation;
    final allowed = await _server.unrestrictedAllowed();
    if (_slot.isClosed || generation != _server.link.generation) return;
    _allowedGeneration = allowed ? generation : null;
    for (final ref in _slot.watchedSessions.toSet()) {
      _slot.publish(ref);
    }
  }

  Json? _access(SessionRef ref) => _slot.sessions.accessSettings(ref);
  Json? _sandbox(Json? settings) =>
      jsonObject(settings?['sandboxPolicy']) ??
      jsonObject(settings?['sandbox']);

  SessionUnrestrictedState state(SessionRef ref) {
    final settings = _access(ref);
    final policy = settings?['approvalPolicy'];
    final sandbox = _sandbox(settings)?['type'];
    final phase = policy == null || sandbox == null
        ? SessionUnrestrictedPhase.unknown
        : policy == 'never' && sandbox == 'dangerFullAccess'
        ? SessionUnrestrictedPhase.on
        : SessionUnrestrictedPhase.off;
    final receipt = _receipts[ref];
    return SessionUnrestrictedState(
      phase: phase,
      inEffect: phase == SessionUnrestrictedPhase.on,
      busy: _writing.contains(ref),
      notice: switch (receipt?.state.known) {
        ReceiptState.rejected => SessionUnrestrictedNotice.refused,
        null => SessionUnrestrictedNotice.none,
        _ => SessionUnrestrictedNotice.unconfirmed,
      },
      receipt: receipt,
    );
  }

  bool canChange(SessionRef ref, {required bool enable}) =>
      _slot.isLive(ref) &&
      !_writing.contains(ref) &&
      (enable
          ? supported && state(ref).phase == SessionUnrestrictedPhase.off
          : state(ref).inEffect);

  bool canRefresh(SessionRef ref) =>
      supported &&
      _slot.isLive(ref) &&
      !_writing.contains(ref) &&
      (state(ref).phase == SessionUnrestrictedPhase.unknown ||
          state(ref).notice == SessionUnrestrictedNotice.unconfirmed);

  Future<void> refresh(SessionRef ref) async {
    if (!canRefresh(ref)) return;
    await _slot.sessions.refresh(ref);
    settleRead(ref);
    _slot.publish(ref);
  }

  void settleRead(SessionRef ref) {
    if (!_writing.contains(ref) &&
        state(ref).notice == SessionUnrestrictedNotice.unconfirmed) {
      _settleUnconfirmed(ref);
    }
  }

  void _settleUnconfirmed(SessionRef ref) {
    if (state(ref).phase != SessionUnrestrictedPhase.unknown &&
        _slot.isLive(ref)) {
      _receipts.remove(ref);
      if (!state(ref).inEffect) _server.previousAccess.remove(ref);
    }
  }

  Json _rememberedAccess(Json settings) {
    final profile = jsonText(
      jsonObject(settings['activePermissionProfile'])?['id'],
    );
    return {
      'approvalPolicy': settings['approvalPolicy'],
      if (profile != null)
        'permissions': profile
      else
        'sandboxPolicy': _sandbox(settings),
    };
  }

  Future<Json> _restoreAccess(SessionRef ref) async {
    if (_server.previousAccess[ref] case final previous?) return previous;
    final directory = _slot.sessions.store
        .peek(ref)
        ?.info
        ?.project
        ?.canonicalDirectory;
    if (directory == null) return _restrictedDefaults;
    final config = await _server.config(directory);
    final sandbox = switch (config['sandbox_mode']) {
      'read-only' => 'readOnly',
      'workspace-write' => 'workspaceWrite',
      _ => null,
    };
    final policy = config['approval_policy'];
    return policy == null || policy == 'never' || sandbox == null
        ? _restrictedDefaults
        : {
            'approvalPolicy': policy,
            'sandboxPolicy': {'type': sandbox},
          };
  }

  Future<void> change(
    SessionRef ref,
    CommandId id, {
    required bool enable,
  }) async {
    if (!canChange(ref, enable: enable)) return;
    final before = enable ? _rememberedAccess(_access(ref)!) : null;
    final generation = _server.link.generation;
    _writing.add(ref);
    _receipts.remove(ref);
    _slot.publish(ref);
    try {
      final settings = enable ? _fullAccess : await _restoreAccess(ref);
      if (!_slot.isLive(ref) ||
          generation != _server.link.generation ||
          (!enable && !state(ref).inEffect)) {
        return;
      }
      final receipt = await codexReceipt(
        id,
        SessionOwner(ref),
        () => _server.link.call('thread/settings/update', {
          'threadId': ref.nativeId,
          ...settings,
        }),
      );
      switch (receipt.state.known) {
        case ReceiptState.accepted:
          if (before != null) {
            _server.previousAccess[ref] = before;
          } else {
            _server.previousAccess.remove(ref);
          }
        case ReceiptState.rejected:
          _receipts[ref] = receipt;
        case _:
          if (before != null) _server.previousAccess[ref] = before;
          _receipts[ref] = receipt;
          _slot.publish(ref);
          await _slot.sessions.refresh(ref);
          _settleUnconfirmed(ref);
      }
    } finally {
      _writing.remove(ref);
      _slot.publish(ref);
      _slot.checkIdle();
    }
  }
}
