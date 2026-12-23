import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../shared/sessions/session_actions.dart';
import '../../shared/sessions/session_activity.dart';
import '../../shared/sessions/session_catalog_source.dart';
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

  /// Reads again the lists a waiting session no loaded row holds can be
  /// missing from.
  @protected
  void readMissingRows();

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

  /// The waiting sessions the last answer named that no loaded row holds.
  Set<SessionRef> _unheld = const {};

  /// Forgets what the last answer said; a read in flight still answers.
  @protected
  void clearActivity() => activityReader.activity = const SessionActivity();

  /// Forgets the activity of a profile that was left.
  @protected
  void resetActivity() {
    activityPending = false;
    activityReader.reset();
    _unheld = const {};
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
  /// pending lists of its location name it, or its execution waits, as [live],
  /// its open view, tells or else as its row does. Only a row of the shown
  /// list tells: another project's is not re-read when a request is answered.
  ///
  /// Unlike [activityMarks], it holds while the list reads again, as on a
  /// project switch; a failed read or a dropped feed proves nothing.
  bool waitsForUser(SessionSummary row, {ExecutionState? live}) {
    final reading = loading && !readFailing;
    if (!behind && (!stale || reading) && activityReader.activity.waits(row)) {
      return true;
    }
    return const {
          ExecutionKind.waitingForApproval,
          ExecutionKind.waitingForInput,
        }.contains((live ?? row.execution)?.kind.known) &&
        (live != null || lists(row.info.ref));
  }

  /// A waiting session no loaded row holds, as one resumed elsewhere, has the
  /// lists it can be missing from read again, once: only its row can show it
  /// (#668). The reader answers only while [activitySource] is the same, so
  /// never once the list is disposed.
  void _activityRead() {
    if (activityReader.activity.waiting case final waiting?) {
      final unheld = {
        for (final ref in waiting)
          if (findSession(ref) == null) ref,
      };
      if (!_unheld.containsAll(unheld)) readMissingRows();
      _unheld = unheld;
    }
    notifyListeners();
  }
}
