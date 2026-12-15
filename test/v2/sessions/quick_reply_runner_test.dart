import 'dart:async';

import 'package:codewalk/features/sessions/quick_reply_runner.dart';
import 'package:codewalk/features/sessions/session_selection_host.dart';
import 'package:codewalk/shared/sessions/quick_reply.dart';
import 'package:codewalk/shared/sessions/session_selection.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

CatalogEntry _agent(String id) => CatalogEntry(
  id: id,
  kind: const OpenValue.known(CatalogKind.agent),
  label: id,
);

/// A host whose switches the test answers.
final class _Host extends ChangeNotifier implements SessionSelectionHost {
  @override
  bool supportsSelection = true;
  @override
  bool isChild = false;
  bool settled = true;
  Selection selection = const Selection(
    agentId: 'build',
    modelProviderId: 'p',
    modelId: 'one',
  );
  bool loading = false;
  bool listed = true;
  SessionSelectionUnavailable? unavailable;
  SessionSelectionNotice notice = SessionSelectionNotice.none;
  SessionSelectionPhase phase = SessionSelectionPhase.idle;
  final calls = <String>[];

  /// Leaves a switch waiting for the server's report.
  bool hold = false;

  /// Keeps the request itself from being answered.
  Completer<void>? stuck;
  Object? failure;

  @override
  bool get selectionSettled => settled;
  @override
  bool get canChangeSelection => settled;

  @override
  SessionSelectionState get selectionState => SessionSelectionState(
    selection: selection,
    agents: listed ? [_agent('build'), _agent('plan')] : const [],
    models: listed
        ? [
            ModelEntry(id: 'one', providerId: 'p', label: 'One'),
            ModelEntry(
              id: 'two',
              providerId: 'p',
              label: 'Two',
              variants: const ['high'],
            ),
          ]
        : const [],
    loading: loading,
    agentUnavailable: unavailable,
    modelUnavailable: unavailable,
    notice: notice,
    phase: phase,
  );

  void tell([VoidCallback? change]) {
    change?.call();
    notifyListeners();
  }

  @override
  Future<void> selectAgent(
    CatalogEntry agent, {
    bool restoreModel = true,
  }) async {
    calls.add('agent ${agent.id} restore $restoreModel');
    if (failure case final error?) throw error;
    if (stuck case final stuck?) return stuck.future;
    if (hold) return tell(() => settled = false);
    selection = Selection(
      agentId: agent.id,
      modelProviderId: selection.modelProviderId,
      modelId: selection.modelId,
    );
    tell();
  }

  @override
  Future<void> selectModel(
    ModelEntry model, {
    String? variant,
    bool Function(SessionSelectionState state)? onlyIf,
    VoidCallback? onNotApplied,
  }) async {
    calls.add('model ${model.id} $variant');
    if (hold) return tell(() => settled = false);
    selection = Selection(
      agentId: selection.agentId,
      modelProviderId: model.providerId,
      modelId: model.id,
      modelVariant: variant,
    );
    tell();
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Host host;
  late TextEditingController text;
  late QuickReplyRunner runner;
  late List<String> sent;
  late List<QuickReplySelection> asked;
  late Map<String, QuickReplySelection> remembered;
  QuickReplySelection? choice;
  var insertOnly = false;
  var canSend = true;
  var lost = false;
  var covered = false;
  var refused = false;
  Object place = 'one';
  Object staged = '';

  setUp(() {
    host = _Host();
    text = TextEditingController();
    sent = [];
    asked = [];
    remembered = {};
    choice = null;
    insertOnly = false;
    canSend = true;
    lost = covered = refused = false;
    place = 'one';
    staged = '';
    runner = QuickReplyRunner(
      host: () => host,
      server: () => 'server-a',
      text: () => text,
      insert: (reply) => text.value = insertQuickReply(text.value, reply),
      insertOnly: () => insertOnly,
      interrupted: () => lost,
      covered: () => covered,
      place: () => place,
      staged: () => staged,
      canSend: () => canSend,
      send: (isCurrent) async {
        if (!isCurrent() || refused) return;
        sent.add(text.text);
        text.clear();
      },
      choose: (wanted) async {
        asked.add(wanted);
        return choice;
      },
      remember: (reply, server, choice) async {
        remembered[server] = choice;
        return true;
      },
      timeout: const Duration(milliseconds: 60),
    );
  });
  tearDown(() {
    runner.dispose();
    host.dispose();
    text.dispose();
  });

  const both = QuickReplySelection(
    agentId: 'plan',
    providerId: 'p',
    modelId: 'two',
    variant: 'high',
  );
  const auto = QuickReply(
    id: 'a',
    text: 'go',
    sendsItself: true,
    selection: both,
  );

  test('a plain reply goes in, and sends the whole field when it sends '
      'itself', () async {
    text.text = 'please ';
    expect(
      await runner.run(const QuickReply(id: 'a', text: 'go')),
      QuickReplyOutcome.inserted,
    );
    expect(sent, isEmpty);
    expect(
      await runner.run(const QuickReply(id: 'a', text: '!', sendsItself: true)),
      QuickReplyOutcome.sent,
    );
    expect(sent, ['please go!']);
    expect(host.calls, isEmpty);
  });

  test('switches the agent, then the model it names, then sends', () async {
    expect(await runner.run(auto), QuickReplyOutcome.sent);
    expect(host.calls, ['agent plan restore false', 'model two high']);
    expect(sent, ['go']);
    // Nothing to switch the second time.
    text.clear();
    expect(await runner.run(auto), QuickReplyOutcome.sent);
    expect(host.calls, hasLength(2));
  });

  test('an agent alone brings back its own model', () async {
    await runner.run(
      const QuickReply(
        id: 'a',
        text: 'go',
        selection: QuickReplySelection(agentId: 'plan'),
      ),
    );
    expect(host.calls, ['agent plan restore true']);
  });

  test('waits for the report before the next step and the send', () async {
    host.hold = true;
    final run = runner.run(auto);
    await pumpEventQueue();
    expect(text.text, 'go');
    expect(host.calls, ['agent plan restore false']);
    expect(sent, isEmpty);
    expect(await runner.run(auto), QuickReplyOutcome.busy);
    host
      ..hold = false
      ..tell(() {
        host
          ..settled = true
          ..selection = const Selection(
            agentId: 'plan',
            modelProviderId: 'p',
            modelId: 'one',
          );
      });
    expect(await run, QuickReplyOutcome.sent);
    expect(host.calls.last, 'model two high');
  });

  test('a refused, replaced or unreported switch keeps the text and sends '
      'nothing', () async {
    for (final answer in <VoidCallback>[
      () => host
        ..settled = true
        ..notice = SessionSelectionNotice.refused,
      () => host
        ..settled = true
        ..notice = SessionSelectionNotice.changedElsewhere,
      () => host.phase = SessionSelectionPhase.unconfirmed,
      // Another pick won.
      () => host.settled = true,
      // Never reported: the wait ends by itself.
      () {},
    ]) {
      host
        ..settled = true
        ..notice = SessionSelectionNotice.none
        ..phase = SessionSelectionPhase.idle
        ..hold = true;
      text.clear();
      final run = runner.run(auto);
      await pumpEventQueue();
      host.tell(answer);
      expect(await run, QuickReplyOutcome.switchFailed);
      expect(text.text, 'go');
      expect(sent, isEmpty);
      expect(runner.running, isFalse);
    }
  });

  test('a change of the text meanwhile leaves the send to the user', () async {
    host.hold = true;
    final run = runner.run(auto);
    await pumpEventQueue();
    text
      ..text = 'go on'
      ..text = 'go';
    host
      ..hold = false
      ..selection = const Selection(
        agentId: 'plan',
        modelProviderId: 'p',
        modelId: 'two',
        modelVariant: 'high',
      )
      ..tell(() => host.settled = true);
    expect(await run, QuickReplyOutcome.inserted);
    expect(sent, isEmpty);
  });

  /// Answers a held run as if every switch had been reported.
  void report() {
    host
      ..hold = false
      ..loading = false
      ..listed = true
      ..selection = const Selection(
        agentId: 'plan',
        modelProviderId: 'p',
        modelId: 'two',
        modelVariant: 'high',
      )
      ..tell(() => host.settled = true);
  }

  test(
    'what is typed while the lists load stays, and nothing is sent',
    () async {
      host
        ..loading = true
        ..listed = false;
      final run = runner.run(auto);
      await pumpEventQueue();
      text.text = 'mine ';
      report();
      expect(await run, QuickReplyOutcome.inserted);
      expect(text.text, 'mine go');
      expect(sent, isEmpty);
    },
  );

  test('a shell entered meanwhile only takes the text', () async {
    for (final loading in [true, false]) {
      insertOnly = false;
      text.clear();
      host
        ..loading = loading
        ..listed = !loading
        ..selection = const Selection(agentId: 'build')
        ..hold = true;
      final run = runner.run(auto);
      await pumpEventQueue();
      insertOnly = true;
      report();
      expect(await run, QuickReplyOutcome.inserted);
      expect(text.text, 'go');
      expect(sent, isEmpty);
    }
  });

  test('a lost connection, even one that came back, and a covered page leave '
      'the send to the user', () async {
    host.hold = true;
    var run = runner.run(auto);
    await pumpEventQueue();
    lost = true;
    host.tell();
    lost = false;
    report();
    expect(await run, QuickReplyOutcome.notSent);
    text.clear();
    covered = true;
    run = runner.run(auto);
    expect(await run, QuickReplyOutcome.notSent);
    expect(text.text, 'go');
    expect(sent, isEmpty);
  });

  test('a plain reply needs the connection too', () async {
    const plain = QuickReply(id: 'a', text: 'go', sendsItself: true);
    lost = true;
    expect(await runner.run(plain), QuickReplyOutcome.notSent);
    expect(text.text, 'go');
    expect(sent, isEmpty);
  });

  test('a reply tapped without the connection stays, also once it is '
      'back', () async {
    lost = true;
    host.hold = true;
    final run = runner.run(auto);
    await pumpEventQueue();
    lost = false;
    report();
    expect(await run, QuickReplyOutcome.notSent);
    expect(sent, isEmpty);
  });

  test('what is attached meanwhile leaves the send to the user', () async {
    host.hold = true;
    final run = runner.run(auto);
    await pumpEventQueue();
    staged = 'photo';
    report();
    expect(await run, QuickReplyOutcome.inserted);
    expect(sent, isEmpty);
  });

  test('a shell entered after the agent switch starts no other', () async {
    host.hold = true;
    final run = runner.run(auto);
    await pumpEventQueue();
    insertOnly = true;
    host
      ..hold = false
      ..selection = const Selection(
        agentId: 'plan',
        modelProviderId: 'p',
        modelId: 'one',
      )
      ..tell(() => host.settled = true);
    expect(await run, QuickReplyOutcome.inserted);
    expect(host.calls, ['agent plan restore false']);
    expect(sent, isEmpty);
  });

  test('a cancelled run does not wait for the request', () async {
    host.stuck = Completer<void>();
    final run = runner.run(auto);
    await pumpEventQueue();
    runner.cancel();
    expect(
      await run.timeout(const Duration(milliseconds: 20)),
      QuickReplyOutcome.cancelled,
    );
  });

  test(
    'a list read and found empty asks, like one without the model',
    () async {
      host
        ..listed = false
        ..unavailable = SessionSelectionUnavailable.emptyCatalog;
      expect(await runner.run(auto), QuickReplyOutcome.cancelled);
      expect(asked, [both]);
      expect(text.text, isEmpty);
    },
  );

  test('another draft in the same field ends the run untouched', () async {
    host
      ..loading = true
      ..listed = false;
    final run = runner.run(auto);
    await pumpEventQueue();
    place = 'two';
    report();
    expect(await run, QuickReplyOutcome.cancelled);
    expect(text.text, isEmpty);
    expect(sent, isEmpty);
  });

  test('a switch that breaks is a failed one', () async {
    host.failure = StateError('broken');
    expect(await runner.run(auto), QuickReplyOutcome.switchFailed);
    expect(text.text, 'go');
    expect(sent, isEmpty);
    expect(runner.running, isFalse);
  });

  test('another conversation ends the run at once', () async {
    host.hold = true;
    final run = runner.run(auto);
    await pumpEventQueue();
    runner.cancel();
    expect(runner.running, isFalse);
    expect(await run, QuickReplyOutcome.cancelled);
    expect(sent, isEmpty);
  });

  test('a send withdrawn before it is recorded does not go', () async {
    bool Function()? current;
    final hold = Completer<void>();
    final held = QuickReplyRunner(
      host: () => host,
      server: () => null,
      text: () => text,
      insert: (reply) => text.value = insertQuickReply(text.value, reply),
      insertOnly: () => false,
      canSend: () => true,
      send: (isCurrent) {
        current = isCurrent;
        return hold.future;
      },
      choose: (_) async => null,
      remember: (_, _, _) async => true,
    );
    addTearDown(held.dispose);
    final run = held.run(auto);
    await pumpEventQueue();
    expect(current!(), isTrue);
    host.selection = const Selection(agentId: 'build');
    expect(current!(), isFalse);
    hold.complete();
    expect(await run, QuickReplyOutcome.notSent);
  });

  test('a sub-conversation, a harness without switches and the shell only '
      'take the text', () async {
    host.isChild = true;
    expect(await runner.run(auto), QuickReplyOutcome.selectionLocked);
    host
      ..isChild = false
      ..supportsSelection = false;
    expect(await runner.run(auto), QuickReplyOutcome.selectionLocked);
    expect(
      await runner.run(const QuickReply(id: 'a', text: 'x', selection: both)),
      QuickReplyOutcome.inserted,
    );
    insertOnly = true;
    expect(await runner.run(auto), QuickReplyOutcome.inserted);
    expect(text.text, 'gogoxgo');
    expect(host.calls, isEmpty);
    expect(sent, isEmpty);
    // Without a selection it works there as anywhere.
    insertOnly = false;
    text.clear();
    expect(
      await runner.run(const QuickReply(id: 'a', text: 'x', sendsItself: true)),
      QuickReplyOutcome.sent,
    );
  });

  test('what the server lacks is asked before anything changes', () async {
    const gone = QuickReply(
      id: 'a',
      text: 'go',
      sendsItself: true,
      selection: QuickReplySelection(agentId: 'review'),
    );
    expect(await runner.run(gone), QuickReplyOutcome.cancelled);
    expect(asked, [const QuickReplySelection(agentId: 'review')]);
    expect(text.text, isEmpty);
    expect(remembered, isEmpty);

    choice = const QuickReplySelection(agentId: 'plan');
    expect(await runner.run(gone), QuickReplyOutcome.sent);
    expect(remembered, {'server-a': choice});
    expect(host.calls, ['agent plan restore true']);

    // The remembered choice is used without asking, on its server only.
    asked.clear();
    text.clear();
    expect(
      await runner.run(gone.withSubstitutes({'server-a': choice!})),
      QuickReplyOutcome.sent,
    );
    expect(asked, isEmpty);
    choice = null;
    await runner.run(
      gone.withSubstitutes({
        'server-b': const QuickReplySelection(agentId: 'plan'),
      }),
    );
    expect(asked, hasLength(1));
  });

  test(
    'waits for the lists, and only inserts when they cannot be read',
    () async {
      host
        ..loading = true
        ..listed = false;
      final run = runner.run(auto);
      await pumpEventQueue();
      expect(text.text, isEmpty);
      host.tell(() {
        host
          ..loading = false
          ..listed = true;
      });
      expect(await run, QuickReplyOutcome.sent);

      text.clear();
      host
        ..listed = false
        ..unavailable = SessionSelectionUnavailable.values.first;
      expect(await runner.run(auto), QuickReplyOutcome.selectionUnavailable);
      expect(text.text, 'go');
      host.unavailable = null;
      expect(await runner.run(auto), QuickReplyOutcome.selectionUnavailable);
    },
  );

  test('a send the composer did not take is not called sent', () async {
    refused = true;
    expect(await runner.run(auto), QuickReplyOutcome.notSent);
    expect(text.text, 'go');
  });

  test('a composer that cannot send now keeps the text', () async {
    canSend = false;
    expect(await runner.run(auto), QuickReplyOutcome.notSent);
    expect(text.text, 'go');
    expect(sent, isEmpty);
  });
}
