import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../shared/sessions/session_attachments.dart';
import '../../../shared/sessions/session_history_source.dart';
import 'codex_attachments.dart';
import 'codex_servers.dart';

/// Read-only pages of one thread, newest page first.
final class CodexHistorySource
    implements SessionHistorySource, SessionAttachmentSource {
  CodexHistorySource(
    EndpointProfile profile,
    EndpointCredential credential,
    this.session, {
    CodexServers? servers,
  }) {
    try {
      _lease = (servers ?? CodexServers.shared).acquire(profile, credential);
    } on FormatException {
      _lease = null;
    }
  }

  @override
  final SessionRef session;
  late final CodexLease? _lease;

  @override
  SessionHistoryTask read({String? cursor}) => _HistoryTask(_read(cursor));

  Future<SessionHistoryPageResult> _read(String? cursor) async {
    final server = _lease?.server;
    if (server == null) {
      throw const SessionHistoryException(
        SessionHistoryFailure.authenticationRequired,
      );
    }
    try {
      final answer = await server.link.call('thread/turns/list', {
        'threadId': session.nativeId,
        'limit': 20,
        'sortDirection': 'desc',
        'itemsView': 'full',
        'cursor': ?cursor,
      });
      final version = server.sessions.version;
      final items = CodexItems(
        session: session,
        version: version,
        media: server.sessions.media,
      );
      return SessionHistoryPageResult(
        session,
        version,
        Page(
          items: [
            for (final turn in jsonObjects(answer['data']).toList().reversed)
              ...items.turnItems(turn),
          ],
          nextCursor: jsonText(answer['nextCursor']),
        ),
      );
    } on CodexCallException catch (error) {
      throw SessionHistoryException(switch (error.failure) {
        CodexCallFailure.refused => SessionHistoryFailure.notFound,
        CodexCallFailure.unsupported =>
          SessionHistoryFailure.incompatibleResponse,
        CodexCallFailure.unanswered => SessionHistoryFailure.timeout,
        CodexCallFailure.disconnected => SessionHistoryFailure.connection,
      });
    }
  }

  late final _files = switch (_lease) {
    final lease? => CodexAttachments(lease.server),
    _ => null,
  };
  @override
  AttachmentFacet? get attachments => _files;
  @override
  bool get supportsStageUpload => false;
  @override
  bool get supportsMediaRead => _files != null;

  @override
  void close() => _lease?.release();
}

final class _HistoryTask implements SessionHistoryTask {
  _HistoryTask(Future<SessionHistoryPageResult> read) {
    unawaited(
      read.then(
        (page) {
          if (!_done.isCompleted) _done.complete(page);
        },
        onError: (Object error) {
          if (!_done.isCompleted) _done.completeError(error);
        },
      ),
    );
  }
  final _done = Completer<SessionHistoryPageResult>();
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
