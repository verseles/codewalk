import 'package:codewalk_core/codewalk_core.dart';

/// One pending request of a session, as an activity read tells it (#309).
final class SessionAsk {
  const SessionAsk(this.kind, {this.request, this.directory});

  final InteractionKind kind;

  /// The request itself, or null where the endpoint only says that the
  /// session waits, or its row could not be read.
  final InteractionRequest? request;

  /// The location whose list named it: only that list, read again without it,
  /// says it is gone. Null when one answer is for every location.
  final String? directory;
}

/// The last turn of a session that the endpoint saw end, and how, for a harness
/// whose rows do not tell it (#729).
typedef SessionTurnEnd = ({DateTime at, SessionOutcome outcome});

/// What one read observed about the sessions' activity on an endpoint.
///
/// Each part is null when it was not observed: the read failed, the platform
/// has no read, or nothing was asked. A null part is unknown, never "none".
final class SessionActivity {
  const SessionActivity({
    this.running,
    this.directories = const {},
    this.waiting,
    this.parents = const {},
    this.asks,
    this.ends = const {},
  });

  /// The sessions the endpoint runs now.
  final Set<SessionRef>? running;

  /// The locations whose pending permission requests and forms were read; one
  /// whose read failed is left out (#668).
  final Set<String> directories;

  /// The sessions of [directories] that wait for the user. It is one set for
  /// all of them: a session's project is the one of its own row.
  final Set<SessionRef>? waiting;

  /// The pending requests of [directories] by the session that asks, its
  /// sub-agents' own included (#309). Null when they were not read, or the
  /// endpoint does not report them here.
  final Map<SessionRef, List<SessionAsk>>? asks;

  /// The last end seen of the sessions whose rows say nothing of it.
  final Map<SessionRef, SessionTurnEnd> ends;

  /// The parent of each sub-agent this read names, for a harness whose lists
  /// omit them (#685).
  final Map<SessionRef, SessionRef> parents;

  /// This activity as the lists show it (#685): a session that runs or waits
  /// counts for each known session above it too, by [parents] and the lineage
  /// of [rows]; an archived row counts for none. What the sessions of [except]
  /// and those below them wait for is left out, for everyone: the cards of the
  /// one on screen hold the requests below it too (#679).
  SessionActivity withAncestors(
    Iterable<SessionSummary> rows, {
    Set<SessionRef> except = const {},
  }) {
    final above = {
      ...parents,
      for (final row in rows)
        if (row.archivedAt == null) row.info.ref: ?row.info.lineage.parent,
    };
    Set<SessionRef>? raised(Iterable<SessionRef>? refs) {
      if (refs == null) return null;
      final all = {...refs};
      for (final ref in refs) {
        // One already counted ends the climb, a cycle included.
        var up = above[ref];
        while (up != null && all.add(up)) {
          up = above[up];
        }
      }
      return all;
    }

    bool leftOut(SessionRef ref) {
      final climbed = <SessionRef>{};
      SessionRef? at = ref;
      while (at != null && climbed.add(at)) {
        if (except.contains(at)) return true;
        at = above[at];
      }
      return false;
    }

    return SessionActivity(
      running: raised(running),
      directories: directories,
      waiting: raised(
        except.isEmpty ? waiting : waiting?.where((ref) => !leftOut(ref)),
      ),
      parents: parents,
      asks: asks,
      ends: ends,
    );
  }

  /// Whether the pending lists of [row]'s own location answered, so they say
  /// whether it waits.
  bool waitingKnown(SessionSummary row) =>
      waiting != null &&
      directories.contains(row.info.project?.canonicalDirectory);

  /// Whether the read pending lists of [row]'s own location list it.
  bool waits(SessionSummary row) =>
      waitingKnown(row) && waiting!.contains(row.info.ref);

  /// Whether the endpoint runs [row] now.
  bool runs(SessionSummary row) => running?.contains(row.info.ref) ?? false;

  /// Whether [row] runs or waits for the user, or null while a part that
  /// would say so was not observed: an unknown activity is not idle.
  bool? busy(SessionSummary row) {
    if (runs(row) || waits(row)) return true;
    return running != null && waitingKnown(row) ? false : null;
  }

  /// The marks of [row]: what was observed here while it is [current], and
  /// whether the endpoint says it is [unread].
  List<SessionActivityMark> marks(
    SessionSummary row, {
    required bool current,
    required bool unread,
  }) => [
    if (current && waits(row)) SessionActivityMark.needsYou,
    if (current && runs(row)) SessionActivityMark.running,
    if (unread) SessionActivityMark.unread,
  ];
}

/// A mark of one session row, each from its own observed source.
enum SessionActivityMark {
  /// A permission request or form of the session waits for the user.
  needsYou,

  /// The endpoint runs the session now.
  running,

  /// The session went idle and the endpoint did not see that viewed yet.
  unread,

  /// This device keeps an unsent text for the session (#684). It is told by
  /// the list that draws the row, never by [SessionActivity.marks].
  draft,
}
