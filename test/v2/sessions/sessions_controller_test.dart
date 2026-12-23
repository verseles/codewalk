import 'dart:async';

import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_catalog_changes.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

Future<void> flush() => Future<void>.delayed(Duration.zero);

void main() {
  late CatalogRig rig;
  setUp(() => rig = CatalogRig());
  tearDown(() => rig.dispose());

  for (final withActions in [false, true]) {
    test(
      'principal rows exclude children while raw catalog retains them ($withActions)',
      () async {
        if (withActions) {
          rig.dispose();
          rig = CatalogRig(actions: FakeActionSource());
        }
        await rig.save('a');
        await rig.sessions.initialize();
        final loading = rig.sessions.selectProfile('profile_a');
        final source = rig.sources.single;
        final child = source.row('child', parent: 'root');
        source.respond([source.row('root'), child]);
        await loading;
        expect(rig.sessions.sessions.map((row) => row.info.ref.nativeId), [
          'ses_root',
        ]);
        expect(rig.sessions.sessions, hasLength(1));
        expect(rig.sessions.loadedSessions, hasLength(2));
        expect(rig.sessions.findSession(child.info.ref), child);
      },
    );
  }

  test('a fork from a message names the new session (#539)', () async {
    rig.dispose();
    final actions = FakeActionSource();
    rig = CatalogRig(actions: actions, withFeed: false);
    await rig.save('a');
    await rig.sessions.initialize();
    final loading = rig.sessions.selectProfile('profile_a');
    final source = rig.sources.single;
    final row = source.row('root');
    source.respond([row]);
    await loading;
    await flush();
    final created = source.row('copy').info.ref;
    actions.forked = created;
    final result = await rig.sessions.forkFrom(
      row,
      before: const ItemId('item_7'),
    );
    expect(actions.calls, ['fork:item_7']);
    expect(result.outcome, SessionActionOutcome.accepted);
    expect(result.session, created);
    // A refused fork names nothing.
    actions.outcomes['fork'] = SessionActionOutcome.rejected;
    final refused = await rig.sessions.forkFrom(row);
    expect(refused.session, isNull);
  });

  test(
    'explicit selection waits for settled credentials; no automatic reads',
    () async {
      await rig.save('a');
      final gate = rig.repository.credentialGate =
          Completer<EndpointCredential?>();
      final load = rig.sessions.initialize();
      await flush();
      expect(rig.hosts.loading, isTrue);
      expect(rig.hosts.profiles, hasLength(1));
      await rig.sessions.selectProfile('profile_a');
      expect(rig.sources, isEmpty);
      gate.complete(
        EndpointCredential(kind: EndpointAuthKind.password, secret: 'fake-a'),
      );
      await load;
      expect(rig.sessions.selectedProfile, isNull);
      expect(rig.sources, isEmpty);
      final read = rig.sessions.selectProfile('profile_a');
      rig.sources.single.respond([]);
      await read;
      expect(rig.sessions.loaded, isTrue);
      expect(rig.sources.single.queries.single.limit, 50);
    },
  );

  for (final lateError in [false, true]) {
    test(
      'A-B-A rejects obsolete ${lateError ? 'error' : 'success'} and finally',
      () async {
        await rig.save('a');
        await rig.save('b');
        await rig.sessions.initialize();
        final first = rig.sessions.selectProfile('profile_a');
        final a1 = rig.sources.last;
        final second = rig.sessions.selectProfile('profile_b');
        final b = rig.sources.last;
        final current = rig.sessions.selectProfile('profile_a');
        final a2 = rig.sources.last;
        expect(a1.tasks.single.cancelled, isTrue);
        expect(b.tasks.single.cancelled, isTrue);
        if (lateError) {
          a1.fail(SessionCatalogFailure.authenticationRequired);
        } else {
          a1.respond([a1.row('old')]);
        }
        b.respond([b.row('same')]);
        await Future.wait([first, second]);
        expect(rig.sessions.loading, isTrue);
        expect(rig.sessions.failure, isNull);
        expect(rig.sessions.sessions, isEmpty);
        a2.respond([a2.row('same')]);
        await current;
        expect(rig.sessions.sessions.single.info.ref.harnessRef, a2.harness);
        expect(rig.sessions.loading, isFalse);
        expect(a1.closes, 1);
        expect(b.closes, 1);
      },
    );
  }

  test('refresh supersedes page, old cursor and retained detail', () async {
    await rig.save('a');
    await rig.sessions.initialize();
    final initial = rig.sessions.selectProfile('profile_a');
    final source = rig.sources.single;
    source.respond([source.row('one')], next: 'cursorA');
    await initial;
    rig.sessions.inspect(source.row('one').info.ref);
    final paging = rig.sessions.loadMore();
    final oldTask = source.tasks.last;
    final refresh = rig.sessions.refresh();
    expect(oldTask.cancelled, isTrue);
    expect(rig.sessions.stale, isTrue);
    expect(rig.sessions.hasMore, isFalse);
    expect(identical(refresh, rig.sessions.refresh()), isTrue);
    oldTask.completion.complete(
      Page(items: [source.row('obsolete')], nextCursor: 'bad'),
    );
    await paging;
    expect(rig.sessions.loading, isTrue);
    source.respond([]);
    await refresh;
    expect(rig.sessions.sessions, isEmpty);
    expect(rig.sessions.selectedSession, isNull);
    expect(rig.sessions.stale, isFalse);
    expect(source.queries.map((q) => q.cursor), [null, 'cursorA', null]);
  });

  test(
    'manual paging preserves order, first occurrence and empty continuation',
    () async {
      await rig.save('a');
      await rig.sessions.initialize();
      final initial = rig.sessions.selectProfile('profile_a');
      final source = rig.sources.single;
      source.respond([source.row('z'), source.row('a')], next: 'A');
      await initial;
      var paging = rig.sessions.loadMore();
      source.respond([
        source.row('a', title: 'changed'),
        source.row('m'),
      ], next: 'B');
      await paging;
      expect(rig.sessions.sessions.map((s) => s.info.title), ['z', 'a', 'm']);
      paging = rig.sessions.loadMore();
      source.respond([], next: 'C');
      await paging;
      expect(rig.sessions.hasMore, isTrue);
      expect(source.queries, hasLength(3));
      paging = rig.sessions.loadMore();
      source.respond([]);
      await paging;
      expect(rig.sessions.hasMore, isFalse);
      expect(rig.sessions.limited, isFalse);
    },
  );

  test(
    'a page of only archived rows is not the end of the list (#673)',
    () async {
      await rig.save('a');
      await rig.sessions.initialize();
      final initial = rig.sessions.selectProfile('profile_a');
      final source = rig.sources.single;
      source.respond([
        for (var i = 0; i < 50; i++)
          source.row('$i', directory: '/p', archivedAt: DateTime.utc(2026)),
      ], next: 'A');
      await initial;
      expect(rig.sessions.sessions, isEmpty);
      expect(rig.sessions.loadedSessions, hasLength(50));
      expect(rig.sessions.hasMore, isTrue);
      final paging = rig.sessions.loadMore();
      source.respond([source.row('live', directory: '/p')]);
      await paging;
      expect(rig.sessions.sessions.single.info.title, 'live');
    },
  );

  test(
    'transient page failure retries same cursor; auth clears catalog',
    () async {
      await rig.save('a');
      await rig.sessions.initialize();
      final initial = rig.sessions.selectProfile('profile_a');
      final source = rig.sources.single;
      source.respond([source.row('one')], next: 'A');
      await initial;
      var paging = rig.sessions.loadMore();
      source.fail(SessionCatalogFailure.timeout);
      await paging;
      expect(rig.sessions.sessions, hasLength(1));
      expect(rig.sessions.hasMore, isTrue);
      paging = rig.sessions.loadMore();
      source.respond([source.row('two')], next: 'B');
      await paging;
      expect(source.queries.map((q) => q.cursor), [null, 'A', 'A']);
      paging = rig.sessions.loadMore();
      source.fail(SessionCatalogFailure.authenticationRequired);
      await paging;
      expect(rig.sessions.sessions, isEmpty);
      expect(
        rig.sessions.failure,
        SessionCatalogFailure.authenticationRequired,
      );
      expect(source.closes, 1);
    },
  );

  test(
    'failed refresh retains marked results but never old pagination',
    () async {
      await rig.save('a');
      await rig.sessions.initialize();
      final initial = rig.sessions.selectProfile('profile_a');
      final source = rig.sources.single;
      source.respond([source.row('one')], next: 'A');
      await initial;
      final refresh = rig.sessions.refresh();
      source.fail(SessionCatalogFailure.unavailable);
      await refresh;
      expect(rig.sessions.stale, isTrue);
      expect(rig.sessions.sessions, hasLength(1));
      await rig.sessions.loadMore();
      expect(source.queries, hasLength(2));
    },
  );

  test(
    'multi-page cursor cycle rejected without publishing partial response',
    () async {
      await rig.save('a');
      await rig.sessions.initialize();
      final initial = rig.sessions.selectProfile('profile_a');
      final source = rig.sources.single;
      source.respond([source.row('one')], next: 'A');
      await initial;
      var paging = rig.sessions.loadMore();
      source.respond([source.row('two')], next: 'B');
      await paging;
      paging = rig.sessions.loadMore();
      source.respond([source.row('bad')], next: 'A');
      await paging;
      expect(rig.sessions.failure, SessionCatalogFailure.invalidCursor);
      expect(rig.sessions.sessions.map((r) => r.info.title), ['one', 'two']);
      expect(rig.sessions.hasMore, isFalse);
    },
  );

  for (final foreign in [false, true]) {
    test(
      'reject ${foreign ? 'foreign harness' : 'duplicate within page'} atomically',
      () async {
        await rig.save('a');
        await rig.sessions.initialize();
        final initial = rig.sessions.selectProfile('profile_a');
        final source = rig.sources.single;
        source.respond(
          foreign
              ? [CatalogSource(profile('b')).row('one')]
              : [source.row('one'), source.row('one')],
        );
        await initial;
        expect(rig.sessions.sessions, isEmpty);
        expect(
          rig.sessions.failure,
          SessionCatalogFailure.incompatibleResponse,
        );
        expect(rig.sessions.loaded, isFalse);
      },
    );
  }

  test(
    'ten empty partial pages stop at local bound without automatic requests',
    () async {
      await rig.save('a');
      await rig.sessions.initialize();
      var read = rig.sessions.selectProfile('profile_a');
      final source = rig.sources.single;
      for (var i = 0; i < 10; i++) {
        source.respond([], next: 'cursor$i');
        await read;
        if (i < 9) read = rig.sessions.loadMore();
      }
      expect(rig.sessions.limited, isTrue);
      expect(rig.sessions.hasMore, isFalse);
      await rig.sessions.loadMore();
      expect(source.tasks, hasLength(10));
    },
  );

  for (final continuation in [false, true]) {
    test(
      '200-row bound distinguishes terminal page from limited continuation=$continuation',
      () async {
        await rig.save('a');
        await rig.sessions.initialize();
        var read = rig.sessions.selectProfile('profile_a');
        final source = rig.sources.single;
        for (var i = 0; i < 4; i++) {
          source.respond(
            List.generate(50, (j) => source.row('${i * 50 + j}')),
            next: i == 3 && !continuation ? null : 'cursor$i',
          );
          await read;
          if (i < 3) read = rig.sessions.loadMore();
        }
        expect(rig.sessions.sessions, hasLength(200));
        expect(rig.sessions.limited, continuation);
        expect(rig.sessions.hasMore, isFalse);
      },
    );
  }

  test(
    'credential repair invalidates reads and reads again by itself',
    () async {
      await rig.save('a');
      await rig.sessions.initialize();
      final initial = rig.sessions.selectProfile('profile_a');
      final old = rig.sources.single;
      rig.repository.secrets['profile_a'] = 'fake-repaired';
      await rig.hosts.load();
      expect(old.tasks.single.cancelled, isTrue);
      expect(old.closes, 1);
      old.respond([old.row('obsolete')]);
      await initial;
      expect(rig.sessions.sessions, isEmpty);
      // No Refresh is left to press (#467): the new credential reads again.
      await flush();
      expect(rig.sources, hasLength(2));
      rig.sources.last.respond([rig.sources.last.row('current')]);
      await flush();
      expect(rig.sessions.sessions, hasLength(1));
    },
  );

  test(
    'missing, unreadable and known-expired credentials never contact source',
    () async {
      await rig.save('a');
      rig.repository.secrets.clear();
      await rig.sessions.initialize();
      await rig.sessions.selectProfile('profile_a');
      expect(
        rig.sessions.failure,
        SessionCatalogFailure.authenticationRequired,
      );
      rig.repository.unreadable = 'profile_a';
      await rig.hosts.load();
      await rig.sessions.refresh();
      expect(rig.sources, isEmpty);
      rig.repository.unreadable = null;
      rig.repository.credentials['profile_a'] = EndpointCredential(
        kind: EndpointAuthKind.paired,
        secret: 'fake-token',
        expiresAt: DateTime.utc(2000),
      );
      await rig.hosts.load();
      await rig.sessions.refresh();
      expect(rig.sources, isEmpty);
      expect(
        rig.sessions.failure,
        SessionCatalogFailure.authenticationRequired,
      );
    },
  );

  test(
    'profile removal and storage error do not fabricate empty successful list',
    () async {
      await rig.save('a');
      await rig.sessions.initialize();
      final initial = rig.sessions.selectProfile('profile_a');
      rig.sources.single.respond([rig.sources.single.row('one')]);
      await initial;
      await rig.hosts.remove(profile('a'));
      expect(rig.sessions.selectedProfile, isNull);
      expect(rig.sessions.loaded, isFalse);
      rig.repository.failLoad = true;
      await rig.hosts.load();
      expect(rig.hosts.storageError, isTrue);
      await rig.sessions.selectProfile('profile_a');
      expect(rig.sources, hasLength(1));
    },
  );

  test(
    'disposed controller ignores late result and detaches borrowed hosts',
    () async {
      await rig.save('a');
      await rig.sessions.initialize();
      var notifications = 0;
      rig.sessions.addListener(() => notifications++);
      final initial = rig.sessions.selectProfile('profile_a');
      final source = rig.sources.single;
      rig.sessions.dispose();
      final before = notifications;
      source.fail(SessionCatalogFailure.timeout);
      await initial;
      await rig.hosts.load();
      expect(notifications, before);
      expect(source.tasks.single.cancelled, isTrue);
      expect(source.closes, 1);
    },
  );

  group('the live catalog', () {
    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 20));

    Future<CatalogRig> loaded() async {
      final rig = CatalogRig();
      await rig.save('a');
      await rig.sessions.initialize();
      await flush();
      final read = rig.sessions.selectProfile('profile_a');
      final source = rig.sources.single;
      source.respond([source.row('1')]);
      await read;
      await settle();
      // The feed opened after the read, so one catch-up read follows it.
      if (source.tasks.length > 1) {
        source.respond([source.row('1')]);
        await settle();
      }
      // The endpoint's feed reports it is connected, like the real lease,
      // and that connection is covered by one more read.
      rig.feed.emit(const SessionCatalogConnection(true));
      await settle();
      source.respond([source.row('1')]);
      await settle();
      return rig;
    }

    test('a lifecycle change re-reads the list from the head', () async {
      final rig = await loaded();
      final source = rig.sources.single;
      expect(rig.sessions.sessions.map((s) => s.info.ref.nativeId), ['ses_1']);
      expect(
        source.tasks,
        hasLength(3),
        reason: 'the read, the catch-up and the connection',
      );

      rig.feed.emit(const SessionCatalogChanged());
      await settle();
      expect(
        source.tasks,
        hasLength(4),
        reason: 'the change triggers one read',
      );
      source.respond([source.row('1'), source.row('2')]);
      await settle();
      expect(rig.sessions.sessions.map((s) => s.info.ref.nativeId), [
        'ses_1',
        'ses_2',
      ]);
    });

    test('a change the server does not return invents no row', () async {
      final rig = await loaded();
      final source = rig.sources.single;
      rig.feed.emit(const SessionCatalogChanged());
      await settle();
      source.respond([source.row('1')]);
      await settle();
      expect(rig.sessions.sessions.map((s) => s.info.ref.nativeId), ['ses_1']);
    });

    test('a deleted row disappears after the re-read', () async {
      final rig = await loaded();
      final source = rig.sources.single;
      rig.feed.emit(const SessionCatalogChanged());
      await settle();
      source.respond([]);
      await settle();
      expect(rig.sessions.sessions, isEmpty);
    });

    test('the expanded row survives while the server returns it', () async {
      final rig = await loaded();
      final source = rig.sources.single;
      final ref = source.row('1').info.ref;
      rig.sessions.inspect(ref);
      expect(rig.sessions.selectedSession, isNotNull);
      rig.feed.emit(const SessionCatalogChanged());
      await settle();
      source.respond([source.row('1')]);
      await settle();
      expect(rig.sessions.selectedSession, isNotNull);
      rig.feed.emit(const SessionCatalogChanged());
      await settle();
      source.respond([]);
      await settle();
      expect(rig.sessions.selectedSession, isNull);
    });

    test(
      'a quiet re-read never shows the loading or the stale state',
      () async {
        final rig = await loaded();
        final source = rig.sources.single;
        rig.feed.emit(const SessionCatalogChanged());
        await settle();
        expect(rig.sessions.loading, isFalse);
        expect(rig.sessions.stale, isFalse);
        expect(rig.sessions.quietRefreshing, isTrue);
        source.respond([source.row('1')]);
        await settle();
        expect(rig.sessions.quietRefreshing, isFalse);
      },
    );

    test('a failed re-read keeps the rows and marks the list behind', () async {
      final rig = await loaded();
      final source = rig.sources.single;
      rig.feed.emit(const SessionCatalogChanged());
      await settle();
      source.fail(SessionCatalogFailure.connection);
      await settle();
      expect(rig.sessions.sessions.map((s) => s.info.ref.nativeId), ['ses_1']);
      expect(rig.sessions.behind, isTrue);
      expect(
        rig.sessions.failure,
        isNull,
        reason: 'the catalog failure is its own',
      );
    });

    test(
      'a failed re-read tries again by itself, however often it fails',
      () async {
        final rig = await loaded();
        final source = rig.sources.single;
        rig.feed.emit(const SessionCatalogChanged());
        await settle();
        // No count of failures stops the list (#467).
        for (var attempt = 1; attempt <= 5; attempt++) {
          final before = source.tasks.length;
          source.fail(SessionCatalogFailure.connection);
          await settle();
          expect(rig.sessions.behind, isTrue);
          expect(
            source.tasks,
            hasLength(before + 1),
            reason: 'retry $attempt needs no new change',
          );
        }
        source.respond([source.row('1')]);
        await settle();
        expect(rig.sessions.behind, isFalse);
        expect(rig.sessions.liveDiagnostics.failures, 0);
      },
    );

    test(
      'a retry waits longer after each failure and recover skips the wait',
      () async {
        final clock = DateTime.utc(2026, 11, 10);
        final rig = CatalogRig(
          now: () => clock,
          liveMinInterval: const Duration(seconds: 2),
        );
        addTearDown(rig.dispose);
        await rig.save('a');
        await rig.sessions.initialize();
        await flush();
        final read = rig.sessions.selectProfile('profile_a');
        final source = rig.sources.single;
        source.respond([source.row('1')]);
        await read;
        await settle();
        // The catch-up read after the feed opened.
        source.respond([source.row('1')]);
        await settle();
        rig.sessions.recover();
        await settle();
        expect(
          source.tasks,
          hasLength(2),
          reason: 'a current list has nothing to recover',
        );

        // The cooldown of the read above still runs on the frozen clock, so
        // the change waits; recover does not.
        rig.feed.emit(const SessionCatalogChanged());
        await settle();
        expect(source.tasks, hasLength(2));
        rig.feed.emit(const SessionCatalogConnection(true));
        rig.feed.emit(const SessionCatalogConnection(false));
        await settle();
        expect(rig.sessions.behind, isTrue);
        rig.sessions.recover();
        await settle();
        expect(source.tasks, hasLength(3));
        source.respond([source.row('1')]);
        await settle();
        // A re-read cannot make a dropped feed current.
        expect(rig.sessions.behind, isTrue);
        rig.feed.emit(const SessionCatalogConnection(true));
        rig.sessions.recover();
        await settle();
        expect(source.tasks, hasLength(4));

        // A rate limit is the longest wait, never a stop.
        source.fail(SessionCatalogFailure.rateLimited);
        await settle();
        expect(rig.sessions.liveDiagnostics.failures, 6);
        expect(source.tasks, hasLength(4), reason: 'the retry waits its turn');
        rig.sessions.recover();
        await settle();
        expect(source.tasks, hasLength(5));
        source.respond([source.row('1')]);
        await settle();
        expect(rig.sessions.behind, isFalse);
      },
    );

    test('a feed that keeps ending backs off like a failing re-read', () async {
      var clock = DateTime.utc(2026, 11, 11);
      final rig = CatalogRig(
        now: () => clock,
        liveMinInterval: const Duration(seconds: 2),
      );
      addTearDown(rig.dispose);
      await rig.save('a');
      await rig.sessions.initialize();
      await flush();
      final read = rig.sessions.selectProfile('profile_a');
      final source = rig.sources.single;
      source.respond([source.row('1')]);
      await read;
      await settle();
      source.respond([source.row('1')]);
      await settle();
      expect(
        rig.sessions.liveDiagnostics.nextRead,
        clock.add(const Duration(seconds: 2)),
      );
      // A feed that ends before it connects is a failure, not a fresh start:
      // each read after it waits twice as long (#467).
      for (var end = 1; end <= 3; end++) {
        unawaited(rig.feed.end());
        await settle();
        expect(rig.sessions.liveDiagnostics.feedEnds, end);
        // The recovery skips the wait; the streak still sets the next one.
        rig.sessions.recover();
        await settle();
        source.respond([source.row('1')]);
        await settle();
        expect(
          rig.sessions.liveDiagnostics.nextRead,
          clock.add(const Duration(seconds: 2) * (1 << end)),
        );
        expect(rig.feeds, hasLength(end + 1));
      }
      // A feed that connects and soon dies again keeps the streak (its
      // re-read waits out the cooldown).
      rig.feed.emit(const SessionCatalogConnection(true));
      await settle();
      unawaited(rig.feed.end());
      await settle();
      expect(rig.sessions.liveDiagnostics.feedEnds, 4);
      rig.sessions.recover();
      await settle();
      source.respond([source.row('1')]);
      await settle();
      // One that stayed live a whole longest wait (2 s * 2^6) ended
      // normally, even when it reports the disconnect first: the streak
      // starts over.
      rig.feed.emit(const SessionCatalogConnection(true));
      await settle();
      clock = clock.add(const Duration(seconds: 128));
      rig.feed.emit(const SessionCatalogConnection(false));
      unawaited(rig.feed.end());
      await settle();
      expect(rig.sessions.liveDiagnostics.feedEnds, 1);
    });

    test('a short drop counts as a failing feed, once', () async {
      final clock = DateTime.utc(2026, 11, 11);
      final rig = CatalogRig(
        now: () => clock,
        liveMinInterval: const Duration(seconds: 2),
      );
      addTearDown(rig.dispose);
      await rig.save('a');
      await rig.sessions.initialize();
      await flush();
      final read = rig.sessions.selectProfile('profile_a');
      final source = rig.sources.single;
      source.respond([source.row('1')]);
      await read;
      // The feed's first re-read, which a loaded machine starts later.
      for (var i = 0; i < 500 && source.tasks.length < 2; i++) {
        await settle();
      }
      source.respond([source.row('1')]);
      await settle();
      // The feed connects and drops at once, without ending (#467).
      rig.feed.emit(const SessionCatalogConnection(true));
      await settle();
      rig.feed.emit(const SessionCatalogConnection(false));
      await settle();
      expect(rig.sessions.liveDiagnostics.feedEnds, 1);
      // Its end right after is the same short period: not counted twice.
      unawaited(rig.feed.end());
      await settle();
      expect(rig.sessions.liveDiagnostics.feedEnds, 1);
      rig.sessions.recover();
      await settle();
      source.respond([source.row('1')]);
      await settle();
      expect(
        rig.sessions.liveDiagnostics.nextRead,
        clock.add(const Duration(seconds: 4)),
        reason: 'the drop lengthened the wait',
      );
    });

    test(
      'a reconnect during a quiet re-read still gets its own read',
      () async {
        final rig = await loaded();
        final source = rig.sources.single;
        rig.feed.emit(const SessionCatalogChanged());
        await settle();
        final reads = source.tasks.length;
        // The re-read hangs; the feed drops and reconnects meanwhile.
        rig.feed.emit(const SessionCatalogConnection(false));
        rig.feed.emit(const SessionCatalogConnection(true));
        await settle();
        expect(source.tasks, hasLength(reads), reason: 'one read at a time');
        // The superseded read answers late; the reconnect's read follows.
        source.respond([source.row('1')]);
        await settle();
        expect(source.tasks, hasLength(reads + 1));
        source.respond([source.row('1')]);
        await settle();
        expect(rig.sessions.behind, isFalse);
      },
    );

    test(
      'reads a reconnect supersedes are still spaced by the cooldown',
      () async {
        final clock = DateTime.utc(2026, 11, 11);
        final rig = CatalogRig(
          now: () => clock,
          liveMinInterval: const Duration(seconds: 2),
        );
        addTearDown(rig.dispose);
        await rig.save('a');
        await rig.sessions.initialize();
        await flush();
        final read = rig.sessions.selectProfile('profile_a');
        final source = rig.sources.single;
        source.respond([source.row('1')]);
        await read;
        await settle();
        // The catch-up read is in flight when the stream drops and comes back.
        rig.feed.emit(const SessionCatalogConnection(true));
        rig.feed.emit(const SessionCatalogConnection(false));
        await settle();
        expect(rig.sessions.liveDiagnostics.feedEnds, 1);
        // The superseded read answers; its follow-up waits the streak's
        // cooldown (2 s * 2^1) instead of one debounce (#467).
        source.respond([source.row('1')]);
        await settle();
        expect(
          rig.sessions.liveDiagnostics.nextRead,
          clock.add(const Duration(seconds: 4)),
        );
      },
    );

    test(
      'a reload that supersedes a quiet re-read keeps its prompt re-read',
      () async {
        final clock = DateTime.utc(2026, 11, 11);
        final rig = CatalogRig(
          now: () => clock,
          liveMinInterval: const Duration(seconds: 2),
        );
        addTearDown(rig.dispose);
        await rig.save('a');
        await rig.sessions.initialize();
        await flush();
        final read = rig.sessions.selectProfile('profile_a');
        final source = rig.sources.single;
        source.respond([source.row('1')]);
        await read;
        await settle();
        // The catch-up read is in flight when the servers reload.
        expect(rig.sessions.quietRefreshing, isTrue);
        final reads = source.tasks.length;
        await rig.hosts.load();
        await settle();
        expect(source.tasks, hasLength(reads), reason: 'one read at a time');
        // The superseded read answers late: it puts no cooldown back, so the
        // re-read the reload asked for follows at once.
        source.respond([source.row('1')]);
        await settle();
        expect(rig.sessions.liveDiagnostics.nextRead, isNull);
        expect(source.tasks, hasLength(reads + 1));
      },
    );

    test('a loaded list that failed reads at once after a reload', () async {
      final rig = await loaded();
      final source = rig.sources.single;
      final read = rig.sessions.refresh();
      source.fail(SessionCatalogFailure.incompatibleResponse);
      await read;
      await settle();
      expect(rig.sessions.failure, SessionCatalogFailure.incompatibleResponse);
      final reads = source.tasks.length;
      await rig.hosts.load();
      await settle();
      expect(source.tasks, hasLength(reads + 1));
    });

    test('a server-list reload re-reads a list it marked previous', () async {
      final rig = await loaded();
      final source = rig.sources.single;
      final reads = source.tasks.length;
      // Pairing or a profile edit reloads the servers: the rows become
      // previous results and nothing is left to press (#467).
      await rig.hosts.load();
      await settle();
      expect(source.tasks, hasLength(reads + 1));
      source.respond([source.row('1')]);
      await settle();
      expect(rig.sessions.stale, isFalse);
      expect(rig.sessions.sessions, hasLength(1));
    });

    test(
      'the end of a server-list reload resumes the context reader',
      () async {
        final rig = CatalogRig(withFeed: false);
        addTearDown(rig.dispose);
        await rig.save('a');
        await rig.sessions.initialize();
        await flush();
        final read = rig.sessions.selectProfile('profile_a');
        final source = rig.sources.single;
        source.respond([
          source.row('p1', directory: '/p'),
          source.row('q1', directory: '/q'),
        ]);
        await read;
        await settle();
        rig.sessions
          ..setOpenDirectories(['/p', '/q'])
          ..setDirectory('/p');
        await settle();
        int contextReads() => source.contextQueries
            .where((q) => q.project?.canonicalDirectory == '/q')
            .length;
        final reads = contextReads();
        expect(reads, 1);
        // A refresh while the servers reload is interrupted, not failed.
        final gate = rig.repository.credentialGate =
            Completer<EndpointCredential?>();
        final reload = rig.hosts.load();
        await flush();
        expect(rig.hosts.loading, isTrue);
        unawaited(rig.sessions.refresh());
        await flush();
        expect(contextReads(), reads);
        gate.complete(
          EndpointCredential(kind: EndpointAuthKind.password, secret: 'fake-a'),
        );
        await reload;
        await settle();
        // The reload's end resumes the interrupted context pass.
        expect(contextReads(), reads + 1);
      },
    );

    test(
      'a failed head read retries by itself, at once after a recovery',
      () async {
        final rig = CatalogRig(
          withFeed: false,
          liveMinInterval: const Duration(hours: 1),
        );
        addTearDown(rig.dispose);
        await rig.save('a');
        await rig.sessions.initialize();
        await flush();
        final read = rig.sessions.selectProfile('profile_a');
        final source = rig.sources.single;
        source.fail(SessionCatalogFailure.connection);
        await read;
        await settle();
        expect(rig.sessions.failure, SessionCatalogFailure.connection);
        expect(source.tasks, hasLength(1), reason: 'the retry waits its turn');
        rig.sessions.recover();
        await settle();
        expect(source.tasks, hasLength(2));
        // A recovery during that read waits for it, then runs at once.
        rig.sessions.recover();
        source.fail(SessionCatalogFailure.timeout);
        await settle();
        expect(source.tasks, hasLength(3));
        source.respond([source.row('1')]);
        await settle();
        expect(rig.sessions.failure, isNull);
        expect(rig.sessions.sessions, hasLength(1));
      },
    );

    test('a feed that ended is acquired again by the next read', () async {
      final rig = await loaded();
      final source = rig.sources.single;
      final reads = source.tasks.length;
      expect(rig.feeds, hasLength(1));
      // The stream ended without the list asking for it.
      unawaited(rig.feed.end());
      await settle();
      expect(rig.sessions.behind, isTrue);
      expect(source.tasks, hasLength(reads + 1), reason: 'no manual refresh');
      source.respond([source.row('1')]);
      await settle();
      expect(rig.feeds, hasLength(2));
      // The new feed is followed by its own catch-up read.
      source.respond([source.row('1')]);
      await settle();
      expect(rig.sessions.behind, isFalse);
    });

    test(
      'recover reads a failed list again but leaves a rejected credential',
      () async {
        final rig = CatalogRig();
        addTearDown(rig.dispose);
        await rig.save('a');
        await rig.sessions.initialize();
        await flush();
        final read = rig.sessions.selectProfile('profile_a');
        final source = rig.sources.single;
        source.fail(SessionCatalogFailure.connection);
        await read;
        expect(rig.sessions.failure, SessionCatalogFailure.connection);
        rig.sessions.recover();
        await settle();
        expect(source.tasks, hasLength(2));
        source.fail(SessionCatalogFailure.authenticationRequired);
        await settle();
        expect(
          rig.sessions.failure,
          SessionCatalogFailure.authenticationRequired,
        );
        final sources = rig.sources.length;
        rig.sessions.recover();
        await settle();
        expect(rig.sources, hasLength(sources), reason: 'the user must act');
      },
    );

    test('a burst of changes collapses into one read', () async {
      final rig = await loaded();
      final source = rig.sources.single;
      final before = source.tasks.length;
      for (var i = 0; i < 5; i++) {
        rig.feed.emit(const SessionCatalogChanged());
      }
      await settle();
      expect(source.tasks, hasLength(before + 1), reason: 'one read, not five');
    });

    test('the list is behind after the feed drops', () async {
      final rig = await loaded();
      expect(rig.sessions.behind, isFalse);
      // The feed connects, then drops: only the drop makes the list behind.
      rig.feed.emit(const SessionCatalogConnection(true));
      await settle();
      expect(rig.sessions.behind, isFalse);
      rig.feed.emit(const SessionCatalogConnection(false));
      await settle();
      expect(rig.sessions.behind, isTrue);
    });

    test('disposing the controller releases the feed', () async {
      final rig = await loaded();
      final feed = rig.feed;
      expect(feed.closes, 0);
      rig.dispose();
      expect(feed.closes, 1);
    });

    test('a feed that is still opening is not opened twice', () async {
      final rig = CatalogRig();
      rig.feedGate = Completer<void>();
      await rig.save('a');
      await rig.sessions.initialize();
      await flush();
      final read = rig.sessions.selectProfile('profile_a');
      final source = rig.sources.single;
      source.respond([source.row('1')]);
      await read;
      await settle();
      // The feed is still opening: a second read must not open a second one.
      final second = rig.sessions.refresh();
      rig.sources.last.respond([rig.sources.last.row('1')]);
      await second;
      await settle();
      rig.feedGate!.complete();
      await settle();
      expect(
        rig.feeds,
        hasLength(1),
        reason: 'the acquisition is single-flight',
      );
    });

    test('a successful manual refresh clears the behind notice', () async {
      final rig = await loaded();
      final source = rig.sources.single;
      rig.feed.emit(const SessionCatalogChanged());
      await settle();
      source.fail(SessionCatalogFailure.connection);
      await settle();
      expect(rig.sessions.behind, isTrue);
      final read = rig.sessions.refresh();
      source.respond([source.row('1')]);
      await read;
      await settle();
      expect(rig.sessions.behind, isFalse);
    });

    test('without a feed the list stays pull-only', () async {
      final rig = CatalogRig(withFeed: false);
      await rig.save('a');
      await rig.sessions.initialize();
      await flush();
      final read = rig.sessions.selectProfile('profile_a');
      final source = rig.sources.single;
      source.respond([source.row('1')]);
      await read;
      await settle();
      expect(rig.sessions.sessions, hasLength(1));
      expect(rig.sessions.behind, isFalse);
    });
  });

  group('a session of another open project (#666)', () {
    var clock = DateTime.utc(2026, 12, 23, 12);
    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 20));

    /// The server's list shows /p while /q is open too, both read in this
    /// run; from here on the test answers every read.
    Future<(CatalogRig, CatalogSource, FakeActionSource)> open({
      bool withFeed = false,
    }) async {
      final actions = FakeActionSource();
      final rig = CatalogRig(
        actions: actions,
        withFeed: withFeed,
        now: () => clock,
      );
      addTearDown(rig.dispose);
      await rig.save('a');
      await rig.sessions.initialize();
      final read = rig.sessions.selectProfile('profile_a');
      final source = rig.sources.single;
      source.respond([
        source.row('p1', directory: '/p'),
        source.row('q1', directory: '/q'),
      ]);
      await read;
      rig.sessions
        ..setOpenDirectories(['/p', '/q'])
        ..setDirectory('/p');
      await settle();
      if (withFeed) {
        rig.feed.emit(const SessionCatalogConnection(true));
        await settle();
      }
      source.autoContexts = false;
      return (rig, source, actions);
    }

    int reads(CatalogSource source, String directory) => source.queries
        .where((query) => query.project?.canonicalDirectory == directory)
        .length;

    void answer(CatalogSource source, String directory, List<String> ids) {
      final last = source.queries.lastIndexWhere(
        (query) => query.project?.canonicalDirectory == directory,
      );
      source.tasks[last].completion.complete(
        Page(
          items: [for (final id in ids) source.row(id, directory: directory)],
        ),
      );
    }

    test('takes a command while the shown list is not current', () async {
      final (rig, source, actions) = await open(withFeed: true);
      final sessions = rig.sessions;
      final p1 = source.row('p1', directory: '/p');
      final q1 = source.row('q1', directory: '/q');
      expect(sessions.lists(q1.info.ref), isFalse);
      expect(sessions.rowCurrent(q1.info.ref), isTrue);
      expect(sessions.rowCurrent(p1.info.ref), isTrue);

      // A change waits for its re-read: only the shown rows may be outdated.
      rig.feed.emit(const SessionCatalogChanged());
      await Future<void>.value();
      expect(sessions.reconciling, isTrue);
      expect(await sessions.rename(p1, 'P'), SessionActionOutcome.unavailable);
      expect(actions.calls, isEmpty);
      expect(await sessions.rename(q1, 'Q'), SessionActionOutcome.accepted);
      expect(actions.targets, [q1.info.ref]);

      // The shown rows are previous results until their read answers.
      unawaited(sessions.refresh());
      expect(sessions.stale, isTrue);
      expect(sessions.rowCurrent(p1.info.ref), isFalse);
      expect(sessions.rowCurrent(q1.info.ref), isTrue);
      expect(await sessions.fork(p1), SessionActionOutcome.unavailable);
      expect(await sessions.fork(q1), SessionActionOutcome.accepted);
      expect(actions.calls, ['rename', 'fork']);
    });

    test('takes none on rows nothing vouches for', () async {
      final (rig, source, actions) = await open(withFeed: true);
      final sessions = rig.sessions;
      final q1 = source.row('q1', directory: '/q');
      final gone = source.row('gone', directory: '/q');
      expect(sessions.rowCurrent(gone.info.ref), isFalse);
      expect(await sessions.delete(gone), SessionActionOutcome.unavailable);

      final gate = rig.repository.credentialGate =
          Completer<EndpointCredential?>();
      final reload = rig.hosts.load();
      await flush();
      expect(rig.hosts.loading, isTrue);
      expect(sessions.rowCurrent(q1.info.ref), isFalse);
      expect(await sessions.delete(q1), SessionActionOutcome.unavailable);
      gate.complete(
        EndpointCredential(kind: EndpointAuthKind.password, secret: 'fake-a'),
      );
      await reload;
      expect(sessions.rowCurrent(q1.info.ref), isTrue);

      // Without the feed no row is known to be current.
      rig.feed.emit(const SessionCatalogConnection(false));
      await flush();
      expect(sessions.behind, isTrue);
      expect(sessions.rowCurrent(q1.info.ref), isFalse);
      expect(await sessions.delete(q1), SessionActionOutcome.unavailable);
      expect(actions.calls, isEmpty);
    });

    test('takes none on the rows of an earlier run', () async {
      final actions = FakeActionSource();
      final rig = CatalogRig(actions: actions, withFeed: false)
        ..kept = (source) => {
          '/q': [source.row('q1', directory: '/q')],
        };
      addTearDown(rig.dispose);
      await rig.save('a');
      await rig.sessions.initialize();
      final read = rig.sessions.selectProfile('profile_a');
      final source = rig.sources.single..autoContexts = false;
      source.respond([source.row('p1', directory: '/p')]);
      await read;
      rig.sessions
        ..setOpenDirectories(['/p', '/q'])
        ..setDirectory('/p');
      await settle();
      final q1 = source.row('q1', directory: '/q');
      expect(rig.sessions.findSession(q1.info.ref), isNotNull);
      expect(rig.sessions.rowCurrent(q1.info.ref), isFalse);
      expect(await rig.sessions.delete(q1), SessionActionOutcome.unavailable);
      expect(actions.calls, isEmpty);

      answer(source, '/q', ['q1']);
      await settle();
      expect(rig.sessions.rowCurrent(q1.info.ref), isTrue);
    });

    for (final outcome in const [
      SessionActionOutcome.accepted,
      SessionActionOutcome.uncertain,
      SessionActionOutcome.rejected,
    ]) {
      test('is read again once after a command ends ${outcome.name}', () async {
        final (rig, source, actions) = await open();
        actions.outcomes['delete'] = outcome;
        final p1 = source.row('p1', directory: '/p');
        final q1 = source.row('q1', directory: '/q');
        expect(await rig.sessions.delete(p1), outcome);
        await settle();
        expect(reads(source, '/q'), 0, reason: 'a shown row is not its own');

        expect(await rig.sessions.delete(q1), outcome);
        await settle();
        expect(reads(source, '/q'), 1);
        answer(source, '/q', const []);
        await settle();
        expect(rig.sessions.findSession(q1.info.ref), isNull);
        expect(reads(source, '/q'), 1);
      });
    }

    test(
      'takes no command after a lost answer until it is read again',
      () async {
        final (rig, source, actions) = await open();
        final sessions = rig.sessions;
        final q1 = source.row('q1', directory: '/q');
        // A pass that began before the command proves nothing about it.
        unawaited(sessions.refresh());
        await settle();
        expect(reads(source, '/q'), 1);
        actions.outcomes['fork'] = SessionActionOutcome.uncertain;
        expect(await sessions.fork(q1), SessionActionOutcome.uncertain);
        actions.outcomes.clear();
        answer(source, '/p', ['p1']);
        answer(source, '/q', ['q1']);
        await settle();
        expect(sessions.actionUncertain, isTrue);
        expect(await sessions.fork(q1), SessionActionOutcome.unavailable);
        expect(actions.calls, ['fork']);

        expect(reads(source, '/q'), 2);
        answer(source, '/q', ['q1', 'copy']);
        // The shown list answers the re-read the command asked for too.
        answer(source, '/p', ['p1']);
        await settle();
        expect(sessions.actionUncertain, isFalse);
        expect(await sessions.fork(q1), SessionActionOutcome.accepted);
      },
    );

    test(
      'a lost answer is settled by showing or closing its project',
      () async {
        for (final close in [false, true]) {
          final (rig, source, actions) = await open();
          final sessions = rig.sessions;
          final q1 = source.row('q1', directory: '/q');
          actions.outcomes['fork'] = SessionActionOutcome.uncertain;
          await sessions.fork(q1);
          await settle();
          answer(source, '/p', ['p1']);
          await settle();
          expect(sessions.actionUncertain, isTrue);
          if (close) {
            sessions.setOpenDirectories(['/p']);
          } else {
            sessions.setDirectory('/q');
            await settle();
            expect(sessions.actionUncertain, isTrue);
            answer(source, '/q', ['q1']);
            await settle();
          }
          expect(sessions.actionUncertain, isFalse);
        }
      },
    );

    test('is read again when its project is shown before a refusal', () async {
      final (rig, source, actions) = await open();
      actions.outcomes['rename'] = SessionActionOutcome.rejected;
      final gate = actions.answerGate = Completer<void>();
      final command = rig.sessions.rename(
        source.row('q1', directory: '/q'),
        'Q',
      );
      rig.sessions.setDirectory('/q');
      await settle();
      expect(reads(source, '/q'), 1, reason: 'the switch reads its head');
      answer(source, '/q', ['q1']);
      await settle();
      gate.complete();
      expect(await command, SessionActionOutcome.rejected);
      await settle();
      expect(reads(source, '/q'), 2);
    });

    test('is read again when the list left its project meanwhile', () async {
      final (rig, source, actions) = await open();
      actions.outcomes['rename'] = SessionActionOutcome.rejected;
      final gate = actions.answerGate = Completer<void>();
      final command = rig.sessions.rename(
        source.row('p1', directory: '/p'),
        'P',
      );
      rig.sessions.setDirectory('/q');
      await settle();
      answer(source, '/q', ['q1']);
      await settle();
      expect(reads(source, '/p'), 0);
      gate.complete();
      expect(await command, SessionActionOutcome.rejected);
      await settle();
      expect(reads(source, '/p'), 1);
    });

    test('a command of the server left behind reads nothing', () async {
      final (rig, _, actions) = await open();
      await rig.save('b');
      await rig.hosts.load();
      final a = rig.sources.single;
      final gate = actions.answerGate = Completer<void>();
      final command = rig.sessions.rename(a.row('q1', directory: '/q'), 'Q');
      rig.actions = FakeActionSource();
      final select = rig.sessions.selectProfile('profile_b');
      final b = rig.sources.last;
      b.respond([b.row('p1', directory: '/p'), b.row('q1', directory: '/q')]);
      await select;
      rig.sessions
        ..setOpenDirectories(['/p', '/q'])
        ..setDirectory('/p');
      await settle();
      final before = b.contextQueries.length;
      gate.complete();
      await command;
      await settle();
      expect(b.contextQueries, hasLength(before));
    });

    test('rows left before their re-read ended are read again', () async {
      final (rig, source, _) = await open();
      // Past the shortest interval between two passes.
      clock = clock.add(const Duration(minutes: 1));
      rig.sessions.setDirectory('/q');
      await settle();
      expect(reads(source, '/p'), 0, reason: 'its rows were current');
      expect(rig.sessions.stale, isTrue);
      // /q is left while its head is still being read.
      rig.sessions.setDirectory('/p');
      await settle();
      expect(reads(source, '/q'), 2);
    });
  });

  testWidgets('a failing head read waits twice as long each time', (
    tester,
  ) async {
    // The production interval: the waits are 4, 8 and 16 seconds.
    final rig = CatalogRig(
      withFeed: false,
      liveMinInterval: const Duration(seconds: 2),
    );
    await rig.save('a');
    await rig.sessions.initialize();
    await tester.pump();
    unawaited(rig.sessions.selectProfile('profile_a'));
    await tester.pump();
    final source = rig.sources.single;
    for (final wait in const [4, 8, 16]) {
      final reads = source.tasks.length;
      source.fail(SessionCatalogFailure.connection);
      await tester.pump();
      await tester.pump(Duration(seconds: wait - 1));
      expect(source.tasks, hasLength(reads), reason: 'not before $wait s');
      await tester.pump(const Duration(seconds: 1));
      expect(source.tasks, hasLength(reads + 1), reason: 'at $wait s');
    }
    source.respond([source.row('1')]);
    await tester.pump();
    expect(rig.sessions.failure, isNull);
    rig.dispose();
  });
}
