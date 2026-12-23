import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../shared/sessions/session_actions.dart';
import '../../shared/sessions/session_activity.dart';
import '../../shared/sessions/session_catalog_source.dart';
import '../../shared/sessions/session_visibility.dart';
import 'session_activity_reader.dart';

/// The observed activity of the sessions of every open project: which run,
/// which wait for the user and what their rows may say of it. [waitsForUser]
/// is the one rule for a session that waits for the user (#668).
///
/// The list it is mixed into owns the rows and says how current they are.
mixin SessionWaiting on ChangeNotifier {
  /// The source whose activity is read, or null while there is none.
  @protected
  SessionCatalogSource? get activitySource;

  ({ProjectRef? project})? get selectedProject;
  Set<String> get openDirectories;
  bool get behind;
  bool get readFailing;
  bool get reconciling;
  bool get quietRefreshing;
  bool lists(SessionRef ref);
  SessionSummary? findSession(SessionRef ref);
  SessionViewState viewState(SessionSummary row);

  /// A read of the rows is in flight, and whether the shown rows are previous
  /// results; the list sets both.
  bool loading = false;
  bool stale = false;

  /// The activity the endpoint last reported. It is read after the rows and
  /// on the feed's activity signal, one read at a time.
  @protected
  late final activityReader = SessionActivityReader(
    source: () => activitySource,
    directories: () => {
      ?selectedProject?.project?.canonicalDirectory,
      ...openDirectories,
    },
    notify: _activityRead,
  );

  /// A change of the activity waits for its read.
  @protected
  bool activityPending = false;

  /// The waiting sessions no loaded row held, as newer ones filled the pages
  /// read, each with its own row read once: null while it is read and when
  /// the server does not have it.
  final _unlisted = <SessionRef, SessionSummary?>{};

  /// How many of them one answer has read at most.
  static const _unlistedReads = 20;

  /// Forgets what the last answer said; a read in flight still answers.
  @protected
  void clearActivity() => activityReader.activity = const SessionActivity();

  /// Forgets the activity of a profile that was left.
  @protected
  void resetActivity() {
    activityPending = false;
    activityReader.reset();
    _unlisted.clear();
  }

  /// The marks of a row, each from its own observed source: the pending
  /// lists of the row's own location, the endpoint's active map and its
  /// unread marker. A part that was not observed adds no mark, and a list
  /// that is not the endpoint's current answer claims no activity.
  List<SessionActivityMark> activityMarks(SessionSummary row) =>
      activityReader.activity.marks(
        row,
        current: !stale && !behind,
        unread: viewState(row) == SessionViewState.unread,
      );

  bool get _activityCurrent =>
      !(stale ||
          behind ||
          loading ||
          reconciling ||
          quietRefreshing ||
          activityPending ||
          activityReader.reading);

  /// Whether [row] runs or waits for the user, or null while the endpoint's
  /// relevant activity is not known: an unknown activity is not idle.
  bool? busy(SessionSummary row) =>
      _activityCurrent ? activityReader.activity.busy(row) : null;

  /// Whether [row], of any open project, waits for the user (#668): the
  /// pending lists of its location name it, or its execution waits. [live],
  /// what its open view tells while that is not stale, goes before its row,
  /// and a row tells only in the shown list and where the pending lists did
  /// not answer: an answered request re-reads those, not the rows.
  ///
  /// Unlike [activityMarks], it holds while the list reads again, as on a
  /// project switch; a failed read or a dropped feed proves nothing.
  bool waitsForUser(SessionSummary row, {ExecutionState? live}) {
    final activity = activityReader.activity;
    final current = !behind && (!stale || (loading && !readFailing));
    if (current && activity.waits(row)) return true;
    return const {
          ExecutionKind.waitingForApproval,
          ExecutionKind.waitingForInput,
        }.contains((live ?? row.execution)?.kind.known) &&
        (live != null ||
            current && !activity.waitingKnown(row) && lists(row.info.ref));
  }

  /// [activityMarks] with needs you whenever [waitsForUser] says so: what
  /// every list of the drawer shows of [row].
  List<SessionActivityMark> listMarks(
    SessionSummary row, {
    ExecutionState? live,
  }) {
    final marks = activityMarks(row);
    return [
      if (!marks.contains(SessionActivityMark.needsYou) &&
          waitsForUser(row, live: live))
        SessionActivityMark.needsYou,
      ...marks,
    ];
  }

  /// The root sessions of the open project at [directory] that wait for the
  /// user and are in none of its loaded rows.
  List<SessionSummary> unlistedWaiting(String directory) => [
    for (final row in _unlisted.values)
      if (row != null &&
          row.info.project?.canonicalDirectory == directory &&
          isPrimarySummary(row) &&
          row.archivedAt == null &&
          findSession(row.info.ref) == null &&
          waitsForUser(row))
        row,
  ];

  /// Whether a row of [ref] is known, in a loaded list or read on its own.
  bool knows(SessionRef ref) =>
      findSession(ref) != null || _unlisted[ref] != null;

  /// The reader answers only while [activitySource] is the same, so never
  /// once the list is disposed.
  void _activityRead() {
    final source = activitySource;
    final unheld = [
      for (final ref in activityReader.activity.waiting ?? const <SessionRef>{})
        if (!_unlisted.containsKey(ref) && findSession(ref) == null) ref,
    ];
    if (source != null) {
      for (final ref in unheld.take(_unlistedReads)) {
        _unlisted[ref] = null;
        unawaited(_readUnlisted(source, ref));
      }
    }
    notifyListeners();
  }

  /// Whatever the row turns out to be is remembered, so a child or a session
  /// of a project not open is not asked for again. Only a read that failed
  /// for another reason than the session's absence is, on the next answer.
  Future<void> _readUnlisted(
    SessionCatalogSource source,
    SessionRef ref,
  ) async {
    SessionSummary? row;
    var absent = false;
    try {
      row = await source.read(ref).result;
    } on SessionCatalogException catch (error) {
      absent = error.failure == SessionCatalogFailure.notFound;
    } on Object {
      absent = false;
    }
    if (!identical(source, activitySource)) return;
    if (row != null && row.info.ref == ref) {
      _unlisted[ref] = row;
      notifyListeners();
    } else if (!absent) {
      _unlisted.remove(ref);
    }
  }
}
