import 'package:codewalk_core/codewalk_core.dart';

/// What asking a harness for a new title came to (#670).
enum SessionTitleOutcome {
  changed,

  /// It answered and the title is the same.
  unchanged,

  /// The title is a person's, or may be: nothing renews it any more.
  closed,
  rejected,

  /// The answer was lost and the title did not change; never asked again.
  uncertain,

  /// Nothing was sent, or nothing could have changed.
  unavailable,
}

/// Whether the change to [title] seen live was the harness's own, answered at
/// [answeredAt]: no harness says who renamed a session.
typedef SessionTitleProof =
    Future<bool> Function(String title, DateTime answeredAt);

/// A harness that writes a title from the conversation when asked.
abstract interface class SessionTitleSource {
  /// Asks once, and ends the automatic renewals of the session.
  Future<SessionTitleOutcome> suggest(SessionSummary row);
}

/// A harness that also keeps with the session which titles were automatic, so
/// the first ones can be renewed by themselves. Every write starts from a
/// fresh read, and nothing is written once [cancelled] completes.
abstract interface class SessionTitleRenewalSource
    implements SessionTitleSource {
  /// Records [title], the first one, as the harness's own.
  Future<SessionTitleOutcome> adopt(
    SessionRef session,
    String title, {
    required Future<void> cancelled,
  });

  /// Counts the replies up to the user message [turn], and renews the title
  /// when they reach a milestone. [repliesSince] counts them after the message
  /// counted last, null when there is none.
  Future<SessionTitleOutcome> renew(
    SessionRef session, {
    required String turn,
    required int Function(String? counted) repliesSince,
    required SessionTitleProof proof,
    required Future<void> cancelled,
  });
}
