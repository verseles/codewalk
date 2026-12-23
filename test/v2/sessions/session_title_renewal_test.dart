import 'dart:async';
import 'dart:convert';

import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/shared/sessions/session_composer_catalog.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_title.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_opencode/harness_opencode.dart';

import 'composer_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';
import 'title_fakes.dart';

final class _Commands extends LiveHandle implements SessionCommandSource {
  _Commands(super.session, {super.outbox});
  @override
  SessionCommandPort commands = _Accepts();
}

final class _Accepts implements SessionCommandPort {
  @override
  bool get canRun => true;
  @override
  Future<SessionCommandOutcome> run({
    required String name,
    String arguments = '',
    Delivery? delivery,
    List<MentionRef> mentions = const [],
  }) async => SessionCommandOutcome.accepted;
}

/// One open conversation over a [TitleServer] whose renames reach the live
/// view, as the event stream of the server does.
final class _Rig {
  _Rig(this.tester, this.server, {Set<int> elsewhere = const {}}) {
    for (var n = 1; n <= 12; n++) {
      if (elsewhere.contains(n)) continue;
      outbox.list.add(
        entryOf(
          ref,
          'cmd_$n',
          'msg_$n',
          'prompt $n',
          Delivery.steer,
          SubmissionKind.admitted,
        ),
      );
    }
  }

  final WidgetTester tester;
  final TitleServer server;
  final catalog = CatalogRig();
  final directory = LiveDirectory();
  final outbox = FakeOutbox();
  final browsing = ValueNotifier(false);
  final summary = CatalogSource(profile('a')).row('one', title: '');
  late final SessionLiveController live;
  late final _Commands handle;
  SessionRef get ref => summary.info.ref;

  final items = <TimelineItem>[];
  final pending = <PendingInput>[];
  var _shown = '';
  SessionTitleMark? mark;
  ExecutionState? execution;
  SessionLivePhase phase = SessionLivePhase.live;
  bool more = false;

  /// Whether the event stream tells of renames.
  bool streams = true;

  Future<void> open({SessionTitleSource? source, bool origin = true}) async {
    await catalog.save('a');
    await catalog.sessions.initialize();
    server.onRenamed = (title) {
      if (!streams) return;
      _shown = openCodeTitle(title);
      emit();
    };
    _shown = openCodeTitle(server.title ?? '');
    mark = server.mark;
    live = SessionLiveController(
      hosts: catalog.hosts,
      profile: profile('a'),
      summary: summary,
      directory: directory,
      now: tester.binding.clock.now,
      browsing: browsing,
      titles: titleActionsOf(
        source ?? titlesOf(server, now: tester.binding.clock.now),
        offers: [
          SessionTitleCapabilities.regenerate,
          if (origin) SessionTitleCapabilities.origin,
        ],
      ),
    );
    _rigs.add(this);
    final opening = live.start();
    handle = _Commands(ref, outbox: outbox);
    directory.opens.last.complete(handle);
    await opening;
    emit();
    await settle();
  }

  void dispose() {
    live.dispose();
    browsing.dispose();
    catalog.dispose();
  }

  void emit() => handle.emit(
    SessionLiveView(
      session: ref,
      phase: phase,
      lastSyncedAt: DateTime.utc(2026, 12, 23),
      state: liveState(
        ref,
        items: items,
        pending: pending,
        execution: execution,
        hasMore: more,
        info: SessionInfo(
          ref: ref,
          title: _shown,
          ownership: const OwnershipInfo.unknown(reason: 'test'),
          titleMark: mark,
        ),
      ),
    ),
  );

  Future<void> settle() async {
    // Letting a read answer go ends on futures of the real event loop, which
    // no pump runs.
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
  }

  ItemMeta _meta(String message, String kind) =>
      liveMeta(ref, jsonEncode([ref.storageKey, message, kind, 0]));

  /// The user's message [n] reached the server and its run began.
  Future<void> ask(int n) async {
    items.add(
      UserInput(
        meta: _meta('msg_$n', 'user'),
        text: 'prompt $n',
        delivery: const OpenValue.known(DeliveryState.delivered),
        confirmed: true,
      ),
    );
    execution = const ExecutionState(
      kind: OpenValue.known(ExecutionKind.running),
    );
    emit();
    await settle();
  }

  void reply(int n) => items.add(
    AssistantText(
      meta: _meta('msg_${n}a', 'text'),
      text: 'reply $n',
      complete: true,
    ),
  );

  Future<void> end({
    ExecutionOutcomeKind outcome = ExecutionOutcomeKind.succeeded,
  }) async {
    execution = ExecutionState(
      kind: const OpenValue.known(ExecutionKind.idle),
      lastOutcome: ExecutionOutcome(OpenValue.known(outcome)),
    );
    emit();
    await settle();
  }

  Future<void> turn(int n) async {
    await ask(n);
    reply(n);
    await end();
  }
}

SessionTitleMark _auto({int turns = 0, int at = 0, String? last}) =>
    SessionTitleMark(
      renews: true,
      automatic: 'T0',
      turns: turns,
      renewedAt: at,
      lastTurn: last,
    );

TitleServer _titled(SessionTitleMark mark) => TitleServer(
  title: 'T0',
  metadata: openCodeMergeTitleMark(null, 'ses_one', mark),
)..generated.addAll(['T1', 'T2', 'T3', 'T4']);

final _rigs = <_Rig>[];

/// Closes what [body] opened before the binding looks for pending timers.
void _test(String name, Future<void> Function(WidgetTester tester) body) =>
    testWidgets(name, (tester) async {
      try {
        await body(tester);
      } finally {
        for (final rig in _rigs) {
          rig.dispose();
        }
        _rigs.clear();
        await tester.pump();
      }
    });

void main() {
  _test('a new conversation is retitled after replies 1, 3 and 8', (
    tester,
  ) async {
    final server = TitleServer()..generated.addAll(['T1', 'T2', 'T3', 'T4']);
    final rig = _Rig(tester, server);
    await rig.open();
    await rig.ask(1);
    // The harness titles it by itself, while the reply runs.
    server.rename('T0');
    await rig.settle();
    expect(server.mark!.automatic, 'T0');
    rig.reply(1);
    await rig.end();
    expect(server.title, 'T1');
    final titles = [server.title];
    for (var n = 2; n <= 10; n++) {
      await rig.turn(n);
      titles.add(server.title);
    }
    expect(titles, [
      'T1',
      'T1',
      'T2',
      'T2',
      'T2',
      'T2',
      'T2',
      'T3',
      'T3',
      'T3',
    ]);
    expect(server.asked, 3);
    expect(server.mark!.previous, 'T2');
  });

  _test('a title that comes after a short reply is waited for', (tester) async {
    // Seen on 2.6.7 with a free model: 11 s after the reply.
    final server = TitleServer()..generated.add('T1');
    final rig = _Rig(tester, server);
    await rig.open();
    await rig.turn(1);
    expect(server.asked, 0);
    await tester.pump(const Duration(seconds: 15));
    server.rename('T0');
    await rig.settle();
    expect(server.title, 'T1');
    expect(server.mark!.automatic, 'T1');
    expect(server.mark!.previous, 'T0');
  });

  _test('a title that never comes is asked for a minute later', (tester) async {
    final server = TitleServer()..generated.add('T1');
    final rig = _Rig(tester, server);
    await rig.open();
    await rig.turn(1);
    await tester.pump(const Duration(seconds: 59));
    await rig.settle();
    expect(server.asked, 0);
    await tester.pump(const Duration(seconds: 2));
    await rig.settle();
    expect(server.asked, 1);
    expect(server.mark!.automatic, 'T1');
  });

  group('a first title is not taken as automatic', () {
    Future<void> expectClosed(_Rig rig) async {
      rig.reply(1);
      await rig.end();
      await rig.turn(2);
      await rig.turn(3);
      await rig.tester.pump(const Duration(seconds: 61));
      await rig.settle();
      expect(rig.server.asked, 0);
      expect(rig.server.mark!.automatic, isNull);
    }

    _test('when it changed twice', (tester) async {
      final rig = _Rig(tester, TitleServer());
      await rig.open();
      await rig.ask(1);
      rig.server
        ..rename('T0')
        ..rename('Typed');
      await rig.settle();
      await expectClosed(rig);
    });

    _test('when it came late', (tester) async {
      final rig = _Rig(tester, TitleServer());
      await rig.open();
      await rig.ask(1);
      await tester.pump(const Duration(seconds: 61));
      rig.server.rename('Typed');
      await rig.settle();
      await expectClosed(rig);
    });

    _test('when it came before any message', (tester) async {
      final rig = _Rig(tester, TitleServer());
      await rig.open();
      rig.server.rename('Typed');
      await rig.settle();
      await rig.ask(1);
      await expectClosed(rig);
    });

    _test('when the view was away meanwhile', (tester) async {
      final rig = _Rig(tester, TitleServer());
      await rig.open();
      await rig.ask(1);
      rig.phase = SessionLivePhase.reconnecting;
      rig.emit();
      await rig.settle();
      rig.phase = SessionLivePhase.live;
      rig.server.rename('Typed');
      await rig.settle();
      await expectClosed(rig);
    });

    _test('when this device renamed it', (tester) async {
      final rig = _Rig(tester, TitleServer());
      await rig.open();
      await rig.ask(1);
      unawaited(titlesOf(rig.server).rename(rig.ref, 'Typed'));
      await rig.settle();
      await expectClosed(rig);
      expect(rig.server.title, 'Typed');
    });
  });

  _test('a re-read on the same connection is no gap', (tester) async {
    // A sub-agent starting has its parent read again.
    final server = TitleServer()..generated.addAll(['T1', 'T2']);
    final rig = _Rig(tester, server);
    await rig.open();
    await rig.ask(1);
    rig.phase = SessionLivePhase.hydrating;
    rig.emit();
    await rig.settle();
    server.rename('T0');
    await rig.settle();
    expect(server.log, isEmpty, reason: 'decided once it is live again');
    rig.phase = SessionLivePhase.live;
    rig.emit();
    await rig.settle();
    expect(server.mark!.automatic, 'T0');

    server.model = Completer();
    rig.reply(1);
    await rig.end();
    expect(server.asked, 1);
    rig.phase = SessionLivePhase.hydrating;
    rig.emit();
    await rig.settle();
    server.model!.complete();
    await rig.settle();
    rig.phase = SessionLivePhase.live;
    rig.emit();
    await rig.settle();
    expect(server.mark!.automatic, 'T1');
    expect(server.mark!.open, isTrue);
  });

  _test('the last renewal is proven though its milestone reads as spent', (
    tester,
  ) async {
    final server = _titled(_auto(turns: 7, at: 3, last: 'msg_7'))
      ..model = Completer();
    final rig = _Rig(tester, server);
    await rig.open();
    await rig.turn(8);
    expect(server.asked, 1);
    rig
      ..mark = server.mark
      ..emit();
    await rig.settle();
    server.model!.complete();
    await rig.settle();
    expect(server.mark!.automatic, 'T1');
  });

  _test('a first title another device recorded is renewed here too', (
    tester,
  ) async {
    final server = TitleServer()..generated.add('T1');
    final rig = _Rig(tester, server, elsewhere: {1});
    await rig.open();
    await rig.ask(1);
    server.rename('T0');
    await rig.settle();
    expect(server.log, isEmpty);
    server.metadata = openCodeMergeTitleMark(null, 'ses_one', _auto());
    rig.reply(1);
    await rig.end();
    await rig.turn(2);
    expect(server.title, 'T1');
    expect(server.mark!.automatic, 'T1');
  });

  _test('a write that failed is tried again when the turn ends', (
    tester,
  ) async {
    final server = TitleServer()
      ..metadataStatus = 429
      ..generated.add('T1');
    final rig = _Rig(tester, server);
    await rig.open();
    await rig.ask(1);
    server.rename('T0');
    await rig.settle();
    expect(server.mark!.automatic, isNull);
    server.metadataStatus = null;
    rig.reply(1);
    await rig.end();
    expect(server.title, 'T1');
  });

  _test('it waits for a queue, a question and the open list', (tester) async {
    final server = _titled(_auto());
    final rig = _Rig(tester, server);
    rig.browsing.value = true;
    await rig.open();
    rig.pending.add(pendingRow(rig.ref, 'msg_9', 'next'));
    await rig.turn(1);
    expect(server.asked, 0);
    rig.browsing.value = false;
    await rig.settle();
    expect(server.asked, 0);
    rig.browsing.value = true;
    rig.pending.clear();
    rig.emit();
    await rig.settle();
    expect(server.asked, 0);
    rig.browsing.value = false;
    await rig.settle();
    expect(server.title, 'T1');
  });

  _test('a failed turn and one from another device renew nothing', (
    tester,
  ) async {
    final server = _titled(_auto());
    final rig = _Rig(tester, server, elsewhere: {2});
    await rig.open();
    await rig.ask(1);
    await rig.end(outcome: ExecutionOutcomeKind.failed);
    await rig.turn(2);
    expect(server.log, isEmpty);
    // The next turn of this device counts the reply the other one got.
    await rig.turn(3);
    expect(server.asked, 1);
    expect(server.mark!.turns, 2);
    expect(server.mark!.lastTurn, 'msg_3');
  });

  _test('a `/` command of this device starts a turn of its own', (
    tester,
  ) async {
    final server = _titled(_auto());
    final rig = _Rig(tester, server, elsewhere: {1, 2});
    await rig.open();
    expect(await rig.live.composer.sendCommand(name: 'init'), isTrue);
    await rig.turn(1);
    expect(server.asked, 1);
    expect(rig.live.composer.startedHere(rig.items.first.id), isTrue);
    // Only the message it became: the next one is somebody else's.
    await rig.turn(2);
    expect(rig.live.composer.startedHere(rig.items[2].id), isFalse);
    expect(server.mark!.turns, 1);
  });

  _test('a command that adds no message claims nobody else\'s', (tester) async {
    final server = _titled(_auto());
    final rig = _Rig(tester, server, elsewhere: {1, 2, 3});
    await rig.open();
    final composer = rig.live.composer;
    await composer.sendCommand(name: 'goal');
    // Its run ended with no message of its own.
    rig.items.add(
      TurnOutcome(
        meta: rig._meta('msg_0', 'outcome'),
        kind: const OpenValue.known(OutcomeKind.succeeded),
      ),
    );
    await rig.end();
    await rig.turn(1);
    expect(composer.startedHere(rig.items[1].id), isFalse);

    // Two at once: neither can be told to be its own.
    await composer.sendCommand(name: 'goal');
    rig.items.add(
      UserInput(
        meta: rig._meta('msg_2', 'user'),
        text: 'prompt 2',
        delivery: const OpenValue.known(DeliveryState.delivered),
        confirmed: true,
      ),
    );
    await rig.turn(3);
    expect(
      rig.items.whereType<UserInput>().where(
        (item) => composer.startedHere(item.id),
      ),
      isEmpty,
    );
    expect(server.log, isEmpty);
  });

  _test('a run that answered several messages counts each', (tester) async {
    final server = _titled(_auto(turns: 1, at: 1, last: 'msg_1'));
    final rig = _Rig(tester, server);
    await rig.open();
    await rig.ask(1);
    rig.reply(1);
    await rig.ask(2);
    rig.reply(2);
    // Steered before anything was answered: one reply for both.
    await rig.ask(3);
    await rig.ask(4);
    rig.reply(4);
    await rig.end();
    expect(server.mark!.turns, 3);
    expect(server.mark!.renewedAt, 3);
    expect(server.title, 'T1');
  });

  _test('messages that are not loaded count as one reply', (tester) async {
    final server = _titled(_auto(turns: 4, at: 3, last: 'msg_gone'));
    final rig = _Rig(tester, server)..more = true;
    await rig.open();
    await rig.turn(6);
    expect(server.mark!.turns, 5);
  });

  _test('a reply already counted is not read again', (tester) async {
    final server = _titled(_auto(turns: 1, at: 1, last: 'msg_1'));
    final rig = _Rig(tester, server);
    await rig.open();
    await rig.turn(1);
    expect(server.log, isEmpty);
  });

  _test('a rename elsewhere during the generation is kept', (tester) async {
    final server = _titled(_auto())..model = Completer();
    final rig = _Rig(tester, server);
    await rig.open();
    await rig.turn(1);
    expect(server.asked, 1);
    server.rename('Typed');
    await rig.settle();
    await tester.pump(const Duration(seconds: 5));
    server.model!.complete();
    await rig.settle();
    expect(server.title, 'Typed');
    expect(server.mark!.open, isFalse);
    expect(server.mark!.previous, 'T0');
    await rig.turn(2);
    await rig.turn(3);
    expect(server.asked, 1);
  });

  _test('a new title nobody saw arrive ends the renewals', (tester) async {
    final server = _titled(_auto());
    final rig = _Rig(tester, server);
    await rig.open();
    rig.streams = false;
    await rig.turn(1);
    await tester.pump(const Duration(seconds: 3));
    await rig.settle();
    expect(server.title, 'T1');
    expect(server.mark!.open, isFalse);
    await rig.turn(3);
    expect(server.asked, 1);
  });

  _test('closing the conversation lets a renewal go', (tester) async {
    final server = _titled(_auto())..model = Completer();
    final rig = _Rig(tester, server);
    await rig.open();
    await rig.turn(1);
    expect(server.asked, 1);
    rig.live.dispose();
    await rig.settle();
    server.model!.complete();
    await rig.settle();
    expect(server.title, 'T0');
    expect(server.log, ['read', 'mark', 'read', 'generate']);
  });

  _test('without the mark or the capability nothing is sent', (tester) async {
    final unmarked = TitleServer(title: 'Old', metadata: {});
    final old = _Rig(tester, unmarked);
    await old.open();
    await old.turn(1);
    expect(unmarked.log, isEmpty);

    final server = _titled(_auto());
    final rig = _Rig(tester, server);
    await rig.open(origin: false);
    await rig.turn(1);
    expect(server.log, isEmpty);
  });
}
