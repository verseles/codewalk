import 'dart:async';

import 'package:codewalk/app/app_dependencies.dart';
import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/sessions/session_live_page.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_activity.dart';
import 'package:codewalk/shared/sessions/session_catalog_changes.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_core/codewalk_core.dart' as core show Page;
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../hosts/fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';
import 'workspace_support.dart';

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 20));

final _idle = DateTime.utc(2026, 10, 22, 1);

SessionRef _ref(String id) => SessionRef(
  const HostId('profile_a'),
  const HarnessInstanceId('profile_a'),
  'ses_$id',
);

/// The rows of one profile: `one` and `two` in /work/a, `three` in /work/b.
List<SessionSummary> _rows(CatalogSource source, {DateTime? idle}) => [
  source.row(
    'one',
    directory: '/work/a',
    view: SessionViewMarker(idleAt: idle ?? _idle),
  ),
  source.row('two', directory: '/work/a'),
  source.row('three', directory: '/work/b'),
];

/// A list of [_rows] whose activity reads answer [activity].
Future<CatalogRig> _loaded({
  SessionActivity activity = const SessionActivity(),
  FakeActionSource? actions,
}) async {
  final rig = CatalogRig(actions: actions);
  addTearDown(rig.dispose);
  await rig.save('a');
  await rig.sessions.initialize();
  await _settle();
  final read = rig.sessions.selectProfile('profile_a');
  final source = rig.sources.single;
  source.activityAnswer = activity;
  source.respond(_rows(source));
  await read;
  await _settle();
  await _answer(rig);
  return rig;
}

/// Answers the rows read in flight, if any, with [_rows].
Future<void> _answer(CatalogRig rig, {DateTime? idle}) async {
  final source = rig.sources.single;
  if (source.tasks.isNotEmpty && !source.tasks.last.completion.isCompleted) {
    source.respond(_rows(source, idle: idle));
    await _settle();
  }
}

SessionSummary _row(CatalogRig rig, String id) =>
    rig.sessions.sessions.firstWhere((row) => row.info.ref == _ref(id));

List<SessionActivityMark> _marks(CatalogRig rig, String id) =>
    rig.sessions.activityMarks(_row(rig, id));

/// The projects /work/a, which the list shows, and /work/b, both open (#668).
/// [three] is the execution the row of /work/b tells.
Future<CatalogRig> _projects({
  SessionActivity activity = const SessionActivity(),
  ExecutionState? three,
  DateTime Function()? now,
  FakeActionSource? actions,
}) async {
  final rig = CatalogRig(now: now, actions: actions);
  addTearDown(rig.dispose);
  await rig.save('a');
  await rig.sessions.initialize();
  await _settle();
  final read = rig.sessions.selectProfile('profile_a');
  final source = rig.sources.single;
  source.activityAnswer = activity;
  final rows = _rows(source);
  source.respond([
    ...rows.take(2),
    SessionSummary(
      info: rows.last.info,
      updatedAt: rows.last.updatedAt,
      execution: three,
    ),
  ]);
  await read;
  rig.sessions
    ..setOpenDirectories(['/work/b', '/work/a'])
    ..setDirectory('/work/a');
  await _settle();
  return rig;
}

SessionSummary _other(CatalogRig rig) =>
    rig.sessions.contextRows('/work/b')!.single;

const _waitingForInput = ExecutionState(
  kind: OpenValue.known(ExecutionKind.waitingForInput),
);

FakeActionSource _unreadOne() => FakeActionSource(
  viewStates: {_ref('one').storageKey: SessionViewState.unread},
);

void main() {
  group('the activity of the rows', () {
    test('unknown pending requests do not prove an idle session', () async {
      final rig = await _loaded(activity: const SessionActivity(running: {}));
      expect(rig.sessions.busy(_row(rig, 'one')), isNull);
    });

    test('only the observed directory can be known idle', () async {
      final rig = await _loaded(
        activity: const SessionActivity(running: {}, waiting: {}),
      );
      expect(rig.sessions.busy(_row(rig, 'one')), isFalse);
      expect(rig.sessions.busy(_row(rig, 'three')), isNull);
    });

    test('activity being refreshed cannot establish idleness', () async {
      final rig = await _loaded(
        activity: const SessionActivity(running: {}, waiting: {}),
      );
      final gate = rig.sources.single.activityGate = Completer<void>();
      rig.feed.emit(const SessionActivityChanged());
      await _settle();
      expect(rig.sessions.busy(_row(rig, 'one')), isNull);
      gate.complete();
      await _settle();
      expect(rig.sessions.busy(_row(rig, 'one')), isFalse);
    });

    test('a pending catalog refresh cannot establish idleness', () async {
      final rig = await _loaded(
        activity: const SessionActivity(running: {}, waiting: {}),
      );
      rig.feed.emit(const SessionCatalogChanged());
      await _settle();
      expect(rig.sessions.busy(_row(rig, 'one')), isNull);
      await _answer(rig);
    });

    test('each mark comes from its own observed source', () async {
      final rig = await _loaded(
        actions: _unreadOne(),
        activity: SessionActivity(
          running: {_ref('two'), _ref('three')},
          waiting: {_ref('one'), _ref('three')},
        ),
      );
      // The open group is /work/a: its pending lists were read.
      expect(rig.sources.single.activityRequests.last, {'/work/a'});
      expect(_marks(rig, 'one'), [
        SessionActivityMark.needsYou,
        SessionActivityMark.unread,
      ]);
      expect(_marks(rig, 'two'), [SessionActivityMark.running]);
      // The pending lists of /work/b were not read: no needs-you there.
      expect(_marks(rig, 'three'), [SessionActivityMark.running]);
    });

    test('a part that was not read adds no mark', () async {
      final rig = await _loaded();
      for (final id in ['one', 'two', 'three']) {
        expect(_marks(rig, id), isEmpty);
      }
    });

    test('an activity signal re-reads only the activity', () async {
      final rig = await _loaded();
      final source = rig.sources.single;
      final rows = source.tasks.length;
      final reads = source.activityRequests.length;
      source.activityAnswer = SessionActivity(running: {_ref('two')});
      for (var i = 0; i < 5; i++) {
        rig.feed.emit(const SessionActivityChanged());
      }
      await _settle();
      expect(source.tasks, hasLength(rows), reason: 'the rows are not re-read');
      expect(
        source.activityRequests,
        hasLength(reads + 1),
        reason: 'a burst is one read',
      );
      expect(_marks(rig, 'two'), [SessionActivityMark.running]);
    });

    test('a read that fails drops what the last one observed', () async {
      final rig = await _loaded(
        activity: SessionActivity(running: {_ref('two')}),
      );
      expect(_marks(rig, 'two'), [SessionActivityMark.running]);
      rig.sources.single.activityAnswer = const SessionActivity();
      rig.feed.emit(const SessionActivityChanged());
      await _settle();
      expect(_marks(rig, 'two'), isEmpty);
    });

    test('a list behind the endpoint claims no activity', () async {
      final rig = await _loaded(
        actions: _unreadOne(),
        activity: SessionActivity(
          running: {_ref('two')},
          waiting: {_ref('one')},
        ),
      );
      rig.feed.emit(const SessionCatalogChanged());
      await _settle();
      rig.sources.single.fail(SessionCatalogFailure.connection);
      await _settle();
      expect(rig.sessions.behind, isTrue);
      expect(_marks(rig, 'two'), isEmpty);
      // The unread marker is the row's own.
      expect(_marks(rig, 'one'), [SessionActivityMark.unread]);
    });

    test('the rows of a live re-read do not wait for the activity', () async {
      final rig = await _loaded();
      final source = rig.sources.single;
      final gate = source.activityGate = Completer<void>();
      rig.feed.emit(const SessionCatalogChanged());
      await _settle();
      source.respond([..._rows(source), source.row('four')]);
      await _settle();
      expect(rig.sessions.quietRefreshing, isFalse);
      expect(rig.sessions.sessions, hasLength(4));
      gate.complete();
      await _settle();
    });

    test('a read of a profile that was left yields to the new one', () async {
      final rig = CatalogRig(withFeed: false);
      addTearDown(rig.dispose);
      await rig.save('a');
      await rig.save('b');
      await rig.sessions.initialize();
      await _settle();
      final first = rig.sessions.selectProfile('profile_a');
      final left = rig.sources.single;
      final gate = left.activityGate = Completer<void>();
      left.respond(_rows(left));
      await first;
      await _settle();
      expect(left.activityRequests, hasLength(1), reason: 'held open');
      final second = rig.sessions.selectProfile('profile_b');
      final source = rig.sources.last;
      final row = source.row('four', directory: '/work/b');
      source.activityAnswer = SessionActivity(running: {row.info.ref});
      source.respond([row]);
      await second;
      await _settle();
      expect(source.activityRequests, isEmpty, reason: 'one read at a time');
      gate.complete();
      await _settle();
      expect(source.activityRequests, [
        {'/work/b'},
      ]);
      expect(rig.sessions.activityMarks(rig.sessions.sessions.single), [
        SessionActivityMark.running,
      ]);
    });

    test('another group reads its own pending lists', () async {
      final rig = await _loaded(
        activity: SessionActivity(waiting: {_ref('three')}),
      );
      expect(_marks(rig, 'three'), isEmpty);
      rig.sessions.selectProject(_row(rig, 'three').info.project);
      await _settle();
      expect(rig.sources.single.activityRequests.last, {'/work/b'});
      expect(_marks(rig, 'three'), [SessionActivityMark.needsYou]);
    });
  });

  group('a session of any open project that waits for the user (#668)', () {
    test('is read with the shown project first', () async {
      final rig = await _projects(
        activity: SessionActivity(running: const {}, waiting: {_ref('three')}),
      );
      expect(rig.sources.single.activityRequests.last.toList(), [
        '/work/a',
        '/work/b',
      ]);
      expect(rig.sessions.activityMarks(_other(rig)), [
        SessionActivityMark.needsYou,
      ]);
      expect(rig.sessions.waitsForUser(_other(rig)), isTrue);
      expect(rig.sessions.waitsForUser(_row(rig, 'one')), isFalse);
      expect(rig.sessions.busy(_other(rig)), isTrue);
      expect(rig.sessions.busy(_row(rig, 'one')), isFalse);
    });

    test('stays unknown where the pending lists did not answer', () async {
      final rig = await _projects(
        activity: SessionActivity(
          running: const {},
          directories: const {'/work/a'},
          waiting: {_ref('three')},
        ),
      );
      expect(rig.sessions.waitsForUser(_other(rig)), isFalse);
      expect(rig.sessions.busy(_other(rig)), isNull);
      expect(rig.sessions.busy(_row(rig, 'one')), isFalse);
    });

    test('stays flagged while a project switch reads', () async {
      final rig = await _projects(
        activity: SessionActivity(waiting: {_ref('one'), _ref('three')}),
      );
      final one = _row(rig, 'one');
      final source = rig.sources.single..autoContexts = false;
      rig.sessions.setDirectory('/work/b');
      await _settle();
      expect(rig.sessions.loading, isTrue);
      expect(rig.sessions.waitsForUser(one), isTrue);
      expect(rig.sessions.waitsForUser(_row(rig, 'three')), isTrue);
      // The marks of a list that is not current stay off, as before.
      expect(rig.sessions.activityMarks(_row(rig, 'three')), isEmpty);

      // A read that failed proves nothing, its retries included.
      source.fail(SessionCatalogFailure.connection);
      await _settle();
      expect(rig.sessions.readFailing, isTrue);
      expect(rig.sessions.waitsForUser(one), isFalse);
      expect(rig.sessions.waitsForUser(_row(rig, 'three')), isFalse);
    });

    test('a dropped feed proves nothing', () async {
      final rig = await _projects(
        activity: SessionActivity(waiting: {_ref('three')}),
      );
      rig.sources.single.autoContexts = false;
      rig.feed.emit(const SessionCatalogConnection(true));
      rig.feed.emit(const SessionCatalogConnection(false));
      await _settle();
      expect(rig.sessions.behind, isTrue);
      expect(rig.sessions.waitsForUser(_other(rig)), isFalse);
    });

    test('its own row tells only where nothing else does', () async {
      final rig = await _projects(
        three: _waitingForInput,
        activity: const SessionActivity(running: {}),
      );
      // A project not shown: its rows are not told by the shown list.
      expect(rig.sessions.waitsForUser(_other(rig)), isFalse);
      expect(
        rig.sessions.waitsForUser(_other(rig), live: _waitingForInput),
        isTrue,
      );
      rig.sessions.setDirectory('/work/b');
      await _settle();
      final shown = _row(rig, 'three');
      expect(rig.sessions.waitsForUser(shown), isTrue);
      // An open view goes before the row.
      expect(
        rig.sessions.waitsForUser(
          shown,
          live: const ExecutionState(kind: OpenValue.known(ExecutionKind.idle)),
        ),
        isFalse,
      );

      // Answered elsewhere: only the activity is read again, so the row still
      // says that it waits.
      final source = rig.sources.single
        ..activityAnswer = const SessionActivity(running: {}, waiting: {});
      final reads = source.contextQueries.length;
      rig.feed.emit(const SessionActivityChanged());
      await _settle();
      expect(source.contextQueries, hasLength(reads));
      expect(_row(rig, 'three').execution, _waitingForInput);
      expect(rig.sessions.waitsForUser(_row(rig, 'three')), isFalse);
    });

    for (final drop in [true, false]) {
      final when = drop ? 'a dropped feed' : 'a failed read';
      test('its own row says nothing after $when', () async {
        final rig = await _projects(three: _waitingForInput);
        rig.sessions.setDirectory('/work/b');
        await _settle();
        expect(rig.sessions.waitsForUser(_row(rig, 'three')), isTrue);
        final source = rig.sources.single..autoContexts = false;
        if (drop) {
          rig.feed.emit(const SessionCatalogConnection(true));
          rig.feed.emit(const SessionCatalogConnection(false));
          await _settle();
          expect(rig.sessions.behind, isTrue);
        } else {
          rig.sessions.refresh().ignore();
          await _settle();
          // Reading again is not a failure.
          expect(rig.sessions.waitsForUser(_row(rig, 'three')), isTrue);
          // The other project is read again too: only the shown list fails.
          final shown = source.queries.lastIndexWhere(
            (query) => query.project?.canonicalDirectory == '/work/b',
          );
          source.tasks[shown].completion.completeError(
            const SessionCatalogException(SessionCatalogFailure.connection),
          );
          await _settle();
          expect(rig.sessions.readFailing, isTrue);
        }
        expect(rig.sessions.waitsForUser(_row(rig, 'three')), isFalse);
      });
    }

    test('one no row holds is read once and told while it waits', () async {
      final rig = await _projects();
      final source = rig.sources.single;
      final rows = source.contextQueries.length;
      Future<void> answer(Set<SessionRef> waiting) async {
        source.activityAnswer = SessionActivity(waiting: waiting);
        rig.feed.emit(const SessionActivityChanged());
        await _settle();
      }

      List<SessionRef> told(String directory) => [
        for (final row in rig.sessions.unlistedWaiting(directory)) row.info.ref,
      ];
      final waiting = {
        for (final id in ['three', 'deep', 'kid', 'closed', 'gone', 'lost'])
          _ref(id),
      };
      await answer(waiting);
      // The loaded one is not asked for.
      expect({
        for (final (ref, _) in source.reads) ref,
      }, {...waiting}..remove(_ref('three')));
      ReadTask read(String id) =>
          source.reads.lastWhere((read) => read.$1 == _ref(id)).$2;
      read(
        'deep',
      ).completion.complete(source.row('deep', directory: '/work/b'));
      read('kid').completion.complete(
        source.row('kid', directory: '/work/b', parent: 'three'),
      );
      read(
        'closed',
      ).completion.complete(source.row('closed', directory: '/work/closed'));
      read('gone').completion.completeError(
        const SessionCatalogException(SessionCatalogFailure.notFound),
      );
      read('lost').completion.completeError(
        const SessionCatalogException(SessionCatalogFailure.connection),
      );
      await _settle();
      expect(told('/work/b'), [_ref('deep')]);
      expect(told('/work/a'), isEmpty);
      expect(rig.sessions.knownRow(_ref('deep')), isNotNull);

      // Only the read that failed is made again.
      await answer(waiting);
      expect(source.reads, hasLength(6));
      expect(source.reads.last.$1, _ref('lost'));
      await answer(const {});
      expect(told('/work/b'), isEmpty);
      expect(source.contextQueries, hasLength(rows), reason: 'no page read');
    });

    test('one a newer page pushes out is read on its own', () async {
      final rig = await _projects();
      final source = rig.sources.single
        ..activityAnswer = SessionActivity(waiting: {_ref('three')})
        ..autoContexts = false;
      rig.sessions.refresh().ignore();
      await _settle();
      Future<void> answer(String directory, List<SessionSummary> rows) async {
        final last = source.queries.lastIndexWhere(
          (query) => query.project?.canonicalDirectory == directory,
        );
        source.tasks[last].completion.complete(core.Page(items: rows));
        await _settle();
      }

      // The activity answers first, while the old rows still hold it.
      await answer('/work/a', _rows(source).take(2).toList());
      expect(source.reads, isEmpty);
      await answer('/work/b', [source.row('newer', directory: '/work/b')]);
      expect(source.reads.single.$1, _ref('three'));
      source.reads.single.$2.completion.complete(_rows(source).last);
      await _settle();
      expect(
        rig.sessions.unlistedWaiting('/work/b').single.info.ref,
        _ref('three'),
      );
    });

    test('one read on its own takes commands, then is read again', () async {
      final actions = FakeActionSource();
      final rig = await _projects(
        actions: actions,
        activity: SessionActivity(waiting: {_ref('deep')}),
      );
      final source = rig.sources.single;
      final deep = source.row('deep', directory: '/work/b');
      expect(rig.sessions.rowCurrent(_ref('deep')), isFalse, reason: 'no row');
      source.reads.single.$2.completion.complete(deep);
      await _settle();
      expect(rig.sessions.rowCurrent(_ref('deep')), isTrue);
      expect(
        await rig.sessions.rename(deep, 'New'),
        SessionActionOutcome.accepted,
      );
      await _settle();
      expect(source.reads, hasLength(2));
      source.reads.last.$2.completion.complete(
        source.row('deep', title: 'New', directory: '/work/b'),
      );
      await _settle();
      expect(rig.sessions.knownRow(_ref('deep'))!.info.title, 'New');

      // The same gates as any other row.
      source.autoContexts = false;
      rig.feed.emit(const SessionCatalogConnection(true));
      rig.feed.emit(const SessionCatalogConnection(false));
      await _settle();
      expect(rig.sessions.behind, isTrue);
      expect(rig.sessions.rowCurrent(_ref('deep')), isFalse);
    });

    test('one that waits again later is read anew', () async {
      final rig = await _projects();
      final source = rig.sources.single;
      Future<void> answer(Set<SessionRef> waiting) async {
        source.activityAnswer = SessionActivity(waiting: waiting);
        rig.feed.emit(const SessionActivityChanged());
        await _settle();
      }

      await answer({_ref('deep')});
      source.reads.single.$2.completion.complete(
        source.row('deep', title: 'Old', directory: '/work/b'),
      );
      await _settle();
      await answer(const {});
      expect(rig.sessions.knownRow(_ref('deep')), isNull);
      await answer({_ref('deep')});
      expect(source.reads, hasLength(2));
    });

    test('one whose read a refused login cut is read after it', () async {
      final rig = await _projects(
        activity: SessionActivity(waiting: {_ref('deep')}),
      );
      final left = rig.sources.single..autoContexts = false;
      expect(left.reads, hasLength(1));
      rig.sessions.refresh().ignore();
      await _settle();
      final shown = left.queries.lastIndexWhere(
        (query) => query.project?.canonicalDirectory == '/work/a',
      );
      left.tasks[shown].completion.completeError(
        const SessionCatalogException(
          SessionCatalogFailure.authenticationRequired,
        ),
      );
      await _settle();
      expect(
        rig.sessions.failure,
        SessionCatalogFailure.authenticationRequired,
      );

      rig.sessions.refresh().ignore();
      await _settle();
      final source = rig.sources.last;
      expect(source, isNot(same(left)));
      source.activityAnswer = SessionActivity(waiting: {_ref('deep')});
      await rig.sessions.refresh();
      await _settle();
      expect(source.reads.map((read) => read.$1), [_ref('deep')]);
    });

    test('at most twenty are read at once, the others after them', () async {
      final rig = await _projects();
      final source = rig.sources.single;
      final waiting = {for (var i = 0; i < 30; i++) _ref('deep$i')};
      final gate = source.activityGate = Completer<void>();
      source
        ..activityShown = SessionActivity(waiting: waiting)
        ..activityAnswer = SessionActivity(waiting: waiting);
      rig.feed.emit(const SessionActivityChanged());
      await _settle();
      expect(source.reads, isEmpty, reason: 'the others still answer');
      gate.complete();
      await _settle();
      expect(source.reads, hasLength(20));
      rig.feed.emit(const SessionActivityChanged());
      await _settle();
      expect(source.reads, hasLength(20));

      void answer(int index) {
        final (ref, task) = source.reads[index];
        final id = ref.nativeId.substring(4);
        task.completion.complete(source.row(id, directory: '/work/b'));
      }

      // One that fails gives its place and waits for the next answer.
      source.reads.first.$2.completion.completeError(
        const SessionCatalogException(SessionCatalogFailure.connection),
      );
      for (var i = 1; i < 20; i++) {
        answer(i);
      }
      await _settle();
      expect(source.reads, hasLength(30));
      expect({for (final (ref, _) in source.reads) ref}, waiting);
      for (var i = 20; i < 30; i++) {
        answer(i);
      }
      await _settle();
      expect(source.reads, hasLength(30));
      expect(rig.sessions.unlistedWaiting('/work/b'), hasLength(29));
    });
  });

  group('the unread mark of the shown session', () {
    test('is marked viewed once per idle transition', () async {
      final actions = _unreadOne();
      final rig = await _loaded(actions: actions);
      final key = _ref('one').storageKey;
      expect(actions.viewed, isEmpty, reason: 'nothing is shown yet');
      rig.sessions.showing(_ref('one'));
      await _settle();
      expect(actions.viewed, [(key, _idle)]);
      // The accepted view is observed by a re-read; the same transition is
      // never sent again.
      await _answer(rig);
      rig.sessions.showing(_ref('one'));
      await _settle();
      expect(actions.viewed, hasLength(1));
      // The session went idle again while it is shown.
      final later = _idle.add(const Duration(minutes: 5));
      rig.feed.emit(const SessionCatalogChanged());
      await _settle();
      await _answer(rig, idle: later);
      expect(actions.viewed, [(key, _idle), (key, later)]);
    });

    test('a session that is no longer shown is not marked', () async {
      final actions = _unreadOne();
      final rig = await _loaded(actions: actions);
      rig.sessions.showing(_ref('two'));
      await _settle();
      expect(actions.viewed, isEmpty, reason: 'the shown row is not unread');
      rig.sessions.showing(_ref('one'));
      rig.sessions.leave(_ref('one'));
      await _settle();
      await _answer(rig);
      final later = _idle.add(const Duration(minutes: 5));
      rig.feed.emit(const SessionCatalogChanged());
      await _settle();
      await _answer(rig, idle: later);
      expect(actions.viewed.map((view) => view.$2), [_idle]);
    });

    test('a refused view keeps the mark and says nothing', () async {
      final actions = _unreadOne()
        ..outcomes['markViewed'] = SessionActionOutcome.rejected;
      final rig = await _loaded(actions: actions);
      rig.sessions.showing(_ref('one'));
      await _settle();
      expect(actions.viewed, hasLength(1));
      expect(rig.sessions.actionFailure, isNull);
      expect(_marks(rig, 'one'), [SessionActivityMark.unread]);
      // The next read of the same transition does not send it again.
      rig.feed.emit(const SessionCatalogChanged());
      await _settle();
      await _answer(rig);
      expect(actions.viewed, hasLength(1));
    });

    test('nothing is sent before the endpoint version is verified', () async {
      final actions = FakeActionSource(
        endpointSupport: const SessionActionSupport(
          SessionActionReason.versionUnverified,
        ),
        viewStates: {_ref('one').storageKey: SessionViewState.unread},
      );
      final rig = await _loaded(actions: actions);
      rig.sessions.showing(_ref('one'));
      await _settle();
      expect(actions.viewed, isEmpty);
    });
  });

  group('the sidebar', () {
    late FakeActionSource actions;
    late LiveDirectory directory;

    Future<(AppDependencies, V2Localizations, CatalogSource)> open(
      WidgetTester tester, {
      String link = '/sessions',
      Size size = const Size(1280, 800),
      Locale? locale,
      double scale = 1,
      SessionActivity activity = const SessionActivity(),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final rig = CatalogRig();
      addTearDown(rig.dispose);
      await rig.save('a');
      actions = _unreadOne();
      directory = LiveDirectory();
      final dependencies = createAppDependencies(
        initialLink: Uri.parse(link),
        profileRepository: rig.repository,
        endpointProber: FakeProber(),
        sessionCatalogFactory: rig.create,
        sessionLiveDirectory: () => directory,
        sessionActionFactory: (profile, credential) => actions,
      );
      if (locale != null) dependencies.preferences.setLocale(locale);
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(scale),
          ),
          child: CodeWalkV2Bootstrap(dependencies: dependencies),
        ),
      );
      // A spinner never settles.
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      // The single saved server opens on its own; a compact window shows
      // its list in the drawer.
      await showSessionList(tester);
      final source = rig.sources.single;
      source.activityAnswer = activity;
      // The read, then the catch-up read that follows the feed's opening.
      for (var read = 0; read < 2; read++) {
        if (!source.tasks.last.completion.isCompleted) {
          source.respond(_rows(source));
        }
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }
      return (dependencies, dependencies.localizations.current, source);
    }

    /// Waits for the next rows read, past the list's debounce and cooldown,
    /// and answers it with [_rows]. The cooldown runs on the wall clock, so
    /// the wait is a real one.
    Future<void> reread(
      WidgetTester tester,
      CatalogSource source, {
      DateTime? idle,
    }) async {
      for (var i = 0; i < 5 && source.tasks.last.completion.isCompleted; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 700)),
        );
        await tester.pump(const Duration(milliseconds: 400));
      }
      source.respond(_rows(source, idle: idle));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    final all = SessionActivity(running: {_ref('one')}, waiting: {_ref('one')});

    testWidgets('each mark shows its label, and an unknown row shows none', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final (_, l10n, _) = await open(tester, activity: all);
      final one = _ref('one').storageKey;
      final two = _ref('two').storageKey;
      // One icon before the title, for the mark that asks most (#614).
      expect(find.byKey(ValueKey('session-needs-you-$one')), findsOneWidget);
      expect(find.byKey(ValueKey('session-running-$one')), findsNothing);
      expect(find.byKey(ValueKey('session-unread-$one')), findsNothing);
      for (final mark in ['needs-you', 'running', 'unread']) {
        expect(find.byKey(ValueKey('session-$mark-$two')), findsNothing);
      }
      // A screen reader hears every mark.
      for (final label in [
        l10n.liveNeedsYou,
        l10n.liveRunning,
        l10n.sessionsActionUnread,
      ]) {
        expect(
          find.bySemanticsLabel(RegExp(RegExp.escape(label))),
          findsWidgets,
        );
      }
      // No harness name is shown while one harness exists.
      expect(find.textContaining('OpenCode'), findsNothing);
      semantics.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    });

    for (final (name, size, locale, scale) in const [
      ('compact rtl', Size(390, 844), Locale('ar'), 1.0),
      ('wide rtl', Size(1280, 800), Locale('ar'), 1.0),
      ('compact 2x', Size(390, 844), Locale('en'), 2.0),
      ('narrow pane 2x', Size(600, 800), Locale('ru'), 2.0),
      ('wide 2x', Size(1280, 800), Locale('en'), 2.0),
    ]) {
      testWidgets('the marks fit without overflow, $name', (tester) async {
        await open(
          tester,
          size: size,
          locale: locale,
          scale: scale,
          activity: all,
        );
        final one = _ref('one').storageKey;
        // The attention notice can put this lazy row below the viewport.
        await tester.scrollUntilVisible(
          find.byKey(ValueKey('session-needs-you-$one')),
          120,
          scrollable: find
              .ancestor(
                of: find.byKey(const ValueKey('sessions-profile')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(
          find.byKey(ValueKey('session-needs-you-$one'), skipOffstage: false),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    testWidgets('opening an unread session clears its mark', (tester) async {
      final (_, _, source) = await open(tester, link: '/s/profile_a/ses_one');
      final key = _ref('one').storageKey;
      expect(find.byType(SessionLivePage), findsOneWidget);
      expect(actions.viewed, [(key, _idle)]);
      // The endpoint saw the view: the next read reports the row as read.
      actions.viewStates[key] = SessionViewState.read;
      await reread(tester, source);
      expect(find.byKey(ValueKey('session-unread-$key')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a session that goes idle in the background stays unread', (
      tester,
    ) async {
      final (_, _, source) = await open(tester, link: '/s/profile_a/ses_one');
      final key = _ref('one').storageKey;
      expect(actions.viewed, hasLength(1));
      await reread(tester, source);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      final later = _idle.add(const Duration(minutes: 5));
      directory.feeds.last.emit(const SessionCatalogChanged());
      await reread(tester, source, idle: later);
      expect(actions.viewed, hasLength(1), reason: 'the app is not seen');
      expect(find.byKey(ValueKey('session-unread-$key')), findsOneWidget);
      // Back in the foreground, the shown session is seen.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 100));
      expect(actions.viewed.last, (key, later));
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a window without focus sees nothing, a phone\'s shade does', (
      tester,
    ) async {
      final (_, _, source) = await open(tester, link: '/s/profile_a/ses_one');
      final key = _ref('one').storageKey;
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      final later = _idle.add(const Duration(minutes: 5));
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      directory.feeds.last.emit(const SessionCatalogChanged());
      await reread(tester, source, idle: later);
      final blurred = actions.viewed.length;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 100));
      debugDefaultTargetPlatformOverride = null;
      expect(blurred, 1);
      expect(actions.viewed.last, (key, later));

      final last = later.add(const Duration(minutes: 5));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      directory.feeds.last.emit(const SessionCatalogChanged());
      await reread(tester, source, idle: last);
      expect(actions.viewed.last, (key, last));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
