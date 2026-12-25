import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../../shared/l10n/l10n_bridge.dart';
import '../../../shared/sessions/session_actions.dart';
import '../../../shared/sessions/session_live_source.dart';
import '../../../shared/sessions/session_title.dart';
import 'claude_composer_catalog.dart';
import 'claude_servers.dart';
import 'claude_support.dart';

/// The list action support implied by an observed endpoint assessment, with
/// versionUnverified reserved for a version that was not genuinely observed.
SessionActionReason claudeActionRefusal(
  EndpointStatus? status,
) => switch (status) {
  EndpointStatus.authenticationRequired ||
  EndpointStatus.credentialUnusable ||
  EndpointStatus.identityUnconfirmed ||
  EndpointStatus.identityChanged ||
  EndpointStatus.harnessSignedOut => SessionActionReason.authenticationRequired,
  EndpointStatus.unsupportedPlatform ||
  EndpointStatus.sshUnsupported ||
  EndpointStatus.belowMinimum ||
  EndpointStatus.legacyServer ||
  EndpointStatus.harnessMissing => SessionActionReason.unsupportedPlatform,
  EndpointStatus.serviceStarting ||
  EndpointStatus.serviceStopping ||
  EndpointStatus.serviceFailed ||
  EndpointStatus.serviceUnavailable ||
  EndpointStatus.unreachable ||
  EndpointStatus.cancelled ||
  EndpointStatus.compatible => SessionActionReason.unavailable,
  EndpointStatus.unrecognized || null => SessionActionReason.versionUnverified,
};

/// Why a Claude Code session cannot be created, reusing the action refusal
/// mapping; versionUnverified stays only for an unknown or unrecognized
/// version.
SessionActionReason claudeCreationReason(
  EndpointStatus? status,
  SessionLiveFailure failure,
) {
  if (status != null) return claudeActionRefusal(status);
  return switch (failure) {
    SessionLiveFailure.authenticationRequired ||
    SessionLiveFailure.harnessSignedOut =>
      SessionActionReason.authenticationRequired,
    SessionLiveFailure.unsupportedPlatform =>
      SessionActionReason.unsupportedPlatform,
    SessionLiveFailure.incompatibleResponse =>
      SessionActionReason.versionUnverified,
    _ => SessionActionReason.unavailable,
  };
}

/// What the list can do with Claude Code sessions: rename and delete their
/// transcripts, and continue in a copy without starting a process.
final class ClaudeActionSource implements SessionActionSource {
  ClaudeActionSource(
    EndpointProfile profile,
    EndpointCredential credential, {
    ClaudeServers? servers,
    this.onDeleted,
    L10nBridge? localizations,
    this.pageSize = claudeHistoryPageEntries,
  }) : harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)),
       _l10n = localizations ?? L10nBridge() {
    try {
      _lease = (servers ?? ClaudeServers.shared).acquire(profile, credential);
    } on FormatException {
      _lease = null;
    }
  }

  @override
  final HarnessRef harness;
  final void Function(SessionRef session)? onDeleted;
  final L10nBridge _l10n;
  final int pageSize;
  late final ClaudeLease? _lease;
  ClaudeSessions? _sessionsInstance;
  bool _closed = false;

  /// The subagent conversations are not counted, and a conversation in use is
  /// refused instead of stopped.
  static final _capabilities = {
    SessionActionCapabilities.rename: claudeNativeCapability,
    SessionActionCapabilities.delete: claudeNativeCapability,
  };

  @override
  Map<String, Capability> get actionCapabilities => _capabilities;

  SessionActionSupport _refusal(ClaudeServer server) =>
      SessionActionSupport(claudeActionRefusal(server.assessment?.status));

  @override
  Future<SessionActionSupport> support() async {
    final lease = _lease;
    if (lease == null || _closed) {
      return const SessionActionSupport(
        SessionActionReason.authenticationRequired,
      );
    }
    final server = lease.server;
    switch (server.phase) {
      case ClaudeServerPhase.live:
        return server.assessment?.canUse == true
            ? const SessionActionSupport(SessionActionReason.none)
            : _refusal(server);
      case ClaudeServerPhase.connecting:
        try {
          await server.ready();
        } on Object {
          if (_closed) {
            return const SessionActionSupport(
              SessionActionReason.authenticationRequired,
            );
          }
          return _refusal(server);
        }
        if (_closed) {
          return const SessionActionSupport(
            SessionActionReason.authenticationRequired,
          );
        }
        return server.assessment?.canUse == true && server.claudePath != null
            ? const SessionActionSupport(SessionActionReason.none)
            : _refusal(server);
      case ClaudeServerPhase.waiting:
      case ClaudeServerPhase.refused:
        return _refusal(server);
      case ClaudeServerPhase.closed:
        return const SessionActionSupport(
          SessionActionReason.authenticationRequired,
        );
    }
  }

  @override
  SessionViewState viewState(SessionSummary row) => switch (row.view) {
    null => SessionViewState.unknown,
    final view when view.unread => SessionViewState.unread,
    _ => SessionViewState.read,
  };

  @override
  Future<int?> childCount(SessionSummary row) async => null;

  ClaudeSessions? _sessions(ClaudeServer server) {
    if (_closed) return null;
    // An open screen's slot already watches these sessions; its watches,
    // titles and run state must see the mutation.
    if (server.data.liveSessions case final live?) return live;
    final existing = _sessionsInstance;
    if (existing != null) return existing;
    final path = server.claudePath;
    if (path == null) return null;
    final String configRoot;
    try {
      configRoot = claudeConfigRoot(server);
    } on FormatException {
      return null;
    }
    final version = claudeVersion(server);
    return _sessionsInstance = ClaudeSessions(
      runs: server.runs,
      harness: server.harness,
      history: ClaudeTranscripts(
        shell: server.runs.shell,
        harness: server.harness,
        configRoot: configRoot,
        version: version,
        pageSize: pageSize,
        rememberImage: claudeImagePlaceholder,
      ),
      claudePath: path,
      // Rename, delete and copy never start a run; any launch is refused.
      resolveLaunchDirectory: (_) async => null,
      rememberImage: claudeImagePlaceholder,
      version: version,
      startTimers: false,
    );
  }

  Future<ClaudeSessions?> _readySessions() async {
    final lease = _lease;
    if (lease == null) return null;
    try {
      await lease.server.ready();
    } on Object {
      return null;
    }
    if (_closed || lease.server.phase != ClaudeServerPhase.live) return null;
    return _sessions(lease.server);
  }

  static SessionActionOutcome _mutationOutcome(ClaudeMutationOutcome outcome) =>
      switch (outcome) {
        ClaudeMutationOutcome.applied => SessionActionOutcome.accepted,
        ClaudeMutationOutcome.unavailable => SessionActionOutcome.unavailable,
        ClaudeMutationOutcome.notFound ||
        ClaudeMutationOutcome.inUse ||
        ClaudeMutationOutcome.refused => SessionActionOutcome.rejected,
      };

  @override
  Future<SessionCreateResult> create({
    required String directory,
    String? title,
    Selection? initialSelection,
  }) async => const SessionCreateResult(SessionActionOutcome.unavailable);

  @override
  Future<SessionActionOutcome> rename(SessionSummary row, String title) async {
    final sessions = await _readySessions();
    if (sessions == null) return SessionActionOutcome.unavailable;
    try {
      final outcome = _mutationOutcome(
        await sessions.rename(row.info.ref, title),
      );
      if (outcome == SessionActionOutcome.accepted) {
        _lease?.server.data.changed();
      }
      return outcome;
    } on Object {
      return SessionActionOutcome.unavailable;
    }
  }

  @override
  Future<SessionActionOutcome> delete(SessionSummary row) async {
    final sessions = await _readySessions();
    if (sessions == null) return SessionActionOutcome.unavailable;
    try {
      final outcome = _mutationOutcome(await sessions.delete(row.info.ref));
      if (outcome == SessionActionOutcome.accepted) {
        _lease?.server.data.created.remove(row.info.ref.nativeId);
        _lease?.server.data.changed();
        onDeleted?.call(row.info.ref);
      }
      return outcome;
    } on Object {
      return SessionActionOutcome.unavailable;
    }
  }

  /// The transcript item just before [before], inclusive as `upTo`, or null
  /// when it cannot be named in the source history.
  Future<ItemId?> _upToBefore(
    ClaudeSessions sessions,
    String sessionId,
    ItemId before,
  ) async {
    try {
      var page = await sessions.history.newest(sessionId);
      while (page != null) {
        final items = page.items;
        final index = items.indexWhere((item) => item.id == before);
        if (index > 0) return items[index - 1].meta.id;
        if (index == 0) {
          var older = page;
          while (true) {
            final cursor = older.olderCursor;
            if (cursor == null) return null;
            older = await sessions.history.older(sessionId, cursor);
            if (older.items.isNotEmpty) return older.items.last.meta.id;
          }
        }
        final cursor = page.olderCursor;
        if (cursor == null) return null;
        page = await sessions.history.older(sessionId, cursor);
      }
      return null;
    } on Object {
      return null;
    }
  }

  @override
  Future<SessionCreateResult> fork(SessionSummary row, {ItemId? before}) async {
    final sessions = await _readySessions();
    if (sessions == null) {
      return const SessionCreateResult(SessionActionOutcome.unavailable);
    }
    ItemId? upTo;
    if (before != null) {
      upTo = await _upToBefore(sessions, row.info.ref.nativeId, before);
      if (upTo == null) {
        return const SessionCreateResult(SessionActionOutcome.unavailable);
      }
    }
    final base = row.info.title.trim();
    final seed = base.isEmpty ? _l10n.current.sessionExportUntitled : base;
    final title = _l10n.current.sessionCopyTitle(seed);
    try {
      final result = await sessions.fork(
        row.info.ref,
        title: title,
        upTo: upTo,
        directory: row.info.project?.canonicalDirectory,
      );
      final known = result.receipt.state.known;
      final outcome = switch (known) {
        ReceiptState.accepted ||
        ReceiptState.duplicate => SessionActionOutcome.accepted,
        ReceiptState.uncertain => SessionActionOutcome.uncertain,
        ReceiptState.rejected => SessionActionOutcome.rejected,
        _ => SessionActionOutcome.unavailable,
      };
      if (outcome == SessionActionOutcome.accepted) {
        sessions.unwatch(result.ref);
      }
      if (outcome == SessionActionOutcome.accepted ||
          outcome == SessionActionOutcome.uncertain) {
        _lease?.server.data.changed();
      }
      return SessionCreateResult(
        outcome,
        outcome == SessionActionOutcome.accepted ? result.ref : null,
      );
    } on Object {
      return const SessionCreateResult(SessionActionOutcome.unavailable);
    }
  }

  @override
  Future<SessionActionOutcome> markViewed(SessionSummary row) async =>
      SessionActionOutcome.unavailable;

  @override
  SessionTitleSource? get titleSource => null;

  @override
  SessionMoveSource? get moveSource => null;

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    final sessions = _sessionsInstance;
    _sessionsInstance = null;
    if (sessions != null) unawaited(sessions.close());
    _lease?.release();
  }
}
