import 'dart:async';
import 'dart:io';

import 'package:codewalk/platform/sessions/claude/claude_live_directory.dart';
import 'package:codewalk/platform/sessions/claude/claude_live_handle.dart';
import 'package:codewalk/platform/sessions/claude/claude_servers.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/sessions/command_ids.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/prompt_outbox.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_stop.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_claude/harness_claude.dart';

import 'claude_rig.dart';
import 'claude_target.dart';

typedef _Env = ({
  ClaudeUnderTest target,
  ClaudeServers servers,
  ClaudeFixedMode mode,
  PayloadStore payloads,
  ClaudeLiveDirectory directory,
});

void defineFakeClaudeScenarios() {
  group('fake-only Claude scenarios', () {
    late FakeClaudeTarget target;

    setUp(() async {
      target = await FakeClaudeTarget.start();
    });
    tearDown(() async {
      for (final pid in target.runPids) {
        try {
          Process.killPid(pid, ProcessSignal.sigkill);
        } on Object {
          // Already gone.
        }
      }
      await target.stop();
    });

    Future<_Env> env({ClaudeShell? shell, PayloadStore? payloads}) async {
      final servers = ClaudeServers(
        linger: Duration.zero,
        backoff: const [3600],
        connect: target.connect,
        runShell: shell ?? target.shell,
      );
      final mode = ClaudeFixedMode(PermissionMode.ask);
      payloads ??= ClaudeMemoryStore();
      final directory = directoryOf(
        target: target,
        servers: servers,
        mode: mode,
        payloads: payloads,
      );
      addTearDown(directory.close);
      return (
        target: target,
        servers: servers,
        mode: mode,
        payloads: payloads,
        directory: directory,
      );
    }

    Future<ClaudeLiveHandle> open(_Env h, SessionRef ref) async {
      final handle =
          await h.directory.open(
                profile: claudeProfile,
                credential: claudeCredential,
                session: ref,
              )
              as ClaudeLiveHandle;
      addTearDown(handle.close);
      await until(
        () => handle.current.phase == SessionLivePhase.live,
        'live view',
      );
      return handle;
    }

    Future<(SessionRef, ClaudeLiveHandle)> create(_Env h) async {
      final creation = h.directory.creationFor(claudeProfile, claudeCredential);
      final gate = await creation.projectTrust(directory: target.project);
      if (gate != null) expect(await gate.approve(), isTrue);
      final made = await creation.create(
        directory: target.project,
        title: 'Fake',
      );
      expect(made.outcome, SessionActionOutcome.accepted);
      return (made.session!, await open(h, made.session!));
    }

    Future<OutboxSubmission> send(ClaudeLiveHandle handle, String text) =>
        handle.outbox!.submit(
          session: handle.session,
          commandId: mintCommandId(),
          draft: PromptDraft(text: text),
          delivery: Delivery.immediate,
        );

    int answers(ClaudeLiveHandle handle) =>
        handle.current.state?.timeline
            .whereType<AssistantText>()
            .where((item) => item.complete && item.text.contains('391'))
            .length ??
        0;

    Future<void> waitAnswer(ClaudeLiveHandle handle, {int count = 1}) =>
        until(() => answers(handle) >= count, 'answer $count');

    Future<InteractionRequest> waitPermission(ClaudeLiveHandle handle) async {
      InteractionRequest? found;
      await until(() {
        for (final request
            in handle.current.state?.interactions ??
                const <InteractionRequest>[]) {
          if (request.kind.known == InteractionKind.permission) {
            found = request;
            return true;
          }
        }
        return false;
      }, 'permission request');
      return found!;
    }

    Future<void> waitSettled(ClaudeLiveHandle handle) => until(
      () =>
          !handle.canStop &&
          !handle.stopState.busy &&
          handle.stopState.phase != SessionStopPhase.requested &&
          handle.stopState.phase != SessionStopPhase.requesting &&
          handle.current.state?.execution?.kind.known == ExecutionKind.idle,
      'turn and stop settled',
    );

    test(
      'a foreign process makes the session read-only until it ends',
      () async {
        final h = await env();
        final (ref, first) = await create(h);
        first.close();
        for (final pid in target.runPids) {
          Process.killPid(pid, ProcessSignal.sigkill);
        }
        await until(() {
          return target.runPids.isEmpty;
        }, 'own run gone');
        target.setAgents([
          {
            'pid': 424242,
            'sessionId': ref.nativeId,
            'cwd': target.project,
            'status': 'busy',
            'kind': 'interactive',
          },
        ]);
        final waiting = await open(h, ref);
        final ownership = waiting.current.state!.info!.ownership;
        expect(ownership.kind, OwnershipKind.runningElsewhere);
        expect(ownership.proof?.source, 'claude-agents');
        expect(waiting.outbox, isNull);
        expect(waiting.canStop, isFalse);
        expect(
          waiting.canReplyForm(
            InteractionRequest(
              id: const InteractionId('placeholder'),
              owner: SessionOwner(ref),
              kind: const OpenValue.known(InteractionKind.form),
              title: 'placeholder',
              form: FormSpec(fields: const []),
            ),
          ),
          isFalse,
        );
        expect(waiting.supportsReplies, isFalse);
        expect(waiting.canChangeSelection, isFalse);
        await waiting.selectAgent(agentId: 'plan', id: mintCommandId());
        expect(waiting.selectionState.selection?.modeId, isNot('plan'));
        expect(target.runPids, isEmpty);
        waiting.close();

        target.setAgents(const []);
        final resumed = await open(h, ref);
        expect(
          resumed.current.state!.info!.ownership.kind,
          isNot(OwnershipKind.runningElsewhere),
        );
        expect(resumed.outbox, isNotNull);
        expect(resumed.supportsReplies, isTrue);
      },
    );

    test(
      'stop while a permission request is open ends one settled stop',
      () async {
        final h = await env();
        final (_, handle) = await create(h);
        await send(handle, 'SCRIPT:sh');
        await waitPermission(handle);
        await handle.stop(id: mintCommandId());
        await waitSettled(handle);
        expect(handle.stopState.phase, isNot(SessionStopPhase.unconfirmed));
        expect(handle.current.state!.interactions, isEmpty);
        await send(handle, 'SCRIPT:text');
        await waitAnswer(handle);
      },
    );

    test('interrupting a stubborn turn resends once and settles', () async {
      final h = await env();
      final (_, handle) = await create(h);
      await send(handle, 'SCRIPT:stubborn');
      await until(() => handle.canStop, 'stubborn turn running');
      final first = handle.stop(id: mintCommandId());
      final second = handle.stop(id: mintCommandId());
      await Future.wait([first, second]);
      await waitSettled(handle);
      expect(handle.stopState.phase, isNot(SessionStopPhase.requested));
      expect(handle.stopState.phase, isNot(SessionStopPhase.requesting));
      await send(handle, 'SCRIPT:text');
      await waitAnswer(handle);
    });

    test(
      'an idle outbox is not polled and a pending row still replays',
      () async {
        final counts = _CountingStore();
        final h = await env(payloads: counts);
        final (_, _) = await create(h);
        // Let the initial discovery settle finish, then watch an idle gap.
        await Future<void>.delayed(const Duration(milliseconds: 1800));
        counts.outboxReads = 0;
        await Future<void>.delayed(const Duration(milliseconds: 2400));
        expect(counts.outboxReads, 0, reason: 'idle outbox read on a timer');

        final shell = _FlakyWriteShell(target.shell);
        final pending = await env(shell: shell);
        final (_, pendingHandle) = await create(pending);
        shell.failNextWrites = 4;
        final submitted = await send(pendingHandle, 'SCRIPT:text');
        expect(submitted.entry?.state, SubmissionKind.uncertain);
        await until(
          () =>
              pendingHandle.current.state?.timeline
                  .whereType<AssistantText>()
                  .any((item) => item.complete && item.text.contains('391')) ==
              true,
          'pending row replayed by timer',
        );
        expect(
          pendingHandle.current.state!.timeline.whereType<UserInput>().length,
          1,
        );
      },
    );

    test(
      'an idle read-only session schedules no repeating settle timer',
      () async {
        final counts = _CountingStore();
        final h = await env(payloads: counts);
        final (ref, first) = await create(h);
        first.close();
        target.setAgents([
          {
            'pid': 424242,
            'sessionId': ref.nativeId,
            'cwd': target.project,
            'status': 'idle',
            'kind': 'interactive',
          },
        ]);
        var oneSecondTimers = 0;
        await runZoned(
          () async {
            final waiting =
                await h.directory.open(
                      profile: claudeProfile,
                      credential: claudeCredential,
                      session: ref,
                    )
                    as ClaudeLiveHandle;
            addTearDown(waiting.close);
            await until(
              () => waiting.current.phase == SessionLivePhase.live,
              'read-only live view',
            );
            expect(
              waiting.current.state!.info!.ownership.kind,
              OwnershipKind.runningElsewhere,
            );
            await Future<void>.delayed(const Duration(milliseconds: 3600));
          },
          zoneSpecification: ZoneSpecification(
            createTimer: (self, parent, zone, duration, f) {
              if (duration == const Duration(seconds: 1)) oneSecondTimers++;
              return parent.createTimer(zone, duration, f);
            },
          ),
        );
        expect(oneSecondTimers, 1);
      },
    );

    test(
      'a fenced untaken-back row schedules no repeating settle timer',
      () async {
        final counts = _CountingStore();
        final shell = _FlakyWriteShell(target.shell);
        final h = await env(shell: shell, payloads: counts);
        final (_, handle) = await create(h);
        await Future<void>.delayed(const Duration(milliseconds: 1800));
        shell.failNextWrites = 1000;
        final id = mintCommandId();
        final submitted = await handle.outbox!.submit(
          session: handle.session,
          commandId: id,
          draft: PromptDraft(text: 'SCRIPT:text'),
          delivery: Delivery.immediate,
        );
        expect(submitted.entry?.state, SubmissionKind.uncertain);
        final cancelled = await handle.outbox!.cancel(handle.session, id);
        expect(cancelled.entry?.fence, isNot(CancellationFence.none));
        expect(cancelled.entry?.takenBack, isFalse);
        expect(cancelled.entry?.state, isNot(SubmissionKind.cancelled));
        await Future<void>.delayed(const Duration(milliseconds: 400));
        counts.outboxReads = 0;
        await Future<void>.delayed(const Duration(milliseconds: 2400));
        expect(counts.outboxReads, 0, reason: 'fenced row polled on a timer');
      },
    );

    test('a pending row while read-only replays once sendable', () async {
      final shell = _FlakyWriteShell(target.shell);
      final h = await env(shell: shell);
      final (_, handle) = await create(h);
      shell.failNextWrites = 4;
      final submitted = await send(handle, 'SCRIPT:text');
      expect(submitted.entry?.state, SubmissionKind.uncertain);
      target.setAgents([
        {
          'pid': 424242,
          'sessionId': handle.session.nativeId,
          'cwd': target.project,
          'status': 'idle',
          'kind': 'interactive',
        },
      ]);
      h.directory.wake(resumed: true);
      await until(
        () =>
            handle.outbox == null &&
            handle.current.state?.info?.ownership.kind ==
                OwnershipKind.runningElsewhere,
        'read-only with pending row',
      );
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(answers(handle), 0);
      target.setAgents(const []);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      h.directory.wake(resumed: true);
      await until(
        () => answers(handle) >= 1,
        'pending row replayed once sendable',
      );
      expect(handle.current.state!.timeline.whereType<UserInput>().length, 1);
    });

    test(
      'an uncertain send is reconciled with the same UUID and runs once',
      () async {
        final shell = _FlakyWriteShell(target.shell);
        final h = await env(shell: shell);
        final (_, handle) = await create(h);
        shell.failNextWrites = 4;
        final submitted = await send(handle, 'SCRIPT:text');
        expect(submitted.entry, isNotNull, reason: submitted.refusal);
        expect(submitted.entry!.state, SubmissionKind.uncertain);
        await until(
          () =>
              handle.current.state?.timeline.whereType<AssistantText>().any(
                (item) => item.complete && item.text.contains('391'),
              ) ==
              true,
          'single answer after resend',
        );
        await until(
          () =>
              handle.current.state!.timeline.whereType<UserInput>().length == 1,
          'single user row',
        );
        expect(shell.successfulWrites, greaterThanOrEqualTo(1));
        final deadline = DateTime.now().add(const Duration(seconds: 10));
        OutboxEntry? entry;
        while (DateTime.now().isBefore(deadline)) {
          entry = (await handle.outbox!.entries(handle.session)).single;
          if (entry.state == SubmissionKind.delivered) break;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(entry?.state, SubmissionKind.delivered);
      },
    );

    test(
      'a follower dropping mid-line re-attaches without loss or duplicate',
      () async {
        final shell = _DroppingFollowShell(target.shell);
        final h = await env(shell: shell);
        final (_, handle) = await create(h);
        await send(handle, 'SCRIPT:text');
        await waitAnswer(handle);
        await until(() {
          return shell.droppedOnce;
        }, 'follower dropped mid-line');
        await waitAnswer(handle);
        expect(answers(handle), 1);
        expect(handle.current.state!.timeline.whereType<UserInput>().length, 1);
      },
    );

    test(
      'a truncated run log triggers a resync and the session keeps working',
      () async {
        final h = await env();
        final (ref, handle) = await create(h);
        await send(handle, 'SCRIPT:text');
        await waitAnswer(handle);
        await waitSettled(handle);
        final stateRoot =
            '${target.environment['XDG_STATE_HOME']}/codewalk/claude';
        final logs = Directory('$stateRoot/${ref.nativeId}')
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('/out.jsonl'))
            .toList();
        expect(logs, isNotEmpty);
        for (final log in logs) {
          log.writeAsStringSync('');
        }
        h.directory.wake(resumed: true);
        await until(
          () => handle.current.phase == SessionLivePhase.live,
          'resync reattached',
        );
        await send(handle, 'SCRIPT:text');
        await until(
          () =>
              handle.current.state?.timeline.whereType<AssistantText>().any(
                (item) => item.complete && item.text.contains('391'),
              ) ==
              true,
          'answer after resync',
        );
      },
    );
  });
}

final class _FlakyWriteShell implements ClaudeShell {
  _FlakyWriteShell(this._inner);
  final ClaudeShell _inner;
  int failNextWrites = 0;
  int successfulWrites = 0;

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    if (identical(script, claudeWriteScript) && failNextWrites > 0) {
      failNextWrites--;
      throw StateError('channel dropped');
    }
    final result = await _inner.run(
      script,
      args,
      stdin: stdin,
      timeout: timeout,
    );
    if (identical(script, claudeWriteScript) && result.exitCode == 0) {
      successfulWrites++;
    }
    return result;
  }

  @override
  Future<ClaudeProcess> start(String script, List<String> args) =>
      _inner.start(script, args);
}

/// Cuts the first follower's stdout in the middle of a line, as a dropped
/// channel would.
final class _DroppingFollowShell implements ClaudeShell {
  _DroppingFollowShell(this._inner);
  final ClaudeShell _inner;
  bool droppedOnce = false;

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) => _inner.run(script, args, stdin: stdin, timeout: timeout);

  @override
  Future<ClaudeProcess> start(String script, List<String> args) async {
    final process = await _inner.start(script, args);
    if (droppedOnce || !identical(script, claudeFollowScript)) return process;
    droppedOnce = true;
    return _PartialFollower(process);
  }
}

final class _PartialFollower implements ClaudeProcess {
  _PartialFollower(this._inner) {
    late final StreamSubscription<List<int>> subscription;
    subscription = _inner.stdout.listen(
      (chunk) {
        final newline = chunk.indexOf(10);
        final end = newline < 0 ? chunk.length : newline;
        if (end > 0) {
          _out.add(chunk.sublist(0, (end / 2).ceil()));
        }
        _inner.kill();
        subscription.cancel();
        _close();
      },
      onDone: _close,
      onError: (Object _) {
        _close();
      },
      cancelOnError: true,
    );
  }

  final ClaudeProcess _inner;
  final _out = StreamController<List<int>>();
  final _exit = Completer<int?>();

  void _close() {
    if (!_out.isClosed) unawaited(_out.close());
    if (!_exit.isCompleted) _exit.complete(0);
  }

  @override
  Stream<List<int>> get stdout => _out.stream;
  @override
  Stream<List<int>> get stderr => _inner.stderr;
  @override
  ClaudeStdin get stdin => _inner.stdin;
  @override
  Future<int?> get exitCode => _exit.future;
  @override
  void kill() => _inner.kill();
}

final class _CountingStore implements PayloadStore {
  final _inner = ClaudeMemoryStore();
  int outboxReads = 0;

  @override
  Future<String?> read(String key) {
    if (key.startsWith('cw2.claudeOutbox.')) outboxReads++;
    return _inner.read(key);
  }

  @override
  Future<bool> contains(String key) => _inner.contains(key);

  @override
  Future<PayloadWriteResult> write(String key, String value) =>
      _inner.write(key, value);

  @override
  Future<void> remove(String key) => _inner.remove(key);
}
