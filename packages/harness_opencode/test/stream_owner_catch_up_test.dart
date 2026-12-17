import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:harness_opencode/src/stream_owner_watch.dart';
import 'package:test/test.dart';

import 'execution_replay_test.dart' show refOf;
import 'execution_test_data.dart' show executionFrame;
import 'history_test_data.dart';
import 'inbox_test_data.dart';
import 'interaction_test_data.dart' show formData, interactionFrame;
import 'session_reader_test.dart' show TestTransport, response;
import 'support/stream_owner_harness.dart'
    show GatedSessions, Harness, ScheduledRun, ScriptedConnection;

const _running = {'type': 'running'};

bool _live(SessionState? state) =>
    state?.connection.kind.known == ConnectionKind.live;

/// The states published as live for the harness's session.
List<SessionState> _published(Harness h) => [
  for (final u in h.updates.whereType<OpenCodeSessionUpdated>())
    if (u.ref == h.ref && _live(u.state)) u.state,
];

Future<void> _finish(Harness h) async {
  final gate = h.reads.gate!;
  h.reads.gate = null;
  gate.complete();
  await h.settle();
}

const _unknown = {
  'type': 'session.future.fact',
  'data': {'sessionID': 'ses_a'},
};

void main() {
  group('sessions catch up on their own (#567)', () {
    test(
      'a session shown while both places are taken starts at once',
      () async {
        final g = GatedSessions(['ses_a', 'ses_b', 'ses_c']);
        for (final id in ['ses_a', 'ses_b', 'ses_c']) {
          g.owner.watch(refOf(id));
        }
        g.connection.connect(1);
        await g.settle();
        expect(g.started, ['ses_a', 'ses_b']);
        g.owner.prioritize(refOf('ses_c'));
        await g.settle();
        expect(g.started, ['ses_a', 'ses_b', 'ses_c']);
        g.gates['ses_c']!.complete();
        await g.settle();
        expect(_live(g.store.read(refOf('ses_c'))), isTrue);
        expect(_live(g.store.read(refOf('ses_a'))), isFalse);
        for (final id in ['ses_a', 'ses_b']) {
          g.gates[id]!.complete();
        }
        await g.settle();
        expect(g.peak, 3);
        await g.owner.close();
      },
    );

    test(
      'a waiting session keeps no frames and none wakes the stream',
      () async {
        final g = GatedSessions(['ses_a', 'ses_b'], workers: 1);
        g.owner
          ..watch(refOf('ses_b'))
          ..watch(refOf('ses_a'));
        g.connection.connect(1);
        await g.settle();
        expect(g.started, ['ses_b']);
        g.connection.send([_unknown]);
        await g.settle();
        g.gates['ses_b']!.complete();
        await g.settle();
        expect(g.started, ['ses_b', 'ses_a']);
        // From here on the frame belongs to the read in progress.
        g.connection.send([_unknown]);
        await g.settle();
        g.gates['ses_a']!.complete();
        await g.settle();
        expect(g.store.read(refOf('ses_a'))!.diagnostics, hasLength(1));
        expect(g.connection.wakes, 0);
        await g.owner.close();
      },
    );

    test(
      'the first live state already lacks a request answered meanwhile',
      () async {
        final h = Harness('ses_a');
        h.reads.forms = {
          'data': [formData()['form']],
        };
        h.reads.gate = Completer();
        h.owner.watch(h.ref);
        await h.connect(1);
        await h.send([
          interactionFrame('form.cancelled', {
            'sessionID': 'ses_a',
            'id': 'frm_a',
          }, id: 'evt_cancel'),
        ]);
        await _finish(h);
        expect(_published(h), isNotEmpty);
        for (final state in _published(h)) {
          expect(state.interactions, isEmpty);
        }
        await h.owner.close();
      },
    );

    test('a held frame that cannot be read publishes nothing live before '
        'its repair', () async {
      final h = Harness('ses_a');
      h.reads.gate = Completer();
      h.owner.watch(h.ref);
      await h.connect(1);
      await h.send([
        {
          'type': 'session.text.started',
          'data': {'sessionID': 'ses_a'},
        },
      ]);
      final before = h.reads.paths.length;
      await _finish(h);
      // The first read's other five, then a whole second one.
      expect(h.reads.paths.length - before, 11);
      expect(_published(h), hasLength(1));
      await h.owner.close();
    });

    test('a frame that cannot be read during a repair publishes nothing live '
        'either', () async {
      final h = Harness('ses_a');
      h.owner.watch(h.ref);
      await h.connect(1);
      h.reads.gate = Completer();
      h.owner.refresh(h.ref);
      await h.settle();
      h.updates.clear();
      await h.send([
        {
          'type': 'session.text.started',
          'data': {'sessionID': 'ses_a'},
        },
      ]);
      await _finish(h);
      // Only the repair's own read.
      expect(_published(h), hasLength(1));
      await h.owner.close();
    });

    const deleted = {
      'id': 'evt_del',
      'type': 'session.deleted',
      'created': 1000,
      'data': {'sessionID': 'ses_c'},
      'durable': {'aggregateID': 'ses_c', 'seq': 1, 'version': 2},
    };

    test('a child deleted while its parent catches up again neither stays '
        'nor wakes the stream', () async {
      final h = Harness('ses_a', observeChildren: true);
      h.reads
        ..children = ['ses_c']
        ..active = const {
          'data': {'ses_c': _running},
        };
      h.owner.watch(h.ref);
      await h.connect(1);
      expect(h.state.work, hasLength(1));
      h.connection.drop();
      await h.settle();
      h.reads.gate = Completer();
      await h.connect(2);
      h.reads
        ..children = const []
        ..active = const {'data': <String, Object?>{}};
      await h.send([deleted]);
      await _finish(h);
      expect(h.connection.wakes, 0);
      expect(_live(h.state), isTrue);
      expect(h.state.work, isEmpty);
      for (final state in _published(h).skip(1)) {
        expect(state.work, isEmpty);
      }
      await h.owner.close();
    });

    test(
      'a child created under a waiting parent starts no extra read',
      () async {
        final g = GatedSessions(['ses_a', 'ses_b'], workers: 1, children: true);
        g.owner
          ..watch(refOf('ses_b'))
          ..watch(refOf('ses_a'));
        g.connection.connect(1);
        await g.settle();
        g.connection.send([
          {
            'type': 'session.created',
            'data': {'sessionID': 'ses_new', 'parentID': 'ses_a'},
          },
        ]);
        g.owner.refresh(refOf('ses_a'));
        await g.settle();
        expect(g.started, ['ses_b']);
        expect(g.owner.childrenOf(refOf('ses_a')), {refOf('ses_new')});
        await g.owner.close();
      },
    );

    test('a connection that replaces another without a drop trusts no older '
        'state', () async {
      final h = Harness('ses_a');
      h.owner.watch(h.ref);
      await h.connect(1);
      h.updates.clear();
      h.reads.gate = Completer();
      await h.connect(2);
      expect(_live(h.state), isFalse);
      expect(_published(h), isEmpty);
      await _finish(h);
      expect(_live(h.state), isTrue);
      await h.owner.close();
    });

    test('nor one published before a repair that was still reading', () async {
      final h = Harness('ses_a');
      h.owner.watch(h.ref);
      await h.connect(1);
      h.reads.gate = Completer();
      h.owner.refresh(h.ref);
      await h.settle();
      h.updates.clear();
      await h.connect(2);
      final first = h.updates.first as OpenCodeSessionUpdated;
      expect(_live(first.state), isFalse);
      await _finish(h);
      expect(_live(h.state), isTrue);
      await h.owner.close();
    });

    test('the frames kept for all sessions share one size limit', () async {
      final h = Harness('ses_a', maxHeldBytes: 200);
      h.reads.gate = Completer();
      h.owner.watch(h.ref);
      await h.connect(1);
      await h.send([_unknown, _unknown]);
      expect(h.timers, isEmpty);
      await h.send([_unknown, _unknown]);
      expect(h.timers, hasLength(1));
      await _finish(h);
      h.timers.single.fire();
      await h.settle();
      // The budget was given back.
      h.connection.drop();
      h.reads.gate = Completer();
      await h.connect(2);
      await h.send([_unknown, _unknown]);
      await _finish(h);
      expect(_live(h.state), isTrue);
      expect(h.state.diagnostics, hasLength(2));
      await h.owner.close();
    });
  });

  group('a prompt whose delivery was lost (#611)', () {
    test('stops waiting when the inbox no longer lists it, though its row is '
        'older than the page read', () async {
      final h = Harness('ses_a');
      // The page read later still holds the conversation's last row.
      h.reads
        ..nextCursor = 'older'
        ..history = [
          message('later', 'user', {'text': 'later'}),
        ];
      h.owner.watch(h.ref);
      await h.connect(1);
      await h.send([
        inboxFrame('enqueued', seq: 1.0),
        executionFrame('succeeded', seq: 2.0),
      ]);
      final row = h.state.timeline.whereType<UserInput>().firstWhere(
        (item) => openCodeMessageIdOf(item.id, h.ref) == 'msg_in',
      );
      expect(row.delivery.known, DeliveryState.uncertain);
      expect(openCodeHasOpenAdmission(h.state), isFalse);
      // The next turn has nothing left to check.
      final reads = h.reads.paths.length;
      await h.send([executionFrame('succeeded', id: 'evt_next', seq: 3.0)]);
      expect(h.reads.paths, hasLength(reads));
      // A late report settles the row it names, without a copy.
      await h.send([inboxFrame('delivered', id: 'evt_late', seq: 4.0)]);
      final settled = h.state.timeline.whereType<UserInput>().where(
        (item) => openCodeMessageIdOf(item.id, h.ref) == 'msg_in',
      );
      expect(settled.single.confirmed, isTrue);
      await h.owner.close();
    });
  });

  group('a session set aside by a passing failure (#482)', () {
    test('is read again after growing waits, four times at most', () async {
      final h = Harness('ses_a');
      h.reads.sessionStatus = 503;
      h.owner.watch(h.ref);
      await h.connect(1);
      expect(h.delays, const [Duration(seconds: 1), Duration(seconds: 2)]);
      for (final seconds in [15, 30, 60, 120]) {
        expect(h.timers.last.delay, Duration(seconds: seconds));
        h.timers.last.fire();
        await h.settle();
      }
      expect(h.timers, hasLength(4));
      expect(
        h.updates.whereType<OpenCodeConnectionUpdated>().last.kind,
        ConnectionKind.degraded,
      );
      await h.owner.close();
    });

    test('recovers, and starts over after a clean read', () async {
      final h = Harness('ses_a');
      h.reads.sessionStatus = 429;
      h.owner.watch(h.ref);
      await h.connect(1);
      // A rate limit that asks for nothing waits the longest.
      expect(h.timers.single.delay, const Duration(seconds: 120));
      h.reads.sessionStatus = null;
      h.timers.single.fire();
      await h.settle();
      expect(_live(h.state), isTrue);
      final kinds = [
        for (final u in h.updates.whereType<OpenCodeConnectionUpdated>())
          if (u.session == h.ref) u.kind,
      ];
      expect(kinds, [ConnectionKind.degraded, ConnectionKind.hydrating]);
      h.reads.sessionStatus = 503;
      h.owner.refresh(h.ref);
      await h.settle();
      expect(h.timers.last.delay, const Duration(seconds: 15));
      await h.owner.close();
    });

    test('a refused credential and a closed session arm nothing', () async {
      final refused = Harness('ses_a');
      refused.reads.sessionStatus = 401;
      refused.owner.watch(refused.ref);
      await refused.connect(1);
      expect(refused.timers, isEmpty);
      await refused.owner.close();

      final h = Harness('ses_a');
      h.reads.sessionStatus = 503;
      h.owner.watch(h.ref);
      await h.connect(1);
      h.owner.unwatch(h.ref);
      expect(h.timers.single.isActive, isFalse);
      await h.owner.close();
    });

    test('a reconnect replaces the wait', () async {
      final h = Harness('ses_a');
      h.reads.sessionStatus = 503;
      h.owner.watch(h.ref);
      await h.connect(1);
      h.connection.drop();
      await h.settle();
      expect(h.timers.single.isActive, isFalse);
      h.reads.sessionStatus = null;
      await h.connect(2);
      expect(_live(h.state), isTrue);
      await h.owner.close();
    });

    test('a server that asks for a longer wait is not asked sooner', () async {
      final timers = <ScheduledRun>[];
      var reads = 0;
      final connection = ScriptedConnection();
      final owner = OpenCodeStreamOwner(
        connection: connection,
        reader: OpenCodeSessionReader(
          TestTransport((request, _) async {
            if (Uri.parse(request.path).pathSegments.last != 'ses_a') {
              return response({'data': <String, Object?>{}});
            }
            reads++;
            return TransportResponse(
              statusCode: 429,
              headers: const {
                'content-type': ['application/json'],
                'retry-after': ['300'],
              },
              body: Stream.value(utf8.encode('{}')),
              cancel: () {},
            );
          }),
          harness: historyHarness,
        ),
        store: SessionStore(maxSessions: 2),
        harness: historyHarness,
        sourceVersion: '2.0.22',
        delay: (_) async {},
        schedule: (delay, run) {
          timers.add(ScheduledRun(delay, run));
          return timers.last;
        },
      )..start();
      owner.watch(refOf('ses_a'));
      connection.connect(1);
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(reads, 1);
      expect(timers.single.delay, greaterThan(const Duration(seconds: 290)));
      await owner.close();
    });

    test('the waits', () {
      final now = DateTime.utc(2026);
      Duration? wait(
        int resumes, {
        bool limited = false,
        RetryAfterHint? hint,
      }) => openCodeResumeDelay(
        resumes: resumes,
        now: now,
        rateLimited: limited,
        hint: hint,
      );
      RetryAfterHint after(Duration delay) =>
          RetryAfterHint(at: now.add(delay));
      expect(wait(0), const Duration(seconds: 15));
      expect(wait(3), const Duration(seconds: 120));
      expect(wait(4), isNull);
      expect(wait(0, limited: true), const Duration(seconds: 120));
      expect(
        wait(0, limited: true, hint: after(const Duration(seconds: 40))),
        const Duration(seconds: 40),
      );
      expect(
        wait(1, hint: after(const Duration(seconds: 5))),
        const Duration(seconds: 30),
      );
      expect(wait(0, hint: after(const Duration(hours: 2))), isNull);
      expect(wait(0, hint: const RetryAfterHint(deferred: true)), isNull);
    });
  });
}
