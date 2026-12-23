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

  /// The sessions renamed here whose mark could not be written: it still says
  /// that the title is nobody's.
  final _unmarked = <SessionRef>{};

  /// Gives the session [title] and ends its automatic renewals in the same
  /// request, so no read finds one without the other. The title it already has
  /// is only marked as chosen. Null without a client.
  Future<CommandReceipt?> rename(SessionRef session, String title) async {
    final client = _client();
    if (client == null) return null;
    _renewing[session]?.cancel();
    return _alone(session, () async {
      final record = await _reader.read(session);
      final old = record == null ? '' : openCodeTitle(record.title);
      final metadata = record?.merge(
        (record.mark ?? const SessionTitleMark()).closed(
          previous: old.isEmpty || old == title ? null : old,
        ),
      );
      final attempt = metadata != null && old == title
          ? await client.replaceMetadata(
              session: session,
              id: mintCommandId(),
              metadata: metadata,
            )
          : await client.rename(
              session: session,
              id: mintCommandId(),
              title: title,
              metadata: metadata,
            );
      final receipt = attempt.receipt;
      switch (receipt.state.known) {
        case ReceiptState.accepted when metadata != null:
          _unmarked.remove(session);
        case ReceiptState.accepted when metadata == null:
        case ReceiptState.uncertain when metadata == null || old == title:
          _unmarked.add(session);
        default:
          break;
      }
      return receipt;
    });
  }

  /// Ends the renewals [record] still allows, when it is of a session renamed
  /// here without its mark. Whether it was one.
  Future<bool> _markRenamed(
    OpenCodeSessionLifecycleClient client,
    SessionRef session,
    OpenCodeTitleRecord? record,
    RequestCancellation stop,
  ) async {
    if (!_unmarked.contains(session)) return false;
    if (record != null) {
      final mark = record.mark;
      if (mark == null ||
          !mark.renews ||
          await _write(client, record, mark.closed(), stop) ==
              SessionTitleOutcome.changed) {
        _unmarked.remove(session);
      }
    }
    return true;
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
      final written = await _write(client, record, mark.closed());
      if (written == SessionTitleOutcome.changed) _unmarked.remove(session);
      return switch (written) {
        SessionTitleOutcome.changed || SessionTitleOutcome.closed => null,
        // Nothing was asked, so the title cannot have changed.
        SessionTitleOutcome.uncertain => SessionTitleOutcome.unavailable,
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
      if (await _markRenamed(client, session, record, stop)) {
        return SessionTitleOutcome.closed;
      }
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
      late final SessionTitleMark spent;
      final settled = await _alone(session, () async {
        final record = await _reader.read(session, cancellation: stop);
        if (await _markRenamed(client, session, record, stop)) {
          return SessionTitleOutcome.closed;
        }
        if (record == null) return SessionTitleOutcome.unavailable;
        final mark = record.mark;
        if (mark == null || !mark.open || !record.root || record.archived) {
          return SessionTitleOutcome.closed;
        }
        // Only the harness's own title is renewed, or none yet.
        final own = mark.automatic == null
            ? record.untitled
            : mark.automatic == record.title;
        if (!own) {
          await _write(
            client,
            record,
            mark.closed(previous: _shown(mark.automatic)),
            stop,
          );
          return SessionTitleOutcome.closed;
        }
        final replies = repliesSince(mark.lastTurn);
        if (replies <= 0) return SessionTitleOutcome.unchanged;
        final next = mark.copyWith(turns: mark.turns + replies, lastTurn: turn);
        if (!next.open) {
          // Later replies then find nothing to read the session for.
          await _write(client, record, next.closed(), stop);
          return SessionTitleOutcome.closed;
        }
        // Written before asking: whatever interrupts the request, no other is
        // paid for this reply or this milestone.
        final due = next.due;
        final asking = due == null ? next : next.copyWith(renewedAt: due);
        final written = await _write(client, record, asking, stop);
        final accepted = written == SessionTitleOutcome.changed;
        if (due == null) {
          return accepted ? SessionTitleOutcome.unchanged : written;
        }
        if (!accepted && written != SessionTitleOutcome.uncertain) {
          return written;
        }
        // That write can take as long as a bad network does, and a title typed
        // elsewhere meanwhile would be replaced.
        final again = await _reader.read(session, cancellation: stop);
        final left = again?.mark;
        if (again == null || left == null) {
          return SessionTitleOutcome.unavailable;
        }
        if (again.title == record.title && _same(left, asking)) {
          before = record;
          spent = left;
          return null;
        }
        if (!left.renews) return SessionTitleOutcome.closed;
        if (!accepted || again.title == record.title) {
          return SessionTitleOutcome.unavailable;
        }
        await _write(
          client,
          again,
          left.closed(previous: _shown(record.title)),
          stop,
        );
        return SessionTitleOutcome.closed;
      });
      if (settled != null) return settled;
      final asked = await _generate(generator, session, stop);
      final answeredAt = _now();
      if (stop.isCancelled) return SessionTitleOutcome.closed;
      final sent =
          asked == SessionTitleOutcome.changed ||
          asked == SessionTitleOutcome.uncertain;
      final after = await _alone(session, () async {
        final record = await _reader.read(session, cancellation: stop);
        final mark = record?.mark;
        if (!sent &&
            record != null &&
            record.title == before.title &&
            mark != null &&
            _same(mark, spent)) {
          // Nothing was asked: the milestone is due after the next reply.
          await _write(
            client,
            record,
            mark.copyWith(renewedAt: before.mark!.renewedAt),
            stop,
          );
        }
        return record;
      });
      if (after == null) return SessionTitleOutcome.uncertain;
      if (after.title == before.title) {
        return sent ? SessionTitleOutcome.unchanged : asked;
      }
      final proven =
          asked == SessionTitleOutcome.changed &&
          await proof(openCodeTitle(after.title), answeredAt);
      if (stop.isCancelled) return SessionTitleOutcome.closed;
      return await _alone(session, () async {
        final record = await _reader.read(session, cancellation: stop);
        if (record == null) return SessionTitleOutcome.uncertain;
        final mark = record.mark;
        if (mark == null || !_same(mark, spent)) {
          return SessionTitleOutcome.closed;
        }
        final previous = _shown(before.title);
        if (!proven || record.title != after.title) {
          // The title may be a person's: from now on it is.
          await _write(client, record, mark.closed(previous: previous), stop);
          return SessionTitleOutcome.closed;
        }
        return _write(
          client,
          record,
          mark.copyWith(automatic: record.title, previous: previous),
          stop,
        );
      });
    } finally {
      if (identical(_renewing[session], stop)) _renewing.remove(session);
    }
  }

  void close() => _reader.dispose();

  /// Whether [mark] is still the one of the renewal that wrote [spent]:
  /// another device may have counted a reply of its own on it meanwhile.
  static bool _same(SessionTitleMark mark, SessionTitleMark spent) =>
      mark.renews &&
      mark.automatic == spent.automatic &&
      mark.renewedAt == spent.renewedAt;

  /// The stored [title] as it is shown, null when there is none.
  static String? _shown(String? title) {
    final shown = openCodeTitle(title ?? '');
    return shown.isEmpty ? null : shown;
  }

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
