import 'dart:async';
import 'dart:convert';

import 'package:codewalk/platform/sessions/claude/claude_outbox.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/platform/storage/storage_support.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_claude/harness_claude.dart';

final class _MemoryStore implements PayloadStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<bool> contains(String key) async => values.containsKey(key);

  @override
  Future<PayloadWriteResult> write(String key, String value) async {
    final same = values[key] == value;
    values[key] = value;
    return same ? PayloadWriteResult.unchanged : PayloadWriteResult.written;
  }

  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }
}

final class _NoHistory implements ClaudeHistoryPages {
  @override
  Future<ClaudeHistoryPage?> newest(String sessionId) async => null;

  @override
  Future<ClaudeHistoryPage> older(
    String sessionId,
    HistoryCursor cursor,
  ) async => const ClaudeHistoryPage(items: []);
}

final class _StaticShell implements ClaudeShell {
  final scripts = <String>[];

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    scripts.add(script);
    final stdout = switch (script) {
      claudeAgentsScript => '[]',
      claudeRunsScript => '{"runs":[]}',
      _ => '',
    };
    return ClaudeShellResult(
      exitCode: 0,
      stdout: utf8.encode(stdout),
      stderr: const [],
    );
  }

  @override
  Future<ClaudeProcess> start(String script, List<String> args) =>
      throw UnimplementedError('no launch expected');
}

final class _FakeStdin implements ClaudeStdin {
  @override
  void add(List<int> bytes) {}

  @override
  Future<void> close() async {}
}

final class _FakeProcess implements ClaudeProcess {
  final _out = StreamController<List<int>>();
  final _err = StreamController<List<int>>();
  final _in = _FakeStdin();
  final _exit = Completer<int?>();
  bool _closed = false;

  @override
  Stream<List<int>> get stdout => _out.stream;
  @override
  Stream<List<int>> get stderr => _err.stream;
  @override
  ClaudeStdin get stdin => _in;
  @override
  Future<int?> get exitCode => _exit.future;

  @override
  void kill() {
    if (_closed) return;
    _closed = true;
    if (!_out.isClosed) unawaited(_out.close());
    if (!_err.isClosed) unawaited(_err.close());
    if (!_exit.isCompleted) _exit.complete(0);
  }
}

final class _LiveShell implements ClaudeShell {
  _LiveShell(this.sessionId, this.runId);

  final String sessionId;
  final String runId;
  final scripts = <String>[];
  final processes = <_FakeProcess>[];
  bool failWrites = false;

  Map<String, Object?> get _meta => {
    'pid': 4242,
    'boot': 'boot',
    'session': sessionId,
    'run': runId,
    'started': '2026-01-01T00:00:00Z',
    'mode': 'default',
  };

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    scripts.add(script);
    if (script == claudeWriteScript && failWrites) {
      throw StateError('channel dropped');
    }
    final stdout = switch (script) {
      claudeAgentsScript => '[]',
      claudeRunsScript => jsonEncode({
        'runs': [
          {
            'dir': '/tmp/run',
            'session': sessionId,
            'run': runId,
            'meta': _meta,
            'alive': true,
            'outSize': 0,
          },
        ],
      }),
      claudeStateScript => jsonEncode({
        'meta': _meta,
        'alive': true,
        'outSize': 0,
        'inSize': 0,
      }),
      claudeLaunchScript => jsonEncode({
        'pid': 4242,
        'boot': 'boot',
        'run': args[2],
      }),
      _ => '',
    };
    return ClaudeShellResult(
      exitCode: 0,
      stdout: utf8.encode(stdout),
      stderr: const [],
    );
  }

  @override
  Future<ClaudeProcess> start(String script, List<String> args) async {
    scripts.add(script);
    final process = _FakeProcess();
    processes.add(process);
    // As Claude Code does, it says how it treats permissions.
    process._out.add(
      utf8.encode(
        '${jsonEncode({'type': 'system', 'subtype': 'status', 'session_id': sessionId, 'permissionMode': 'default'})}\n',
      ),
    );
    return process;
  }
}

ClaudeSessions _liveSessions(
  ClaudeShell shell, {
  Future<String?> Function(String directory)? resolveLaunchDirectory,
  Duration uncertainRetryDelay = const Duration(milliseconds: 50),
}) => ClaudeSessions(
  runs: ClaudeRuns(
    shell: shell,
    stateRoot: '/tmp/opencode/claude-outbox-state/codewalk/claude',
  ),
  harness: const HarnessRef(HostId('host'), HarnessInstanceId('claude')),
  history: _NoHistory(),
  claudePath: '/bin/true',
  resolveLaunchDirectory: resolveLaunchDirectory,
  uncertainRetryDelay: uncertainRetryDelay,
  startTimers: false,
);

Future<void> _waitLive(ClaudeSessions sessions, SessionRef ref) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (sessions.phase(ref) != ClaudeWatchPhase.live ||
      sessions.liveRun(ref) == null ||
      !sessions.isAttached(ref)) {
    if (DateTime.now().isAfter(deadline)) fail('live session did not attach');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  const harness = HarnessRef(HostId('host'), HarnessInstanceId('claude'));
  const session = SessionRef(
    HostId('host'),
    HarnessInstanceId('claude'),
    '00000000-0000-4000-8000-000000000001',
  );
  final profile = EndpointProfile(
    id: 'profile-a',
    label: 'Server',
    endpoint: Uri.parse('http://127.0.0.1:4096'),
  );

  late _MemoryStore store;
  late ClaudeSessions sessions;
  late ClaudeOutbox outbox;
  late String key;
  late DateTime currentTime;
  late bool projectAvailable;

  setUp(() async {
    currentTime = DateTime.utc(2026, 12, 18);
    store = _MemoryStore();
    projectAvailable = true;
    sessions = ClaudeSessions(
      runs: ClaudeRuns(
        shell: LocalClaudeShell(
          sh: '/bin/sh',
          environment: {
            'HOME': '/tmp/opencode',
            'XDG_STATE_HOME': '/tmp/opencode/claude-outbox-state',
          },
        ),
        stateRoot: '/tmp/opencode/claude-outbox-state/codewalk/claude',
      ),
      harness: harness,
      history: _NoHistory(),
      claudePath: '/bin/true',
      startTimers: false,
    );
    outbox = ClaudeOutbox(
      sessions: sessions,
      profile: profile,
      store: store,
      canSend: (_) => true,
      projectAvailable: (_) async => projectAvailable,
      isCurrent: () => true,
      queue: KeySerialExecutor(),
      now: () => currentTime,
    );
    final digest = sha256.convert(
      utf8.encode(
        '${profile.bindingRevision}|${profile.endpoint}|${session.storageKey}',
      ),
    );
    key = 'cw2.claudeOutbox.$digest';
  });

  tearDown(() => sessions.close());

  test('an unavailable project refuses a prompt before recording it', () async {
    projectAvailable = false;
    final result = await outbox.submit(
      session: session,
      commandId: const CommandId('cmd_unavailable_project'),
      draft: PromptDraft(text: 'hello'),
      delivery: Delivery.immediate,
    );
    expect(result.refusal, 'projectDirectoryUnavailable');
    expect(result.entry, isNull);
    expect(await outbox.entries(session), isEmpty);
  });

  test('malformed or foreign ledgers throw StateError on reads and '
      'mutations', () async {
    const payloads = [
      'not json',
      '{"version":1,"entries":[]}',
      '[{"id":"cmd_1"}]',
      '[{"id":"cmd_1","text":"hi","created":"2026-12-18T00:00:00.000Z",'
          '"updated":"2026-12-18T00:00:00.000Z","state":"bogus",'
          '"replays":0,"fence":"none","takenBack":false}]',
    ];
    for (final payload in payloads) {
      store.values[key] = payload;
      await expectLater(
        outbox.entries(session),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('Saved prompts are unreadable'),
          ),
        ),
        reason: payload,
      );
      await expectLater(
        outbox.reconcile(session, const CommandId('cmd_1')),
        throwsStateError,
        reason: payload,
      );
      await expectLater(
        outbox.cancel(session, const CommandId('cmd_1')),
        throwsStateError,
        reason: payload,
      );
      await expectLater(
        outbox.dismiss(session, const CommandId('cmd_1')),
        throwsStateError,
        reason: payload,
      );
      final submitted = await outbox.submit(
        session: session,
        commandId: const CommandId('cmd_2'),
        draft: PromptDraft(text: 'hello'),
        delivery: Delivery.immediate,
      );
      expect(submitted.refusal, 'unreadable', reason: payload);
      expect(submitted.entry, isNull, reason: payload);
    }
  });

  test('a fenced untaken-back row does not keep a pending settle', () async {
    final submitted = await outbox.submit(
      session: session,
      commandId: const CommandId('cmd_fenced'),
      draft: PromptDraft(text: 'hello'),
      delivery: Delivery.immediate,
    );
    expect(submitted.entry, isNotNull);
    final cancelled = await outbox.cancel(
      session,
      const CommandId('cmd_fenced'),
    );
    expect(cancelled.entry?.fence, isNot(CancellationFence.none));
    expect(cancelled.entry?.takenBack, isFalse);
    expect(cancelled.entry?.state, isNot(SubmissionKind.cancelled));
    currentTime = currentTime.add(const Duration(minutes: 5));
    final result = await outbox.settleWithSchedule(session);
    expect(result.changed, isFalse);
    expect(result.pending, isFalse);
    expect(result.wait, isNull);
    expect((await outbox.entries(session)).single.replays, 0);
  });

  test('a pending row still replays and schedules a backed-off wait', () async {
    final submitted = await outbox.submit(
      session: session,
      commandId: const CommandId('cmd_pending'),
      draft: PromptDraft(text: 'hello'),
      delivery: Delivery.immediate,
    );
    expect(submitted.entry?.state, SubmissionKind.uncertain);
    currentTime = currentTime.add(const Duration(seconds: 2));
    final result = await outbox.settleWithSchedule(session);
    expect(result.changed, isTrue);
    expect(result.pending, isTrue);
    expect(result.wait, const Duration(seconds: 2));
    expect((await outbox.entries(session)).single.replays, 1);
  });

  test('a resume-time project refusal is rejected while unknown outcomes stay '
      'uncertain', () async {
    final shell = _StaticShell();
    final live = _liveSessions(
      shell,
      resolveLaunchDirectory: (_) async => null,
    );
    addTearDown(live.close);
    final refusedRef = SessionRef(harness.host, harness.harness, claudeNewId());
    live.watch(refusedRef, directory: '/tmp/opencode');
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (live.phase(refusedRef) != ClaudeWatchPhase.live) {
      if (DateTime.now().isAfter(deadline)) fail('refused watch not live');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final box = ClaudeOutbox(
      sessions: live,
      profile: profile,
      store: store,
      canSend: (_) => true,
      projectAvailable: (_) async => true,
      isCurrent: () => true,
      queue: KeySerialExecutor(),
      now: () => currentTime,
    );
    final rejected = await box.submit(
      session: refusedRef,
      commandId: const CommandId('cmd_refused_resume'),
      draft: PromptDraft(text: 'hello'),
      delivery: Delivery.immediate,
    );
    expect(rejected.entry?.state, SubmissionKind.rejected);
    expect(rejected.entry?.reason, 'projectDirectoryUnavailable');
    expect(shell.scripts.where((s) => s == claudeLaunchScript), isEmpty);

    final unknownRef = SessionRef(harness.host, harness.harness, claudeNewId());
    final unknown = await box.submit(
      session: unknownRef,
      commandId: const CommandId('cmd_unknown_outcome'),
      draft: PromptDraft(text: 'hello'),
      delivery: Delivery.immediate,
    );
    expect(unknown.entry?.state, SubmissionKind.uncertain);
  });

  test('a refused replay stays uncertain and still settles when its UUID is '
      'journaled', () async {
    final shell = _StaticShell();
    final live = _liveSessions(
      shell,
      resolveLaunchDirectory: (_) async => null,
    );
    addTearDown(live.close);
    live.watch(session, directory: '/tmp/opencode');
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (live.phase(session) != ClaudeWatchPhase.live) {
      if (DateTime.now().isAfter(deadline)) fail('refused watch not live');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    const command = CommandId('cmd_replayed_refusal');
    final uuid = claudeMessageUuid(command);
    store.values[key] = jsonEncode([
      {
        'id': command.value,
        'text': 'hello',
        'created': currentTime.toIso8601String(),
        'updated': currentTime.toIso8601String(),
        'state': 'uncertain',
        'reason': null,
        'replays': 0,
        'fence': 'none',
        'takenBack': false,
      },
    ]);
    final box = ClaudeOutbox(
      sessions: live,
      profile: profile,
      store: store,
      canSend: (_) => true,
      projectAvailable: (_) async => true,
      isCurrent: () => true,
      queue: KeySerialExecutor(),
      now: () => currentTime,
    );
    currentTime = currentTime.add(const Duration(seconds: 2));
    final replayed = await box.reconcile(session, command);
    expect(replayed.entry?.state, SubmissionKind.uncertain);
    expect(replayed.entry?.reason, 'projectDirectoryUnavailable');
    expect(shell.scripts.where((s) => s == claudeLaunchScript), isEmpty);

    live.apply(
      session,
      (meta) => ItemUpserted(
        meta: meta,
        item: UserInput(
          meta: ItemMeta(
            id: ItemId(uuid),
            generation: 'journal',
            status: const OpenValue.known(ItemStatus.completed),
            source: meta.source,
          ),
          text: 'hello',
          delivery: const OpenValue.known(DeliveryState.delivered),
          commandId: command,
          confirmed: true,
        ),
      ),
    );
    final settled = await box.reconcile(session, command);
    expect(settled.entry?.state, SubmissionKind.delivered);
    expect(settled.entry?.reason, isNull);
  });

  test('a live run skips the project preflight on submit and replay', () async {
    final sessionId = claudeNewId();
    final runId = claudeNewId();
    final shell = _LiveShell(sessionId, runId);
    final ref = SessionRef(harness.host, harness.harness, sessionId);
    final live = _liveSessions(
      shell,
      uncertainRetryDelay: const Duration(milliseconds: 1),
    );
    addTearDown(live.close);
    var calls = 0;
    final box = ClaudeOutbox(
      sessions: live,
      profile: profile,
      store: store,
      canSend: (_) => true,
      projectAvailable: (_) async {
        calls++;
        return false;
      },
      isCurrent: () => true,
      queue: KeySerialExecutor(),
      now: () => currentTime,
    );
    live.watch(ref, directory: '/tmp/opencode');
    await _waitLive(live, ref);

    final first = await box.submit(
      session: ref,
      commandId: const CommandId('cmd_live_first'),
      draft: PromptDraft(text: 'hello'),
      delivery: Delivery.immediate,
    );
    expect(first.refusal, isNull);
    expect(first.entry?.state, SubmissionKind.admitted);
    expect(calls, 0);

    shell.failWrites = true;
    final pending = await box.submit(
      session: ref,
      commandId: const CommandId('cmd_live_pending'),
      draft: PromptDraft(text: 'second'),
      delivery: Delivery.immediate,
    );
    expect(pending.entry?.state, SubmissionKind.uncertain);
    shell.failWrites = false;
    currentTime = currentTime.add(const Duration(seconds: 3));
    calls = 0;
    final reconciled = await box.reconcile(
      ref,
      const CommandId('cmd_live_pending'),
    );
    expect(reconciled.posts, 1);
    expect(reconciled.entry?.state, SubmissionKind.admitted);
    expect(calls, 0);
  });
}
