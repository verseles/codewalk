import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:harness_opencode/src/stream_owner_watch.dart';
import 'package:test/test.dart';

import 'execution_replay_test.dart' show refOf;
import 'history_test_data.dart';
import 'session_reader_test.dart' show TestTransport, response;
import 'support/stream_owner_harness.dart' show ScriptedConnection;

/// A session of [total] user messages, one item each, served newest first in
/// pages that continue through an opaque native cursor (the row offset).
final class PagedServer {
  PagedServer(this.session, this.total);
  final String session;
  int total;
  final messageQueries = <Map<String, String>>[];
  Completer<void>? gate;
  int? failStatus;

  String id(int index) => 'msg_m$index';

  late final transport = TestTransport((request, _) async {
    final uri = Uri.parse(request.path);
    final tail = uri.pathSegments.last;
    if (tail == 'message') {
      messageQueries.add(uri.queryParameters);
      if (gate != null) await gate!.future;
      if (failStatus != null) {
        return response({'error': 'x'}, status: failStatus!);
      }
      final limit = int.parse(uri.queryParameters['limit']!);
      final offset = int.parse(uri.queryParameters['cursor'] ?? '0');
      final end = (offset + limit).clamp(0, total);
      return response({
        'data': [
          for (var i = offset; i < end; i++)
            message('m${total - 1 - i}', 'user', {'text': 'row'}),
        ],
        'cursor': {'previous': null, 'next': end < total ? '$end' : null},
      });
    }
    return response(switch (tail) {
      'active' => const {'data': <String, Object?>{}},
      'inbox' || 'permission' || 'form' => const {'data': <Object?>[]},
      _ => {
        'data': {
          'id': session,
          'title': 'Session',
          'projectID': 'global',
          'time': {'created': 1, 'updated': 1},
        },
      },
    });
  });
}

final class Owner {
  Owner(String session, {int total = 2000})
    : ref = refOf(session),
      server = PagedServer(session, total) {
    owner = OpenCodeStreamOwner(
      connection: connection,
      reader: OpenCodeSessionReader(server.transport, harness: historyHarness),
      store: store,
      harness: historyHarness,
      sourceVersion: '2.0.22',
      now: () => DateTime.utc(2026, 10, 14),
      delay: (_) async {},
    )..start();
  }

  final SessionRef ref;
  final PagedServer server;
  final connection = ScriptedConnection();
  final store = SessionStore(maxSessions: 8);
  late final OpenCodeStreamOwner owner;

  SessionState get state => store.read(ref)!;
  List<String?> get messages => [
    for (final item in state.timeline) openCodeMessageIdOf(item.id, ref),
  ];

  Future<void> settle() async {
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> open() async {
    owner.watch(ref);
    connection.connect(1);
    await settle();
  }
}

void main() {
  test('pages older history at limit 20 and stops at 500 resident', () async {
    final o = Owner('ses_paged');
    await o.open();
    expect(o.state.timeline, hasLength(20));
    expect(o.messages.last, 'msg_m1999');
    expect(o.owner.canLoadOlderHistory(o.ref), isTrue);

    expect(await o.owner.loadOlderHistory(o.ref), isTrue);
    expect(o.state.timeline, hasLength(40));
    expect(o.messages.first, 'msg_m1960');

    for (var i = 0; i < 23; i++) {
      expect(await o.owner.loadOlderHistory(o.ref), isTrue);
    }
    // The newest are never evicted: the window keeps m1500..m1999.
    expect(o.messages, [for (var i = 1500; i < 2000; i++) 'msg_m$i']);
    expect(o.state.hasMoreHistory, isTrue);

    // At the cap nothing more is read.
    expect(o.owner.canLoadOlderHistory(o.ref), isFalse);
    expect(await o.owner.loadOlderHistory(o.ref), isFalse);
    expect(o.server.messageQueries, hasLength(25));
    expect(o.server.messageQueries.first, {'limit': '20', 'order': 'desc'});
    expect(o.server.messageQueries[1], {'limit': '20', 'cursor': '20'});
    expect(o.server.messageQueries.last, {'limit': '20', 'cursor': '480'});
  });

  test('concurrent loads share one read', () async {
    final o = Owner('ses_flight');
    await o.open();
    o.server.gate = Completer<void>();
    final first = o.owner.loadOlderHistory(o.ref);
    final second = o.owner.loadOlderHistory(o.ref);
    expect(o.owner.canLoadOlderHistory(o.ref), isFalse);
    o.server.gate!.complete();
    expect(await first, isTrue);
    expect(await second, isFalse);
    expect(o.server.messageQueries, hasLength(2));
  });

  test('a page read before a reconnect is dropped', () async {
    final o = Owner('ses_stale');
    await o.open();
    o.server.gate = Completer<void>();
    final load = o.owner.loadOlderHistory(o.ref);
    await o.settle();
    o.connection.connect(2);
    o.server.gate!.complete();
    expect(await load, isFalse);
    await o.settle();
    // The new generation hydrated the newest 20; the old page never landed.
    expect(o.state.timeline, hasLength(20));
    expect(o.messages.first, 'msg_m1980');
  });

  test('a failed read keeps the window and the cursor', () async {
    final o = Owner('ses_fail');
    await o.open();
    final cursor = o.state.nextHistoryCursor;
    o.server.failStatus = 503;
    await expectLater(
      o.owner.loadOlderHistory(o.ref),
      throwsA(isA<OpenCodeSessionReadException>()),
    );
    expect(o.state.timeline, hasLength(20));
    expect(o.state.nextHistoryCursor, cursor);
    expect(o.owner.canLoadOlderHistory(o.ref), isTrue);
  });

  test('the end of history clears the cursor', () async {
    final o = Owner('ses_short', total: 35);
    await o.open();
    expect(await o.owner.loadOlderHistory(o.ref), isTrue);
    expect(o.state.timeline, hasLength(35));
    expect(o.state.nextHistoryCursor, isNull);
    expect(o.owner.canLoadOlderHistory(o.ref), isFalse);
  });

  test('a window trimmed in front stops paging', () async {
    final o = Owner('ses_trim');
    await o.open();
    // Append one live item so 24 older pages (480 + 20 + 1 = 501) trim 1 row
    // off the front of the 500-item window.
    o.store.apply(
      o.ref,
      ItemUpserted(
        meta: EventMeta(
          owner: SessionOwner(o.ref),
          position: StreamPosition(
            id: o.owner.streamId,
            epoch: '1',
            seq: BigInt.from(1),
          ),
          receivedAt: DateTime.utc(2026, 10, 14),
          source: SourceProvenance(
            harness: historyHarness,
            version: '2.0.22',
            nativeType: 'test.live',
          ),
        ),
        item: UserInput(
          meta: ItemMeta(
            id: const ItemId('live-tail'),
            generation: '1',
            status: const OpenValue.known(ItemStatus.completed),
            source: SourceProvenance(
              harness: historyHarness,
              version: '2.0.22',
              nativeType: 'test.live',
            ),
          ),
          text: 'live',
          delivery: OpenValue.unknown('test'),
          confirmed: true,
        ),
      ),
    );
    for (var i = 0; i < 24; i++) {
      expect(await o.owner.loadOlderHistory(o.ref), isTrue);
    }
    expect(o.state.timeline, hasLength(500));
    // A live removal at the tail makes room, but the window lost its oldest
    // row in front: the cursor would skip it, so paging stays stopped.
    o.store.apply(
      o.ref,
      ItemsRemoved(
        meta: EventMeta(
          owner: SessionOwner(o.ref),
          position: StreamPosition(
            id: o.owner.streamId,
            epoch: '1',
            seq: BigInt.from(99),
          ),
          receivedAt: DateTime.utc(2026, 10, 14),
          source: SourceProvenance(
            harness: historyHarness,
            version: '2.0.22',
            nativeType: 'test.removed',
          ),
        ),
        fromItemId: o.state.timeline.last.id,
      ),
    );
    expect(o.state.timeline, hasLength(499));
    expect(o.state.nextHistoryCursor, isNotNull);
    expect(o.owner.canLoadOlderHistory(o.ref), isFalse);
    expect(o.owner.olderHistoryTrimmed(o.ref), isTrue);
  });

  test('a window trimmed by the last page stays known as trimmed', () async {
    final o = Owner('ses_exhausted', total: 500);
    await o.open();
    expect(o.owner.olderHistoryTrimmed(o.ref), isFalse);
    // One live item makes 501 total rows, so the final page loses m0 to the cap.
    o.store.apply(
      o.ref,
      ItemUpserted(
        meta: EventMeta(
          owner: SessionOwner(o.ref),
          position: StreamPosition(
            id: o.owner.streamId,
            epoch: '1',
            seq: BigInt.from(1),
          ),
          receivedAt: DateTime.utc(2026, 10, 14),
          source: SourceProvenance(
            harness: historyHarness,
            version: '2.0.22',
            nativeType: 'test.live',
          ),
        ),
        item: UserInput(
          meta: ItemMeta(
            id: const ItemId('live-tail'),
            generation: '1',
            status: const OpenValue.known(ItemStatus.completed),
            source: SourceProvenance(
              harness: historyHarness,
              version: '2.0.22',
              nativeType: 'test.live',
            ),
          ),
          text: 'live',
          delivery: OpenValue.unknown('test'),
          confirmed: true,
        ),
      ),
    );
    for (var i = 0; i < 24; i++) {
      expect(await o.owner.loadOlderHistory(o.ref), isTrue);
    }
    // The last page ends the cursor and lost its oldest row (m0) to the cap.
    expect(o.state.nextHistoryCursor, isNull);
    expect(o.messages.first, 'msg_m1');
    expect(o.owner.olderHistoryTrimmed(o.ref), isTrue);
    // A removal that empties the window does not make the trim unknown.
    o.store.apply(
      o.ref,
      ItemsRemoved(
        meta: EventMeta(
          owner: SessionOwner(o.ref),
          position: StreamPosition(
            id: o.owner.streamId,
            epoch: '1',
            seq: BigInt.from(99),
          ),
          receivedAt: DateTime.utc(2026, 10, 14),
          source: SourceProvenance(
            harness: historyHarness,
            version: '2.0.22',
            nativeType: 'test.removed',
          ),
        ),
        fromItemId: o.state.timeline.first.id,
      ),
    );
    expect(o.state.timeline, isEmpty);
    expect(o.owner.olderHistoryTrimmed(o.ref), isTrue);
  });

  test(
    're-hydration after loading older pages preserves older prefix, cursor, and untrimmed state',
    () async {
      final o = Owner('ses_refresh_prefix', total: 100);
      await o.open();
      expect(o.messages.first, 'msg_m80');
      expect(await o.owner.loadOlderHistory(o.ref), isTrue);
      expect(o.state.timeline, hasLength(40));
      expect(o.messages.first, 'msg_m60');
      final cursorBefore = o.state.nextHistoryCursor;

      // Routine refresh re-hydrates the newest 20 rows (m80..m99), which
      // overlap m60..m99: older rows, cursor, and untrimmed state stay intact.
      o.owner.refresh(o.ref);
      await o.settle();
      expect(o.state.timeline, hasLength(40));
      expect(o.messages.first, 'msg_m60');
      expect(o.messages.last, 'msg_m99');
      expect(o.state.nextHistoryCursor, cursorBefore);
      expect(o.owner.olderHistoryTrimmed(o.ref), isFalse);
      expect(o.owner.canLoadOlderHistory(o.ref), isTrue);

      // Next older page continues seamlessly at m40..m59 without duplicating m60..m79.
      expect(await o.owner.loadOlderHistory(o.ref), isTrue);
      expect(o.state.timeline, hasLength(60));
      expect(o.messages.first, 'msg_m40');
      expect(o.messages.last, 'msg_m99');
    },
  );

  test(
    'disjoint re-hydration replaces stale rows in chronological order instead of appending them after the new tail',
    () async {
      final o = Owner('ses_disjoint', total: 50);
      await o.open();
      expect(o.messages.first, 'msg_m30');
      expect(o.messages.last, 'msg_m49');

      // Advance server history by 30 new messages (disjoint from m30..m49) and reconnect.
      o.server.total = 80;
      o.connection.drop();
      await o.settle();
      o.connection.connect(2);
      await o.settle();
      expect(o.state.timeline, hasLength(20));
      expect(o.messages.first, 'msg_m60');
      expect(o.messages.last, 'msg_m79');
      expect(o.owner.olderHistoryTrimmed(o.ref), isFalse);
      expect(o.owner.canLoadOlderHistory(o.ref), isTrue);
    },
  );

  test(
    'openCodeReconcileTailSnapshot ignores pending admission ids when computing tail overlap',
    () {
      final ref = refOf('ses_pending_overlap');
      final source = SourceProvenance(
        harness: historyHarness,
        version: '2.0.22',
        nativeType: 'test',
      );
      final t = DateTime.utc(2026, 10, 14);
      SnapshotBoundary boundary(String gen) => SnapshotBoundary(
        owner: SessionOwner(ref),
        hydrationGeneration: gen,
        readStart: StreamPosition(id: 'stream', epoch: gen, seq: BigInt.zero),
        readStartedAt: t,
        readCompletedAt: t,
        source: source,
      );
      UserInput item(String id) => UserInput(
        meta: ItemMeta(
          id: ItemId(id),
          status: OpenValue.known(ItemStatus.completed),
          generation: 'g1',
          source: source,
        ),
        text: id,
        delivery: OpenValue.unknown('test'),
        confirmed: true,
      );
      final pendingId = ItemId('msg_pending_steer');
      final pendingEntry = PendingInput(
        id: pendingId,
        delivery: OpenValue.known(Delivery.steer),
        text: 'steer',
      );
      final store = SessionStore(maxSessions: 4)..open(ref);
      store.applySnapshot(
        ref,
        SessionSnapshot(
          ref: ref,
          hydrationGeneration: 'h1',
          timeline: SnapshotCollection(
            values: [item('msg_old_1'), item('msg_pending_steer')],
            boundary: boundary('h1'),
            complete: false,
          ),
          pending: SnapshotCollection(
            values: [pendingEntry],
            boundary: boundary('h1'),
          ),
          nextHistoryCursor: HistoryCursor('cursor_old'),
          hasMoreHistory: true,
        ),
      );
      final prior = store.read(ref)!;
      final nextCursor = HistoryCursor('cursor_new');
      final incoming = SessionSnapshot(
        ref: ref,
        hydrationGeneration: 'h2',
        timeline: SnapshotCollection(
          values: [item('msg_new_50'), item('msg_pending_steer')],
          boundary: boundary('h2'),
          complete: false,
        ),
        pending: SnapshotCollection(
          values: [pendingEntry],
          boundary: boundary('h2'),
        ),
        nextHistoryCursor: nextCursor,
        hasMoreHistory: true,
      );
      final reconciled = openCodeReconcileTailSnapshot(prior, incoming);
      expect(reconciled.preservedPrefix, isFalse);
      expect(reconciled.snapshot.nextHistoryCursor, same(nextCursor));
    },
  );

  test('an overlapping tail that cannot place the plan keeps the resident one '
      '(#606)', () {
    final ref = refOf('ses_plan_overlap');
    final source = SourceProvenance(
      harness: historyHarness,
      version: '2.0.22',
      nativeType: 'test',
    );
    final t = DateTime.utc(2026, 12, 11);
    SnapshotBoundary boundary(String gen) => SnapshotBoundary(
      owner: SessionOwner(ref),
      hydrationGeneration: gen,
      readStart: StreamPosition(id: 'stream', epoch: gen, seq: BigInt.zero),
      readStartedAt: t,
      readCompletedAt: t,
      source: source,
    );
    UserInput item(String id) => UserInput(
      meta: ItemMeta(
        id: ItemId(id),
        status: OpenValue.known(ItemStatus.completed),
        generation: 'g1',
        source: source,
      ),
      text: id,
      delivery: OpenValue.unknown('test'),
      confirmed: true,
    );
    PlanSnapshot plan(List<PlanEntry> entries, {MessageAnchor? anchor}) =>
        PlanSnapshot(
          owner: SessionOwner(ref),
          entries: entries,
          source: source,
          anchor: anchor,
        );
    var prior = SessionState(ref);
    for (final (seq, id) in ['msg_0', 'msg_2'].indexed) {
      prior = reduce(
        prior,
        ItemUpserted(
          meta: EventMeta(
            owner: SessionOwner(ref),
            position: StreamPosition(
              id: 'stream',
              epoch: '1',
              seq: BigInt.from(seq + 1),
            ),
            receivedAt: t,
            source: source,
          ),
          item: item(id),
        ),
      ).state;
    }
    expect(prior.timeline, hasLength(2));
    SessionSnapshot tail(PlanSnapshot value) => SessionSnapshot(
      ref: ref,
      hydrationGeneration: 'h2',
      timeline: SnapshotCollection(
        values: [item('msg_2'), item('msg_3')],
        boundary: boundary('h2'),
        complete: false,
      ),
      plan: SnapshotValue(value: value, boundary: boundary('h2')),
      hasMoreHistory: true,
    );
    // The tail holds prompts and no list: its anchorless clear is dropped.
    final kept = openCodeReconcileTailSnapshot(prior, tail(plan(const [])));
    expect(kept.preservedPrefix, isTrue);
    expect(kept.snapshot.plan, isNull);
    // A plan the tail did place replaces the resident one as before.
    final placed = plan(
      const [],
      anchor: MessageAnchor(message: MessageRef('msg_3'), orderKey: 'msg_3'),
    );
    final replaced = openCodeReconcileTailSnapshot(prior, tail(placed));
    expect(replaced.preservedPrefix, isTrue);
    expect(replaced.snapshot.plan?.value, placed);
    // A tail that starts at the first resident row continues it as well.
    final whole = SessionSnapshot(
      ref: ref,
      hydrationGeneration: 'h3',
      timeline: SnapshotCollection(
        values: [item('msg_0'), item('msg_2'), item('msg_3')],
        boundary: boundary('h3'),
        complete: false,
      ),
      plan: SnapshotValue(value: plan(const []), boundary: boundary('h3')),
      hasMoreHistory: true,
    );
    final continued = openCodeReconcileTailSnapshot(prior, whole);
    expect(continued.preservedPrefix, isFalse);
    expect(continued.snapshot.plan, isNull);
    // A staged revert keeps the tail's own projection.
    final cut = SessionSnapshot(
      ref: ref,
      hydrationGeneration: 'h3',
      timeline: whole.timeline,
      plan: whole.plan,
      revert: SnapshotValue(
        value: RevertState(
          kind: const OpenValue.known(RevertKind.staged),
          anchor: MessageAnchor(
            message: MessageRef('msg_3'),
            orderKey: 'msg_3',
          ),
        ),
        boundary: boundary('h3'),
      ),
      hasMoreHistory: true,
    );
    expect(openCodeReconcileTailSnapshot(prior, cut).snapshot.plan, isNotNull);
  });
}
