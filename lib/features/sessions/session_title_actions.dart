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

  /// The titles an unconfirmed suggestion may have replaced, with what the
  /// mark called previous then: a mark that moved on knows better.
  final _unconfirmed = <SessionRef, ({String title, String? marked})>{};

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
      if (result == SessionTitleOutcome.changed) replaced(row);
      if (result == SessionTitleOutcome.uncertain) {
        _unconfirmed[ref] = (
          title: row.info.title,
          marked: row.info.titleMark?.previous,
        );
      }
      return result;
    } finally {
      _suggesting.remove(ref);
      notify();
    }
  }

  /// The title of [row] is no longer the current one.
  void replaced(SessionSummary row) {
    _unconfirmed.remove(row.info.ref);
    if (row.info.title.trim().isNotEmpty) {
      _replaced[row.info.ref] = row.info.title;
    }
  }

  /// The title [row] had before the current one, when it is known.
  String? previous(SessionSummary row) {
    final ref = row.info.ref;
    final mark = row.info.titleMark;
    if (_unconfirmed[ref] case final kept? when kept.marked != mark?.previous) {
      _unconfirmed.remove(ref);
    }
    for (final title in [
      _unconfirmed[ref]?.title,
      // Replaced, and the app stopped before the mark could say so.
      if (mark != null && mark.renews) sessionTitleText(mark.automatic ?? ''),
      mark?.previous,
      _replaced[ref],
    ]) {
      if (title != null && title.trim().isNotEmpty && title != row.info.title) {
        return title;
      }
    }
    return null;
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
