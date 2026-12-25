import 'dart:async';

import 'package:codewalk/features/sessions/session_catalog_actions.dart';
import 'package:codewalk/features/sessions/session_commands.dart';
import 'package:codewalk/features/sessions/session_move_actions.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

final class _Mover implements SessionMoveSource {
  final states = <SessionMoveReadiness>[];
  void Function()? onCheck;
  final sent = <String>[];
  SessionActionOutcome answer = SessionActionOutcome.accepted;
  Completer<void>? gate;

  @override
  Future<SessionMoveReadiness> readiness(SessionSummary row) async {
    onCheck?.call();
    return states.isEmpty ? SessionMoveReadiness.ready : states.removeAt(0);
  }

  @override
  Future<SessionActionOutcome> move(SessionSummary row, String to) async {
    sent.add(to);
    await gate?.future;
    return answer;
  }
}

void main() {
  final rows = CatalogSource(profile('a'));
  final old = rows.row('one', directory: '/old');
  final renewed = rows.row('one', directory: '/new');
  final ref = old.info.ref;

  late _Mover mover;
  late SessionCommands commands;
  late SessionMoveActions moves;
  late List<Object> records;
  late List<int> waits;
  late bool ready;

  setUp(() {
    mover = _Mover();
    // What each read of the record answers; the last one repeats.
    records = [old, renewed];
    waits = [];
    ready = true;
    commands = SessionCommands(notify: () {}, changed: () {})
      ..source = (FakeActionSource(harness: rows.harness)..moveSource = mover)
      ..support = const SessionActionSupport(SessionActionReason.none);
    moves = SessionMoveActions(
      actions: SessionCatalogActions(
        commands: commands,
        alive: () => true,
        listCurrent: () => true,
        createCurrent: () => true,
        runCurrent: (_) => true,
        outside: (_) => false,
        answered: (_, {required wasOutside}) {},
        notify: () {},
        supportChanged: () {},
      ),
      read: (_) {
        final answer = records.length > 1 ? records.removeAt(0) : records.first;
        final task = ReadTask();
        if (answer is SessionSummary) {
          task.completion.complete(answer);
        } else {
          task.completion.completeError(answer);
        }
        return task;
      },
      ready: () => ready,
      notify: () {},
      wait: (delay) async => waits.add(delay.inSeconds),
    );
  });

  test('the record, not the answer, says that it moved', () async {
    records = [old, old, old, renewed];
    final folders = <String?>[];
    expect(
      await moves.move(
        ref,
        '/new',
        moved: (before, after) => folders.addAll([
          before.info.project?.canonicalDirectory,
          after.info.project?.canonicalDirectory,
        ]),
      ),
      SessionMoveResult.moved,
    );
    expect(folders, ['/old', '/new']);
    expect(waits, [0, 1, 2]);
    expect(mover.sent, ['/new']);
  });

  test('every block says its reason and sends nothing', () async {
    for (final (state, result) in [
      (SessionMoveReadiness.busy, SessionMoveResult.busy),
      (SessionMoveReadiness.queued, SessionMoveResult.queued),
      (SessionMoveReadiness.moving, SessionMoveResult.moving),
      (SessionMoveReadiness.unknown, SessionMoveResult.unchecked),
    ]) {
      records = [old];
      mover.states.add(state);
      expect(await moves.move(ref, '/new'), result);
    }
    expect(
      await moves.move(ref, '/new', blocked: () => SessionMoveResult.unsent),
      SessionMoveResult.unsent,
    );
    ready = false;
    expect(await moves.move(ref, '/new'), SessionMoveResult.unavailable);
    expect(mover.sent, isEmpty);
  });

  test('an unread record is no proof that it is gone', () async {
    records = [const SessionCatalogException(SessionCatalogFailure.notFound)];
    expect(await moves.move(ref, '/new'), SessionMoveResult.gone);
    records = [
      const SessionCatalogException(SessionCatalogFailure.unavailable),
    ];
    expect(await moves.move(ref, '/new'), SessionMoveResult.unchecked);
    expect(mover.sent, isEmpty);
  });

  test('a refusal is of the folder, unless it is gone', () async {
    mover.answer = SessionActionOutcome.rejected;
    records = [old];
    expect(await moves.move(ref, '/new'), SessionMoveResult.refused);
    records = [
      old,
      const SessionCatalogException(SessionCatalogFailure.notFound),
    ];
    expect(await moves.move(ref, '/new'), SessionMoveResult.gone);
  });

  test('a lost answer is settled by reading, never sent again', () async {
    mover.answer = SessionActionOutcome.uncertain;
    expect(await moves.move(ref, '/new'), SessionMoveResult.moved);
    records = [old];
    waits.clear();
    expect(await moves.move(ref, '/new'), SessionMoveResult.unconfirmed);
    expect(waits.fold<int>(0, (a, b) => a + b), 15);
    expect(mover.sent, hasLength(2));
  });

  test('a move that still waits on the server gets a minute', () async {
    records = [old];
    mover.states.addAll([
      SessionMoveReadiness.ready,
      SessionMoveReadiness.moving,
    ]);
    expect(await moves.move(ref, '/new'), SessionMoveResult.notYet);
    expect(waits.fold<int>(0, (a, b) => a + b), 60);
    expect(mover.sent, hasLength(1));
  });

  test('one move at a time for a conversation', () async {
    mover.gate = Completer<void>();
    final first = moves.move(ref, '/new');
    expect(moves.moving(ref), isTrue);
    expect(await moves.move(ref, '/other'), SessionMoveResult.moving);
    mover.gate!.complete();
    expect(await first, SessionMoveResult.moved);
    expect(moves.moving(ref), isFalse);
    expect(mover.sent, ['/new']);
  });

  test('a message sent during the checks holds the move', () async {
    var sending = false;
    mover.onCheck = () => sending = true;
    expect(
      await moves.move(
        ref,
        '/new',
        blocked: () => sending ? SessionMoveResult.unsent : null,
      ),
      SessionMoveResult.unsent,
    );
    expect(mover.sent, isEmpty);
  });

  test('another server chosen meanwhile claims nothing', () async {
    records = [old];
    mover.gate = Completer<void>();
    var told = false;
    final move = moves.move(ref, '/new', moved: (_, _) => told = true);
    await pumpEventQueue();
    commands.source = FakeActionSource(harness: rows.harness);
    mover.gate!.complete();
    expect(await move, SessionMoveResult.left);
    expect(told, isFalse);
  });

  test('a server left before the request says nothing', () async {
    records = [old];
    mover.onCheck = () =>
        commands.source = FakeActionSource(harness: rows.harness);
    expect(await moves.move(ref, '/new'), SessionMoveResult.left);
    expect(mover.sent, isEmpty);
  });

  test('a move applied late is followed from its first folder', () async {
    records = [old];
    expect(await moves.move(ref, '/new'), SessionMoveResult.notYet);
    records = [renewed];
    final folders = <String?>[];
    expect(
      await moves.move(
        ref,
        '/new',
        moved: (before, after) => folders.addAll([
          before.info.project?.canonicalDirectory,
          after.info.project?.canonicalDirectory,
        ]),
      ),
      SessionMoveResult.moved,
    );
    expect(folders, ['/old', '/new']);
    expect(mover.sent, hasLength(1));
  });

  test('rows of any folder left are outdated until a newer one', () async {
    await moves.move(ref, '/new');
    final third = rows.row('one', directory: '/third');
    records = [renewed, third];
    expect(await moves.move(ref, '/third'), SessionMoveResult.moved);
    expect(moves.outdated(old), isTrue);
    expect(moves.outdated(renewed), isTrue);
    expect(moves.outdated(third), isFalse);
    // Moved back elsewhere: the server renewed its time.
    final back = SessionSummary(
      info: old.info,
      updatedAt: old.updatedAt!.add(const Duration(seconds: 1)),
    );
    expect(moves.outdated(back), isFalse);
  });

  test('a harness without moves is asked nothing', () async {
    commands.source = FakeActionSource(harness: rows.harness);
    expect(await moves.move(ref, '/new'), SessionMoveResult.unavailable);
  });
}
