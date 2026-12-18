import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/sessions/project_trust.dart';
import '../../shared/sessions/session_actions.dart';
import 'session_commands.dart';

/// The list's session actions: the endpoint's support, the project trust
/// source and the commands that create and mutate sessions. The list supplies
/// the currency checks and receives the support probes' notifications.
final class SessionCatalogActions {
  SessionCatalogActions({
    required this.commands,
    required this.alive,
    required this.listCurrent,
    required this.createCurrent,
    required this.runCurrent,
    required this.notify,
    required this.supportChanged,
  });

  final SessionCommands commands;
  final bool Function() alive;
  final bool Function() listCurrent;
  final bool Function() createCurrent;
  final bool Function(SessionRef ref) runCurrent;
  final void Function() notify;
  final void Function() supportChanged;

  /// The endpoint's support for the session actions.
  SessionActionSupport get actionSupport => commands.support;

  ProjectTrustSource? get projectTrust => switch (commands.source) {
    final ProjectTrustSource source => source,
    _ => null,
  };

  /// The outcome of the last command that did not go through.
  SessionActionOutcome? get actionFailure => commands.failure;

  /// A command whose answer was lost is waiting for the re-read that
  /// reconciles it.
  bool get actionUncertain => commands.uncertain;

  /// Whether a command for this row is in flight.
  bool actionPending(SessionRef ref) => commands.pending(ref);

  /// Whether a create is in flight.
  bool get creating => commands.creating;

  /// Create availability: in-flight creation, endpoint support, row currency.
  SessionActionReason get createReason {
    if (commands.creating) return SessionActionReason.commandInFlight;
    final support = commands.support.createReason;
    if (support != SessionActionReason.none) return support;
    if (!listCurrent()) return SessionActionReason.listNotCurrent;
    return SessionActionReason.none;
  }

  Future<void> probe() async {
    final source = commands.source;
    if (source == null) return;
    final support = await source.support();
    if (!alive() || !identical(source, commands.source)) return;
    commands.support = support;
    notify();
    supportChanged();
  }

  /// Creates a session at the given canonical directory; see
  /// [SessionCommands.create].
  Future<SessionCreateResult> create({
    required String directory,
    String? title,
    Selection? initialSelection,
  }) => commands.create(
    directory: directory,
    title: title,
    initialSelection: initialSelection,
    current: createCurrent,
  );

  /// Renames the row. The effect is observed by the authoritative re-read.
  Future<SessionActionOutcome> rename(SessionSummary row, String title) =>
      run(row, (source) => source.rename(row, title));

  /// Deletes the row and its children.
  Future<SessionActionOutcome> delete(SessionSummary row) =>
      run(row, (source) => source.delete(row));

  /// Copies the row's history into a new root session.
  Future<SessionActionOutcome> fork(SessionSummary row) async =>
      (await forkFrom(row)).outcome;

  /// Copies the row's history before [before], or all of it, into a new
  /// root session (#539); the result names it when the endpoint did.
  Future<SessionCreateResult> forkFrom(
    SessionSummary row, {
    ItemId? before,
  }) async {
    SessionRef? created;
    final outcome = await run(row, (source) async {
      final result = await source.fork(row, before: before);
      created = result.session;
      return result.outcome;
    });
    return SessionCreateResult(
      outcome,
      outcome == SessionActionOutcome.accepted ? created : null,
    );
  }

  /// Marks the row's idle transition as viewed.
  Future<SessionActionOutcome> markViewed(SessionSummary row) =>
      run(row, (source) => source.markViewed(row));

  /// The direct children of the row, for the cascade warning. Null when the
  /// count could not be read.
  Future<int?> childCount(SessionSummary row) async =>
      commands.source?.childCount(row);

  /// Runs one command on [row] while the profile, the credential and the
  /// rows are current and still list it; see [SessionCommands.run].
  Future<SessionActionOutcome> run(
    SessionSummary row,
    Future<SessionActionOutcome> Function(SessionActionSource source) command, {
    bool quiet = false,
  }) => commands.run(
    row,
    command,
    quiet: quiet,
    current: () => runCurrent(row.info.ref),
  );
}
