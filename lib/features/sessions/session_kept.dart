import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/sessions/session_catalog_source.dart';
import '../../shared/sessions/session_live_source.dart';
import 'session_context_refresh.dart';
import 'session_pages.dart';

/// The rows [source] kept for the head of [directory]'s list (#452), or null
/// when it kept none, or any that the list would not take from the server.
Future<List<SessionSummary>?> keptSessionRows(
  SessionCatalogSource source,
  String? directory,
  SessionFamily? family,
) async {
  if (source is! SessionCatalogSnapshotSource) return null;
  final rows = await (source as SessionCatalogSnapshotSource).keptHead(
    sessionPageQuery(source, null, directory, family),
  );
  if (rows == null ||
      rows.isEmpty ||
      rows.any((row) => foreignSessionRow(row, source, directory, family))) {
    return null;
  }
  return rows;
}

/// Publishes what [source] kept of each of [directories] that still has no
/// rows when it arrives, as [known] tells.
void showKeptContexts(
  SessionCatalogSource source,
  List<String> directories,
  SessionFamily? Function(String directory) family,
  bool Function(String directory) known,
  void Function(String directory, SessionContextSnapshot rows) publish,
) {
  for (final directory in directories) {
    if (known(directory)) continue;
    unawaited(
      keptSessionRows(source, directory, family(directory)).then((rows) {
        if (rows == null || known(directory)) return;
        publish(
          directory,
          SessionContextSnapshot(rows, complete: false, kept: true),
        );
      }),
    );
  }
}

/// [next], or, until the conversation is read for the first time, what was
/// [kept] of it under [next]'s phase: always stale, so it only shows.
SessionLiveView overKeptView(SessionLiveView? kept, SessionLiveView next) {
  if (kept == null ||
      next.lastSyncedAt != null ||
      next.phase == SessionLivePhase.evicted ||
      next.phase == SessionLivePhase.incompatible) {
    return next;
  }
  return SessionLiveView(
    session: next.session,
    phase: next.phase,
    failure: next.failure,
    version: next.version,
    lastSyncedAt: kept.lastSyncedAt,
    stale: true,
    state: kept.state,
  );
}
