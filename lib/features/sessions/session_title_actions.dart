import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/sessions/session_actions.dart';
import '../../shared/sessions/session_title.dart';
import 'session_catalog_actions.dart';

/// The titles the harness writes for the listed sessions (#670): the one the
/// user asks for, what a title took the place of, and the way to the renewals
/// an open conversation decides about.
final class SessionTitleActions {
  SessionTitleActions({required this.actions, required this.notify});

  final SessionCatalogActions actions;
  final void Function() notify;

  final _suggesting = <SessionRef>{};

  /// The titles replaced in this run, for a harness that keeps no mark.
  final _replaced = <SessionRef, String>{};

  /// Whether a new title for [ref] was asked for and not answered yet. The
  /// session's other commands stay available meanwhile.
  bool suggesting(SessionRef ref) => _suggesting.contains(ref);

  /// Asks for a new title of [row], one request at a time for each session.
  Future<SessionTitleOutcome> suggest(SessionSummary row) async {
    final ref = row.info.ref;
    if (!_suggesting.add(ref)) return SessionTitleOutcome.unavailable;
    notify();
    try {
      var result = SessionTitleOutcome.unavailable;
      await actions.run(row, (source) async {
        result = await source.titleSource?.suggest(row) ?? result;
        return switch (result) {
          SessionTitleOutcome.changed ||
          SessionTitleOutcome.unchanged => SessionActionOutcome.accepted,
          SessionTitleOutcome.uncertain => SessionActionOutcome.uncertain,
          SessionTitleOutcome.rejected => SessionActionOutcome.rejected,
          SessionTitleOutcome.closed ||
          SessionTitleOutcome.unavailable => SessionActionOutcome.unavailable,
        };
      }, holds: false);
      // An unconfirmed one may still have replaced it.
      if (result == SessionTitleOutcome.changed ||
          result == SessionTitleOutcome.uncertain) {
        replaced(row);
      }
      return result;
    } finally {
      _suggesting.remove(ref);
      notify();
    }
  }

  /// The title of [row] is no longer the current one.
  void replaced(SessionSummary row) {
    if (row.info.title.trim().isNotEmpty) {
      _replaced[row.info.ref] = row.info.title;
    }
  }

  /// The title [row] had before the current one, when it is known.
  String? previous(SessionSummary row) {
    final known = row.info.titleMark?.previous ?? _replaced[row.info.ref];
    return known == null || known.trim().isEmpty || known == row.info.title
        ? null
        : known;
  }

  /// What renews the title of [ref] by itself, while its server is the
  /// selected one and can tell its own titles from a person's.
  SessionTitleRenewalSource? renewals(SessionRef ref) {
    final source = actions.commands.source;
    if (source?.harness != ref.harnessRef ||
        !actions.offers(SessionTitleCapabilities.origin)) {
      return null;
    }
    return switch (source?.titleSource) {
      final SessionTitleRenewalSource titles => titles,
      _ => null,
    };
  }
}
