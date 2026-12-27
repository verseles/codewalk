import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../shared/sessions/session_actions.dart';
import '../../../shared/sessions/session_title.dart';
import 'codex_models.dart';
import 'codex_servers.dart';

/// What the list can do with the threads of one Codex server.
final class CodexActionSource
    implements SessionActionSource, SessionTitleSource {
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
    for (final key in [
      ...SessionActionCapabilities.keys,
      SessionTitleCapabilities.regenerate,
    ])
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

  Future<(SessionActionOutcome, Json)> _run(
    String method,
    Json params, {
    Duration? timeout,
  }) async {
    final lease = _lease;
    if (lease == null || _closed) {
      return (SessionActionOutcome.unavailable, const <String, Object?>{});
    }
    try {
      return (
        SessionActionOutcome.accepted,
        await lease.server.link.call(method, params, timeout: timeout),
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
      'model': ?codexModelId(initialSelection?.modelId),
    });
    final created = _created(outcome, answer);
    final ref = created.session;
    if (ref == null) return created;
    _lease!.server.sessions.rememberStartedSettings(ref, answer);
    final thread = {'threadId': ref.nativeId};
    final settings = initialSelection == null
        ? const <String, Object?>{}
        : codexSettings(
            Selection(
              // A mode goes only together with the model.
              modelId:
                  codexModelId(initialSelection.modelId) ??
                  codexModelId(answer['model']),
              modelVariant: initialSelection.modelVariant,
              modeId: initialSelection.modeId,
            ),
          );
    // Codex starts a thread in its default mode, so that one needs no saying.
    // Any other could not be asked for: the prompt stays in the draft.
    final mode = initialSelection?.modeId;
    if (mode != null &&
        mode != 'default' &&
        !settings.containsKey('collaborationMode')) {
      return const SessionCreateResult(SessionActionOutcome.rejected);
    }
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
      _lease.server.sessions.noteSettings(ref, settings);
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
  SessionTitleSource get titleSource => this;

  @override
  SessionMoveSource? get moveSource => null;

  /// One sample of the thread, which costs quota and enters no history, and a
  /// rename with its answer.
  @override
  Future<SessionTitleOutcome> suggest(SessionSummary row) async {
    final ref = row.info.ref;
    final sessions = _lease?.server.sessions;
    if (sessions == null || _closed) return SessionTitleOutcome.unavailable;
    // Codex samples only a loaded thread; an open conversation keeps its own
    // hold on it.
    sessions.watch(ref);
    try {
      final turn = await _turnOf(sessions, ref);
      if (turn == null) return SessionTitleOutcome.unavailable;
      String? titled() => sessions.store.peek(ref)?.info?.title;
      final old = titled() ?? row.info.title;
      final (sampled, answer) = await _run('thread/sample', {
        'threadId': ref.nativeId,
        'prompt': codexTitlePrompt(old),
        'expectedTurnId': turn,
        'allowInProgressTurn': true,
        'disableMcp': true,
      }, timeout: const Duration(seconds: 90));
      if (sampled != SessionActionOutcome.accepted) {
        return switch (sampled) {
          SessionActionOutcome.rejected => SessionTitleOutcome.rejected,
          SessionActionOutcome.uncertain => SessionTitleOutcome.uncertain,
          _ => SessionTitleOutcome.unavailable,
        };
      }
      final title = codexTitleAnswer(jsonText(answer['text']));
      // A name given meanwhile is newer than what was asked.
      if (title == null || title == old || (titled() ?? old) != old) {
        return SessionTitleOutcome.unchanged;
      }
      return switch (await rename(row, title)) {
        SessionActionOutcome.accepted => SessionTitleOutcome.changed,
        SessionActionOutcome.rejected => SessionTitleOutcome.rejected,
        SessionActionOutcome.unavailable => SessionTitleOutcome.unavailable,
        SessionActionOutcome.uncertain =>
          await _named(ref, title)
              ? SessionTitleOutcome.changed
              : SessionTitleOutcome.uncertain,
      };
    } finally {
      sessions.unwatch(ref);
    }
  }

  /// The turn the title is asked about: the one that runs, or the last. Null
  /// when the thread has none or could not be loaded.
  Future<String?> _turnOf(CodexSessions sessions, SessionRef ref) async {
    bool settled() => switch (sessions.phase(ref)) {
      CodexWatchPhase.offline || CodexWatchPhase.reading => false,
      _ => true,
    };
    if (!settled()) {
      try {
        await sessions.changed
            .firstWhere((changed) => changed == ref && settled())
            .timeout(const Duration(seconds: 20));
      } on TimeoutException {
        return null;
      } on StateError {
        // The connection was let go.
        return null;
      }
    }
    if (sessions.phase(ref) != CodexWatchPhase.live) return null;
    return sessions.runningTurn(ref) ??
        sessions.store.peek(ref)?.timeline.map(codexTurnOf).nonNulls.lastOrNull;
  }

  /// Whether a rename whose answer was lost took effect.
  Future<bool> _named(SessionRef ref, String title) async {
    final (_, answer) = await _run('thread/read', {'threadId': ref.nativeId});
    return jsonText(jsonObject(answer['thread'])?['name']) == title;
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _lease?.release();
  }
}
