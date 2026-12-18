import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../../shared/sessions/session_attachments.dart';
import '../../../shared/sessions/session_history_source.dart';
import 'claude_attachments.dart';
import 'claude_servers.dart';
import 'claude_support.dart';

/// Read-only history pages of one Claude Code session, newest page first and
/// then older ones through the parser's byte-offset cursor. A child's agent
/// transcript is read the same way as read-only history; this source never
/// starts or writes a run.
final class ClaudeHistorySource
    implements SessionHistorySource, SessionAttachmentSource {
  ClaudeHistorySource(
    EndpointProfile profile,
    EndpointCredential credential,
    this.session, {
    ClaudeServers? servers,
    AttachmentBlobRepository? blobs,
    int pageSize = claudeHistoryPageEntries,
    DateTime Function()? now,
  }) : harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)),
       _blobs = blobs,
       _pageSize = pageSize,
       _now = now {
    if (pageSize <= 0) {
      throw ArgumentError.value(pageSize, 'pageSize', 'Must be positive');
    }
    try {
      _lease = (servers ?? ClaudeServers.shared).acquire(profile, credential);
    } on FormatException {
      _lease = null;
    }
  }

  @override
  final SessionRef session;
  final HarnessRef harness;
  final int _pageSize;
  final DateTime Function()? _now;
  final AttachmentBlobRepository? _blobs;
  late final ClaudeLease? _lease;
  bool _closed = false;
  final _tasks = <_HistoryTask>{};
  late final _attachments = ClaudeAttachments(
    blobs: _blobs,
    usable: () => !_closed,
  );

  @override
  AttachmentFacet? get attachments => _closed ? null : _attachments.attachments;

  @override
  bool get supportsStageUpload => false;

  @override
  bool get supportsMediaRead => !_closed;

  void _ensureLive(ClaudeServer server) {
    switch (server.phase) {
      case ClaudeServerPhase.live:
        if (server.connection == null) {
          throw claudeServerHistoryUnavailable(server);
        }
      case ClaudeServerPhase.connecting:
        break;
      case ClaudeServerPhase.waiting:
      case ClaudeServerPhase.refused:
        throw claudeServerHistoryUnavailable(server);
      case ClaudeServerPhase.closed:
        throw const SessionHistoryException(SessionHistoryFailure.cancelled);
    }
  }

  Future<void> _ensureReady(ClaudeServer server) async {
    if (server.phase == ClaudeServerPhase.connecting) {
      try {
        await server.ready();
      } on Object catch (error) {
        throw claudeHistoryException(error, server);
      }
    }
    _ensureLive(server);
  }

  @override
  SessionHistoryTask read({String? cursor}) {
    final task = _HistoryTask();
    _tasks.add(task);
    unawaited(
      _read(cursor).then(
        (page) {
          _tasks.remove(task);
          task._complete(page);
        },
        onError: (Object error, StackTrace stack) {
          _tasks.remove(task);
          task._fail(error, stack);
        },
      ),
    );
    return task;
  }

  Future<SessionHistoryPageResult> _read(String? cursor) async {
    final lease = _lease;
    if (lease == null) {
      throw const SessionHistoryException(
        SessionHistoryFailure.authenticationRequired,
      );
    }
    if (_closed) {
      throw const SessionHistoryException(SessionHistoryFailure.cancelled);
    }
    if (session.harnessRef != harness) {
      throw const SessionHistoryException(
        SessionHistoryFailure.incompatibleResponse,
      );
    }
    if (cursor != null) {
      final parsed = int.tryParse(cursor);
      if (parsed == null || parsed < 0) {
        throw const SessionHistoryException(
          SessionHistoryFailure.invalidCursor,
        );
      }
    }
    final server = lease.server;
    try {
      await _ensureReady(server);
      final transcripts = ClaudeTranscripts(
        shell: server.runs.shell,
        harness: harness,
        configRoot: claudeConfigRoot(server),
        version: claudeVersion(server),
        pageSize: _pageSize,
        now: _now ?? DateTime.now,
        rememberImage: _attachments.rememberTranscriptImage,
      );
      final ClaudeHistoryPage page;
      if (cursor == null) {
        final newest = await transcripts.newest(session.nativeId);
        if (newest == null) {
          throw const SessionHistoryException(SessionHistoryFailure.notFound);
        }
        page = newest;
      } else {
        page = await transcripts.older(session.nativeId, HistoryCursor(cursor));
      }
      if (_closed) {
        throw const SessionHistoryException(SessionHistoryFailure.cancelled);
      }
      return SessionHistoryPageResult(
        session,
        claudeVersion(server),
        Page(items: page.items, nextCursor: page.olderCursor?.value),
      );
    } on SessionHistoryException {
      rethrow;
    } on Object catch (error, stack) {
      Error.throwWithStackTrace(claudeHistoryException(error, server), stack);
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    for (final task in _tasks.toList()) {
      task.cancel();
    }
    _tasks.clear();
    _lease?.release();
  }
}

final class _HistoryTask implements SessionHistoryTask {
  final _done = Completer<SessionHistoryPageResult>();

  void _complete(SessionHistoryPageResult page) {
    if (!_done.isCompleted) _done.complete(page);
  }

  void _fail(Object error, StackTrace stack) {
    if (_done.isCompleted) return;
    _done.completeError(
      error is SessionHistoryException
          ? error
          : const SessionHistoryException(
              SessionHistoryFailure.incompatibleResponse,
            ),
      stack,
    );
  }

  @override
  Future<SessionHistoryPageResult> get result => _done.future;

  @override
  void cancel() {
    if (_done.isCompleted) return;
    _done.completeError(
      const SessionHistoryException(SessionHistoryFailure.cancelled),
    );
  }
}
