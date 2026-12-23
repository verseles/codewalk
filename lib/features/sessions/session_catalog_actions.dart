import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/sessions/session_actions.dart';
import 'session_commands.dart';

/// The list's session actions: the endpoint's support and the commands that
/// create and mutate sessions. The list supplies the currency checks and
/// receives the support probes' notifications.
final class SessionCatalogActions {
  SessionCatalogActions({
    required this.commands,
    required this.alive,
    required this.listCurrent,
    required this.createCurrent,
    required this.runCurrent,
    required this.outside,
    required this.answered,
    required this.notify,
    required this.supportChanged,
  });

  final SessionCommands commands;
  final bool Function() alive;
  final bool Function() listCurrent;
  final bool Function() createCurrent;
  final bool Function(SessionRef ref) runCurrent;

  /// Whether a row belongs to an open project the list does not show.
  final bool Function(SessionRef ref) outside;

  /// Told once a sent command is answered, whatever the answer, with whether
  /// its row was [outside] when it was sent.
  final void Function(SessionRef ref, {required bool wasOutside}) answered;
  final void Function() notify;
  final void Function() supportChanged;

  /// The endpoint's support for the session actions.
  SessionActionSupport get actionSupport => commands.support;

  /// Whether the harness has the action [capability] names at all, whether or
  /// not it can run now.
  bool offers(String capability) =>
      commands.source?.actionCapabilities[capability]?.isAvailable == true;

  /// The outcome of the last command that did not go through.
  SessionActionOutcome? get actionFailure => commands.failure;

  /// A command whose answer was lost is waiting for the re-read that
  /// reconciles it.
  bool get actionUncertain =>
      commands.uncertain || !commands.unresolved.isEmpty;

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
  /// read failed.
  Future<int?> childCount(SessionSummary row) async =>
      commands.source?.childCount(row);

  /// Runs one command on [row] while the profile and the credential are
  /// current and [runCurrent] confirms the row; see [SessionCommands.run].
  Future<SessionActionOutcome> run(
    SessionSummary row,
    Future<SessionActionOutcome> Function(SessionActionSource source) command, {
    bool quiet = false,
    bool holds = true,
  }) async {
    final ref = row.info.ref;
    final source = commands.source;
    final wasOutside = outside(ref);
    var sent = false;
    final outcome = await commands.run(
      row,
      (source) {
        sent = true;
        return command(source);
      },
      quiet: quiet,
      holds: holds,
      current: () => runCurrent(ref),
    );
    // Another server's answer says nothing about this one's rows.
    if (sent && alive() && identical(source, commands.source)) {
      answered(ref, wasOutside: wasOutside);
    }
    return outcome;
  }
}
