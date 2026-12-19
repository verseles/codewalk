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

void main() {
  const harness = HarnessRef(HostId('host'), HarnessInstanceId('claude'));
  const session = SessionRef(
    HostId('host'),
    HarnessInstanceId('claude'),
    'ses_one',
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
}
