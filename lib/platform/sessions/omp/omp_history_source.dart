import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_omp/harness_omp.dart';

import '../../../shared/sessions/session_attachments.dart';
import '../../../shared/sessions/session_history_source.dart';
import '../host/host_attachments.dart';
import '../host/host_failures.dart';
import '../host/host_servers.dart';
import 'omp_models.dart';
import 'omp_servers.dart';

/// Read-only history of one OMP session read directly from its JSONL file.
/// Never starts `omp` or claims the lease (#761).
final class OmpHistorySource
    implements SessionHistorySource, SessionAttachmentSource {
  OmpHistorySource(
    EndpointProfile profile,
    EndpointCredential credential,
    this.session, {
    OmpServers? servers,
    AttachmentBlobRepository? blobs,
  }) : harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)),
       _blobs = blobs {
    try {
      _lease = (servers ?? OmpServers.shared).acquire(profile, credential);
    } on FormatException {
      _lease = null;
    }
  }

  @override
  final SessionRef session;
  final HarnessRef harness;
  final AttachmentBlobRepository? _blobs;
  late final OmpLease? _lease;
  bool _closed = false;
  final _tasks = <_HistoryTask>{};
  late final _attachments = HostAttachments(
    blobs: _blobs,
    usable: () => !_closed,
    stateFolder: 'omp',
    reject: ompRejectAttachment,
  );

  @override
  AttachmentFacet? get attachments => _closed ? null : _attachments.attachments;
  @override
  bool get supportsStageUpload => false;
  @override
  bool get supportsMediaRead => !_closed;

  Future<void> _ensureReady(OmpServer server) async {
    if (server.phase == HostServerPhase.connecting) {
      try {
        await server.ready();
      } on Object catch (error) {
        throw hostHistoryException(error, server);
      }
    }
    switch (server.phase) {
      case HostServerPhase.live:
        if (server.connection == null) {
          throw hostServerHistoryUnavailable(server);
        }
      case HostServerPhase.connecting:
        break;
      case HostServerPhase.waiting:
      case HostServerPhase.refused:
        throw hostServerHistoryUnavailable(server);
      case HostServerPhase.closed:
        throw const SessionHistoryException(SessionHistoryFailure.cancelled);
    }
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
      final file = await server.runs.readFile(session.nativeId);
      if (_closed) {
        throw const SessionHistoryException(SessionHistoryFailure.cancelled);
      }
      if (file == null) {
        throw const SessionHistoryException(SessionHistoryFailure.notFound);
      }
      final projector = OmpProjector(
        session: session,
        runId: 'history',
        version: server.version,
      );
      final items = projector.seed(file);
      return SessionHistoryPageResult(
        session,
        server.version,
        Page(items: items, nextCursor: null),
      );
    } on SessionHistoryException {
      rethrow;
    } on Object catch (error, stack) {
      Error.throwWithStackTrace(hostHistoryException(error, server), stack);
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
