import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../shared/sessions/session_history_source.dart';
import 'session_history_controller.dart';
import 'session_history_page.dart';
import 'sessions_controller.dart';

/// Opens one session's read-only history and owns its controller lifetime.
/// Callers keep their own loading and single-flight guards.
Future<void> pushSessionHistory(
  BuildContext context, {
  required SessionsController catalog,
  required SessionSummary row,
}) async {
  final factory = context.read<SessionHistoryFactory?>();
  final profile = catalog.selectedProfile;
  if (factory == null ||
      profile == null ||
      catalog.findSession(row.info.ref) == null) {
    return;
  }
  final history = SessionHistoryController(
    hosts: catalog.hosts,
    profile: profile,
    summary: row,
    sourceFactory: factory,
  );
  try {
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute(
        builder: (_) => SessionHistoryPage(controller: history),
      ),
    );
  } finally {
    history.dispose();
  }
}
