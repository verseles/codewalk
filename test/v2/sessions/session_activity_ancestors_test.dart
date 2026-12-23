import 'dart:async';

import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_activity.dart';
import 'package:codewalk/shared/sessions/session_catalog_changes.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 20));

SessionRef _ref(String id) => SessionRef(
  const HostId('profile_a'),
  const HarnessInstanceId('profile_a'),
  'ses_$id',
);

/// What a conversation shows of the sub-agents below it (#685).
void main() {
  final source = CatalogSource(profile('a'));
  SessionSummary row(String id, {String? parent, DateTime? archivedAt}) =>
      source.row(
        id,
        directory: '/work/a',
        parent: parent,
        archivedAt: archivedAt,
      );

  group('an activity rolled up', () {
    final rows = [
      row('root'),
      row('kid', parent: 'root'),
      row('grandkid', parent: 'kid'),
      row('other'),
    ];

    test('counts every session above, through one that is idle', () {
      final told = SessionActivity(
        running: {_ref('grandkid')},
        waiting: {_ref('kid')},
        directories: const {'/work/a'},
      );
      final shown = told.withAncestors(rows);
      expect(shown.running, {_ref('grandkid'), _ref('kid'), _ref('root')});
      expect(shown.waiting, {_ref('kid'), _ref('root')});
      expect(shown.directories, told.directories);
      expect(told.running, {_ref('grandkid')}, reason: 'the answer stays');
    });

    test('takes the parents the answer names', () {
      final shown = SessionActivity(
        running: {_ref('hidden')},
        parents: {_ref('hidden'): _ref('kid')},
      ).withAncestors(rows);
      expect(shown.running, {_ref('hidden'), _ref('kid'), _ref('root')});
      expect(shown.waiting, isNull, reason: 'unknown stays unknown');
    });

    test('a fork, an unknown parent and an archived child mark nothing', () {
      final fork = SessionSummary(
        info: SessionInfo(
          ref: _ref('fork'),
          title: 'fork',
          ownership: const OwnershipInfo.unknown(reason: 'test'),
          lineage: SessionLineage(fork: ForkLineage(_ref('root'))),
        ),
      );
      final running = {_ref('fork'), _ref('stray'), _ref('archived')};
      final shown = SessionActivity(running: running).withAncestors([
        ...rows,
        fork,
        row('archived', parent: 'root', archivedAt: DateTime.utc(2026)),
      ]);
      expect(shown.running, running);
    });

    test('a cycle ends', () {
      final shown = SessionActivity(
        running: {_ref('a')},
      ).withAncestors([row('a', parent: 'b'), row('b', parent: 'a')]);
      expect(shown.running, {_ref('a'), _ref('b')});
    });

    test('leaves out what an exception waits for, not a sibling', () {
      final both = SessionActivity(
        running: {_ref('kid')},
        waiting: {_ref('kid'), _ref('sibling')},
      );
      final all = [...rows, row('sibling', parent: 'root')];
      expect(both.withAncestors(all, except: {_ref('kid')}).waiting, {
        _ref('sibling'),
        _ref('root'),
      });
      final one = SessionActivity(
        running: {_ref('kid')},
        waiting: {_ref('kid')},
      ).withAncestors(all, except: {_ref('kid')});
      expect(one.waiting, isEmpty);
      expect(one.running, {_ref('kid'), _ref('root')});
    });

    test('leaves out what waits below an exception (#679)', () {
      final all = [...rows, row('sibling', parent: 'root')];
      final deep = SessionActivity(waiting: {_ref('grandkid')});
      for (final id in ['grandkid', 'kid', 'root']) {
        expect(
          deep.withAncestors(all, except: {_ref(id)}).waiting,
          isEmpty,
          reason: id,
        );
      }
      // One beside it still counts for the conversation above both.
      expect(
        SessionActivity(
          waiting: {_ref('grandkid'), _ref('sibling')},
        ).withAncestors(all, except: {_ref('kid')}).waiting,
        {_ref('sibling'), _ref('root')},
      );
      // A chain that is not known, or that closes, ends the climb.
      expect(
        SessionActivity(waiting: {_ref('stray'), _ref('a')})
            .withAncestors(
              [row('a', parent: 'b'), row('b', parent: 'a')],
              except: {_ref('kid')},
            )
            .waiting,
        {_ref('stray'), _ref('a'), _ref('b')},
      );
    });
  });

  group('the list', () {
    late CatalogRig rig;
    CatalogSource source() => rig.sources.single;
    SessionSummary held(String id) => rig.sessions.findSession(_ref(id))!;

    /// /work/a, shown, holds `root` and its `kid`, and /work/b, open too,
    /// `far` and its `farkid`.
    /// Waits for every read to end: a loaded machine takes longer than any
    /// fixed wait, and the list answers "unknown" until then.
    Future<void> settled() async {
      await _settle();
      final sessions = rig.sessions;
      for (var i = 0; i < 500; i++) {
        if (!(sessions.stale ||
            sessions.behind ||
            sessions.loading ||
            sessions.reconciling ||
            sessions.quietRefreshing ||
            // Only a read under way tells that an answer is still to come.
            // ignore: invalid_use_of_protected_member
            sessions.activityPending ||
            // ignore: invalid_use_of_protected_member
            sessions.activityReader.reading)) {
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    Future<void> open({
      SessionActivity activity = const SessionActivity(),
      FakeActionSource? actions,
    }) async {
      rig = CatalogRig(actions: actions);
      addTearDown(rig.dispose);
      await rig.save('a');
      await rig.sessions.initialize();
      await _settle();
      final read = rig.sessions.selectProfile('profile_a');
      final from = source()..activityAnswer = activity;
      from.respond([
        from.row('root', directory: '/work/a'),
        from.row('kid', directory: '/work/a', parent: 'root'),
        from.row('far', directory: '/work/b'),
        from.row('farkid', directory: '/work/b', parent: 'far'),
      ]);
      await read;
      rig.sessions
        ..setOpenDirectories(['/work/a', '/work/b'])
        ..setDirectory('/work/a');
      await settled();
    }

    Future<void> tell(SessionActivity activity) async {
      source().activityAnswer = activity;
      rig.feed.emit(const SessionActivityChanged());
      await settled();
    }

    test('marks a conversation until its last sub-agent ends', () async {
      final actions = FakeActionSource(
        viewStates: {_ref('kid').storageKey: SessionViewState.unread},
      );
      await open(
        actions: actions,
        activity: SessionActivity(
          running: {_ref('kid'), _ref('farkid')},
          waiting: {_ref('farkid')},
        ),
      );
      // Unread is the sub-agent's own.
      expect(rig.sessions.activityMarks(held('root')), [
        SessionActivityMark.running,
      ]);
      expect(rig.sessions.busy(held('root')), isTrue);
      expect(rig.sessions.waitsForUser(held('root')), isFalse);
      expect(rig.sessions.listMarks(held('far')), [
        SessionActivityMark.needsYou,
        SessionActivityMark.running,
      ]);
      expect(rig.sessions.waitsForUser(held('far')), isTrue);
      expect(
        rig.sessions.waitsForUser(held('far'), except: {_ref('farkid')}),
        isFalse,
      );
      expect(rig.sessions.waitsForUser(held('far')), isTrue);

      await tell(const SessionActivity(running: {}, waiting: {}));
      expect(rig.sessions.activityMarks(held('root')), isEmpty);
      expect(rig.sessions.busy(held('root')), isFalse);
      expect(rig.sessions.waitsForUser(held('far')), isFalse);
    });

    test('what waits below the one on screen marks nobody (#679)', () async {
      await open(activity: SessionActivity(waiting: {_ref('deep')}));
      source().reads.single.$2.completion.complete(
        source().row('deep', directory: '/work/b', parent: 'farkid'),
      );
      await _settle();
      final sessions = rig.sessions;
      expect(sessions.waitsForUser(held('far')), isTrue);
      for (final id in ['deep', 'farkid', 'far']) {
        expect(
          sessions.waitsForUser(held('far'), except: {_ref(id)}),
          isFalse,
          reason: id,
        );
      }
      expect(sessions.waitsForUser(held('far'), except: {_ref('kid')}), isTrue);
    });

    test('a sub-agent that loads later marks at once', () async {
      await open(activity: SessionActivity(running: {_ref('late')}));
      expect(rig.sessions.activityMarks(held('root')), isEmpty);
      final from = source()..autoContexts = false;
      from.activityGate = Completer<void>();
      rig.sessions.refresh().ignore();
      await _settle();
      final shown = from.queries.lastIndexWhere(
        (query) => query.project?.canonicalDirectory == '/work/a',
      );
      from.tasks[shown].completion.complete(
        Page(
          items: [
            from.row('root', directory: '/work/a'),
            from.row('late', directory: '/work/a', parent: 'root'),
          ],
        ),
      );
      await _settle();
      expect(rig.sessions.activityMarks(held('root')), [
        SessionActivityMark.running,
      ]);
      from.activityGate!.complete();
      await _settle();
    });

    test('one no row holds is read once and tells its parent', () async {
      await open(activity: SessionActivity(waiting: {_ref('deep')}));
      expect(rig.sessions.waitsForUser(held('far')), isFalse);
      final (ref, task) = source().reads.single;
      expect(ref, _ref('deep'));
      task.completion.complete(
        source().row('deep', directory: '/work/b', parent: 'far'),
      );
      await _settle();
      expect(rig.sessions.waitsForUser(held('far')), isTrue);
      // The parent it raised is not asked for.
      await tell(SessionActivity(waiting: {_ref('deep')}));
      expect(source().reads, hasLength(1));
    });

    test('one whose parent the answer names is not read', () async {
      await open();
      await tell(
        SessionActivity(
          waiting: {_ref('hidden')},
          parents: {_ref('hidden'): _ref('far')},
        ),
      );
      expect(source().reads, isEmpty);
      expect(rig.sessions.waitsForUser(held('far')), isTrue);
    });

    test('a main conversation no row holds is found, step by step', () async {
      await open(activity: SessionActivity(waiting: {_ref('deep')}));
      Future<void> answer(String id, {String? parent}) async {
        final (ref, task) = source().reads.last;
        expect(ref, _ref(id));
        task.completion.complete(
          source().row(id, directory: '/work/b', parent: parent),
        );
        await _settle();
      }

      List<SessionRef> told() => [
        for (final row in rig.sessions.unlistedWaiting('/work/b')) row.info.ref,
      ];
      await answer('deep', parent: 'middle');
      await answer('middle', parent: 'top');
      expect(told(), isEmpty);
      await answer('top');
      expect(told(), [_ref('top')]);
      expect(source().reads, hasLength(3));
      // They stay while it waits, unread again, and leave with it.
      await tell(SessionActivity(waiting: {_ref('deep')}));
      expect(told(), [_ref('top')]);
      expect(source().reads, hasLength(3));
      await tell(const SessionActivity(waiting: {}));
      expect(told(), isEmpty);
      expect(rig.sessions.knownRow(_ref('top')), isNull);
    });

    test('only the main one is read where the answer names the rest', () async {
      await open(
        activity: SessionActivity(
          waiting: {_ref('deep')},
          parents: {_ref('deep'): _ref('middle'), _ref('middle'): _ref('top')},
        ),
      );
      final (ref, task) = source().reads.single;
      expect(ref, _ref('top'));
      task.completion.complete(source().row('top', directory: '/work/b'));
      await _settle();
      final row = rig.sessions.unlistedWaiting('/work/b').single;
      expect(row.info.ref, _ref('top'));
      expect(source().reads, hasLength(1));
    });

    group('a project waits (#687)', () {
      Future<void> answer(String id, SessionSummary? row) async {
        final (ref, task) = source().reads.last;
        expect(ref, _ref(id));
        if (row == null) {
          task.completion.completeError(
            const SessionCatalogException(SessionCatalogFailure.connection),
          );
        } else {
          task.completion.complete(row);
        }
        await _settle();
      }

      test('for a sub-agent, unless a row or the screen shows it', () async {
        await open(activity: SessionActivity(waiting: {_ref('farkid')}));
        final sessions = rig.sessions;
        expect(sessions.projectWaits('/work/b'), isTrue);
        expect(sessions.projectWaits('/work/a'), isFalse);
        for (final id in ['far', 'farkid']) {
          expect(
            sessions.projectWaits('/work/b', onScreen: _ref(id)),
            isFalse,
            reason: id,
          );
        }
        expect(
          sessions.projectWaits('/work/b', marked: {_ref('far')}),
          isFalse,
          reason: 'a visible row marks it',
        );
        expect(
          sessions.projectWaits('/work/b', marked: {_ref('root')}),
          isTrue,
        );
        await tell(const SessionActivity(waiting: {}));
        expect(sessions.projectWaits('/work/b'), isFalse);
      });

      test('while the session above is not known, and not once it is '
          'archived', () async {
        await open(activity: SessionActivity(waiting: {_ref('deep')}));
        await answer(
          'deep',
          source().row('deep', directory: '/work/b', parent: 'top'),
        );
        expect(source().reads, hasLength(2), reason: 'top is read, once');
        expect(rig.sessions.projectWaits('/work/b'), isTrue);
        await answer(
          'top',
          source().row(
            'top',
            directory: '/work/b',
            archivedAt: DateTime.utc(2026),
          ),
        );
        expect(rig.sessions.projectWaits('/work/b'), isFalse);
        await tell(SessionActivity(waiting: {_ref('deep')}));
        expect(rig.sessions.projectWaits('/work/b'), isFalse);
        expect(source().reads, hasLength(2));
      });

      test('when the session above could not be read', () async {
        await open(activity: SessionActivity(waiting: {_ref('deep')}));
        await answer(
          'deep',
          source().row('deep', directory: '/work/b', parent: 'top'),
        );
        await answer('top', null);
        expect(rig.sessions.projectWaits('/work/b'), isTrue);
      });

      test('for a sub-agent the answer names, with no row of its own '
          'loaded', () async {
        await open(
          activity: SessionActivity(
            waiting: {_ref('hidden')},
            parents: {_ref('hidden'): _ref('top')},
          ),
        );
        expect(rig.sessions.projectWaits('/work/b'), isFalse);
        await answer('top', source().row('top', directory: '/work/b'));
        expect(rig.sessions.projectWaits('/work/b'), isTrue);
      });

      test('only while its pending lists answer and the feed holds', () async {
        await open(
          activity: SessionActivity(
            waiting: {_ref('far')},
            directories: const {'/work/a'},
          ),
        );
        expect(rig.sessions.projectWaits('/work/b'), isFalse);
        // An open view tells it where a harness keeps no such lists.
        expect(
          rig.sessions.projectWaits(
            '/work/b',
            live: (ref) => ref == _ref('far')
                ? const ExecutionState(
                    kind: OpenValue.known(ExecutionKind.waitingForApproval),
                  )
                : null,
          ),
          isTrue,
        );
        await tell(SessionActivity(waiting: {_ref('far')}));
        expect(rig.sessions.projectWaits('/work/b'), isTrue);
        rig.feed
          ..emit(const SessionCatalogConnection(true))
          ..emit(const SessionCatalogConnection(false));
        await _settle();
        expect(rig.sessions.projectWaits('/work/b'), isFalse);
      });
    });

    test('nobody is idle while a waiting row is read or was not', () async {
      await open(
        activity: SessionActivity(running: const {}, waiting: {_ref('deep')}),
      );
      expect(rig.sessions.busy(held('far')), isNull);
      source().reads.single.$2.completion.completeError(
        const SessionCatalogException(SessionCatalogFailure.connection),
      );
      await _settle();
      expect(rig.sessions.busy(held('far')), isNull);
      await tell(SessionActivity(running: const {}, waiting: {_ref('deep')}));
      source().reads.last.$2.completion.complete(
        source().row('deep', directory: '/work/b', parent: 'far'),
      );
      await _settle();
      expect(rig.sessions.busy(held('far')), isTrue);
      expect(rig.sessions.busy(held('root')), isFalse);
    });

    test('an answer asked before a drop is not told after it', () async {
      await open();
      rig.feed.emit(const SessionCatalogConnection(true));
      await _settle();
      final from = source();
      final old = from.activityGate = Completer<void>();
      from.activityAnswer = SessionActivity(running: {_ref('kid')});
      rig.feed.emit(const SessionActivityChanged());
      await _settle();
      rig.feed.emit(const SessionCatalogConnection(false));
      await _settle();
      // The answer is what it was when asked; the next read waits.
      final next = from.activityGate = Completer<void>();
      rig.feed.emit(const SessionCatalogConnection(true));
      await _settle();
      old.complete();
      await _settle();
      expect(rig.sessions.behind, isFalse);
      expect(rig.sessions.activityMarks(held('root')), isEmpty);
      next.complete();
      await _settle();
      expect(rig.sessions.activityMarks(held('root')), [
        SessionActivityMark.running,
      ]);
    });

    test('nothing from before a drop shows after it', () async {
      await open(
        activity: SessionActivity(
          running: {_ref('kid')},
          waiting: {_ref('kid')},
        ),
      );
      rig.feed.emit(const SessionCatalogConnection(true));
      await _settle();
      expect(rig.sessions.activityMarks(held('root')), hasLength(2));
      rig.feed.emit(const SessionCatalogConnection(false));
      await _settle();
      expect(rig.sessions.activityMarks(held('root')), isEmpty);

      final gate = source().activityGate = Completer<void>();
      source().activityAnswer = const SessionActivity(running: {}, waiting: {});
      rig.feed.emit(const SessionCatalogConnection(true));
      await _settle();
      // The rows are current again; the activity is not known yet.
      expect(rig.sessions.behind, isFalse);
      for (final id in ['root', 'kid']) {
        expect(rig.sessions.activityMarks(held(id)), isEmpty);
        expect(rig.sessions.waitsForUser(held(id)), isFalse);
        expect(rig.sessions.busy(held(id)), isNull);
      }
      gate.complete();
      await _settle();
      expect(rig.sessions.busy(held('root')), isFalse);
    });
  });
}
