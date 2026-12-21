import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

import '../../../shared/sessions/session_attachments.dart';
import '../../../shared/sessions/session_history_source.dart';
import 'antigravity_attachments.dart';
import 'antigravity_servers.dart';
import 'antigravity_support.dart';

/// Read-only history of one Antigravity session: one replay page read through
/// a short-lived foreground `agy acp`. There are no older pages, and this
/// source never starts or writes a run.
final class AntigravityHistorySource
    implements SessionHistorySource, SessionAttachmentSource {
  AntigravityHistorySource(
    EndpointProfile profile,
    EndpointCredential credential,
    this.session, {
    AntigravityServers? servers,
    AttachmentBlobRepository? blobs,
    DateTime Function()? now,
  }) : harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)),
       _blobs = blobs,
       _now = now {
    try {
      _lease = (servers ?? AntigravityServers.shared).acquire(
        profile,
        credential,
      );
    } on FormatException {
      _lease = null;
    }
  }

  @override
  final SessionRef session;
  final HarnessRef harness;
  final DateTime Function()? _now;
  final AttachmentBlobRepository? _blobs;
  late final AntigravityLease? _lease;
  bool _closed = false;
  final _tasks = <_HistoryTask>{};
  late final _attachments = AntigravityAttachments(
    blobs: _blobs,
    usable: () => !_closed,
  );

  @override
  AttachmentFacet? get attachments => _closed ? null : _attachments.attachments;

  @override
  bool get supportsStageUpload => false;

  @override
  bool get supportsMediaRead => !_closed;

  void _ensureLive(AntigravityServer server) {
    switch (server.phase) {
      case AntigravityServerPhase.live:
        if (server.connection == null) {
          throw antigravityServerHistoryUnavailable(server);
        }
      case AntigravityServerPhase.connecting:
        break;
      case AntigravityServerPhase.waiting:
      case AntigravityServerPhase.refused:
        throw antigravityServerHistoryUnavailable(server);
      case AntigravityServerPhase.closed:
        throw const SessionHistoryException(SessionHistoryFailure.cancelled);
    }
  }

  Future<void> _ensureReady(AntigravityServer server) async {
    if (server.phase == AntigravityServerPhase.connecting) {
      try {
        await server.ready();
      } on Object catch (error) {
        throw antigravityHistoryException(error, server);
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
      throw const SessionHistoryException(SessionHistoryFailure.invalidCursor);
    }
    final server = lease.server;
    try {
      await _ensureReady(server);
      final path = server.agyPath;
      if (path == null) {
        throw const FormatException('Missing Antigravity path');
      }
      final directory =
          server
              .data
              .created[session.nativeId]
              ?.info
              .project
              ?.canonicalDirectory ??
          server.data.listed(session.nativeId)?.directory ??
          (await server.runs.directories())[session.nativeId];
      if (directory == null || !directory.startsWith('/')) {
        throw const SessionHistoryException(SessionHistoryFailure.notFound);
      }
      final history = AntigravityHistory(
        runs: server.runs,
        harness: harness,
        agyPath: path,
        version: antigravityVersion(server),
        now: _now ?? DateTime.now,
      );
      final page = await history.newest(session.nativeId, directory: directory);
      if (_closed) {
        throw const SessionHistoryException(SessionHistoryFailure.cancelled);
      }
      return SessionHistoryPageResult(
        session,
        antigravityVersion(server),
        Page(items: page.items, nextCursor: null),
      );
    } on SessionHistoryException {
      rethrow;
    } on Object catch (error, stack) {
      Error.throwWithStackTrace(
        antigravityHistoryException(error, server),
        stack,
      );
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
