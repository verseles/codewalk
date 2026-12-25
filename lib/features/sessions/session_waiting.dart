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
  /// The open project a row is listed in (#699).
  String? homeDirectory(SessionSummary row);
  Iterable<String> get activeWorktrees;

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

  /// Every loaded row, those of the open projects not shown included.
  Iterable<SessionSummary> get heldRows;
  List<SessionSummary>? contextRows(String directory);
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
      ...activeWorktrees,
    },
    notify: notifyListeners,
    answered: _activityRead,
  );

  /// A change of the activity waits for its read.
  @protected
  bool activityPending = false;

  /// The waiting sessions no loaded row held, as newer ones filled the pages
  /// read, each with its own row: null while it is read and when the server
  /// does not have it. An entry leaves when its session no longer waits, so a
  /// later wait reads its row anew.
  final _unlisted = <SessionRef, SessionSummary?>{};

  /// How many of them are read at once at most.
  static const _unlistedReads = 20;

  /// The reads of them in flight, each by itself.
  final _unlistedInFlight = <Object, SessionRef>{};

  /// Those whose read failed since the last answer, which asks again.
  final _unlistedFailed = <SessionRef>{};

  /// [activityReader]'s answer rolled up to the sessions above (#685), kept
  /// until the answer or the rows change, and the same without what the
  /// sessions last left out, and those below them, wait for.
  SessionActivity? _raised;
  (Set<SessionRef>, SessionActivity)? _raisedExcept;
  SessionActivity? _raisedFrom;

  /// The activity the lists show. What the sessions of [except], and those
  /// below them, wait for counts for nobody.
  SessionActivity _shownActivity([Set<SessionRef> except = const {}]) {
    final told = activityReader.activity;
    if (!identical(told, _raisedFrom)) {
      _raisedFrom = told;
      _raised = _raisedExcept = null;
    }
    final rows = heldRows.followedBy(_unlisted.values.nonNulls);
    final raised = _raised ??= told.withAncestors(rows);
    // One that waits in no way, by itself or by those below, changes nothing.
    final left = except.intersection(raised.waiting ?? const {});
    if (left.isEmpty) return raised;
    if (_raisedExcept case (
      final last,
      final activity,
    ) when setEquals(last, left)) {
      return activity;
    }
    final activity = told.withAncestors(rows, except: left);
    _raisedExcept = (left, activity);
    return activity;
  }

  /// Every change of the rows ends here, so a child that loads after the
  /// activity marks its main conversation without another read.
  @override
  void notifyListeners() {
    _raised = _raisedExcept = null;
    super.notifyListeners();
  }

  /// The feed dropped: what the last answer said is not known any more, so it
  /// does not show again between the reread of the rows and the next answer.
  @protected
  void activityLost() => activityReader.lost();

  /// Forgets what the last answer said; a read in flight still answers.
  @protected
  void clearActivity() {
    activityReader.clear();
    _forgetUnlisted();
  }

  void _forgetUnlisted() {
    _unlisted.clear();
    _unlistedInFlight.clear();
    _unlistedFailed.clear();
  }

  /// Forgets the activity of a profile that was left.
  @protected
  void resetActivity() {
    activityPending = false;
    activityReader.reset();
    _forgetUnlisted();
  }

  /// The marks of a row, each from its own observed source: the pending
  /// lists of the row's own location, the endpoint's active map and its
  /// unread marker. A part that was not observed adds no mark, and a list
  /// that is not the endpoint's current answer claims no activity. A session
  /// whose sub-agent, at any depth, runs or waits does too (#685); unread is
  /// its own.
  List<SessionActivityMark> activityMarks(SessionSummary row) =>
      _shownActivity().marks(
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

  /// The endpoint's activity while its list is current, and whether no re-read
  /// of it is due; null says nothing of any session (#309).
  ({SessionActivity activity, bool settled})? get attentionActivity =>
      stale || behind
      ? null
      : (activity: activityReader.activity, settled: _activityCurrent);

  /// Whether [row], or a sub-agent below it, runs or waits for the user, or
  /// null while the endpoint's relevant activity is not known: an unknown
  /// activity is not idle. Nor is one while the row of a waiting session is
  /// still read on its own, or could not be: it may be a sub-agent of [row].
  bool? busy(SessionSummary row) {
    if (!_activityCurrent) return null;
    final busy = _shownActivity().busy(row);
    if (busy != false) return busy;
    final unplaced = _unlistedInFlight.values.followedBy(_unlistedFailed);
    return unplaced.any((ref) => findSession(ref) == null) ? null : false;
  }

  /// Whether [row], of any open project, waits for the user (#668): the
  /// pending lists of its location name it, or its execution waits. [live],
  /// what its open view tells while that is not stale, goes before its row,
  /// and a row tells only in the shown list and where the pending lists did
  /// not answer: an answered request re-reads those, not the rows.
  ///
  /// A sub-agent that waits, at any depth, makes the sessions above it wait
  /// (#685), unless it is one of [except], such as the one on screen, or is
  /// below one: the user sees its request already (#679).
  ///
  /// Unlike [activityMarks], it holds while the list reads again, as on a
  /// project switch; a failed read or a dropped feed proves nothing.
  bool waitsForUser(
    SessionSummary row, {
    ExecutionState? live,
    Set<SessionRef> except = const {},
  }) {
    final activity = _shownActivity(except);
    final current = !behind && (!stale || (loading && !readFailing));
    if (current && activity.waits(row)) return true;
    return const {
          ExecutionKind.waitingForApproval,
          ExecutionKind.waitingForInput,
        }.contains((live ?? row.execution)?.kind.known) &&
        (live != null ||
            current && !activity.waitingKnown(row) && lists(row.info.ref));
  }

  /// [activityMarks] with needs you whenever [waitsForUser] says so, and last
  /// the unsent text this device keeps for it, when [drafted]: what every list
  /// of the drawer shows of [row].
  List<SessionActivityMark> listMarks(
    SessionSummary row, {
    ExecutionState? live,
    bool drafted = false,
  }) {
    final marks = activityMarks(row);
    return [
      if (!marks.contains(SessionActivityMark.needsYou) &&
          waitsForUser(row, live: live))
        SessionActivityMark.needsYou,
      ...marks,
      if (drafted) SessionActivityMark.draft,
    ];
  }

  /// The root sessions of the open project at [directory] that wait for the
  /// user and are in none of its loaded rows.
  List<SessionSummary> unlistedWaiting(String directory) => [
    for (final row in _unlisted.values)
      if (row != null &&
          homeDirectory(row) == directory &&
          isPrimarySummary(row) &&
          row.archivedAt == null &&
          findSession(row.info.ref) == null &&
          waitsForUser(row))
        row,
  ];

  /// Whether a session of the open project at [directory] waits for the user
  /// where no row says so (#687), its sub-agents included. What [onScreen] or
  /// a row of [marked] shows does not count, nor what is below them or below
  /// an archived session; a session above that is not known yet, or could not
  /// be read, hides nothing.
  bool projectWaits(
    String directory, {
    SessionRef? onScreen,
    Set<SessionRef> marked = const {},
    ExecutionState? Function(SessionRef ref)? live,
  }) {
    bool counts(SessionSummary row) {
      final climbed = <SessionRef>{};
      SessionSummary? at = row;
      while (at != null && climbed.add(at.info.ref)) {
        final up = at.info.lineage.parent;
        if (at.archivedAt != null ||
            at.info.ref == onScreen ||
            marked.contains(at.info.ref) ||
            up == onScreen && up != null) {
          return false;
        }
        at = up == null ? null : knownRow(up);
      }
      return true;
    }

    final except = {?onScreen};
    return [
      ...?contextRows(directory),
      for (final row in _unlisted.values)
        if (row != null && homeDirectory(row) == directory) row,
    ].any(
      (row) =>
          waitsForUser(row, live: live?.call(row.info.ref), except: except) &&
          counts(row),
    );
  }

  /// The row of [ref] in a loaded list, or else the one read on its own.
  SessionSummary? knownRow(SessionRef ref) =>
      findSession(ref) ?? _unlisted[ref];

  /// Reads the row of [ref] again when it was read on its own: a command ran
  /// on it.
  @protected
  void refreshUnlisted(SessionRef ref) {
    if (_unlisted.remove(ref) != null) readUnlistedWaiting();
  }

  /// The reader answers only while [activitySource] is the same, so never
  /// once the list is disposed.
  void _activityRead() {
    if (_shownActivity().waiting case final waiting?) {
      _unlisted.removeWhere((ref, _) => !waiting.contains(ref));
    }
    _unlistedFailed.clear();
    readUnlistedWaiting();
    notifyListeners();
  }

  /// Reads the rows of the waiting sessions no loaded row holds: once an
  /// answer named them, once newer rows took their place, and as the ones
  /// before them settle. The session above one that waits is read too, so a
  /// main conversation outside the rows still tells of its sub-agent; one the
  /// answer names as a sub-agent needs no row.
  @protected
  void readUnlistedWaiting() {
    final source = activitySource;
    if (source == null) return;
    // The rows may have changed since the last notification.
    _raised = _raisedExcept = null;
    final SessionActivity(:waiting, :parents) = _shownActivity();
    final unheld = [
      for (final ref in waiting ?? const <SessionRef>{})
        if (!_unlisted.containsKey(ref) &&
            !parents.containsKey(ref) &&
            !_unlistedFailed.contains(ref) &&
            findSession(ref) == null)
          ref,
    ];
    final free = _unlistedReads - _unlistedInFlight.length;
    for (final ref in unheld.take(free)) {
      _unlisted[ref] = null;
      unawaited(_readUnlisted(source, ref));
    }
  }

  /// Whatever the row turns out to be is remembered while it waits, so a
  /// child or a session of a project not open is not asked for again. Only a
  /// read that failed for another reason than the session's absence is, on
  /// the next answer.
  Future<void> _readUnlisted(
    SessionCatalogSource source,
    SessionRef ref,
  ) async {
    SessionSummary? row;
    var absent = false;
    final read = Object();
    _unlistedInFlight[read] = ref;
    try {
      row = await source.read(ref).result;
    } on SessionCatalogException catch (error) {
      absent = error.failure == SessionCatalogFailure.notFound;
    } on Object {
      absent = false;
    }
    // Forgotten meanwhile, with its server or its login.
    if (_unlistedInFlight.remove(read) == null) return;
    // One that no longer waits left already.
    if (_unlisted.containsKey(ref)) {
      if (row != null && row.info.ref == ref) {
        _unlisted[ref] = row;
      } else if (!absent) {
        _unlisted.remove(ref);
        _unlistedFailed.add(ref);
      }
    }
    readUnlistedWaiting();
    notifyListeners();
  }
}
