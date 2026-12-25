import 'package:codewalk_core/codewalk_core.dart';

import 'session_title.dart';

typedef SessionActionFactory =
    SessionActionSource Function(
      EndpointProfile profile,
      EndpointCredential credential,
    );

/// Why an action is not available for the loaded rows.
enum SessionActionReason {
  /// The action is available.
  none,

  /// The endpoint's version was not verified yet, or it is not the version
  /// whose command paths were observed.
  versionUnverified,

  /// The platform has no transport to the endpoint.
  unsupportedPlatform,

  /// The profile's credential was refused by the endpoint.
  authenticationRequired,

  /// The endpoint answered that it is unavailable or could not be reached.
  unavailable,

  /// The loaded rows are not the endpoint's current answer.
  listNotCurrent,

  /// A command for that row is already in flight.
  commandInFlight,

  /// The row carries no idle transition to mark as seen.
  noIdleMarker,
}

/// The unread marker of one row.
enum SessionViewState { unknown, unread, read }

/// The endpoint's support for the session actions.
///
/// The support is probed once per profile: a capability is never discovered by
/// trying a mutation.
final class SessionActionSupport {
  const SessionActionSupport(this.reason, {SessionActionReason? createReason})
    : createReason = createReason ?? reason;
  final SessionActionReason reason;
  final SessionActionReason createReason;

  /// The endpoint's own commands are available.
  bool get available => reason == SessionActionReason.none;
}

/// Live adapters whose creation needs the same run owner as the live view.
abstract interface class SessionCreationPort {
  Future<SessionActionReason> createReason();

  Future<SessionCreateResult> create({
    required String directory,
    String? title,
    Selection? initialSelection,
  });
}

abstract interface class SessionCreationDirectory {
  SessionCreationPort? creationFor(
    EndpointProfile profile,
    EndpointCredential credential,
  );
}

/// The outcome of one session action.
enum SessionActionOutcome {
  /// The endpoint answered with the command's success status. The effect is
  /// observed by the next authoritative read, not by this receipt.
  accepted,

  /// The endpoint refused the command.
  rejected,

  /// The command may already have been applied; it is reconciled and never
  /// replayed.
  uncertain,

  /// Nothing was sent.
  unavailable,
}

/// The result of creating a session.
final class SessionCreateResult {
  const SessionCreateResult(this.outcome, [this.session]);

  final SessionActionOutcome outcome;

  /// The canonical reference of the created session, when the endpoint
  /// returned its summary with the receipt.
  final SessionRef? session;

  bool get accepted => outcome == SessionActionOutcome.accepted;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SessionCreateResult &&
          other.outcome == outcome &&
          other.session == session;

  @override
  int get hashCode => Object.hash(outcome, session);

  @override
  String toString() => 'SessionCreateResult($outcome, $session)';
}

/// Whether a conversation can change its folder now (#677).
enum SessionMoveReadiness {
  ready,

  /// It or one of its sub-agents is running.
  busy,

  /// A message waits on the server.
  queued,

  /// An earlier move waits on the server.
  moving,

  /// The checks could not be read, which proves nothing.
  unknown,
}

/// Moving a conversation to another project folder (#677). Its files stay
/// where they are.
abstract interface class SessionMoveSource {
  /// Read right before a move, never kept.
  Future<SessionMoveReadiness> readiness(SessionSummary row);

  /// Asks once for the move to the absolute [directory]. The conversation's
  /// own record tells whether it happened, not this answer.
  Future<SessionActionOutcome> move(SessionSummary row, String directory);
}

/// The actions the platform can perform on the loaded session rows.
///
/// The ownership of a session is not consulted: it is evidence, not
/// permission, and the OpenCode endpoint reports it as unknown. The
/// authorization is the endpoint's own contract, the profile's credential and
/// the currency of the loaded rows.
abstract interface class SessionActionSource {
  HarnessRef get harness;

  /// What the harness has, by [SessionActionCapabilities] key: fixed by the
  /// adapter and known before any probe. [support] says whether it can run
  /// now.
  Map<String, Capability> get actionCapabilities;

  /// The endpoint's support for the actions.
  ///
  /// The version is the one the profile's own probe observed, so the
  /// capability is never discovered by trying a mutation.
  Future<SessionActionSupport> support();

  /// The unread marker of one row, from the endpoint's own epochs.
  SessionViewState viewState(SessionSummary row);

  /// The direct children of one row, for the cascade warning. Null only when
  /// the read failed; asked only of a harness that has
  /// [SessionActionCapabilities.countChildren].
  Future<int?> childCount(SessionSummary row);

  /// Creates a session at the given canonical directory.
  ///
  /// The body carries the directory and, when the caller supplies one, the
  /// title. The identifier is the endpoint's, and the effect is observed by
  /// the authoritative read.
  Future<SessionCreateResult> create({
    required String directory,
    String? title,
    Selection? initialSelection,
  });

  /// Renames the session.
  Future<SessionActionOutcome> rename(SessionSummary row, String title);

  /// Deletes the session and its children.
  Future<SessionActionOutcome> delete(SessionSummary row);

  /// Copies the session's history into a new root session: all of it, or
  /// what comes before [before] (#539). The result carries the new session
  /// when the endpoint answered with it.
  Future<SessionCreateResult> fork(SessionSummary row, {ItemId? before});

  /// Marks the row's idle transition as viewed.
  Future<SessionActionOutcome> markViewed(SessionSummary row);

  /// The titles the harness writes by itself (#670); null when it writes none
  /// on request, which is when [actionCapabilities] has no
  /// [SessionTitleCapabilities.regenerate].
  SessionTitleSource? get titleSource;

  /// Moves conversations between folders (#677); null when the harness cannot,
  /// which is when [actionCapabilities] has no [SessionMoveCapabilities.move].
  SessionMoveSource? get moveSource;

  void close();
}
