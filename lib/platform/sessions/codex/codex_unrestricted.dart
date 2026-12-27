import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../shared/sessions/command_ids.dart';
import '../../../shared/sessions/permission_mode.dart';
import '../../../shared/sessions/session_unrestricted.dart';
import 'codex_receipt.dart';
import 'codex_servers.dart';

/// What the threads' access needs from the slot that owns it.
abstract interface class CodexUnrestrictedHost {
  CodexServer get server;
  CodexSessions get sessions;
  PermissionModePolicy? get permissionModes;
  bool get isClosed;

  /// The conversations some handle shows now.
  Iterable<SessionRef> get watchedSessions;
  bool isLive(SessionRef ref);
  void publish(SessionRef ref);

  /// Whether Auto-approve is on for [ref]; null while that is not known.
  bool? wantsUnrestricted(SessionRef ref);

  /// Whether a pick of the mode has no known outcome yet.
  bool modePending(SessionRef ref);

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

/// Something was not sent: the thread could act without asking, against what
/// the user wants, or nothing current says that it could not.
final class CodexUnsettled implements Exception {
  const CodexUnsettled();
}

/// What the user wants of a thread. Under all but [full] it runs only when it
/// is known not to be at full access. Under [asks], which is also what Allow
/// all means where nothing tells that the thread is not in Plan, it is
/// restricted; under [unknown] nothing is changed.
enum _Wish { full, asks, unknown }

/// Keeps the threads used here in the access Auto-approve asks for (#745): on,
/// Codex runs without approvals or a sandbox; off, and in Plan mode, as the
/// user's own settings say.
///
/// The access belongs to the thread, for every client. So nothing changes by
/// looking at one: it is settled when this device sends and when its own
/// switch or mode changes, and threads used only elsewhere stay as they are.
/// All else only prepares: [act], where a message leaves, is the one place
/// that decides whether it may.
final class CodexUnrestricted {
  CodexUnrestricted(this._slot);

  final CodexUnrestrictedHost _slot;
  final _writing = <SessionRef>{};
  final _queues = <SessionRef, Future<void>>{};

  /// The connection in which a thread could not be restricted by itself.
  final _stuck = <SessionRef, int>{};

  /// The connection in which the server refused full access to a thread.
  final _refused = <SessionRef, int>{};
  bool? _allowed;
  int _allowedGeneration = -1;

  CodexServer get _server => _slot.server;
  int get _generation => _server.link.generation;
  bool get writing => _writing.isNotEmpty;

  /// Whether the server's requirements allow full access, once read.
  bool? get allowed => _allowedGeneration == _generation ? _allowed : null;

  Future<bool> readRequirements() async {
    final generation = _generation;
    final allowed = await _server.unrestrictedAllowed();
    if (_slot.isClosed || generation != _generation) return allowed;
    final known = this.allowed;
    _allowed = allowed;
    _allowedGeneration = generation;
    if (known != allowed) {
      for (final ref in _slot.watchedSessions.toSet()) {
        _slot.publish(ref);
      }
    }
    return allowed;
  }

  Json? _access(SessionRef ref) => _slot.sessions.accessSettings(ref);
  Json? _sandbox(Json? settings) =>
      jsonObject(settings?['sandboxPolicy']) ??
      jsonObject(settings?['sandbox']);

  /// Whether the thread is at full access; null when the server did not tell.
  bool? inEffect(SessionRef ref) => codexFullAccess(_access(ref));

  /// The mode of the thread; null while nothing tells it. A Codex without
  /// Plan has only its default one.
  String? _mode(SessionRef ref) =>
      _slot.sessions.mode(ref) ??
      (_server.offersPlan == false ? 'default' : null);

  /// Whether CodeWalk may answer requests of [ref] by itself: only in a mode
  /// known not to be Plan. That is only instructions to Codex, so what it asks
  /// there is the user's to answer.
  bool answers(SessionRef ref) => switch (_mode(ref)) {
    null || 'plan' => false,
    _ => !_slot.modePending(ref),
  };

  _Wish _wish(SessionRef ref) {
    final mode = _mode(ref);
    if (mode == 'plan') return _Wish.asks;
    final wants = _slot.wantsUnrestricted(ref);
    if (wants == null || _adopting(ref)) return _Wish.unknown;
    if (!wants) return _Wish.asks;
    if (_slot.modePending(ref)) return _Wish.unknown;
    return mode == null ? _Wish.asks : _Wish.full;
  }

  /// Makes a call that lets the thread act, on the connection its state was
  /// read on and at that very moment: nothing waits here, so nothing goes out
  /// after a reconnect on what was known before it. Without Allow all, the
  /// thread must be known not to be at full access, and so must the turn it
  /// joins ([turn], or the one that runs) from its start: a change reaches
  /// only the next one. Throws [CodexUnsettled] otherwise.
  Future<Json> act(
    SessionRef ref,
    String method,
    Json params, {
    String? turn,
    Duration? timeout,
  }) async {
    final link = _server.link;
    if (_slot.permissionModes == null) {
      return link.call(method, params, timeout: timeout);
    }
    final client = link.client;
    if (client == null) {
      throw CodexCallException(CodexCallFailure.disconnected, method);
    }
    // One that starts a turn joins the one that runs by then.
    final joined =
        turn ??
        (method == 'turn/start' ? _slot.sessions.runningTurn(ref) : null);
    if (!_allows(ref, joined)) throw const CodexUnsettled();
    return client.call(method, params, timeout: timeout);
  }

  /// Whether a message could join the running turn now. Only a hint, so that
  /// none leaves the queue for nothing: [act] decides.
  bool joinable(SessionRef ref) =>
      _slot.permissionModes == null ||
      _allows(ref, _slot.sessions.runningTurn(ref));

  bool _allows(SessionRef ref, String? joined) {
    if (!_slot.isLive(ref)) return false;
    if (_wish(ref) == _Wish.full) return true;
    return !_writing.contains(ref) &&
        inEffect(ref) == false &&
        (joined == null || _slot.sessions.startedFull(ref, joined) == false);
  }

  bool _isRefused(SessionRef ref) =>
      allowed == false || _refused[ref] == _generation;

  SessionAccessNotice notice(SessionRef ref) {
    final wish = _wish(ref);
    final full = inEffect(ref);
    if (_slot.permissionModes == null || wish == _Wish.unknown) {
      return SessionAccessNotice.none;
    }
    if (wish == _Wish.full && full != true && _isRefused(ref)) {
      return SessionAccessNotice.answeredHere;
    }
    if (full == null ||
        // The next message does not bring what the switch says: the mode is
        // not known, or Codex refused the restriction.
        (wish == _Wish.asks &&
            (_stuck[ref] == _generation ||
                (_mode(ref) == null &&
                    _slot.wantsUnrestricted(ref) == true)))) {
      return SessionAccessNotice.none;
    }
    final turn = _slot.sessions.runningTurn(ref);
    final began = turn == null ? null : _slot.sessions.startedFull(ref, turn);
    if (wish == _Wish.full) {
      return full && began != false
          ? SessionAccessNotice.none
          : SessionAccessNotice.nextMessage;
    }
    // One nobody here saw begin may act without asking.
    return full || (turn != null && began != false)
        ? SessionAccessNotice.nextMessage
        : SessionAccessNotice.none;
  }

  /// The policy tells more by now, which is no choice of the user.
  void policyChanged() {
    _stuck.clear();
    _slot.watchedSessions.toSet().forEach(reconsider);
  }

  /// The user changed the switch of [chosen], or the default of all when it is
  /// null: only that reaches an open thread at once.
  void chosen(SessionRef? chosen) {
    for (final ref in _slot.watchedSessions.toSet()) {
      final parent = _slot.sessions.store.peek(ref)?.info?.lineage.parent;
      if (chosen != null && chosen != ref && chosen != parent) continue;
      if (_slot.wantsUnrestricted(ref) == true) {
        _server.owedAccess.remove(ref);
        unawaited(settle(ref));
      } else {
        _server.owedAccess.add(ref);
        reconsider(ref);
      }
    }
  }

  /// Restricts a thread that is owed it, once it can be reached: one this
  /// device lifted, or whose switch was turned off here meanwhile.
  void reconsider(SessionRef ref) {
    if (!_server.owedAccess.contains(ref) &&
        !_server.previousAccess.containsKey(ref)) {
      return;
    }
    if (_queues.containsKey(ref) ||
        _wish(ref) != _Wish.asks ||
        !_slot.isLive(ref)) {
      return;
    }
    if (inEffect(ref) == false) return _settled(ref);
    if (_stuck[ref] == _generation) return;
    unawaited(settle(ref));
  }

  void _settled(SessionRef ref) {
    _server.owedAccess.remove(ref);
    _server.previousAccess.remove(ref);
    _stuck.remove(ref);
  }

  // --- choices from before the single switch -------------------------------

  SeparateUnrestrictedPolicy? get _separate => switch (_slot.permissionModes) {
    final SeparateUnrestrictedPolicy policy => policy,
    _ => null,
  };

  bool _adopting(SessionRef ref) =>
      _separate?.askedBesideUnrestricted(ref) ?? false;

  /// A conversation set to Ask before #745 may have had Unrestricted on
  /// beside it: it stays unrestricted, and the others stay at Ask.
  Future<void> adopt(SessionRef ref) async {
    if (!_adopting(ref) || !_slot.isLive(ref)) return;
    final full = inEffect(ref);
    if (full == null) return;
    await _separate?.joinUnrestricted(ref, wasOn: full);
    if (!_slot.isClosed) _slot.publish(ref);
  }

  // --- changing ------------------------------------------------------------

  /// Puts [ref] in the access the user wants, as far as that is possible. One
  /// change at a time: the next one sees what the last one left.
  Future<void> settle(SessionRef ref) => _queue(ref, () => _settle(ref));

  /// Runs [send] once connected, with [ref] followed: what the thread is set
  /// to must stay known until its message is out, also when the screen is
  /// left.
  Future<T> following<T>(SessionRef ref, Future<T> Function() send) async {
    if (_slot.permissionModes == null) return send();
    _slot.sessions.watch(ref);
    try {
      await _connected();
      return await send();
    } finally {
      _slot.sessions.unwatch(ref);
    }
  }

  /// Waits for the connection being opened, if any.
  Future<void> _connected() async {
    try {
      await _server.link.ready();
    } on CodexCallException {
      // Whoever needs it finds none.
    }
  }

  /// Restricts [ref] before it goes to Plan mode, whatever the switch says.
  Future<bool> restrict(SessionRef ref) => _queue(ref, () async {
    if (_slot.permissionModes == null) return true;
    await _settle(ref, plans: true);
    return inEffect(ref) == false;
  });

  Future<T> _queue<T>(SessionRef ref, Future<T> Function() change) {
    final done = (_queues[ref] ?? Future.value()).then((_) => change());
    final queue = done.then<void>((_) {}, onError: (Object _) {});
    _queues[ref] = queue;
    unawaited(
      queue.whenComplete(() {
        if (!identical(_queues[ref], queue)) return;
        _queues.remove(ref);
        // Something may be due again, as after a reconnect meanwhile.
        if (!_slot.isClosed) reconsider(ref);
      }),
    );
    return done;
  }

  Future<void> _settle(SessionRef ref, {bool plans = false}) async {
    if (_slot.permissionModes == null) return;
    _Wish wish() => plans ? _Wish.asks : _wish(ref);
    // The screen may be left while its message is still on the way.
    _slot.sessions.watch(ref);
    try {
      if (!_slot.isLive(ref) ||
          (wish() != _Wish.full && inEffect(ref) == null)) {
        await _slot.sessions.refresh(ref);
      }
      if (_mode(ref) == null && _slot.isLive(ref)) {
        await _server.modes();
        if (_mode(ref) == null) await _slot.sessions.refresh(ref);
      }
      await adopt(ref);
      if (wish() == _Wish.full &&
          inEffect(ref) != true &&
          !_isRefused(ref) &&
          !await readRequirements()) {
        return;
      }
      // Reading may have taken a while.
      if (_slot.isClosed || !_slot.isLive(ref)) return;
      final full = inEffect(ref);
      final wanted = wish();
      final lifts = wanted == _Wish.full;
      if (wanted == _Wish.unknown ||
          (lifts && (full == true || _isRefused(ref)))) {
        return;
      }
      if (!lifts && full == false) return _settled(ref);
      _writing.add(ref);
      _slot.publish(ref);
      try {
        await (lifts ? _lift(ref) : _restrict(ref));
      } finally {
        _writing.remove(ref);
      }
    } finally {
      _slot.sessions.unwatch(ref);
      if (!_slot.isClosed) _slot.publish(ref);
      _slot.checkIdle();
    }
  }

  /// Where it is refused, the thread goes on as it was and the app answers.
  Future<void> _lift(SessionRef ref) async {
    final generation = _generation;
    // Before it is lifted: whatever becomes of the answer, this is owed back.
    final access = _access(ref);
    if (access?['approvalPolicy'] == null) {
      _server.owedAccess.add(ref);
    } else {
      _server.previousAccess[ref] = _rememberedAccess(access!);
    }
    var state = await _write(ref, _fullAccess);
    // The connection ended before it was known: once more on the new one.
    if (state != ReceiptState.accepted &&
        state != ReceiptState.rejected &&
        generation != _generation &&
        _slot.isLive(ref) &&
        inEffect(ref) != true &&
        _wish(ref) == _Wish.full) {
      state = await _write(ref, _fullAccess);
    }
    if (state == ReceiptState.rejected) {
      _refused[ref] = _generation;
      _settled(ref);
    }
  }

  Future<void> _restrict(SessionRef ref) async {
    final generation = _generation;
    final access = await _restoreAccess(ref);
    // A policy this Codex no longer takes, or that its requirements forbid.
    if (await _write(ref, access) == ReceiptState.rejected &&
        !identical(access, _restrictedDefaults)) {
      await _write(ref, _restrictedDefaults);
    }
    if (inEffect(ref) == false) {
      _settled(ref);
    } else {
      _stuck[ref] = generation;
    }
  }

  Future<ReceiptState?> _write(SessionRef ref, Json access) async {
    final client = _server.link.client;
    final receipt = await codexReceipt(
      mintCommandId(),
      SessionOwner(ref),
      () async => client == null
          ? throw const CodexCallException(
              CodexCallFailure.disconnected,
              'thread/settings/update',
            )
          : await client.call('thread/settings/update', {
              'threadId': ref.nativeId,
              ...access,
            }),
    );
    final state = receipt.state.known;
    if (state == ReceiptState.accepted &&
        identical(_server.link.client, client)) {
      _slot.sessions.noteAccess(ref, access);
    } else if (state != ReceiptState.rejected) {
      // A whole read tells what the thread has now.
      _slot.sessions.forgetAccess(ref);
      await _connected();
      await _slot.sessions.refresh(ref);
    }
    return state;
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
    // One that never asked is not what Ask or Plan means.
    if (_server.previousAccess[ref] case final previous?
        when previous['approvalPolicy'] != 'never') {
      return previous;
    }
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
}
