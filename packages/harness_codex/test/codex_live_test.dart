@Timeout(Duration(minutes: 2))
library;

import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';
import 'package:test/test.dart';

import 'support/real_codex.dart';
import 'support/replay.dart';

/// The engine against the installed Codex (`CODEX_LIVE=1 dart test`).
void main() {
  late RealCodex codex;

  if (!RealCodex.enabled) return test('needs CODEX_LIVE=1', () {}, skip: true);
  setUpAll(() async => codex = await RealCodex.start());
  tearDownAll(() => codex.stop());

  (CodexLink, CodexSessions) connect() {
    final link = CodexLink(clientVersion: '2', dial: codex.dial);
    final sessions = CodexSessions(link: link, harness: harnessRef);
    addTearDown(link.close);
    addTearDown(sessions.close);
    return (link, sessions);
  }

  Future<SessionRef> thread(CodexLink link, {String policy = 'never'}) async {
    final answer = await link.call('thread/start', {
      'cwd': codex.project,
      'approvalPolicy': policy,
      'sandbox': 'workspace-write',
    });
    return SessionRef(
      harnessRef.host,
      harnessRef.harness,
      (answer['thread']! as Map)['id']! as String,
    );
  }

  Future<void> say(CodexLink link, SessionRef ref, String text) =>
      link.call('turn/start', {
        'threadId': ref.nativeId,
        'input': [
          {'type': 'text', 'text': text},
        ],
      });

  Future<void> until(bool Function() test) async {
    for (var i = 0; i < 1200 && !test(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(test(), isTrue);
  }

  test('two screens on two connections show the same conversation, through a '
      'drop in the middle of an answer', () async {
    final (one, a) = connect();
    final ref = await thread(one);
    await say(one, ref, 'SCRIPT:text');
    await Future<void>.delayed(const Duration(seconds: 2));
    a.watch(ref);
    await until(() => a.phase(ref) == CodexWatchPhase.live);
    final (_, b) = connect();
    b.watch(ref);
    await until(() => b.phase(ref) == CodexWatchPhase.live);
    List<String> rows(CodexSessions s) =>
        s.store.peek(ref)!.timeline.map(rowText).toList();
    expect(rows(a), [
      'user: SCRIPT:text',
      'thought: Multiplying 17 by 23.',
      'text: 17*23 is **391**. Done.',
      'end: succeeded',
    ]);
    expect(rows(b), rows(a));

    await say(one, ref, 'SCRIPT:slow');
    await until(() => rows(b).length > 5);
    expect(a.runningTurn(ref), isNotNull);
    // The second screen loses its connection and finds its way back.
    codex.lines.last.destroy();
    await until(() => b.phase(ref) == CodexWatchPhase.offline);
    await until(() => b.phase(ref) == CodexWatchPhase.live);
    await until(
      () => [
        a,
        b,
      ].every((s) => s.runningTurn(ref) == null && rows(s).length == 7),
    );
    expect(rows(b), rows(a));
    expect(rows(a)[5], startsWith('text: word0 word1 '));
    expect(rows(a)[5], endsWith('word119'));
  });

  test('a request asked of both is answered by one', () async {
    final (one, a) = connect();
    final ref = await thread(one, policy: 'on-request');
    await say(one, ref, 'SCRIPT:text');
    await Future<void>.delayed(const Duration(seconds: 2));
    final (_, b) = connect();
    a.watch(ref);
    b.watch(ref);
    await until(
      () => [a, b].every((s) => s.phase(ref) == CodexWatchPhase.live),
    );
    List<InteractionRequest> open(CodexSessions s) =>
        s.store.peek(ref)!.interactions;
    await say(one, ref, RealCodex.escalated('echo asked'));
    await until(() => open(a).isNotEmpty && open(b).isNotEmpty);
    expect(
      b.store.peek(ref)!.execution!.kind.known,
      ExecutionKind.waitingForApproval,
    );
    final request = open(b).single;
    expect(request.automaticChoice!.id, CodexDecision.accept);
    expect(
      b.answer(ref, request.id, ApprovalResponse(CodexDecision.accept)),
      isTrue,
    );
    await until(() => open(a).isEmpty && open(b).isEmpty);
    await until(() => a.runningTurn(ref) == null);
    expect(
      a.store
          .peek(ref)!
          .timeline
          .whereType<ToolCall>()
          .single
          .output!
          .value
          .toString(),
      contains('asked'),
    );
  });
}
