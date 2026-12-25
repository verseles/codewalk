import 'dart:async';

import 'package:codewalk/platform/sessions/session_mute_store.dart';
import 'package:codewalk/shared/attention/attention.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_activity.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../sessions/fakes.dart';
import 'attention_fakes.dart';

SessionRef _ref(String id) => SessionRef(
  const HostId('profile_a'),
  const HarnessInstanceId('profile_a'),
  'ses_$id',
);

SessionAsk _listed(SessionRef asker, String id) => SessionAsk(
  InteractionKind.permission,
  request: askOf(asker, id),
  directory: AttentionRig.work,
);

WorkItem _work(SessionRef parent, SessionRef child, WorkStatus status) =>
    WorkItem(
      id: WorkId(child.nativeId),
      owner: SessionOwner(child, origin: parent),
      child: child,
      parent: parent,
      status: OpenValue.known(status),
      completionScope: const OpenValue.known(CompletionScope.child),
    );

void main() {
  Future<AttentionRig> start(
    WidgetTester tester, {
    FakeNoticePort? port,
    List<SessionSummary> Function(AttentionRig rig)? rows,
    SessionActivity? activity,
  }) async {
    final rig = AttentionRig(tester, port: port);
    addTearDown(rig.dispose);
    await rig.start(
      rows ?? (rig) => [rig.row('one'), rig.row('two')],
      activity:
          activity ?? const SessionActivity(running: {}, waiting: {}, asks: {}),
    );
    return rig;
  }

  testWidgets('a request of a conversation that is not open notifies once', (
    tester,
  ) async {
    final rig = await start(tester);
    final one = _ref('one');
    await rig.activity(
      asks: {
        one: [_listed(one, 'per_1')],
      },
    );
    await rig.wait();
    final notice = rig.port.shown.single;
    expect(notice.kind, AttentionKind.approval);
    expect(notice.title, 'Title of one');
    expect(notice.body, 'Needs your approval');
    expect(notice.route, '/s/profile_a/ses_one');
    expect(notice.sound, isTrue);
    expect(rig.attention.pending.values.single.request!.id.value, 'per_1');

    // The location fails and answers again: the same request.
    await rig.activity(directories: {'/elsewhere'});
    await rig.wait();
    expect(rig.port.onScreen, hasLength(1));
    await rig.activity(
      asks: {
        one: [_listed(one, 'per_1')],
      },
    );
    await rig.wait();
    expect(rig.port.shown, hasLength(1));

    // A tap opens the conversation and answers nothing.
    rig.port.tap(notice);
    expect(rig.opened, ['/s/profile_a/ses_one']);
    rig.attention.locationChanged('/s/profile_a/ses_one');
    await rig.wait(1);
    expect(rig.port.onScreen, isEmpty);
    expect(rig.attention.pending, hasLength(1));
  });

  testWidgets('a request in a worktree comes and goes with its project', (
    tester,
  ) async {
    final rig = await start(tester);
    rig.catalog.sessions.families.replace({
      AttentionRig.work: SessionFamily(
        projectId: 'p1',
        checkouts: const ['/t/one'],
      ),
    });
    await rig.wait(1);
    final one = _ref('one');
    const read = {AttentionRig.work, '/t/one'};
    await rig.activity(
      directories: read,
      asks: {
        one: [
          SessionAsk(
            InteractionKind.permission,
            request: askOf(one, 'per_1'),
            directory: '/t/one',
          ),
        ],
      },
    );
    await rig.wait();
    expect(rig.port.onScreen, hasLength(1));
    // Answered on another device: only the worktree's own list tells.
    await rig.activity(directories: {AttentionRig.work});
    await rig.wait();
    expect(rig.port.onScreen, hasLength(1));
    await rig.activity(directories: read);
    await rig.wait();
    expect(rig.port.onScreen, isEmpty);
  });

  testWidgets('what waited at the start is silent, and so is Auto-approve', (
    tester,
  ) async {
    final one = _ref('one');
    final rig = await start(
      tester,
      activity: SessionActivity(
        running: const {},
        waiting: {one},
        asks: {
          one: [_listed(one, 'per_0')],
        },
      ),
    );
    await rig.wait();
    expect(rig.port.shown, isEmpty);

    final handle = await rig.open(rig.row('two'));
    rig.show(handle, asks: [askOf(handle.session, 'per_1')]);
    await rig.wait(1);
    rig.show(handle);
    await rig.wait(5);
    expect(rig.port.shown, isEmpty);
  });

  testWidgets('focus decides: shown, behind, blurred and on Android', (
    tester,
  ) async {
    final rig = await start(tester);
    final handle = await rig.open(rig.row('one'));
    rig.attention.locationChanged('/s/profile_a/ses_one');
    var turn = 0;
    final items = <TimelineItem>[];
    Future<int> end() async {
      final before = rig.port.shown.length;
      rig.show(handle, items: items, execution: running);
      await rig.wait(1);
      items.add(outcomeOf(handle.session, 'out_${turn++}'));
      rig.show(handle, items: [...items]);
      await rig.wait();
      return rig.port.shown.length - before;
    }

    expect(await end(), 0, reason: 'in front of the user');
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    rig.attention.lifecycle(AppLifecycleState.inactive);
    final blurred = await end();
    debugDefaultTargetPlatformOverride = null;
    expect(blurred, 1, reason: 'a window without focus');
    // Focus back on the conversation takes it away.
    rig.attention.lifecycle(AppLifecycleState.resumed);
    await rig.wait(1);
    expect(rig.port.onScreen, isEmpty);
    rig.attention.lifecycle(AppLifecycleState.hidden);
    expect(await end(), 1);
    rig.attention
      ..lifecycle(AppLifecycleState.resumed)
      ..locationChanged('/s/profile_a/ses_two');
    expect(await end(), 1, reason: 'another conversation is in front');
    // Tests run as Android: the notification shade is open over it.
    rig.attention
      ..locationChanged('/s/profile_a/ses_one')
      ..lifecycle(AppLifecycleState.inactive);
    expect(await end(), 0);
  });

  testWidgets('each end says how the turn ended', (tester) async {
    final rig = await start(tester);
    final handle = await rig.open(rig.row('one'));
    rig.show(handle, execution: running);
    await rig.wait(1);
    final failed = outcomeOf(handle.session, 'a', kind: OutcomeKind.failed);
    rig.show(handle, items: [failed]);
    await rig.wait();
    expect(rig.port.shown.single.body, 'Stopped with an error');
    // A new turn takes it back; one the user interrupts says nothing.
    rig.show(handle, items: [failed], execution: running);
    await rig.wait(1);
    expect(rig.port.onScreen, isEmpty);
    final stopped = outcomeOf(
      handle.session,
      'b',
      kind: OutcomeKind.interrupted,
    );
    rig.show(handle, items: [failed, stopped]);
    await rig.wait();
    expect(rig.port.shown, hasLength(1));
  });

  testWidgets('a row tells an end that no view shows', (tester) async {
    final rig = await start(
      tester,
      rows: (rig) => [rig.row('one', idleMinute: 1), rig.row('two')],
    );
    rig.unread(rig.row('one'));
    await rig.rows([rig.row('one', idleMinute: 2), rig.row('two')]);
    await rig.wait(4);
    expect(rig.port.shown.single.body, 'Finished');
    // Read on another device.
    rig.unread(rig.row('one'), SessionViewState.read);
    await rig.rows([rig.row('one', idleMinute: 2), rig.row('two')]);
    await rig.wait();
    expect(rig.port.onScreen, isEmpty);
  });

  testWidgets('a turn whose end only the activity tells notifies once (#729)', (
    tester,
  ) async {
    final rig = await start(
      tester,
      rows: (rig) => [
        rig.row('one', idleMinute: null),
        rig.row('two', idleMinute: null),
      ],
    );
    final (one, two) = (_ref('one'), _ref('two'));
    await rig.activity(running: {one, two});
    await rig.wait();
    expect(rig.port.shown, isEmpty);
    final ends = {
      one: (at: DateTime.utc(2026, 2), outcome: SessionOutcome.succeeded),
      two: (at: DateTime.utc(2026, 2), outcome: SessionOutcome.interrupted),
    };
    await rig.activity(ends: ends);
    await rig.wait();
    expect(rig.port.shown.single.kind, AttentionKind.finished);
    await rig.activity(ends: ends);
    await rig.wait();
    expect(rig.port.shown, hasLength(1));
    await rig.activity(
      ends: {one: (at: DateTime.utc(2026, 3), outcome: SessionOutcome.failed)},
    );
    await rig.wait();
    expect(rig.port.shown.last.kind, AttentionKind.failed);
  });

  testWidgets('a finished conversation waits for its sub-agents', (
    tester,
  ) async {
    final rig = await start(tester);
    final handle = await rig.open(rig.row('one'));
    final child = _ref('child');
    rig.show(handle, execution: running);
    await rig.wait(1);
    final ended = [outcomeOf(handle.session, 'a')];
    rig.show(
      handle,
      items: ended,
      work: [_work(handle.session, child, WorkStatus.running)],
    );
    await rig.wait(6);
    expect(rig.port.shown, isEmpty);

    // A deeper one runs still, which only the server's list tells.
    final deeper = _ref('deeper');
    await rig.activity(running: {deeper});
    rig.show(
      handle,
      items: ended,
      work: [_work(handle.session, child, WorkStatus.completed)],
    );
    await rig.wait(4);
    expect(rig.port.shown, isEmpty);
    final (ref, read) = rig.source.reads.last;
    expect(ref, deeper);
    read.completion.complete(rig.row('deeper', parent: 'child'));
    await rig.wait(1);
    rig.source.reads.last.$2.completion.complete(
      rig.row('child', parent: 'one'),
    );
    await rig.wait(6);
    expect(rig.port.shown, isEmpty);
    await rig.activity();
    await rig.wait(4);
    expect(rig.port.shown.single.kind, AttentionKind.finished);
  });

  testWidgets('a sub-agent\'s request leads to where it is answered', (
    tester,
  ) async {
    final rig = await start(tester);
    final one = _ref('one');
    final child = _ref('child');
    final deeper = _ref('deeper');
    final handle = await rig.open(rig.row('one'));
    rig.show(
      handle,
      work: [_work(one, child, WorkStatus.running)],
      asks: [askOf(child, 'per_1', origin: one)],
    );
    await rig.wait();
    expect(rig.port.shown.single.route, '/s/profile_a/ses_one');
    expect(rig.port.shown.single.title, 'Title of one');

    // The list names one that no view holds: its parents are read.
    await rig.activity(
      asks: {
        deeper: [_listed(deeper, 'per_2')],
      },
    );
    await rig.wait(5);
    expect(rig.port.shown, hasLength(1), reason: 'the parent is not known');
    for (final (ref, read) in [...rig.source.reads]) {
      if (ref == deeper && !read.completion.isCompleted) {
        read.completion.complete(rig.row('deeper', parent: 'child'));
      }
    }
    await rig.wait(1);
    expect(rig.port.shown.last.title, 'Title of one');
    expect(rig.port.shown.last.route, '/s/profile_a/ses_deeper');
    // The page of the one that asks shows it; the conversation's does not.
    rig.attention.locationChanged('/s/profile_a/ses_one');
    await rig.wait(1);
    expect(rig.port.onScreen.values.single.route, '/s/profile_a/ses_deeper');
    rig.attention.locationChanged('/s/profile_a/ses_deeper');
    await rig.wait(1);
    expect(rig.port.onScreen, isEmpty);
  });

  testWidgets('a deeper one leads to the open conversation that shows it '
      '(#679)', (tester) async {
    final rig = await start(tester);
    final one = _ref('one');
    final child = _ref('child');
    final deeper = _ref('deeper');
    // The conversation between them is open too, and was opened last.
    final top = await rig.open(rig.row('one'));
    final middle = await rig.open(rig.row('child', parent: 'one'));
    rig
      ..show(top, asks: [askOf(deeper, 'per_1', origin: one)])
      ..show(middle, asks: [askOf(deeper, 'per_1', origin: child)]);
    await rig.wait();
    expect(rig.port.shown.single.route, '/s/profile_a/ses_one');
    expect(rig.port.shown.single.title, 'Title of one');

    // Every page that shows it has it in front of the user.
    for (final (i, page) in [one, child, deeper].indexed) {
      rig.attention.locationChanged('/s/profile_a/${page.nativeId}');
      final id = 'per_front_$i';
      rig
        ..show(top, asks: [askOf(deeper, id, origin: one)])
        ..show(middle, asks: [askOf(deeper, id, origin: child)]);
      await rig.wait(4);
      expect(rig.port.shown, hasLength(1), reason: page.nativeId);
      expect(rig.port.onScreen, isEmpty, reason: page.nativeId);
    }
  });

  testWidgets('one shown above keeps its own place once that view is gone '
      '(#679)', (tester) async {
    final rig = await start(tester);
    final one = _ref('one');
    final child = _ref('child');
    final deeper = _ref('deeper');
    final handle = await rig.open(rig.row('one'));
    rig.show(
      handle,
      work: [_work(one, child, WorkStatus.running)],
      asks: [askOf(deeper, 'per_1', origin: one)],
    );
    await rig.wait();
    expect(rig.port.shown.single.route, '/s/profile_a/ses_one');
    rig.show(handle, phase: SessionLivePhase.degraded, stale: true);
    await rig.wait();
    // Its next request reaches the list only.
    await rig.activity(
      asks: {
        deeper: [_listed(deeper, 'per_2')],
      },
    );
    await rig.wait(5);
    for (final (id, parent) in [('deeper', 'child'), ('child', 'one')]) {
      for (final (ref, read) in [...rig.source.reads]) {
        if (ref == _ref(id) && !read.completion.isCompleted) {
          read.completion.complete(rig.row(id, parent: parent));
        }
      }
      await rig.wait(1);
    }
    expect(rig.port.shown, hasLength(2));
    expect(rig.port.shown.last.route, '/s/profile_a/ses_deeper');
    // The conversation does not show it, so its page does not silence it.
    rig.attention.locationChanged('/s/profile_a/ses_one');
    await rig.wait(1);
    expect(rig.port.onScreen, isNotEmpty);
  });

  testWidgets('a sub-agent its conversation already shows leads there', (
    tester,
  ) async {
    final rig = await start(tester);
    final child = _ref('child');
    final handle = await rig.open(rig.row('one'));
    rig.show(
      handle,
      work: [_work(handle.session, child, WorkStatus.running)],
      asks: [askOf(child, 'per_1', origin: handle.session, title: 'git push')],
    );
    await rig.wait();
    expect(rig.port.shown.single.route, '/s/profile_a/ses_one');
    expect(rig.port.shown.single.body, 'Needs your approval: git push');
    rig.attention.locationChanged('/s/profile_a/ses_one');
    await rig.wait(1);
    expect(rig.port.onScreen, isEmpty);
  });

  testWidgets('a sub-agent the activity names asks once, for its parent', (
    tester,
  ) async {
    final rig = await start(tester);
    final one = _ref('one');
    final child = _ref('child');
    await rig.activity(
      running: {child},
      parents: {child: one},
      asks: {
        child: [const SessionAsk(InteractionKind.permission)],
      },
    );
    await rig.wait(5);
    expect(rig.port.shown.single.title, 'Title of one');
    expect(rig.port.shown.single.route, '/s/profile_a/ses_one');
    expect(rig.attention.pending.values.single.asker, child);
    expect(
      rig.attention.pending.values.single.directory,
      AttentionRig.work,
      reason: 'it leaves with the project',
    );
    expect(rig.attention.isSubagent(child), isTrue);
  });

  testWidgets('one that cannot be read waits while a conversation is muted', (
    tester,
  ) async {
    final rig = await start(tester);
    final one = _ref('one');
    final lost = _ref('lost');
    await rig.attention.setMuted(one, muted: true);
    await rig.activity(
      asks: {
        lost: [_listed(lost, 'per_1')],
      },
    );
    Iterable<ReadTask> open() => [
      for (final (ref, read) in rig.source.reads)
        if (ref == lost && !read.completion.isCompleted) read,
    ];
    Future<void> fail() async {
      for (final read in open()) {
        read.completion.completeError(
          const SessionCatalogException(SessionCatalogFailure.connection),
        );
      }
      await rig.wait(5);
    }

    await fail();
    await fail();
    expect(rig.port.shown, isEmpty);
    expect(open(), isEmpty);
    // Nothing else happens, and it is read again after the pause.
    await rig.wait(61);
    expect(open(), hasLength(1));
    open().single.completion.complete(rig.row('lost', parent: 'one'));
    await rig.wait(5);
    expect(rig.port.shown, isEmpty);
  });

  testWidgets('one that cannot be read asks for itself', (tester) async {
    final rig = await start(tester);
    final lost = _ref('lost');
    await rig.activity(
      asks: {
        lost: [_listed(lost, 'per_1')],
      },
    );
    for (final (_, read) in rig.source.reads) {
      read.completion.completeError(
        const SessionCatalogException(SessionCatalogFailure.connection),
      );
    }
    await rig.wait();
    expect(rig.port.shown.single.title, 'Untitled session');
    expect(rig.port.shown.single.route, '/s/profile_a/ses_lost');
  });

  testWidgets('a conversation outside the rows read keeps its notification', (
    tester,
  ) async {
    final rig = await start(tester);
    final one = _ref('one');
    await rig.activity(
      asks: {
        one: [_listed(one, 'per_1')],
      },
    );
    await rig.wait();
    expect(rig.port.onScreen, hasLength(1));
    // A whole list without it says it is gone.
    await rig.rows([rig.row('two')]);
    await rig.wait();
    expect(rig.port.onScreen, isEmpty);
  });

  testWidgets('kinds turned off or silent, and nothing is replayed', (
    tester,
  ) async {
    final rig = await start(tester);
    final one = _ref('one');
    rig.preferences
      ..setAttentionMode(AttentionKind.approval, AttentionMode.off)
      ..setAttentionMode(AttentionKind.question, AttentionMode.silent);
    final asks = [
      _listed(one, 'per_1'),
      SessionAsk(
        InteractionKind.form,
        request: askOf(one, 'frm_1', kind: InteractionKind.form),
        directory: AttentionRig.work,
      ),
    ];
    await rig.activity(asks: {one: asks});
    await rig.wait();
    expect(rig.port.shown.single.kind, AttentionKind.question);
    expect(rig.port.shown.single.sound, isFalse);
    rig.preferences.setAttentionMode(
      AttentionKind.approval,
      AttentionMode.sound,
    );
    await rig.wait();
    expect(rig.port.shown, hasLength(1));
    rig.preferences.setAttentionMode(AttentionKind.question, AttentionMode.off);
    await rig.wait();
    expect(rig.port.onScreen, isEmpty);
  });

  testWidgets('an open view adds what it asks; a list never does', (
    tester,
  ) async {
    final rig = await start(tester);
    final two = _ref('two');
    final handle = await rig.open(rig.row('one'));
    rig.show(handle, asks: [askOf(handle.session, 'per_1', title: 'git push')]);
    await rig.activity(
      asks: {
        two: [_listed(two, 'per_2')],
      },
    );
    await rig.wait();
    expect(
      {for (final notice in rig.port.shown) notice.title: notice.body},
      {
        'Title of one': 'Needs your approval: git push',
        'Title of two': 'Needs your approval',
      },
    );
  });

  testWidgets('Hide content takes the shown away and names nothing after', (
    tester,
  ) async {
    final rig = await start(tester);
    final handle = await rig.open(rig.row('one'));
    final first = askOf(handle.session, 'per_1', title: 'git push');
    rig.show(handle, asks: [first]);
    await rig.wait();
    expect(rig.port.onScreen, hasLength(1));
    rig.preferences.setAttentionHideContent(true);
    await rig.wait();
    expect(rig.port.onScreen, isEmpty);
    expect(rig.port.shown, hasLength(1), reason: 'the shown one is over');
    rig.show(
      handle,
      asks: [
        first,
        askOf(handle.session, 'per_2', title: 'rm'),
      ],
    );
    await rig.wait();
    final hidden = rig.port.onScreen.values.single;
    expect(hidden.title, 'CodeWalk');
    expect(hidden.body, 'A conversation needs your approval');
    expect(hidden.route, '/s/profile_a/ses_one');
    // Turned off again, it replays nothing.
    rig.preferences.setAttentionHideContent(false);
    await rig.wait();
    expect(rig.port.shown, hasLength(2));
  });

  testWidgets('a muted conversation and its sub-agents stay quiet', (
    tester,
  ) async {
    final rig = await start(
      tester,
      rows: (rig) => [rig.row('one', idleMinute: 1), rig.row('two')],
    );
    final one = _ref('one');
    final two = _ref('two');
    final child = _ref('child');
    await rig.activity(
      asks: {
        one: [_listed(one, 'per_1')],
      },
    );
    await rig.wait();
    expect(rig.port.onScreen, hasLength(1));
    expect(await rig.attention.setMuted(one, muted: true), isTrue);
    await rig.wait(1);
    expect(rig.port.onScreen, isEmpty);

    // Its sub-agent, whose parent only a read tells, and another one's end.
    rig.unread(rig.row('one'));
    await rig.rows([rig.row('one', idleMinute: 2), rig.row('two')]);
    await rig.activity(
      asks: {
        one: [_listed(one, 'per_1')],
        child: [_listed(child, 'per_2')],
        two: [_listed(two, 'per_3')],
      },
    );
    await rig.wait(1);
    for (final (ref, read) in rig.source.reads) {
      if (ref == child && !read.completion.isCompleted) {
        read.completion.complete(rig.row('child', parent: 'one'));
      }
    }
    await rig.wait(6);
    expect(rig.port.shown.skip(1).single.title, 'Title of two');

    // Nothing is repeated once it may notify again; what is new does.
    await rig.attention.setMuted(one, muted: false);
    await rig.wait();
    expect(rig.port.shown, hasLength(2));
    await rig.activity(
      asks: {
        one: [_listed(one, 'per_4')],
        two: [_listed(two, 'per_3')],
      },
    );
    await rig.wait();
    expect(rig.port.shown.last.title, 'Title of one');
  });

  testWidgets('a deletion and a removed server take their choices along', (
    tester,
  ) async {
    final rig = await start(tester);
    final one = _ref('one');
    const other = SessionRef(
      HostId('profile_b'),
      HarnessInstanceId('profile_b'),
      'ses_x',
    );
    await rig.attention.setMuted(other, muted: true);
    await rig.activity(
      asks: {
        one: [_listed(one, 'per_1')],
      },
    );
    await rig.wait();
    expect(rig.port.onScreen, hasLength(1));
    // Taken away although the lists still hold it.
    await rig.attention.forget(one);
    await rig.wait(1);
    expect(rig.port.onScreen, isEmpty);

    await rig.catalog.hosts.remove(profile('b'));
    await rig.wait(1);
    expect(rig.attention.isMuted(other), isFalse);
  });

  testWidgets('the permission is asked once, at the first turn seen running', (
    tester,
  ) async {
    final port = FakeNoticePort(
      surface: AttentionSurface.android,
      state: AttentionPermission.askable,
    )..answer = AttentionPermission.denied;
    final rig = await start(tester, port: port);
    expect(port.asked, 0);
    final handle = await rig.open(rig.row('one'));
    expect(port.asked, 0);
    rig.attention.lifecycle(AppLifecycleState.hidden);
    rig.show(handle, execution: running);
    await rig.wait();
    expect(port.asked, 0, reason: 'nobody is there to answer');
    rig.attention.lifecycle(AppLifecycleState.resumed);
    await rig.wait(1);
    expect(port.asked, 1);
    expect(rig.attention.permission, AttentionPermission.denied);
    expect(rig.preferences.attentionAsked, isTrue);

    // Refused: what comes is dropped, and nobody is asked again.
    rig.show(handle, items: [outcomeOf(handle.session, 'a')]);
    await rig.wait();
    port.state = AttentionPermission.askable;
    await rig.attention.refreshPermission();
    rig.show(handle, execution: running);
    await rig.wait();
    expect(port.asked, 1);
    expect(port.shown, isEmpty);
    expect(rig.attention.permission, AttentionPermission.denied);
  });

  testWidgets('a permission already given is never asked for', (tester) async {
    final rig = await start(tester);
    final handle = await rig.open(rig.row('one'));
    rig.show(handle, execution: running);
    await rig.wait();
    expect(rig.port.asked, 0);
  });

  testWidgets('one due while nobody can answer the question waits for it', (
    tester,
  ) async {
    final port = FakeNoticePort(
      surface: AttentionSurface.android,
      state: AttentionPermission.askable,
    );
    final rig = await start(tester, port: port);
    final one = _ref('one');
    final two = _ref('two');
    rig.attention.lifecycle(AppLifecycleState.hidden);
    await rig.activity(
      asks: {
        one: [_listed(one, 'per_1')],
        two: [_listed(two, 'per_2')],
      },
    );
    await rig.wait(5);
    // One of them is answered meanwhile.
    await rig.activity(
      asks: {
        one: [_listed(one, 'per_1')],
      },
    );
    await rig.wait();
    expect(port.asked, 0);
    rig.attention.lifecycle(AppLifecycleState.resumed);
    await rig.wait(1);
    expect(port.asked, 1);
    expect(port.shown.single.title, 'Title of one');
  });

  testWidgets('the first one due asks, and shows once allowed', (tester) async {
    final port = FakeNoticePort(
      surface: AttentionSurface.macOS,
      state: AttentionPermission.askable,
    );
    final rig = await start(tester, port: port);
    final one = _ref('one');
    await rig.activity(
      asks: {
        one: [_listed(one, 'per_1')],
      },
    );
    await rig.wait();
    expect(port.asked, 1);
    expect(port.shown, hasLength(1));
  });

  testWidgets('another server withdraws all, and an old view tells nothing', (
    tester,
  ) async {
    final rig = await start(tester);
    final handle = await rig.open(rig.row('one'));
    rig.show(handle, asks: [askOf(handle.session, 'per_1')]);
    await rig.wait();
    expect(rig.port.onScreen, hasLength(1));
    final old = rig.source;
    unawaited(rig.catalog.sessions.selectProfile('profile_b'));
    await rig.wait(1);
    expect(rig.port.onScreen, isEmpty);
    expect(rig.source, isNot(same(old)));
    rig.show(
      handle,
      asks: [askOf(handle.session, 'per_1'), askOf(handle.session, 'per_2')],
    );
    await rig.wait();
    expect(rig.port.shown, hasLength(1));
  });

  testWidgets('a stale or failed view, and a grace, claim nothing new', (
    tester,
  ) async {
    final rig = await start(tester);
    final handle = await rig.open(rig.row('one'));
    rig.show(handle, execution: running);
    await rig.wait(1);
    final ended = [outcomeOf(handle.session, 'a')];
    rig.show(
      handle,
      items: ended,
      stale: true,
      phase: SessionLivePhase.reconnecting,
    );
    await rig.wait();
    expect(rig.port.shown, isEmpty);
    // It ran when the stream broke: the reconnect tells that it ended.
    rig.show(handle, items: ended);
    await rig.wait();
    expect(rig.port.shown, hasLength(1));

    rig.show(handle, items: ended, execution: running);
    rig.health
      ..setForeground(false)
      ..setForeground(true);
    rig.show(handle, items: [...ended, outcomeOf(handle.session, 'b')]);
    await rig.wait(9);
    expect(rig.port.shown, hasLength(1));
  });

  testWidgets('a short return silences nothing that comes after it', (
    tester,
  ) async {
    final rig = await start(tester);
    final one = _ref('one');
    rig.health
      ..setForeground(false)
      ..setForeground(true);
    await rig.wait(1);
    rig.health.setForeground(false);
    rig.attention.lifecycle(AppLifecycleState.hidden);
    await rig.activity(
      asks: {
        one: [_listed(one, 'per_1')],
      },
    );
    await rig.wait();
    expect(rig.port.shown, hasLength(1));
  });

  testWidgets('a view that degraded leaves its conversation to the lists', (
    tester,
  ) async {
    final rig = await start(tester);
    final one = _ref('one');
    final handle = await rig.open(rig.row('one'));
    rig.show(handle, phase: SessionLivePhase.degraded, stale: true);
    await rig.activity(
      asks: {
        one: [_listed(one, 'per_1')],
      },
    );
    await rig.wait();
    expect(rig.port.shown, hasLength(1));
    // Back again: only what it asks anew is told.
    rig.show(handle, asks: [askOf(one, 'per_1'), askOf(one, 'per_2')]);
    await rig.wait();
    expect(rig.port.shown, hasLength(2));
  });

  testWidgets('nothing shows before the mutes could be read', (tester) async {
    final rig = AttentionRig(tester);
    addTearDown(rig.dispose);
    final one = _ref('one');
    await SessionMuteStore(store: rig.metadata).set(one, muted: true);
    rig.backend.failReadOf = SessionMuteStore.key;
    await rig.start((rig) => [rig.row('one'), rig.row('two')]);
    await rig.activity(
      asks: {
        one: [_listed(one, 'per_1')],
        _ref('two'): [_listed(_ref('two'), 'per_2')],
      },
    );
    await rig.wait(5);
    expect(rig.port.shown, isEmpty);
    rig.backend.failReadOf = null;
    await rig.wait(16);
    expect(rig.port.shown.single.title, 'Title of two');
  });

  testWidgets('a system that refuses never reaches the app', (tester) async {
    final rig = await start(tester);
    final one = _ref('one');
    rig.port
      ..failShow = true
      ..state = AttentionPermission.unavailable;
    await rig.activity(
      asks: {
        one: [_listed(one, 'per_1')],
      },
    );
    await rig.wait();
    expect(tester.takeException(), isNull);
    expect(rig.attention.available, isFalse);
  });

  testWidgets('the notification that opened the app names its route', (
    tester,
  ) async {
    final port = FakeNoticePort(surface: AttentionSurface.android)
      ..launch = '/s/profile_a/ses_one';
    final rig = await start(tester, port: port);
    expect(rig.opened, ['/s/profile_a/ses_one']);
    expect(port.labels!.kinds[AttentionKind.finished], 'Finished answers');
  });

  testWidgets('a system slow to tell it holds the start for 2 seconds only', (
    tester,
  ) async {
    final port = FakeNoticePort(surface: AttentionSurface.android)
      ..launch = '/s/profile_a/ses_one'
      ..launchGate = Completer<void>();
    final rig = AttentionRig(tester, port: port);
    addTearDown(rig.dispose);
    String? route = 'waiting';
    unawaited(rig.attention.start().then((value) => route = value));
    await tester.pump(const Duration(seconds: 1));
    expect(route, 'waiting');
    await tester.pump(const Duration(seconds: 1));
    expect(route, isNull);
    port.launchGate!.complete();
    await tester.pump();
    expect(rig.opened, ['/s/profile_a/ses_one']);
  });
}
