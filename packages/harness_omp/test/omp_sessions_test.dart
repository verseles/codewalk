import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/detached.dart';
import 'package:harness_omp/harness_omp.dart';
import 'package:test/test.dart';

void main() {
  const host = HostId('h1');
  const instance = HarnessInstanceId('omp1');
  const harness = HarnessRef(host, instance);
  const sid = '11111111-1111-4111-8111-111111111111';
  const ref = SessionRef(host, instance, sid);

  test(
    '_sync preserves pending approval and waiting state in SessionStore',
    () async {
      final shell = _FakeOmpShell()
        ..sessionReply = _sessionOut(
          owned: true,
          runs: [_runJson(sid, 'r1', alive: true, ready: true, inSize: 10)],
        )
        ..journalLines = [
          (sent: true, text: '{"id":"cw.p.c1","type":"prompt","message":"hi"}'),
          (sent: false, text: '{"type":"agent_start"}'),
          (
            sent: false,
            text: jsonEncode({
              'type': 'extension_ui_request',
              'id': 'dlg-1',
              'method': 'select',
              'title': 'Approve?',
              'options': ['Allow once', 'Deny'],
            }),
          ),
        ]
        ..statusReply = [
          _runJson(sid, 'r1', alive: true, ready: true, inSize: 10),
        ];

      final sessions = OmpSessions(
        runs: OmpRuns(shell: shell),
        harness: harness,
        ompPath: '/usr/bin/omp',
        startTimers: false,
      );
      addTearDown(sessions.close);

      sessions.watch(ref, directory: '/work');
      await sessions.refresh(ref);

      final state = sessions.store.peek(ref)!;
      expect(state.execution?.kind.known, ExecutionKind.waitingForInput);
      expect(state.interactions, hasLength(1));
      expect(sessions.liveRun(ref)?.runId, 'r1');
    },
  );

  test(
    '_launchFor resets SessionStore epoch so live frames are accepted',
    () async {
      final shell = _FakeOmpShell()
        ..sessionReply = _sessionOut(owned: true, runs: const []);

      final sessions = OmpSessions(
        runs: OmpRuns(shell: shell),
        harness: harness,
        ompPath: '/usr/bin/omp',
        startTimers: false,
      );
      addTearDown(sessions.close);

      sessions.watch(ref, directory: '/work');
      await sessions.refresh(ref);

      final outcome = await sessions.sendPrompt(
        ref,
        const CommandId('cmd-1'),
        'hello',
      );
      expect(outcome, OmpSendOutcome.written);

      shell.emitFollow(
        '{"type":"agent_start"}\n'
        '{"type":"message_end","message":{"role":"assistant","timestamp":1000,'
        '"stopReason":"stop","content":[{"type":"text","text":"world"}]}}\n'
        '{"type":"prompt_result","id":"cw.p.cmd-1","status":"completed",'
        '"sessionSettled":true}\n',
      );
      await Future<void>.delayed(Duration.zero);

      final state = sessions.store.peek(ref)!;
      final runId = sessions.liveRun(ref)!.runId;
      expect(state.lastPosition?.epoch, runId);
      expect(state.timeline.whereType<AssistantText>().map((t) => t.text), [
        'world',
      ]);
      expect(state.execution?.kind.known, ExecutionKind.idle);
    },
  );

  test(
    'queued respond rechecks allowed before dispatching and returns withdrawn',
    () async {
      final shell = _FakeOmpShell()
        ..sessionReply = _sessionOut(
          owned: true,
          runs: [_runJson(sid, 'r1', alive: true, ready: true, inSize: 10)],
        )
        ..journalLines = [
          (
            sent: false,
            text: jsonEncode({
              'type': 'extension_ui_request',
              'id': 'dlg-1',
              'method': 'select',
              'title': 'Run tool?',
              'options': ['Allow once', 'Deny'],
            }),
          ),
        ]
        ..statusReply = [
          _runJson(sid, 'r1', alive: true, ready: true, inSize: 10),
        ];

      final sessions = OmpSessions(
        runs: OmpRuns(shell: shell),
        harness: harness,
        ompPath: '/usr/bin/omp',
        startTimers: false,
      );
      addTearDown(sessions.close);

      sessions.watch(ref, directory: '/work');
      await sessions.refresh(ref);

      final req = sessions.store.peek(ref)!.interactions.single;
      final run = sessions.liveRun(ref)!;
      final writeGate = Completer<HostShellResult>();
      shell.nextWrite = (_) => writeGate.future;

      final sendFuture = sessions.sendPrompt(
        ref,
        const CommandId('cmd-block'),
        'hold',
      );
      await Future<void>.delayed(Duration.zero);

      var stillAllowed = true;
      final respondFuture = sessions.respond(
        ref,
        'dlg-1',
        const {'value': 'Allow once'},
        allowed: () => stillAllowed,
        expectedRunId: run.runId,
        expectedRequestId: req.id,
        expectedIdentityKey: req.identityKey,
      );
      stillAllowed = false;
      writeGate.complete(
        const HostShellResult(exitCode: 0, stdout: [50, 10], stderr: []),
      );

      expect(await sendFuture, OmpSendOutcome.written);
      expect(await respondFuture, OmpSendOutcome.withdrawn);
      expect(shell.writes.where((w) => w.contains('dlg-1')), isEmpty);
    },
  );

  test(
    'stop dispatches outside watch.serial while sendPrompt blocks',
    () async {
      final shell = _FakeOmpShell()
        ..sessionReply = _sessionOut(
          owned: true,
          runs: [_runJson(sid, 'r1', alive: true, ready: true, inSize: 10)],
        )
        ..statusReply = [
          _runJson(sid, 'r1', alive: true, ready: true, inSize: 10),
        ];

      final sessions = OmpSessions(
        runs: OmpRuns(shell: shell),
        harness: harness,
        ompPath: '/usr/bin/omp',
        startTimers: false,
      );
      addTearDown(sessions.close);

      sessions.watch(ref, directory: '/work');
      await sessions.refresh(ref);

      final gate = Completer<HostShellResult>();
      shell.onWrite = (args, line) {
        if (line.contains('abort_and_restore_queue')) {
          return Future.value(
            const HostShellResult(
              exitCode: 0,
              stdout: [52, 48, 10],
              stderr: [],
            ),
          );
        }
        return gate.future;
      };

      final promptFuture = sessions.sendPrompt(
        ref,
        const CommandId('slow-1'),
        'slow',
      );
      await Future<void>.delayed(Duration.zero);

      final stopOutcome = await sessions.stop(ref);
      expect(stopOutcome, OmpSendOutcome.written);
      expect(
        shell.writes.any((w) => w.contains('abort_and_restore_queue')),
        isTrue,
      );

      gate.complete(
        const HostShellResult(exitCode: 0, stdout: [52, 48, 10], stderr: []),
      );
      expect(await promptFuture, OmpSendOutcome.written);
    },
  );

  test(
    'setSelection correlates empty set_thinking_level reply and rejects refusal',
    () async {
      final shell = _FakeOmpShell()
        ..sessionReply = _sessionOut(
          owned: true,
          runs: [_runJson(sid, 'r1', alive: true, ready: true, inSize: 10)],
        )
        ..statusReply = [
          _runJson(sid, 'r1', alive: true, ready: true, inSize: 10),
        ];

      final sessions = OmpSessions(
        runs: OmpRuns(shell: shell),
        harness: harness,
        ompPath: '/usr/bin/omp',
        startTimers: false,
      );
      addTearDown(sessions.close);

      sessions.watch(ref, directory: '/work');
      await sessions.refresh(ref);

      shell.onWrite = (args, line) {
        final obj = jsonDecode(line) as Map<String, Object?>;
        final id = obj['id'] as String;
        final cmd = obj['type'] as String;
        if (cmd == 'set_thinking_level' && obj['level'] == 'bad') {
          Timer.run(
            () => shell.emitFollow(
              '{"id":"$id","type":"response","command":"$cmd","success":false}\n',
            ),
          );
        } else {
          Timer.run(
            () => shell.emitFollow(
              '{"id":"$id","type":"response","command":"$cmd","success":true}\n',
            ),
          );
        }
        return Future.value(
          HostShellResult(
            exitCode: 0,
            stdout: utf8.encode('${utf8.encode(line).length + 1}\n'),
            stderr: const [],
          ),
        );
      };

      expect(
        await sessions.setSelection(
          ref,
          const Selection(
            modelProviderId: 'anthropic',
            modelId: 'sonnet',
            effort: 'high',
            modelVariant: 'high',
          ),
        ),
        isTrue,
      );
      expect(sessions.selection(ref).effort, 'high');
      expect(sessions.selection(ref).modelId, 'sonnet');

      expect(
        await sessions.setSelection(
          ref,
          const Selection(
            modelProviderId: 'anthropic',
            modelId: 'sonnet',
            effort: 'bad',
            modelVariant: 'bad',
          ),
        ),
        isFalse,
      );
      expect(sessions.selection(ref).effort, 'high');
    },
  );

  test(
    'approvalMismatch on idle run replaces using pre-registration settled state',
    () async {
      var launchCount = 0;
      final shell = _FakeOmpShell()
        ..sessionReply = _sessionOut(
          owned: true,
          runs: [_runJson(sid, 'r-old', alive: true, ready: true, inSize: 10)],
        )
        ..statusReply = [
          _runJson(sid, 'r-old', alive: true, ready: true, inSize: 10),
        ]
        ..onLaunch = (runId) {
          launchCount++;
          return _runJson(sid, runId, alive: true, ready: true, inSize: 5);
        };

      final sessions = OmpSessions(
        runs: OmpRuns(shell: shell),
        harness: harness,
        ompPath: '/usr/bin/omp',
        startTimers: false,
      );
      addTearDown(sessions.close);

      sessions.watch(ref, directory: '/work');
      await sessions.refresh(ref);

      var attempt = 0;
      shell.onWrite = (args, line) {
        attempt++;
        if (attempt == 1) {
          return Future.value(
            const HostShellResult(exitCode: 11, stdout: [], stderr: []),
          );
        }
        return Future.value(
          HostShellResult(
            exitCode: 0,
            stdout: utf8.encode('${utf8.encode(line).length + 1}\n'),
            stderr: const [],
          ),
        );
      };

      final outcome = await sessions.sendPrompt(
        ref,
        const CommandId('p-safe'),
        'safe prompt',
      );
      expect(outcome, OmpSendOutcome.written);
      expect(launchCount, 1);
      expect(attempt, 2);
    },
  );

  test(
    'dead-run fate recovery sorts chronologically even when a newer run is live',
    () async {
      final shell = _FakeOmpShell()
        ..sessionReply = _sessionOut(
          owned: true,
          runs: [
            _runJson(sid, 'live-run', alive: true, ready: true, inSize: 2),
            _runJson(
              sid,
              'ffff-older',
              alive: false,
              ready: false,
              activity: 100,
              started: '2026-12-29T01:00:00Z',
            ),
            _runJson(
              sid,
              '0000-newer',
              alive: false,
              ready: false,
              activity: 200,
              started: '2026-12-29T02:00:00Z',
            ),
          ],
        )
        ..journalsByRun = {
          'ffff-older': [
            (
              sent: true,
              text: '{"id":"cw.p.old1","type":"prompt","message":"a"}',
            ),
            (
              sent: false,
              text:
                  '{"type":"prompt_result","id":"cw.p.old1","status":"aborted"}',
            ),
          ],
          '0000-newer': [
            (
              sent: true,
              text: '{"id":"cw.p.old1","type":"prompt","message":"a"}',
            ),
            (
              sent: false,
              text:
                  '{"type":"prompt_result","id":"cw.p.old1","status":"completed"}',
            ),
            (
              sent: true,
              text: '{"id":"cw.p.crash","type":"prompt","message":"b"}',
            ),
          ],
        }
        ..statusReply = [
          _runJson(sid, 'live-run', alive: true, ready: true, inSize: 2),
        ];

      final sessions = OmpSessions(
        runs: OmpRuns(shell: shell),
        harness: harness,
        ompPath: '/usr/bin/omp',
        startTimers: false,
      );
      addTearDown(sessions.close);

      sessions.watch(ref, directory: '/work');
      await sessions.refresh(ref);

      expect(
        sessions.fate(ref, const CommandId('old1')),
        OmpPromptFate.delivered,
      );
      // Crashed prompt without explicit queue-return reply stays unknown.
      expect(sessions.fate(ref, const CommandId('crash')), isNull);
    },
  );

  test(
    'fresh watch adopts saved yolo and sweepIdleRuns checks matching sizes',
    () async {
      final shell = _FakeOmpShell()
        ..sessionReply = _sessionOut(
          owned: true,
          approvalYolo: true,
          runs: [
            _runJson(
              sid,
              'r-yolo',
              alive: true,
              ready: true,
              approval: 'yolo',
              inSize: 10,
              outSize: 20,
            ),
          ],
        )
        ..statusReply = [
          _runJson(
            sid,
            'r-stale',
            alive: true,
            ready: true,
            inSize: 10,
            outSize: 20,
            activity: 1,
          ),
        ]
        ..journalsByRun = {'r-stale': []}
        ..journalInputOverride = 99;

      final sessions = OmpSessions(
        runs: OmpRuns(shell: shell),
        harness: harness,
        ompPath: '/usr/bin/omp',
        now: () => DateTime.utc(2026, 12, 29, 10),
        startTimers: false,
      );
      addTearDown(sessions.close);

      sessions.watch(ref, directory: '/work');
      await sessions.refresh(ref);
      expect(sessions.isApprovalYolo(ref), isTrue);

      await sessions.unwatch(ref);
      await sessions.sweepIdleRuns();
      expect(shell.stops, isEmpty);
    },
  );

  test(
    'thrown write rolls back speculative prompt and fast completion stays idle',
    () async {
      final shell = _FakeOmpShell()
        ..sessionReply = _sessionOut(
          owned: true,
          runs: [_runJson(sid, 'r1', alive: true, ready: true, inSize: 10)],
        )
        ..statusReply = [
          _runJson(sid, 'r1', alive: true, ready: true, inSize: 10),
        ];

      final sessions = OmpSessions(
        runs: OmpRuns(shell: shell),
        harness: harness,
        ompPath: '/usr/bin/omp',
        startTimers: false,
      );
      addTearDown(sessions.close);

      sessions.watch(ref, directory: '/work');
      await sessions.refresh(ref);

      shell.onWrite = (args, line) => Future.error(StateError('ssh drop'));
      await expectLater(
        sessions.sendPrompt(ref, const CommandId('boom'), 'will throw'),
        throwsStateError,
      );
      expect(
        sessions.store.peek(ref)!.execution?.kind.known,
        ExecutionKind.idle,
      );

      shell.onWrite = (args, line) async {
        final obj = jsonDecode(line) as Map<String, Object?>;
        final id = obj['id'] as String;
        shell.emitFollow(
          '{"type":"prompt_result","id":"$id","status":"completed",'
          '"sessionSettled":true}\n',
        );
        // Yield so watch.follow processes prompt_result before writeTracked returns.
        await Future<void>.delayed(Duration.zero);
        return HostShellResult(
          exitCode: 0,
          stdout: utf8.encode('${utf8.encode(line).length + 1}\n'),
          stderr: const [],
        );
      };
      expect(
        await sessions.sendPrompt(ref, const CommandId('fast'), 'quick'),
        OmpSendOutcome.written,
      );
      expect(
        sessions.store.peek(ref)!.execution?.kind.known,
        ExecutionKind.idle,
      );
    },
  );

  test(
    'localApprovalYolo overrides shared yolo and policy replace is size-fenced',
    () async {
      final shell = _FakeOmpShell()
        ..sessionReply = _sessionOut(
          owned: true,
          approvalYolo: true,
          runs: [
            _runJson(
              sid,
              'r-yolo',
              alive: true,
              ready: true,
              approval: 'yolo',
              inSize: 0,
              outSize: 0,
            ),
          ],
        )
        ..statusReply = [
          _runJson(
            sid,
            'r-yolo',
            alive: true,
            ready: true,
            approval: 'yolo',
            inSize: 0,
            outSize: 0,
          ),
        ]
        ..journalsByRun = {'r-yolo': const []};

      final sessions = OmpSessions(
        runs: OmpRuns(shell: shell),
        harness: harness,
        ompPath: '/usr/bin/omp',
        localApprovalYolo: (_) => false,
        startTimers: false,
      );
      addTearDown(sessions.close);

      sessions.watch(ref, directory: '/work');
      await sessions.refresh(ref);

      // Simulate peer starting a turn after _sync saw idle, before policy replace stops.
      shell.journalsByRun = {
        'r-yolo': [
          (
            sent: true,
            text: '{"id":"cw.p.peer","type":"prompt","message":"busy"}',
          ),
        ],
      };
      expect(sessions.isApprovalYolo(ref), isFalse);
      expect(sessions.isHostApprovalYolo(ref), isTrue);
      final outcome = await sessions.sendPrompt(
        ref,
        const CommandId('local-safe'),
        'hello',
      );
      expect(outcome, OmpSendOutcome.approvalMismatch);
      expect(shell.stops, isEmpty);
    },
  );

  test(
    'policy revoked during launch blocks yolo send and stale stop is fenced',
    () async {
      var localYolo = true;
      final shell = _FakeOmpShell()
        ..sessionReply = _sessionOut(owned: true, runs: const [])
        ..onLaunch = (runId) {
          // User turns Allow all OFF while launch is completing.
          localYolo = false;
          return _runJson(
            sid,
            runId,
            alive: true,
            ready: true,
            approval: 'yolo',
            inSize: 0,
            outSize: 0,
          );
        };

      final sessions = OmpSessions(
        runs: OmpRuns(shell: shell),
        harness: harness,
        ompPath: '/usr/bin/omp',
        localApprovalYolo: (_) => localYolo,
        startTimers: false,
      );
      addTearDown(sessions.close);

      sessions.watch(ref, directory: '/work');
      await sessions.refresh(ref);

      expect(
        await sessions.sendPrompt(ref, const CommandId('after-off'), 'hi'),
        OmpSendOutcome.approvalMismatch,
      );
      expect(shell.writes, isEmpty);

      // Reset to a live always-ask run whose stale check sees a peer turn.
      localYolo = false;
      shell
        ..sessionReply = _sessionOut(
          owned: true,
          runs: [_runJson(sid, 'r-stale', alive: true, ready: true)],
        )
        ..statusReply = [_runJson(sid, 'r-stale', alive: true, ready: true)]
        ..journalsByRun = {'r-stale': const []}
        ..onWrite = (args, line) {
          shell.journalsByRun = {
            'r-stale': [
              (
                sent: true,
                text: '{"id":"cw.p.peer","type":"prompt","message":"busy"}',
              ),
            ],
          };
          return Future.value(
            const HostShellResult(exitCode: 10, stdout: [], stderr: []),
          );
        };
      await sessions.refresh(ref);
      expect(
        await sessions.sendPrompt(ref, const CommandId('stale-1'), 'go'),
        OmpSendOutcome.stale,
      );
      expect(shell.stops, isEmpty);
    },
  );

  test(
    'setApproval(false) tightens outside watch.serial while sendPrompt blocks',
    () async {
      final shell = _FakeOmpShell()
        ..sessionReply = _sessionOut(
          owned: true,
          approvalYolo: true,
          runs: [
            _runJson(sid, 'r-yolo', alive: true, ready: true, approval: 'yolo'),
          ],
        )
        ..statusReply = [
          _runJson(sid, 'r-yolo', alive: true, ready: true, approval: 'yolo'),
        ];

      final sessions = OmpSessions(
        runs: OmpRuns(shell: shell),
        harness: harness,
        ompPath: '/usr/bin/omp',
        startTimers: false,
      );
      addTearDown(sessions.close);

      sessions.watch(ref, directory: '/work');
      await sessions.refresh(ref);

      final gate = Completer<HostShellResult>();
      shell.onWrite = (args, line) => gate.future;
      final blocked = sessions.sendPrompt(
        ref,
        const CommandId('block-yolo'),
        'wait',
      );
      await Future<void>.delayed(Duration.zero);

      await sessions.setApproval(ref, yolo: false);
      expect(shell.approvals, [
        [sid, 'always-ask', 'r-yolo'],
      ]);
      expect(sessions.isHostApprovalYolo(ref), isFalse);
      expect(sessions.isRunApprovalYolo(ref), isFalse);

      gate.complete(
        const HostShellResult(exitCode: 0, stdout: [50, 10], stderr: []),
      );
      await blocked;
    },
  );

  test(
    'respond matches runId across resync and preEvents do not clobber waiting',
    () async {
      final shell = _FakeOmpShell()
        ..sessionReply = _sessionOut(
          owned: true,
          runs: [_runJson(sid, 'r1', alive: true, ready: true, inSize: 0)],
        )
        ..journalLines = [
          (
            sent: false,
            text: jsonEncode({
              'type': 'extension_ui_request',
              'id': 'dlg-2',
              'method': 'select',
              'title': 'Pick',
              'options': ['A', 'B'],
            }),
          ),
        ]
        ..statusReply = [
          _runJson(sid, 'r1', alive: true, ready: true, inSize: 0),
        ];

      final sessions = OmpSessions(
        runs: OmpRuns(shell: shell),
        harness: harness,
        ompPath: '/usr/bin/omp',
        startTimers: false,
      );
      addTearDown(sessions.close);

      sessions.watch(ref, directory: '/work');
      await sessions.refresh(ref);
      final req = sessions.store.peek(ref)!.interactions.single;

      // Resync builds a new OmpRunState instance with the same runId.
      await sessions.refresh(ref);
      final outcome = await sessions.respond(
        ref,
        'dlg-2',
        const {'value': 'A'},
        expectedRunId: 'r1',
        expectedRequestId: req.id,
        expectedIdentityKey: req.identityKey,
      );
      expect(outcome, OmpSendOutcome.written);

      shell.onWrite = (args, line) async {
        shell.emitFollow(
          '${jsonEncode({
            'type': 'extension_ui_request',
            'id': 'dlg-3',
            'method': 'select',
            'title': 'Wait',
            'options': ['X', 'Y'],
          })}\n',
        );
        await Future<void>.delayed(Duration.zero);
        return HostShellResult(
          exitCode: 0,
          stdout: utf8.encode('${utf8.encode(line).length + 1}\n'),
          stderr: const [],
        );
      };
      expect(
        await sessions.sendPrompt(ref, const CommandId('wait-p'), 'run'),
        OmpSendOutcome.written,
      );
      expect(
        sessions.store.peek(ref)!.execution?.kind.known,
        ExecutionKind.waitingForInput,
      );
    },
  );
}

String _sessionOut({
  required bool owned,
  bool held = false,
  bool approvalYolo = false,
  String cwd = '/work',
  List<Map<String, Object?>> runs = const [],
}) {
  final header =
      '${owned ? 1 : 0} ${held ? 1 : 0} '
      '${approvalYolo ? 'yolo' : 'always-ask'}';
  final runLines = runs.map(jsonEncode).join('\n');
  return '$header\n$cwd\x00\x00\x00$runLines';
}

Map<String, Object?> _runJson(
  String session,
  String run, {
  required bool alive,
  required bool ready,
  String approval = 'always-ask',
  int inSize = 0,
  int outSize = 0,
  int activity = 1000,
  String started = '2026-12-29T00:00:00Z',
}) => {
  'session': session,
  'run': run,
  'pid': 1234,
  'started': started,
  'alive': alive,
  'ready': ready,
  'everYolo': approval == 'yolo',
  'approval': approval,
  'inSize': inSize,
  'outSize': outSize,
  'activity': activity,
};

final class _FakeOmpShell implements HostShell {
  String sessionReply = _sessionOut(owned: true);
  String? launchRunId;
  Map<String, Object?> Function(String runId)? onLaunch;
  List<Map<String, Object?>> statusReply = const [];
  List<({bool sent, String text})> journalLines = const [];
  Map<String, List<({bool sent, String text})>> journalsByRun = const {};
  int? journalInputOverride;
  Future<HostShellResult> Function(List<String> args, String line)? onWrite;
  Future<HostShellResult> Function(List<String> args)? nextWrite;
  final writes = <String>[];
  final stops = <String>[];
  final approvals = <List<String>>[];
  StreamController<List<int>>? _follow;

  void emitFollow(String text) {
    _follow?.add(utf8.encode(text));
  }

  @override
  Future<HostShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    if (identical(script, ompSessionScript)) {
      return HostShellResult(
        exitCode: 0,
        stdout: utf8.encode(sessionReply),
        stderr: const [],
      );
    }
    if (identical(script, ompReadScript)) {
      return const HostShellResult(exitCode: 5, stdout: [], stderr: []);
    }
    if (identical(script, ompStatusScript)) {
      final filtered = args.length >= 2
          ? statusReply.where((r) => r['run'] == args[1]).toList()
          : statusReply;
      return HostShellResult(
        exitCode: 0,
        stdout: utf8.encode(filtered.map(jsonEncode).join('\n')),
        stderr: const [],
      );
    }
    if (identical(script, ompJournalScript)) {
      final runId = args[1];
      final lines = journalsByRun[runId] ?? journalLines;
      final inBuf = StringBuffer();
      final outBuf = StringBuffer();
      final offBuf = StringBuffer();
      for (final item in lines) {
        if (item.sent) {
          offBuf.writeln('${outBuf.length}');
          inBuf.writeln(item.text);
        } else {
          outBuf.writeln(item.text);
        }
      }
      final inBytes = utf8.encode(inBuf.toString());
      final outBytes = utf8.encode(outBuf.toString());
      final offBytes = utf8.encode(offBuf.toString());
      final inLen = journalInputOverride ?? inBytes.length;
      final header = '$inLen ${outBytes.length} ${offBytes.length} 0\n';
      return HostShellResult(
        exitCode: 0,
        stdout: [...utf8.encode(header), ...offBytes, ...inBytes, ...outBytes],
        stderr: const [],
      );
    }
    if (identical(script, ompLaunchScript)) {
      final runId = launchRunId ?? args[2];
      final info =
          onLaunch?.call(runId) ??
          _runJson(args[1], runId, alive: true, ready: true, inSize: 5);
      statusReply = [info];
      return HostShellResult(
        exitCode: 0,
        stdout: utf8.encode('{"run":"$runId","pid":1234,"boot":"b"}\n'),
        stderr: const [],
      );
    }
    if (identical(script, ompWriteScript)) {
      final line = stdin == null ? '' : utf8.decode(stdin);
      writes.add(line);
      if (nextWrite case final handler?) {
        nextWrite = null;
        return handler(args);
      }
      if (onWrite case final handler?) {
        return handler(args, line);
      }
      return HostShellResult(
        exitCode: 0,
        stdout: utf8.encode('${utf8.encode(line).length + 1}\n'),
        stderr: const [],
      );
    }
    if (identical(script, ompStopScript)) {
      stops.add(args[1]);
      return const HostShellResult(exitCode: 0, stdout: [], stderr: []);
    }
    if (identical(script, ompApprovalScript)) {
      approvals.add(List<String>.of(args));
      return const HostShellResult(exitCode: 0, stdout: [], stderr: []);
    }
    return const HostShellResult(exitCode: 0, stdout: [], stderr: []);
  }

  @override
  Future<HostShellProcess> start(String script, List<String> args) async {
    await _follow?.close();
    final ctrl = StreamController<List<int>>.broadcast();
    final exit = Completer<int?>();
    _follow = ctrl;
    return HostShellProcess(
      stdout: ctrl.stream,
      stderr: const Stream.empty(),
      write: (_) {},
      closeInput: () async {},
      exitCode: exit.future,
      kill: () {
        if (!exit.isCompleted) exit.complete(0);
        unawaited(ctrl.close());
      },
    );
  }
}
