import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/sessions/command_ids.dart';
import '../../shared/sessions/session_title.dart';

/// The titles of one OpenCode server (#670): renames, titles the server writes
/// again, and the mark in the session's metadata that tells them apart.
///
/// The server replaces the whole metadata map and has no compare-and-set, so
/// each write follows its own read, and those pairs run one at a time for each
/// session. The seconds the model takes are outside them: a rename never waits
/// for a renewal, it cancels it.
final class OpenCodeSessionTitles implements SessionTitleRenewalSource {
  OpenCodeSessionTitles({
    required OpenCodeSessionTitleClient reader,
    required OpenCodeSessionLifecycleClient? Function() client,
    required OpenCodeSessionLifecycleClient? Function() generator,
    DateTime Function()? now,
  }) : _reader = reader,
       _client = client,
       _generator = generator,
       _now = now ?? DateTime.now;

  final OpenCodeSessionTitleClient _reader;

  /// Null until the server's version was verified.
  final OpenCodeSessionLifecycleClient? Function() _client;

  /// The same over a transport that waits as long as the model may take.
  final OpenCodeSessionLifecycleClient? Function() _generator;
  final DateTime Function() _now;

  final _turns = <SessionRef, Future<void>>{};
  final _renewing = <SessionRef, RequestCancellation>{};

  /// Gives the session [title] and ends its automatic renewals in the same
  /// request, so no read finds one without the other. Null without a client.
  Future<CommandReceipt?> rename(SessionRef session, String title) async {
    final client = _client();
    if (client == null) return null;
    _renewing[session]?.cancel();
    return _alone(session, () async {
      // Without the metadata the title goes alone: it differs from the last
      // automatic one, which ends the renewals too.
      final record = await _reader.read(session);
      final old = record == null ? '' : openCodeTitle(record.title);
      final mark = record?.mark ?? const SessionTitleMark();
      final attempt = await client.rename(
        session: session,
        id: mintCommandId(),
        title: title,
        metadata: record?.merge(
          mark.closed(previous: old.isEmpty || old == title ? null : old),
        ),
      );
      return attempt.receipt;
    });
  }

  @override
  Future<SessionTitleOutcome> suggest(SessionSummary row) async {
    final session = row.info.ref;
    final client = _client();
    final generator = _generator();
    if (client == null || generator == null) {
      return SessionTitleOutcome.unavailable;
    }
    _renewing[session]?.cancel();
    var old = '';
    final refused = await _alone(session, () async {
      final record = await _reader.read(session);
      if (record == null) return SessionTitleOutcome.unavailable;
      old = record.title;
      final mark = record.mark;
      if (mark == null || !mark.renews) return null;
      // Before asking, so a lost answer cannot leave the renewals on.
      return switch (await _write(client, record, mark.closed())) {
        SessionTitleOutcome.changed || SessionTitleOutcome.closed => null,
        final failed => failed,
      };
    });
    if (refused != null) return refused;
    final asked = await _generate(generator, session);
    if (asked != SessionTitleOutcome.changed &&
        asked != SessionTitleOutcome.uncertain) {
      return asked;
    }
    return _alone(session, () async {
      final record = await _reader.read(session);
      if (record == null) return SessionTitleOutcome.uncertain;
      if (record.title == old) {
        return asked == SessionTitleOutcome.changed
            ? SessionTitleOutcome.unchanged
            : asked;
      }
      final previous = openCodeTitle(old);
      if (previous.isNotEmpty) {
        await _write(
          client,
          record,
          (record.mark ?? const SessionTitleMark()).closed(previous: previous),
        );
      }
      return SessionTitleOutcome.changed;
    });
  }

  @override
  Future<SessionTitleOutcome> adopt(
    SessionRef session,
    String title, {
    required Future<void> cancelled,
  }) async {
    final client = _client();
    if (client == null) return SessionTitleOutcome.unavailable;
    final stop = _stopOn(cancelled);
    return _alone(session, () async {
      final record = await _reader.read(session, cancellation: stop);
      if (record == null) return SessionTitleOutcome.unavailable;
      final mark = record.mark;
      if (mark == null ||
          !mark.open ||
          !record.root ||
          record.archived ||
          record.untitled ||
          openCodeTitle(record.title) != title) {
        return SessionTitleOutcome.closed;
      }
      if (mark.automatic case final known?) {
        return known == record.title
            ? SessionTitleOutcome.changed
            : SessionTitleOutcome.closed;
      }
      return _write(
        client,
        record,
        mark.copyWith(automatic: record.title),
        stop,
      );
    });
  }

  @override
  Future<SessionTitleOutcome> renew(
    SessionRef session, {
    required String turn,
    required int Function(String? counted) repliesSince,
    required SessionTitleProof proof,
    required Future<void> cancelled,
  }) async {
    final client = _client();
    final generator = _generator();
    if (client == null || generator == null) {
      return SessionTitleOutcome.unavailable;
    }
    final stop = _renewing[session] = _stopOn(cancelled);
    try {
      late final OpenCodeTitleRecord before;
      late final SessionTitleMark counted;
      final settled = await _alone(session, () async {
        final record = await _reader.read(session, cancellation: stop);
        if (record == null) return SessionTitleOutcome.unavailable;
        final mark = record.mark;
        if (mark == null ||
            !mark.open ||
            !record.root ||
            record.archived ||
            // The harness's own title, or none yet.
            !(mark.automatic == null
                ? record.untitled
                : mark.automatic == record.title)) {
          return SessionTitleOutcome.closed;
        }
        final replies = repliesSince(mark.lastTurn);
        if (replies <= 0) return SessionTitleOutcome.unchanged;
        final next = mark.copyWith(turns: mark.turns + replies, lastTurn: turn);
        if (!next.open) return SessionTitleOutcome.closed;
        if (next.due == null) {
          final written = await _write(client, record, next, stop);
          return written == SessionTitleOutcome.changed
              ? SessionTitleOutcome.unchanged
              : written;
        }
        before = record;
        counted = next;
        return null;
      });
      if (settled != null) return settled;
      final due = counted.due!;
      final asked = await _generate(generator, session, stop);
      final answeredAt = _now();
      if (stop.isCancelled) return SessionTitleOutcome.closed;
      final sent =
          asked == SessionTitleOutcome.changed ||
          asked == SessionTitleOutcome.uncertain;
      final after = await _alone(session, () async {
        final record = await _reader.read(session, cancellation: stop);
        if (record != null &&
            record.title == before.title &&
            record.mark == before.mark) {
          // A milestone passed without a new title is tried once more after
          // the next reply; a refusal keeps it due.
          await _write(
            client,
            record,
            sent && counted.turns > due
                ? counted.copyWith(renewedAt: due)
                : counted,
            stop,
          );
        }
        return record;
      });
      if (after == null) return SessionTitleOutcome.uncertain;
      if (after.title == before.title) {
        return sent ? SessionTitleOutcome.unchanged : asked;
      }
      // Without the proof the title may be a person's: it stays unmarked,
      // which ends the renewals.
      if (asked != SessionTitleOutcome.changed ||
          !await proof(openCodeTitle(after.title), answeredAt)) {
        return SessionTitleOutcome.closed;
      }
      return await _alone(session, () async {
        final record = await _reader.read(session, cancellation: stop);
        if (record == null) return SessionTitleOutcome.uncertain;
        if (record.title != after.title || record.mark != before.mark) {
          return SessionTitleOutcome.closed;
        }
        final previous = openCodeTitle(before.title);
        return _write(
          client,
          record,
          counted.copyWith(
            automatic: record.title,
            previous: previous.isEmpty ? null : previous,
            renewedAt: due,
          ),
          stop,
        );
      });
    } finally {
      if (identical(_renewing[session], stop)) _renewing.remove(session);
    }
  }

  void close() => _reader.dispose();

  Future<SessionTitleOutcome> _generate(
    OpenCodeSessionLifecycleClient generator,
    SessionRef session, [
    RequestCancellation? stop,
  ]) async => _outcome(
    (await generator.regenerateTitle(
      session: session,
      id: mintCommandId(),
      cancellation: stop,
    )).receipt,
  );

  /// Writes [mark] over the metadata [record] was read with; closed when that
  /// map cannot be written back whole.
  Future<SessionTitleOutcome> _write(
    OpenCodeSessionLifecycleClient client,
    OpenCodeTitleRecord record,
    SessionTitleMark mark, [
    RequestCancellation? stop,
  ]) async {
    final metadata = record.merge(mark);
    if (metadata == null) return SessionTitleOutcome.closed;
    final attempt = await client.replaceMetadata(
      session: record.info.ref,
      id: mintCommandId(),
      metadata: metadata,
      cancellation: stop,
    );
    return _outcome(attempt.receipt);
  }

  static SessionTitleOutcome _outcome(CommandReceipt receipt) =>
      switch (receipt.state.known) {
        ReceiptState.accepted => SessionTitleOutcome.changed,
        ReceiptState.rejected => SessionTitleOutcome.rejected,
        ReceiptState.uncertain => SessionTitleOutcome.uncertain,
        _ => SessionTitleOutcome.unavailable,
      };

  static RequestCancellation _stopOn(Future<void> cancelled) {
    final stop = RequestCancellation();
    unawaited(cancelled.then((_) => stop.cancel()));
    return stop;
  }

  /// Runs [step] after the ones [session] already waits for.
  Future<T> _alone<T>(SessionRef session, Future<T> Function() step) async {
    final before = _turns[session];
    final done = Completer<void>();
    final mine = _turns[session] = done.future;
    try {
      await before;
      return await step();
    } finally {
      if (identical(_turns[session], mine)) unawaited(_turns.remove(session));
      done.complete();
    }
  }
}
