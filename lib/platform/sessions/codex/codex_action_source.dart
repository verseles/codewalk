import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../shared/sessions/session_actions.dart';
import 'codex_models.dart';
import 'codex_servers.dart';

/// What the list can do with the threads of one Codex server.
final class CodexActionSource implements SessionActionSource {
  CodexActionSource(
    EndpointProfile profile,
    EndpointCredential credential, {
    CodexServers? servers,
    this.onDeleted,
  }) : harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)) {
    try {
      _lease = (servers ?? CodexServers.shared).acquire(profile, credential);
    } on FormatException {
      _lease = null;
    }
  }

  @override
  final HarnessRef harness;
  final void Function(SessionRef session)? onDeleted;
  late final CodexLease? _lease;
  bool _closed = false;

  /// `deleteRunning` is assumed, not observed: no recording deletes a thread
  /// during a turn.
  static final _capabilities = {
    for (final key in SessionActionCapabilities.keys)
      key: Capability(
        support: const OpenValue.known(Support.native),
        verified: true,
      ),
  };

  @override
  Map<String, Capability> get actionCapabilities => _capabilities;

  @override
  Future<SessionActionSupport> support() async {
    final lease = _lease;
    if (lease == null || _closed) {
      return const SessionActionSupport(
        SessionActionReason.authenticationRequired,
      );
    }
    try {
      await lease.server.link.ready();
      return const SessionActionSupport(SessionActionReason.none);
    } on CodexCallException {
      return SessionActionSupport(
        switch (lease.server.link.assessment?.status) {
          EndpointStatus.authenticationRequired ||
          EndpointStatus.credentialUnusable ||
          EndpointStatus.identityUnconfirmed ||
          EndpointStatus.identityChanged =>
            SessionActionReason.authenticationRequired,
          EndpointStatus.sshUnsupported =>
            SessionActionReason.unsupportedPlatform,
          _ => SessionActionReason.versionUnverified,
        },
      );
    }
  }

  @override
  SessionViewState viewState(SessionSummary row) => switch (row.view) {
    null => SessionViewState.unknown,
    final view when view.unread => SessionViewState.unread,
    _ => SessionViewState.read,
  };

  Future<(SessionActionOutcome, Json)> _run(String method, Json params) async {
    final lease = _lease;
    if (lease == null || _closed) {
      return (SessionActionOutcome.unavailable, const <String, Object?>{});
    }
    try {
      return (
        SessionActionOutcome.accepted,
        await lease.server.link.call(method, params),
      );
    } on CodexCallException catch (error) {
      return (
        switch (error.failure) {
          CodexCallFailure.refused ||
          CodexCallFailure.unsupported => SessionActionOutcome.rejected,
          CodexCallFailure.unanswered => SessionActionOutcome.uncertain,
          CodexCallFailure.disconnected => SessionActionOutcome.unavailable,
        },
        const <String, Object?>{},
      );
    }
  }

  @override
  Future<int?> childCount(SessionSummary row) async {
    final (outcome, answer) = await _run('thread/list', {
      'parentThreadId': row.info.ref.nativeId,
      'sourceKinds': codexSourceKinds,
      'limit': 100,
    });
    return outcome == SessionActionOutcome.accepted
        ? jsonObjects(
            answer['data'],
          ).where((t) => t['parentThreadId'] == row.info.ref.nativeId).length
        : null;
  }

  SessionCreateResult _created(SessionActionOutcome outcome, Json answer) {
    final id = jsonText(jsonObject(answer['thread'])?['id']);
    return SessionCreateResult(
      outcome,
      id == null ? null : _lease!.server.ref(id),
    );
  }

  /// The thread follows the user's own Codex settings but for what was picked
  /// here.
  @override
  Future<SessionCreateResult> create({
    required String directory,
    String? title,
    Selection? initialSelection,
  }) async {
    final (outcome, answer) = await _run('thread/start', {
      'cwd': directory,
      'model': ?initialSelection?.modelId,
    });
    final created = _created(outcome, answer);
    final ref = created.session;
    if (ref == null) return created;
    _lease!.server.sessions.rememberStartedSettings(ref, answer);
    final thread = {'threadId': ref.nativeId};
    final settings = initialSelection == null
        ? const <String, Object?>{}
        : codexSettings(initialSelection);
    if (settings.isNotEmpty) {
      final (applied, _) = await _run('thread/settings/update', {
        ...thread,
        ...settings,
      });
      // Its first prompt would run under another mode or effort. Nobody wrote
      // in the thread, so it is on no list.
      if (applied != SessionActionOutcome.accepted) {
        return const SessionCreateResult(SessionActionOutcome.rejected);
      }
    }
    final name = title?.trim() ?? '';
    if (name.isNotEmpty) {
      await _run('thread/name/set', {...thread, 'name': name});
    }
    return created;
  }

  @override
  Future<SessionActionOutcome> rename(SessionSummary row, String title) async {
    final (outcome, _) = await _run('thread/name/set', {
      'threadId': row.info.ref.nativeId,
      'name': title,
    });
    return outcome;
  }

  @override
  Future<SessionActionOutcome> delete(SessionSummary row) async {
    final (outcome, _) = await _run('thread/delete', {
      'threadId': row.info.ref.nativeId,
    });
    if (outcome == SessionActionOutcome.accepted) onDeleted?.call(row.info.ref);
    return outcome;
  }

  /// [before] is a message of the user: Codex cuts at the turn it opened.
  @override
  Future<SessionCreateResult> fork(SessionSummary row, {ItemId? before}) async {
    final ref = row.info.ref;
    String? turn;
    if (before != null) {
      turn = _lease?.server.sessions.store
          .peek(ref)
          ?.timeline
          .where((item) => item.id == before)
          .map(codexTurnOf)
          .firstOrNull;
      if (turn == null) {
        return const SessionCreateResult(SessionActionOutcome.unavailable);
      }
    }
    final (outcome, answer) = await _run('thread/fork', {
      'threadId': ref.nativeId,
      'beforeTurnId': ?turn,
      'excludeTurns': true,
    });
    return _created(outcome, answer);
  }

  @override
  Future<SessionActionOutcome> markViewed(SessionSummary row) async {
    final thread = {'threadId': row.info.ref.nativeId};
    final (found, listed) = await _run('thread/list', {
      'includedThreadIds': [row.info.ref.nativeId],
      'limit': 1,
      'sourceKinds': codexSourceKinds,
    });
    if (found != SessionActionOutcome.accepted) return found;
    final revision = jsonText(
      jsonObject(
        jsonObject(listed['readStates'])?[row.info.ref.nativeId],
      )?['revision'],
    );
    if (revision == null) return SessionActionOutcome.unavailable;
    final (outcome, _) = await _run('thread/readState/update', {
      ...thread,
      'operation': {'type': 'read'},
      'expectedRevision': revision,
    });
    return outcome;
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _lease?.release();
  }
}
