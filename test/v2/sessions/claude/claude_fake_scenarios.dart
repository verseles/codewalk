import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/sessions/claude/claude_catalog_source.dart';
import 'package:codewalk/platform/sessions/claude/claude_files.dart';
import 'package:codewalk/platform/sessions/claude/claude_live_directory.dart';
import 'package:codewalk/platform/sessions/claude/claude_live_handle.dart';
import 'package:codewalk/platform/sessions/claude/claude_servers.dart';
import 'package:codewalk/platform/sessions/claude/claude_support.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/sessions/command_ids.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/prompt_outbox.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_activity.dart';
import 'package:codewalk/shared/sessions/session_catalog_changes.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_permission_reply.dart';
import 'package:codewalk/shared/sessions/session_side_question.dart';
import 'package:codewalk/shared/sessions/session_stop.dart';
import 'package:codewalk/shared/sessions/session_turn_actions.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../storage/storage_fakes.dart';
import 'claude_rig.dart';
import 'claude_sources_support.dart';
import 'claude_target.dart';

typedef _Env = ({
  ClaudeUnderTest target,
  ClaudeServers servers,
  ClaudeFixedMode mode,
  PayloadStore payloads,
  ClaudeLiveDirectory directory,
});

final class _FlipOnLaunchShell implements ClaudeShell {
  _FlipOnLaunchShell(this.inner, this.onLaunch);

  final ClaudeShell inner;
  final FutureOr<void> Function() onLaunch;
  bool fired = false;

  @override
  Future<ClaudeProcess> start(String script, List<String> args) =>
      inner.start(script, args);

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    final result = await inner.run(
      script,
      args,
      stdin: stdin,
      timeout: timeout,
    );
    if (script == claudeLaunchScript && !fired) {
      fired = true;
      await onLaunch();
    }
    return result;
  }
}

/// Answers [code] instead of running the scripts that hold [failing].
final class _FailingShell implements ClaudeShell {
  _FailingShell(this.inner);

  final ClaudeShell inner;
  String? failing;

  /// Refuses only what is written with this text in it.
  String? refusing;

  @override
  Future<ClaudeProcess> start(String script, List<String> args) =>
      inner.start(script, args);

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    if (refusing case final text?
        when stdin != null &&
            utf8.decode(stdin, allowMalformed: true).contains(text)) {
      return const ClaudeShellResult(exitCode: 64, stdout: [], stderr: []);
    }
    if (failing case final text? when script.contains(text)) {
      return const ClaudeShellResult(exitCode: 1, stdout: [], stderr: []);
    }
    return inner.run(script, args, stdin: stdin, timeout: timeout);
  }
}

final class _ProbeFiles implements ClaudeRemoteFiles {
  _ProbeFiles(this.inner);

  final LocalTestFiles inner;
  final canonicalPaths = <String>[];
  Completer<void>? closeGate;
  Completer<void>? closeEntered;

  @override
  Future<String?> home() => inner.home();

  @override
  Future<String?> canonical(String path) async {
    canonicalPaths.add(path);
    return inner.canonical(path);
  }

  @override
  Future<bool?> isDirectory(String path) => inner.isDirectory(path);

  @override
  Future<List<ClaudeFileEntry>?> list(String path) => inner.list(path);

  @override
  Future<void> close() async {
    final waitingForEntry = closeEntered;
    if (waitingForEntry != null && !waitingForEntry.isCompleted) {
      waitingForEntry.complete();
    }
    final waitForRelease = closeGate;
    if (waitForRelease != null) await waitForRelease.future;
    await inner.close();
  }
}

/// The same machine, reached without SSH.
final class _ThisComputer implements HostConnection {
  _ThisComputer(this.inner);

  final HostConnection inner;

  @override
  Future<void> get done => inner.done;
  @override
  Future<void> close() => inner.close();
  @override
  Future<SshRunResult> run(
    String command, {
    List<int>? stdin,
    Duration? timeout,
  }) => inner.run(command, stdin: stdin, timeout: timeout);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Holds the command that resolves a directory.
final class _HeldDirectory implements SshConnection {
  _HeldDirectory(this.inner);

  final SshConnection inner;
  final entered = Completer<void>();
  final gate = Completer<void>();

  @override
  Future<void> get done => inner.done;
  @override
  Future<void> close() => inner.close();
  @override
  Future<SshRunResult> run(
    String command, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    if (_resolves(command)) {
      if (!entered.isCompleted) entered.complete();
      await gate.future;
    }
    return inner.run(command, stdin: stdin, timeout: timeout);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

bool _resolves(String command) =>
    command.contains('pwd -P') && command.startsWith("sh -c 'cd -P");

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

    Future<_Env> env({
      ClaudeShell? shell,
      PayloadStore? payloads,
      ClaudeFilesOpener? files,
      V2MetadataStore? kept,
      ClaudeConnect? connect,
    }) async {
      final servers = ClaudeServers(
        catalogStore: kept,
        linger: Duration.zero,
        backoff: const [3600],
        connect: connect ?? target.connect,
        runShell: shell ?? target.shell,
      );
      final mode = ClaudeFixedMode(PermissionMode.ask);
      payloads ??= ClaudeMemoryStore();
      final directory = directoryOf(
        target: target,
        servers: servers,
        mode: mode,
        payloads: payloads,
        files: files,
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

    /// What each run of [ref] wrote. A run makes and removes its lock while
    /// this looks, so a folder that is gone is no failure.
    List<File> outputs(SessionRef ref) {
      List<FileSystemEntity> inside(Directory folder) {
        try {
          return folder.listSync();
        } on PathNotFoundException {
          return const [];
        }
      }

      Iterable<File> files(Directory folder) => inside(folder).expand(
        (entry) =>
            entry is Directory ? files(entry) : [if (entry is File) entry],
      );
      return [
        for (final file in files(
          Directory(target.environment['XDG_STATE_HOME']!),
        ))
          if (file.path.contains(ref.nativeId) &&
              file.path.endsWith('out.jsonl'))
            file,
      ];
    }

    /// The permission requests the runs of [ref] wrote.
    Future<List<String>> asked(SessionRef ref) async => [
      for (final file in outputs(ref))
        for (final line in file.readAsLinesSync())
          if (line.contains('"can_use_tool"')) line,
    ];

    /// The mode the run of [ref] said last that it is in.
    String? told(SessionRef ref) => [
      for (final file in outputs(ref))
        for (final match in RegExp(
          r'"permissionMode": ?"(\w+)"',
        ).allMatches(file.readAsStringSync()))
          match[1]!,
    ].lastOrNull;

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
      'creation that loses its slot after launch is uncertain with its ref',
      () async {
        late _Env h;
        late _FlipOnLaunchShell shell;
        shell = _FlipOnLaunchShell(target.shell, () {
          h.directory.reconcileProfiles(
            profiles: [claudeProfile],
            credentials: {claudeProfile.id: claudeCredential},
            available: false,
          );
        });
        h = await env(shell: shell);
        final made = await h.directory
            .creationFor(claudeProfile, claudeCredential)
            .create(directory: target.project, title: 'Lost slot');
        expect(shell.fired, isTrue);
        expect(made.outcome, SessionActionOutcome.uncertain);
        expect(made.session, isNotNull);
        expect(made.session!.host, claudeTestHarness.host);
        expect(made.session!.harness, claudeTestHarness.harness);
        expect(target.runPids, isNotEmpty);
      },
    );

    test(
      'creation closed during launch keeps its minted ref and leaves the run '
      'alive',
      () async {
        late _Env h;
        late _FlipOnLaunchShell shell;
        shell = _FlipOnLaunchShell(target.shell, () async {
          await h.directory.close();
        });
        h = await env(shell: shell);
        final made = await h.directory
            .creationFor(claudeProfile, claudeCredential)
            .create(directory: target.project, title: 'Closed');
        expect(shell.fired, isTrue);
        expect(made.outcome, SessionActionOutcome.uncertain);
        expect(made.session, isNotNull);
        expect(made.session!.host, claudeTestHarness.host);
        expect(made.session!.harness, claudeTestHarness.harness);
        expect(target.runPids, isNotEmpty);
        expect(
          target.commands.where((command) => command == claudeStopScript),
          isEmpty,
        );
      },
    );

    test('a side question stays out of the conversation (#728)', () async {
      final h = await env();
      final (_, handle) = await create(h);
      await send(handle, 'SCRIPT:text');
      await waitAnswer(handle);
      final before = handle.current.state!.timeline.length;
      final port = handle.sideQuestions!;
      expect(port.canAsk, isTrue);
      expect(await port.ask('abc'), (
        outcome: SessionSideQuestionOutcome.answered,
        text: 'cba',
      ));
      expect(
        (await port.ask('SCRIPT:lost')).outcome,
        SessionSideQuestionOutcome.notFound,
      );
      expect(handle.current.state!.timeline, hasLength(before));
      handle.close();
      expect(port.canAsk, isFalse);
    });

    test(
      'the model and effort chosen survive a restart of the app (#717)',
      () async {
        final kept = V2MetadataStore(backend: FakeMetadataBackend());
        final h = await env(kept: kept);
        final (ref, handle) = await create(h);
        await until(
          () => handle.selectionState.models.isNotEmpty,
          'model catalog',
        );
        await handle.selectModel(
          modelId: 'sonnet',
          providerId: 'anthropic',
          variant: 'low',
          id: mintCommandId(),
        );
        await send(handle, 'SCRIPT:text');
        await waitAnswer(handle);
        expect(handle.selectionState.selection?.modelVariant, 'low');
        await h.directory.close();

        final again = await open(await env(kept: kept), ref);
        await waitAnswer(again);
        expect(again.selectionState.selection?.modelId, 'sonnet');
        expect(again.selectionState.selection?.modelVariant, 'low');

        // Another device knows the model the run reports, by the catalog's name,
        // and changes it there.
        final otherEnv = await env();
        final other = await open(otherEnv, ref);
        await waitAnswer(other);
        await until(
          () => other.selectionState.selection?.modelId == 'sonnet',
          'model named by the catalog',
        );
        again.close();
        await other.selectModel(
          modelId: 'haiku',
          providerId: 'anthropic',
          variant: null,
          id: mintCommandId(),
        );
        await send(other, 'SCRIPT:text');
        await waitAnswer(other, count: 2);
        await otherEnv.directory.close();

        // So the choice kept here is not used over that one.
        final back = await open(await env(kept: kept), ref);
        await waitAnswer(back, count: 2);
        await until(
          () => back.selectionState.selection?.modelId == 'haiku',
          'model chosen elsewhere',
        );
        expect(back.selectionState.selection?.modelVariant, isNull);
      },
    );

    test('a kept model gives way to the one that answered since, with no run '
        'alive (#717)', () async {
      final kept = V2MetadataStore(backend: FakeMetadataBackend());
      final h = await env(kept: kept);
      final (ref, handle) = await create(h);
      await until(
        () => handle.selectionState.models.isNotEmpty,
        'model catalog',
      );
      await handle.selectModel(
        modelId: 'sonnet',
        providerId: 'anthropic',
        variant: 'low',
        id: mintCommandId(),
      );
      await send(handle, 'SCRIPT:text');
      await waitAnswer(handle);
      await h.directory.close();
      for (final pid in target.runPids) {
        Process.killPid(pid, ProcessSignal.sigkill);
      }
      final transcript = Directory(target.configRoot)
          .listSync(recursive: true)
          .whereType<File>()
          .singleWhere((file) => file.path.endsWith('${ref.nativeId}.jsonl'));
      final said = jsonDecode(transcript.readAsLinesSync().last) as Map;
      transcript.writeAsStringSync(
        '${jsonEncode({
          ...said.cast<String, Object?>(),
          'type': 'assistant',
          'uuid': '00000000-0000-4000-8000-00000000aaaa',
          'parentUuid': said['uuid'],
          'message': {
            'id': 'msg_elsewhere',
            'type': 'message',
            'role': 'assistant',
            'model': 'claude-haiku-5-5',
            'content': [
              {'type': 'text', 'text': 'It is 391.'},
            ],
          },
        })}\n',
        mode: FileMode.append,
      );

      final back = await open(await env(kept: kept), ref);
      await waitAnswer(back);
      await until(
        () => back.selectionState.selection?.modelId == null,
        'the kept choice dropped',
      );
      expect(back.selectionState.selection?.modelVariant, isNull);
    });

    test(
      'an effort chosen before the app closed reaches the next run (#717)',
      () async {
        final kept = V2MetadataStore(backend: FakeMetadataBackend());
        final h = await env(kept: kept);
        final (ref, handle) = await create(h);
        await send(handle, 'SCRIPT:text');
        await waitAnswer(handle);
        final first = target.runPids.toSet();
        // The app closes before Claude Code answers (#727).
        unawaited(
          handle.selectModel(
            modelId: 'sonnet',
            providerId: 'anthropic',
            variant: 'high',
            id: mintCommandId(),
          ),
        );
        await h.directory.close();

        final again = await open(await env(kept: kept), ref);
        await waitAnswer(again);
        expect(again.selectionState.selection?.modelVariant, 'high');
        await send(again, 'SCRIPT:text');
        await waitAnswer(again, count: 2);
        expect(target.runPids.toSet().difference(first), isNotEmpty);
      },
    );

    test(
      'a sub-agent opens read only and shows what it writes (#713)',
      () async {
        final h = await env();
        const main = '00000000-0000-4000-8000-0000000000aa';
        final folder = Directory(
          '${target.configRoot}/projects/-p/$main/subagents',
        )..createSync(recursive: true);
        final file = File('${folder.path}/agent-abc.jsonl');
        final about = File('${folder.path}/agent-abc.meta.json');
        void tell({required bool finished}) => about.writeAsStringSync(
          jsonEncode({
            'description': 'Look around',
            if (finished) 'finished': true,
          }),
        );
        var said = 0;
        String id(int n) => '00000000-0000-4000-8000-00000000000$n';
        void say(String text) {
          final line = jsonEncode({
            'type': 'assistant',
            'isSidechain': true,
            'agentId': 'abc',
            'uuid': id(said + 1),
            'parentUuid': said == 0 ? null : id(said),
            'sessionId': main,
            'cwd': target.project,
            'timestamp': '2026-12-25T10:00:0${said}Z',
            'message': {
              'id': 'msg_$said',
              'role': 'assistant',
              'model': 'claude-haiku-5-5',
              'content': [
                {'type': 'text', 'text': text},
              ],
            },
          });
          said++;
          file.writeAsStringSync('$line\n', mode: FileMode.append);
        }

        tell(finished: false);
        say('first');
        final source = ClaudeCatalogSource(
          claudeProfile,
          claudeCredential,
          servers: h.servers,
        );
        addTearDown(source.close);
        final row = await source.read(claudeTestRef('abc')).result;
        final handle = await open(h, row.info.ref);
        List<String> texts() => [
          for (final item
              in handle.current.state?.timeline ?? const <TimelineItem>[])
            if (item is AssistantText) item.text,
        ];
        ExecutionKind? kind() => handle.current.state?.execution?.kind.known;
        expect(texts(), ['first']);
        expect(handle.current.state?.info?.title, 'Look around');
        expect(handle.current.state?.info?.lineage.parent, claudeTestRef(main));
        expect(handle.supportsSelection, isFalse);
        expect(handle.sideQuestions, isNull);
        await until(() => kind() == ExecutionKind.running, 'at work');
        say('second');
        tell(finished: true);
        await until(() => texts().length == 2, 'the new line');
        expect(texts(), ['first', 'second']);
        await until(() => kind() == ExecutionKind.idle, 'the end');
        expect(target.runPids, isEmpty);
      },
    );

    test('Allow all makes Claude Code itself ask for nothing, and turning it '
        'off is asked about again (#719)', () async {
      final h = await env();
      h.mode.mode = PermissionMode.allowAll;
      final (ref, handle) = await create(h);
      final mode = handle.selectionState.selection?.permissionMode;
      expect(mode, isNot('bypassPermissions'));
      await send(handle, 'SCRIPT:sh');
      await waitAnswer(handle);
      expect(await asked(ref), isEmpty);
      // The mode picked by the user is what shows.
      expect(handle.selectionState.selection?.permissionMode, mode);
      expect(
        handle.selectionState.modes.map((entry) => entry.id),
        isNot(contains('bypassPermissions')),
      );

      h.mode.mode = PermissionMode.ask;
      await send(handle, 'SCRIPT:sh');
      final request = await waitPermission(handle);
      expect(await asked(ref), hasLength(1));
      h.mode.mode = PermissionMode.allowAll;
      await waitAnswer(handle, count: 2);
      expect(handle.current.state!.interactions, isEmpty);
      expect(request.autoApprovable, isTrue);

      // A plan is still planned.
      await handle.selectAgent(agentId: 'plan', id: mintCommandId());
      expect(handle.selectionState.selection?.permissionMode, 'plan');
      await send(handle, 'SCRIPT:sh');
      await waitAnswer(handle, count: 3);
      expect(await asked(ref), hasLength(2));
    });

    test('a run left skipping permissions asks again after the app reopens '
        'with Allow all off (#719)', () async {
      final h = await env();
      h.mode.mode = PermissionMode.allowAll;
      final (ref, handle) = await create(h);
      await send(handle, 'SCRIPT:sh');
      await waitAnswer(handle);
      expect(await asked(ref), isEmpty);
      final pids = target.runPids;
      await h.directory.close();

      expect(told(ref), 'bypassPermissions');
      final again = await open(await env(), ref);
      // Opening it is enough.
      await until(() => told(ref) != 'bypassPermissions', 'a run that asks');
      await send(again, 'SCRIPT:sh');
      await waitPermission(again);
      expect(target.runPids, pids);
      expect(await asked(ref), hasLength(1));
    });

    test('a plan left before the app closed is not shown when it reopens '
        '(#719)', () async {
      final h = await env();
      h.mode.mode = PermissionMode.allowAll;
      final (ref, handle) = await create(h);
      await handle.selectAgent(agentId: 'plan', id: mintCommandId());
      // At once, before the run told how it started.
      expect(handle.selectionState.selection?.permissionMode, 'plan');
      await send(handle, 'SCRIPT:text');
      await waitAnswer(handle);
      expect(handle.selectionState.selection?.permissionMode, 'plan');
      await handle.selectAgent(agentId: 'default', id: mintCommandId());
      await until(() => told(ref) == 'bypassPermissions', 'the plan left');
      await h.directory.close();

      final after = await env();
      after.mode.mode = PermissionMode.allowAll;
      final again = await open(after, ref);
      await send(again, 'SCRIPT:text');
      await waitAnswer(again, count: 2);
      expect(again.selectionState.selection?.permissionMode, isNot('plan'));
      expect(told(ref), 'bypassPermissions');
    });

    test('approving a plan leaves the run as Allow all wants (#719)', () async {
      final h = await env();
      h.mode.mode = PermissionMode.allowAll;
      final (ref, handle) = await create(h);
      await handle.selectAgent(agentId: 'plan', id: mintCommandId());
      await send(handle, 'SCRIPT:plan');
      InteractionRequest? plan;
      await until(() {
        plan = handle.current.state?.interactions.firstOrNull;
        return plan != null;
      }, 'plan approval');
      await handle.reply(
        request: plan!,
        response: ApprovalResponse('allow'),
        id: mintCommandId(),
      );
      await waitAnswer(handle);
      expect(handle.selectionState.selection?.permissionMode, isNot('plan'));
      final before = (await asked(ref)).length;
      await send(handle, 'SCRIPT:sh');
      await waitAnswer(handle, count: 2);
      expect(await asked(ref), hasLength(before));
    });

    test('Allow all switched on and off at once ends off, and off while the '
        'conversation was closed counts when it opens (#719)', () async {
      final h = await env();
      final (ref, handle) = await create(h);
      await until(() => handle.selectionState.models.isNotEmpty, 'catalog');
      h.mode
        ..mode = PermissionMode.allowAll
        ..mode = PermissionMode.ask;
      await send(handle, 'SCRIPT:sh');
      final request = await waitPermission(handle);
      await handle.reply(
        request: request,
        response: ApprovalResponse('allow'),
        id: mintCommandId(),
      );
      await waitAnswer(handle);

      h.mode.mode = PermissionMode.allowAll;
      await send(handle, 'SCRIPT:sh');
      await waitAnswer(handle, count: 2);
      expect(await asked(ref), hasLength(1));
      final other = await create(h);
      handle.close();
      h.mode.mode = PermissionMode.ask;
      final again = await open(h, ref);
      await send(again, 'SCRIPT:sh');
      await waitPermission(again);
      expect(await asked(ref), hasLength(2));
      other.$2.close();
    });

    test('a new conversation keeps its picked mode where skipping is refused '
        '(#719)', () async {
      target.environment['FAKE_CLAUDE_NO_BYPASS'] = '1';
      final h = await env();
      h.mode.mode = PermissionMode.allowAll;
      final made = await h.directory
          .creationFor(claudeProfile, claudeCredential)
          .create(
            directory: target.project,
            title: 'Picked',
            initialSelection: const Selection(modeId: 'acceptEdits'),
          );
      final handle = await open(h, made.session!);
      await send(handle, 'SCRIPT:sh');
      await waitAnswer(handle);
      expect(handle.selectionState.selection?.permissionMode, 'acceptEdits');
    });

    test(
      'where Claude Code refuses it, Allow all answers as before (#719)',
      () async {
        target.environment['FAKE_CLAUDE_NO_BYPASS'] = '1';
        final h = await env();
        h.mode.mode = PermissionMode.allowAll;
        final (ref, handle) = await create(h);
        await send(handle, 'SCRIPT:sh');
        await waitAnswer(handle);
        expect(await asked(ref), hasLength(1));
        // The mode picked is the one used and shown, also by a new run.
        await handle.selectAgent(agentId: 'acceptEdits', id: mintCommandId());
        for (final pid in target.runPids) {
          Process.killPid(pid, ProcessSignal.sigkill);
        }
        await send(handle, 'SCRIPT:sh');
        // The run that died took its answer from this fake's history.
        for (var tries = 0; tries < 200; tries++) {
          if ((await asked(ref)).length == 2 && answers(handle) >= 1) break;
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(await asked(ref), hasLength(2));
        expect(handle.selectionState.selection?.permissionMode, 'acceptEdits');
      },
    );

    test('a request of a sub-agent is answered in the conversation, by hand '
        'or by Allow all (#715)', () async {
      final h = await env();
      final (ref, handle) = await create(h);
      final made = File('${target.project}/sub.txt');
      await send(handle, 'SCRIPT:subask');
      final request = await waitPermission(handle);
      final owner = request.owner as SessionOwner;
      expect(owner.session, isNot(ref));
      expect(owner.origin, ref);
      expect(handle.canReply(request), isTrue);
      final reply = handle.reply(
        request: request,
        response: ApprovalResponse('allow'),
        id: mintCommandId(),
      );
      // Its card tells that the answer is on its way.
      expect(
        handle.replyState(request.id, owner: owner.session).phase,
        SessionPermissionReplyPhase.requesting,
      );
      await reply;
      await waitAnswer(handle);
      expect(made.existsSync(), isTrue);
      expect(handle.current.state!.interactions, isEmpty);

      made.deleteSync();
      h.mode.mode = PermissionMode.allowAll;
      await send(handle, 'SCRIPT:subask');
      await waitAnswer(handle, count: 2);
      expect(made.existsSync(), isTrue);
    });

    test('initialize catalog is saved under the probed version for the next '
        'draft', () async {
      target.environment['FAKE_CLAUDE_INIT_VERSION'] = '9.9.9';
      final h = await env();
      final made = await h.directory
          .creationFor(claudeProfile, claudeCredential)
          .create(directory: target.project, title: 'Catalog');
      expect(made.outcome, SessionActionOutcome.accepted);
      final handle = await open(h, made.session!);
      addTearDown(handle.close);
      final lease = h.servers.acquire(claudeProfile, claudeCredential);
      addTearDown(lease.release);
      await lease.server.ready();
      final version = claudeVersion(lease.server);
      expect(version, isNot('9.9.9'));
      await until(
        () => lease.server.data.catalog(version) != null,
        'catalog saved under the probed version',
      );
      final source = ClaudeCatalogSource(
        claudeProfile,
        claudeCredential,
        servers: h.servers,
      );
      addTearDown(source.close);
      final defaults = await source.draftDefaults(directory: target.project);
      expect(defaults.models.map((model) => model.id), contains('default'));
      // Named, and never sent as the user's choice (#709).
      final settings = Directory('${target.project}/.claude')..createSync();
      File(
        '${settings.path}/settings.local.json',
      ).writeAsStringSync('{"model":"some-model"}');
      final named = await source.draftDefaults(directory: target.project);
      expect(named.model, 'some-model');
      expect(named.selection?.modelId, isNull);
      // Settings that cannot be read name nothing, not the account's default.
      File('${settings.path}/settings.local.json').deleteSync();
      final account = await source.draftDefaults(directory: target.project);
      expect(account.model, isNotNull);
      final unread = await source.draftDefaults(directory: 'a\u0000b');
      expect(unread.models, isNotEmpty);
      expect(unread.model, isNull);
      // It may be one without Auto.
      expect(unread.selection?.modeId, 'default');
    });

    test('a symlinked project launches at its canonical directory', () async {
      final h = await env();
      final link = Link('${target.project}-link');
      addTearDown(() {
        if (link.existsSync()) link.deleteSync();
      });
      link.createSync(target.project);
      final made = await h.directory
          .creationFor(claudeProfile, claudeCredential)
          .create(directory: link.path, title: 'Linked');
      expect(made.outcome, SessionActionOutcome.accepted);
      final handle = await open(h, made.session!);
      expect(
        handle.current.state?.info?.project?.canonicalDirectory,
        target.project,
      );
    });

    test('a missing project directory is refused before launch', () async {
      final h = await env();
      final made = await h.directory
          .creationFor(claudeProfile, claudeCredential)
          .create(directory: '${target.project}/missing', title: 'Missing');
      expect(made.outcome, SessionActionOutcome.unavailable);
      expect(
        target.commands.where((command) => command == claudeLaunchScript),
        isEmpty,
      );
      expect(target.runPids, isEmpty);
    });

    test(
      'on this computer creation walks the project directory once',
      () async {
        final files = _ProbeFiles(LocalTestFiles('/'));
        final h = await env(
          files: (_) async => files,
          connect: (endpoint, access) async =>
              _ThisComputer(await target.connect(endpoint, access)),
        );
        final made = await h.directory
            .creationFor(claudeProfile, claudeCredential)
            .create(directory: target.project, title: 'Single resolution');
        expect(made.outcome, SessionActionOutcome.accepted);
        expect(files.canonicalPaths, [target.project]);
      },
    );

    test('creation resolves the project directory with one command '
        '(#760)', () async {
      final h = await env(files: (_) async => throw StateError('files'));
      final made = await h.directory
          .creationFor(claudeProfile, claudeCredential)
          .create(directory: '${target.project}/.', title: 'One command');
      expect(made.outcome, SessionActionOutcome.accepted);
      // Once by the connection and once by the shell under it.
      expect(target.commands.where(_resolves).toSet(), hasLength(1));
      expect(target.commands.where(_resolves).length, lessThanOrEqualTo(2));
    });

    test(
      'a pending directory resolution that loses currency launches nothing',
      () async {
        late _HeldDirectory held;
        final h = await env(
          connect: (endpoint, access) async =>
              held = _HeldDirectory(await target.connect(endpoint, access)),
        );
        final creating = h.directory
            .creationFor(claudeProfile, claudeCredential)
            .create(directory: target.project, title: 'Pending');
        await until(() => target.commands.isNotEmpty, 'connected');
        await held.entered.future;
        h.directory.reconcileProfiles(
          profiles: [claudeProfile],
          credentials: {claudeProfile.id: claudeCredential},
          available: false,
        );
        held.gate.complete();
        final made = await creating;
        expect(made.outcome, SessionActionOutcome.unavailable);
        expect(
          target.commands.where((command) => command == claudeLaunchScript),
          isEmpty,
        );
        expect(target.runPids, isEmpty);
      },
    );

    test(
      'currency lost while closing the directory resolver launches nothing',
      () async {
        final files = _ProbeFiles(LocalTestFiles('/'))
          ..closeGate = Completer<void>()
          ..closeEntered = Completer<void>();
        final h = await env(
          files: (_) async => files,
          connect: (endpoint, access) async =>
              _ThisComputer(await target.connect(endpoint, access)),
        );
        final creating = h.directory
            .creationFor(claudeProfile, claudeCredential)
            .create(directory: target.project, title: 'Closing');
        await files.closeEntered!.future;
        h.directory.reconcileProfiles(
          profiles: [claudeProfile],
          credentials: {claudeProfile.id: claudeCredential},
          available: false,
        );
        files.closeGate!.complete();
        final made = await creating;
        expect(made.outcome, SessionActionOutcome.unavailable);
        expect(
          target.commands.where((command) => command == claudeLaunchScript),
          isEmpty,
        );
        expect(target.runPids, isEmpty);
      },
    );

    test(
      'a background agent of another session blocks neither models nor send',
      () async {
        target.setAgents([
          {
            'id': 'agent-bg',
            'cwd': target.project,
            'kind': 'background',
            'startedAt': 1700000000,
            'sessionId': '11111111-1111-4111-8111-111111111111',
            'name': 'bg',
            'state': 'running',
          },
        ]);
        final h = await env();
        final (_, handle) = await create(h);
        await until(
          () => handle.selectionState.models.isNotEmpty,
          'model catalog',
        );
        final submitted = await send(handle, 'SCRIPT:text');
        expect(submitted.entry, isNotNull, reason: submitted.refusal);
        await waitAnswer(handle);
      },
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
        // Creating may still hold its watch (ClaudeSlot.create), which this
        // open then shares; that watch re-reads owners on reuse instead of
        // waiting for runTick to notice the killed run, so this first handle
        // turns read-only.
        final waiting = await open(h, ref);
        await until(
          () =>
              waiting.current.state!.info!.ownership.kind ==
                  OwnershipKind.runningElsewhere &&
              waiting.outbox == null,
          'foreign owner seen',
        );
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
        // A watch still held from creating re-reads its owners in the
        // background on this open.
        await until(
          () =>
              resumed.current.state!.info!.ownership.kind !=
                  OwnershipKind.runningElsewhere &&
              resumed.outbox != null,
          'foreign owner gone',
        );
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
            // The view goes live before the owner listing answers, by most of
            // a second on a busy host.
            await until(
              () =>
                  waiting.current.phase == SessionLivePhase.live &&
                  waiting.current.state!.info!.ownership.kind ==
                      OwnershipKind.runningElsewhere,
              'read-only live view',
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
        // The answer may come before the write that asked for it returns.
        await until(() => shell.successfulWrites >= 1, 'write returned');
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
      'an older completed compaction notice does not hide a new compaction',
      () async {
        final h = await env();
        const sessionId = '11111111-1111-4111-8111-111111111111';
        const u0 = '22222222-2222-4222-8222-222222222222';
        const a0 = '33333333-3333-4333-8333-333333333333';
        const old = '44444444-4444-4444-8444-444444444444';
        const u1 = '55555555-5555-4555-8555-555555555555';
        const a1 = '66666666-6666-4666-8666-666666666666';
        _seedTranscript(target, sessionId, [
          _seedUser(u0, null, 'SCRIPT:text', target.project, sessionId),
          _seedAssistantText(a0, u0, 'ANSWER', target.project, sessionId),
          {
            'type': 'system',
            'subtype': 'compact_boundary',
            'uuid': old,
            'parentUuid': a0,
            'sessionId': sessionId,
            'cwd': target.project,
            'timestamp': '2026-01-01T00:00:02.000Z',
            'compactMetadata': {'trigger': 'manual'},
          },
          _seedUser(u1, old, 'SCRIPT:text', target.project, sessionId),
          _seedAssistantText(a1, u1, 'ANSWER', target.project, sessionId),
        ]);
        target.environment['FAKE_CLAUDE_COMPACT_DELAY'] = '1.0';
        final ref = SessionRef(
          HostId(claudeProfile.id),
          HarnessInstanceId(claudeProfile.id),
          sessionId,
        );
        final handle = await open(h, ref);
        await until(
          () =>
              handle.current.state!.timeline
                  .whereType<Notice>()
                  .where(
                    (item) =>
                        item.kind.known == NoticeKind.compaction &&
                        item.status.known == ItemStatus.completed,
                  )
                  .length ==
              1,
          'older compaction notice',
        );
        final turns = handle.turnActions!;
        final first = await turns.compact(id: mintCommandId());
        expect(first.applied, isTrue, reason: '${first.receipt?.error}');
        await Future<void>.delayed(const Duration(milliseconds: 250));
        expect(turns.state.compacting, isTrue);
        await until(
          () =>
              handle.current.state!.timeline
                      .whereType<Notice>()
                      .where(
                        (item) =>
                            item.kind.known == NoticeKind.compaction &&
                            item.status.known == ItemStatus.completed,
                      )
                      .length ==
                  2 &&
              !turns.state.compacting,
          'first compaction notice',
        );
        await waitSettled(handle);
        final second = await turns.compact(id: mintCommandId());
        expect(second.applied, isTrue, reason: '${second.receipt?.error}');
        await Future<void>.delayed(const Duration(milliseconds: 250));
        expect(turns.state.compacting, isTrue);
        await until(
          () =>
              handle.current.state!.timeline
                      .whereType<Notice>()
                      .where(
                        (item) =>
                            item.kind.known == NoticeKind.compaction &&
                            item.status.known == ItemStatus.completed,
                      )
                      .length ==
                  3 &&
              !turns.state.compacting,
          'second compaction notice',
        );
      },
    );

    test(
      'a compaction that compacts nothing ends though it is never seen running',
      () async {
        target.environment['FAKE_CLAUDE_COMPACT_NOTHING'] = '1';
        final shell = _HoldingFollowShell(target.shell);
        final h = await env(shell: shell);
        final (_, handle) = await create(h);
        await send(handle, 'SCRIPT:text');
        await waitAnswer(handle);
        await waitSettled(handle);
        final turns = handle.turnActions!;
        shell.hold();
        final result = await turns.compact(id: mintCommandId());
        expect(result.applied, isTrue, reason: '${result.receipt?.error}');
        await until(() => shell.held.contains('"completed"'), 'whole turn');
        expect(turns.state.compacting, isTrue);
        shell.release();
        await until(() => !turns.state.compacting, 'compaction over');
        expect(turns.unavailable(SessionTurnAction.compact), isNull);
        expect(
          handle.current.state!.timeline.whereType<Notice>().where(
            (item) => item.kind.known == NoticeKind.compaction,
          ),
          isEmpty,
        );
      },
    );

    test(
      'a compaction whose process dies unseen does not stay running',
      () async {
        target.environment['FAKE_CLAUDE_COMPACT_DELAY'] = '30';
        final shell = _HoldingFollowShell(target.shell);
        final h = await env(shell: shell);
        final (_, handle) = await create(h);
        await send(handle, 'SCRIPT:text');
        await waitAnswer(handle);
        await waitSettled(handle);
        final turns = handle.turnActions!;
        shell.hold();
        final result = await turns.compact(id: mintCommandId());
        expect(result.applied, isTrue, reason: '${result.receipt?.error}');
        await until(() => shell.held.contains('compacting'), 'compaction');
        expect(turns.state.compacting, isTrue);
        for (final pid in target.runPids) {
          Process.killPid(pid, ProcessSignal.sigkill);
        }
        shell.drop();
        await until(() => !turns.state.compacting, 'compaction over');
      },
    );

    test('a compaction whose run ends while its request is held does not stay '
        'running', () async {
      target.environment['FAKE_CLAUDE_COMPACT_DELAY'] = '30';
      final shell = _HoldingFollowShell(target.shell);
      final h = await env(shell: shell);
      final (_, handle) = await create(h);
      await send(handle, 'SCRIPT:text');
      await waitAnswer(handle);
      await waitSettled(handle);
      final turns = handle.turnActions!;
      final written = Completer<void>();
      shell
        ..hold()
        ..writing = written.future;
      final compacting = turns.compact(id: mintCommandId());
      await until(() => shell.held.contains('compacting'), 'compaction');
      final own = handle.current.state!.info!.ownership.kind;
      for (final pid in target.runPids) {
        Process.killPid(pid, ProcessSignal.sigkill);
      }
      shell.drop();
      await until(
        () => handle.current.state!.info!.ownership.kind != own,
        'run ended',
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(turns.state.compacting, isTrue);
      written.complete();
      final result = await compacting;
      expect(result.applied, isTrue, reason: '${result.receipt?.error}');
      expect(turns.state.compacting, isFalse);
    });

    test("another turn's end does not end a waiting compaction", () async {
      final shell = _HoldingFollowShell(target.shell);
      final h = await env(shell: shell);
      final (_, handle) = await create(h);
      await send(handle, 'SCRIPT:text');
      await waitAnswer(handle);
      await waitSettled(handle);
      final turns = handle.turnActions!;
      int outcomes() =>
          handle.current.state!.timeline.whereType<TurnOutcome>().length;
      final before = outcomes();
      shell.hold();
      final result = await turns.compact(id: mintCommandId());
      expect(result.applied, isTrue, reason: '${result.receipt?.error}');
      await until(() => shell.held.contains('"completed"'), 'whole turn');
      shell.inject({
        'type': 'system',
        'subtype': 'status',
        'status': 'requesting',
      });
      await until(
        () =>
            handle.current.state!.execution?.kind.known ==
            ExecutionKind.running,
        'other turn running',
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      shell.inject({
        'type': 'result',
        'subtype': 'success',
        'is_error': false,
        'uuid': '99999999-9999-4999-8999-999999999999',
      });
      await until(() => outcomes() == before + 1, 'other turn over');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(turns.state.compacting, isTrue);
      shell.release();
      await until(() => !turns.state.compacting, 'compaction over');
      expect(outcomes(), before + 2);
    });

    test(
      'loading an older compaction notice does not end a running compaction',
      () async {
        final h = await env();
        const sessionId = '12121212-1212-4121-8121-121212121212';
        String uuid(String prefix, int value) =>
            '00000000-0000-4000-8000-${(value + prefix.length).toRadixString(16).padLeft(12, '0')}';
        final u0 = uuid('u0', 1);
        final a0 = uuid('a0', 2);
        final old = uuid('old', 3);
        final entries = <Map<String, Object?>>[
          _seedUser(u0, null, 'SCRIPT:text', target.project, sessionId),
          _seedAssistantText(a0, u0, 'ANSWER', target.project, sessionId),
          {
            'type': 'system',
            'subtype': 'compact_boundary',
            'uuid': old,
            'parentUuid': a0,
            'sessionId': sessionId,
            'cwd': target.project,
            'timestamp': '2026-01-01T00:00:02.000Z',
            'compactMetadata': {'trigger': 'manual'},
          },
        ];
        var parent = old;
        var counter = 10;
        for (var i = 0; i < 28; i++) {
          final u = uuid('u', counter++);
          final a = uuid('a', counter++);
          entries
            ..add(
              _seedUser(u, parent, 'SCRIPT:text $i', target.project, sessionId),
            )
            ..add(
              _seedAssistantText(a, u, 'ANSWER $i', target.project, sessionId),
            );
          parent = a;
        }
        _seedTranscript(target, sessionId, entries);
        target.environment['FAKE_CLAUDE_COMPACT_DELAY'] = '2.0';
        final ref = SessionRef(
          HostId(claudeProfile.id),
          HarnessInstanceId(claudeProfile.id),
          sessionId,
        );
        final handle = await open(h, ref);
        await until(
          () =>
              handle.canLoadOlderHistory &&
              !handle.current.state!.timeline.any(
                (item) =>
                    item is Notice && item.kind.known == NoticeKind.compaction,
              ),
          'newest page without the old compaction notice',
        );
        final turns = handle.turnActions!;
        final first = await turns.compact(id: mintCommandId());
        expect(first.applied, isTrue, reason: '${first.receipt?.error}');
        await Future<void>.delayed(const Duration(milliseconds: 250));
        expect(turns.state.compacting, isTrue);
        await handle.loadOlderHistory();
        await until(
          () => handle.current.state!.timeline.any(
            (item) =>
                item is Notice &&
                item.kind.known == NoticeKind.compaction &&
                item.status.known == ItemStatus.completed,
          ),
          'older compaction notice loaded',
        );
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(
          turns.state.compacting,
          isTrue,
          reason: 'older page notice must not end compaction',
        );
        await until(
          () =>
              handle.current.state!.timeline
                      .whereType<Notice>()
                      .where(
                        (item) =>
                            item.kind.known == NoticeKind.compaction &&
                            item.status.known == ItemStatus.completed,
                      )
                      .length ==
                  2 &&
              !turns.state.compacting,
          'new compaction notice',
        );
      },
    );

    test(
      'undo is unavailable on idle history without an attached run',
      () async {
        final h = await env();
        const sessionId = '77777777-7777-4777-8777-777777777777';
        const u0 = '88888888-8888-4888-8888-888888888888';
        const a0 = '99999999-9999-4999-8999-999999999999';
        _seedTranscript(target, sessionId, [
          _seedUser(u0, null, 'FIRST', target.project, sessionId),
          _seedAssistantText(a0, u0, 'ANSWER', target.project, sessionId),
        ]);
        final ref = SessionRef(
          HostId(claudeProfile.id),
          HarnessInstanceId(claudeProfile.id),
          sessionId,
        );
        final handle = await open(h, ref);
        final turns = handle.turnActions!;
        expect(turns.state.filesOnly, isTrue);
        expect(
          turns.unavailable(SessionTurnAction.undo),
          SessionTurnUnavailable.offline,
        );
        expect(
          turns.unavailable(SessionTurnAction.redoNext),
          SessionTurnUnavailable.noRevert,
        );
        final visible = handle.current.state!.timeline
            .whereType<UserInput>()
            .length;
        expect(visible, 1);
      },
    );

    test('what a conversation that is not open waits for, and its end, are '
        'told by the list (#729)', () async {
      final h = await env();
      h.mode.mode = PermissionMode.ask;
      final (ref, handle) = await create(h);
      final source = ClaudeCatalogSource(
        claudeProfile,
        claudeCredential,
        servers: h.servers,
        refreshInterval: Duration.zero,
      );
      addTearDown(source.close);
      Future<SessionActivity> activity() =>
          source.activity(directories: {target.project});

      expect((await activity()).running, isNot(contains(ref)));
      await send(handle, 'SCRIPT:sh');
      Iterable<InteractionRequest> asks() =>
          handle.current.state?.interactions ?? const [];
      await until(() => asks().isNotEmpty, 'the request');
      final waits = await activity();
      expect(waits.running, contains(ref));
      expect(waits.waiting, {ref});
      expect(waits.asks![ref]!.single.kind, InteractionKind.permission);
      expect(waits.ends, isEmpty);
      await handle.reply(
        request: asks().first,
        response: ApprovalResponse('allow'),
        id: mintCommandId(),
      );
      await waitAnswer(handle);
      await waitSettled(handle);
      final after = await activity();
      expect(after.running, isNot(contains(ref)));
      expect(after.waiting, isEmpty);
      expect(after.ends[ref]?.outcome, SessionOutcome.succeeded);

      // Closed while it works: what it asks for later is signalled, though no
      // stream tells of it (one look every 10 s).
      final changes = await h.directory.catalogChanges(
        profile: claudeProfile,
        credential: claudeCredential,
      );
      addTearDown(changes.close);
      await send(handle, 'SCRIPT:sh');
      handle.close();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await changes.signals
          .firstWhere((signal) => signal is SessionActivityChanged)
          .timeout(const Duration(seconds: 25));
      expect((await activity()).waiting, {ref});
    });

    test('an end that was on the screen when the conversation closed is no '
        'news (#729)', () async {
      final h = await env();
      final (ref, handle) = await create(h);
      final source = ClaudeCatalogSource(
        claudeProfile,
        claudeCredential,
        servers: h.servers,
        refreshInterval: Duration.zero,
      );
      addTearDown(source.close);
      Future<SessionActivity> activity() =>
          source.activity(directories: {target.project});
      await activity();
      await send(handle, 'hello');
      await waitAnswer(handle);
      await waitSettled(handle);
      handle.close();
      expect((await activity()).ends, isEmpty);
    });

    group('undo takes the message out of the conversation (#724)', () {
      List<String> said(SessionLiveHandle handle) {
        final cut = handle.turnActions!.state.revert?.anchor;
        return [
          for (final item in confirmedSessionTurns(handle.current.state))
            if (cut == null || item.meta.anchor!.compareTo(cut) < 0) item.text,
        ];
      }

      /// Sends [text] and waits for its own answer: an earlier one is on the
      /// timeline already.
      Future<void> tell(ClaudeLiveHandle handle, String text) async {
        await send(handle, text);
        await until(() {
          final items = handle.current.state?.timeline.toList() ?? const [];
          final at = items.lastIndexWhere(
            (item) => item is UserInput && item.text == text,
          );
          return at >= 0 && items.skip(at).any((item) => item is AssistantText);
        }, 'the answer to $text');
        await waitSettled(handle);
      }

      Future<ClaudeLiveHandle> talk(_Env h, List<String> prompts) async {
        final (_, handle) = await create(h);
        for (final prompt in prompts) {
          await tell(handle, prompt);
        }
        return handle;
      }

      UserInput prompt(SessionLiveHandle handle, String text) => handle
          .current
          .state!
          .timeline
          .whereType<UserInput>()
          .lastWhere((item) => item.text == text);
      SessionConversationRevert cuts(SessionLiveHandle handle) =>
          handle.turnActions! as SessionConversationRevert;

      test('until redo, and for good with the next prompt', () async {
        final h = await env();
        final handle = await talk(h, ['SCRIPT:text one', 'SCRIPT:text two']);
        final turns = handle.turnActions!;
        final two = prompt(handle, 'SCRIPT:text two');
        expect((turns as SessionFilesUndo).cutsConversation(two.id), isTrue);
        expect(
          (turns as SessionFilesUndo).cutsConversation(
            prompt(handle, 'SCRIPT:text one').id,
          ),
          isFalse,
        );
        Future<void> cut() async => expect(
          (await cuts(
            handle,
          ).stageConversation(two.id, id: mintCommandId())).applied,
          isTrue,
        );
        await cut();
        expect(turns.state.staged, isTrue);
        expect(said(handle), ['SCRIPT:text one']);
        expect(
          turns.unavailable(SessionTurnAction.compact),
          SessionTurnUnavailable.revertStaged,
        );
        final back = await turns.redoNext(id: mintCommandId());
        expect((back.applied, back.cleared), (true, true));
        expect(turns.state.staged, isFalse);
        expect(said(handle), ['SCRIPT:text one', 'SCRIPT:text two']);

        await cut();
        await tell(handle, 'SCRIPT:text three');
        expect(turns.state.staged, isFalse);
        expect(said(handle), ['SCRIPT:text one', 'SCRIPT:text three']);
        // Claude Code's own record agrees, read again from the server.
        await turns.refresh();
        await waitSettled(handle);
        expect(said(handle), ['SCRIPT:text one', 'SCRIPT:text three']);
      });

      test('with the files the message changed', () async {
        final h = await env();
        final handle = await talk(h, ['SCRIPT:text one', 'SCRIPT:edit two']);
        final turns = handle.turnActions!;
        final result = await turns.stage(
          prompt(handle, 'SCRIPT:edit two').id,
          id: mintCommandId(),
        );
        expect(result.applied, isTrue);
        expect(turns.state.staged, isTrue);
        expect(said(handle), ['SCRIPT:text one']);
      });

      test('at the right place after the run started again', () async {
        final h = await env();
        final handle = await talk(h, ['SCRIPT:text one', 'SCRIPT:text two']);
        await cuts(handle).stageConversation(
          prompt(handle, 'SCRIPT:text two').id,
          id: mintCommandId(),
        );
        for (final text in ['three', 'four']) {
          await tell(handle, 'SCRIPT:text $text');
        }
        // Only the messages of the new run are told by it.
        await cuts(handle).stageConversation(
          prompt(handle, 'SCRIPT:text four').id,
          id: mintCommandId(),
        );
        expect(said(handle), ['SCRIPT:text one', 'SCRIPT:text three']);
        await handle.turnActions!.refresh();
        await waitSettled(handle);
        expect(said(handle), ['SCRIPT:text one', 'SCRIPT:text three']);
      });

      test('one prompt back at a time', () async {
        final h = await env();
        final handle = await talk(h, [
          'SCRIPT:edit one',
          'SCRIPT:edit two',
          'SCRIPT:edit three',
        ]);
        final turns = handle.turnActions!;
        for (final text in ['three', 'two']) {
          final done = await turns.stage(
            prompt(handle, 'SCRIPT:edit $text').id,
            id: mintCommandId(),
          );
          expect(done.applied, isTrue, reason: text);
        }
        expect(said(handle), ['SCRIPT:edit one']);
        final next = await turns.redoNext(id: mintCommandId());
        expect(next.restored?.text, 'SCRIPT:edit three');
        expect(said(handle), ['SCRIPT:edit one', 'SCRIPT:edit two']);
        await turns.redoNext(id: mintCommandId());
        expect(turns.state.staged, isFalse);
      });

      test(
        'and stays taken out when the conversation cannot be read',
        () async {
          final shell = _FailingShell(target.shell);
          final h = await env(shell: shell);
          final handle = await talk(h, ['SCRIPT:text one', 'SCRIPT:text two']);
          final two = prompt(handle, 'SCRIPT:text two');
          await cuts(handle).stageConversation(two.id, id: mintCommandId());
          shell.failing = r'cat "$file"';
          final sent = await send(handle, 'SCRIPT:text three');
          expect(sent.entry?.state, SubmissionKind.rejected);
          expect(handle.turnActions!.state.staged, isTrue);
          shell.failing = null;
          await tell(handle, 'SCRIPT:text four');
          expect(said(handle), ['SCRIPT:text one', 'SCRIPT:text four']);
        },
      );

      test('and redo after a prompt that did not reach the run', () async {
        final shell = _FailingShell(target.shell);
        final h = await env(shell: shell);
        final handle = await talk(h, ['SCRIPT:text one', 'SCRIPT:text two']);
        final turns = handle.turnActions!;
        final two = prompt(handle, 'SCRIPT:text two');
        await cuts(handle).stageConversation(two.id, id: mintCommandId());
        // The run starts with the cut, and the line is refused.
        // Only that line: a slow run may still be told its permissions first.
        shell.refusing = 'SCRIPT:text three';
        final id = (await send(handle, 'SCRIPT:text three')).entry!.commandId;
        // A slow run leaves the prompt uncertain first: it is told again until
        // the run refuses it, and would arrive later if it were not.
        for (var i = 0; i < 300; i++) {
          final rows = await handle.outbox!.entries(handle.session);
          if (rows.firstWhere((row) => row.commandId == id).state ==
              SubmissionKind.rejected) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        final rows = await handle.outbox!.entries(handle.session);
        expect(
          rows.firstWhere((row) => row.commandId == id).state,
          SubmissionKind.rejected,
        );
        shell.refusing = null;
        expect(turns.state.staged, isTrue);
        await until(
          () => turns.unavailable(SessionTurnAction.redoAll) == null,
          'idle again',
        );
        final back = await turns.redoAll(id: mintCommandId());
        expect(back.applied, isTrue);
        await waitSettled(handle);
        expect(said(handle), ['SCRIPT:text one', 'SCRIPT:text two']);
        await tell(handle, 'SCRIPT:text four');
        await turns.refresh();
        await waitSettled(handle);
        // The next run knows the whole conversation.
        expect(said(handle), [
          'SCRIPT:text one',
          'SCRIPT:text two',
          'SCRIPT:text four',
        ]);
      });

      test('but never one that went on elsewhere', () async {
        final h = await env();
        final handle = await talk(h, ['SCRIPT:text one', 'SCRIPT:text two']);
        final two = prompt(handle, 'SCRIPT:text two');
        await cuts(handle).stageConversation(two.id, id: mintCommandId());
        final record = Directory('${target.configRoot}/projects')
            .listSync(recursive: true)
            .whereType<File>()
            .singleWhere(
              (file) => file.path.endsWith('${handle.session.nativeId}.jsonl'),
            );
        final last =
            jsonDecode(record.readAsLinesSync().last) as Map<String, Object?>;
        record.writeAsStringSync(
          '${jsonEncode({
            ...last,
            'uuid': '88888888-8888-4888-8888-888888888888',
            'parentUuid': last['uuid'],
            'message': {'role': 'user', 'content': 'from elsewhere'},
          })}\n',
          mode: FileMode.append,
        );
        final sent = await send(handle, 'SCRIPT:text three');
        expect(sent.entry?.state, SubmissionKind.rejected);
        expect(handle.turnActions!.state.staged, isFalse);
        expect(said(handle), isNot(contains('SCRIPT:text three')));
        expect(record.readAsStringSync(), isNot(contains('three')));
      });
    });

    test('rewind refusal maps to targetUnknown instead of silence', () async {
      final h = await env();
      final (_, handle) = await create(h);
      await send(handle, 'SCRIPT:text');
      await waitAnswer(handle);
      await waitSettled(handle);
      final turns = handle.turnActions!;
      final input = handle.current.state!.timeline.whereType<UserInput>().last;
      final result = await turns.stage(input.id, id: mintCommandId());
      expect(result.applied, isFalse);
      expect(result.receipt?.state.known, ReceiptState.unavailable);
      expect(result.receipt?.reason, 'checkpointUnavailable');
      expect(result.unavailable, SessionTurnUnavailable.targetUnknown);
    });

    test('the task plan is rebuilt from the transcript on restart', () async {
      final h = await env();
      const sessionId = '4f24b48e-90cc-4952-9a45-288bbc85e01a';
      final fixture = File(
        'test/contract/fixtures/claude/2.1.350/transcripts-linux-work/'
        'todo-tools/projects/-recording-project/$sessionId.jsonl',
      );
      final directory = Directory(
        '${target.configRoot}/projects/-recording-project',
      )..createSync(recursive: true);
      File(
        '${directory.path}/$sessionId.jsonl',
      ).writeAsBytesSync(fixture.readAsBytesSync());
      final ref = SessionRef(
        HostId(claudeProfile.id),
        HarnessInstanceId(claudeProfile.id),
        sessionId,
      );
      final handle = await open(h, ref);
      await until(
        () =>
            handle.current.state?.plan?.entries.length == 1 &&
            handle.current.state!.plan!.entries.single.status.known ==
                PlanStatus.completed,
        'history task plan',
      );
      expect(handle.current.state!.plan!.entries.single.title, 'Record a task');
    });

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
        // Not below the runs: a writer may be removing its lock there.
        final logs = Directory('$stateRoot/${ref.nativeId}')
            .listSync()
            .map((run) => File('${run.path}/out.jsonl'))
            .where((file) => file.existsSync())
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

Map<String, Object?> _seedUser(
  String uuid,
  String? parent,
  Object content,
  String cwd,
  String sessionId,
) => {
  'type': 'user',
  'uuid': uuid,
  'parentUuid': parent,
  'sessionId': sessionId,
  'cwd': cwd,
  'timestamp': '2026-01-01T00:00:00.000Z',
  'message': {'role': 'user', 'content': content},
};

Map<String, Object?> _seedAssistantText(
  String uuid,
  String parent,
  String text,
  String cwd,
  String sessionId,
) => {
  'type': 'assistant',
  'uuid': uuid,
  'parentUuid': parent,
  'sessionId': sessionId,
  'cwd': cwd,
  'timestamp': '2026-01-01T00:00:01.000Z',
  'message': {
    'id': 'msg_$uuid',
    'type': 'message',
    'role': 'assistant',
    'model': 'claude-sonnet-5-5',
    'content': [
      {'type': 'text', 'text': text},
    ],
    'usage': <String, Object?>{},
  },
};

void _seedTranscript(
  FakeClaudeTarget target,
  String sessionId,
  List<Map<String, Object?>> entries,
) {
  final directory = Directory('${target.configRoot}/projects/-seed')
    ..createSync(recursive: true);
  File(
    '${directory.path}/$sessionId.jsonl',
  ).writeAsStringSync('${entries.map(jsonEncode).join('\n')}\n');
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

/// Holds what the followers read, to hand it over in one piece or lose it.
final class _HoldingFollowShell implements ClaudeShell {
  _HoldingFollowShell(this._inner);
  final ClaudeShell _inner;
  final _bytes = <int>[];
  _HeldFollower? _last;
  bool _holding = false;

  /// Holds the answer of a write until this is done.
  Future<void>? writing;

  String get held => utf8.decode(_bytes, allowMalformed: true);
  void hold() => _holding = true;

  void release() {
    _holding = false;
    _last!._out.add(List.of(_bytes));
    _bytes.clear();
  }

  void inject(Map<String, Object?> frame) =>
      _last!._out.add(utf8.encode('${jsonEncode(frame)}\n'));

  void drop() {
    _holding = false;
    _bytes.clear();
    _last!.kill();
  }

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    final result = await _inner.run(
      script,
      args,
      stdin: stdin,
      timeout: timeout,
    );
    if (identical(script, claudeWriteScript)) await writing;
    return result;
  }

  @override
  Future<ClaudeProcess> start(String script, List<String> args) async {
    final process = await _inner.start(script, args);
    if (!identical(script, claudeFollowScript)) return process;
    return _last = _HeldFollower(process, this);
  }
}

final class _HeldFollower implements ClaudeProcess {
  _HeldFollower(this._inner, _HoldingFollowShell shell) {
    _inner.stdout.listen((chunk) {
      if (shell._holding) {
        shell._bytes.addAll(chunk);
      } else {
        _out.add(chunk);
      }
    }, onDone: _out.close);
  }

  final ClaudeProcess _inner;
  final _out = StreamController<List<int>>();

  @override
  Stream<List<int>> get stdout => _out.stream;
  @override
  Stream<List<int>> get stderr => _inner.stderr;
  @override
  ClaudeStdin get stdin => _inner.stdin;
  @override
  Future<int?> get exitCode => _inner.exitCode;
  @override
  void kill() => _inner.kill();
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
