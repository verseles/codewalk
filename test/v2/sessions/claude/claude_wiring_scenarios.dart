import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/sessions/claude/claude_action_source.dart';
import 'package:codewalk/platform/sessions/claude/claude_catalog_source.dart';
import 'package:codewalk/platform/sessions/claude/claude_live_directory.dart';
import 'package:codewalk/platform/sessions/claude/claude_live_handle.dart';
import 'package:codewalk/platform/sessions/claude/claude_servers.dart';
import 'package:codewalk/shared/l10n/l10n_bridge.dart';
import 'package:codewalk/shared/sessions/command_ids.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/prompt_outbox.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_composer_catalog.dart';
import 'package:codewalk/shared/sessions/session_goal.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_shells.dart';
import 'package:codewalk/shared/sessions/session_side_question.dart';
import 'package:codewalk/shared/sessions/session_turn_actions.dart';
import 'package:codewalk/shared/sessions/session_usage.dart';
import 'package:codewalk/shared/sessions/session_work_stop.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

import 'claude_rig.dart';
import 'claude_target.dart';

typedef _WiringEnv = ({
  ClaudeUnderTest target,
  ClaudeServers servers,
  ClaudeFixedMode mode,
  ClaudeMemoryStore payloads,
  ClaudeLiveDirectory directory,
});

_WiringEnv _envOf(ClaudeUnderTest target) {
  final servers = serversOf(target);
  final mode = ClaudeFixedMode(PermissionMode.ask);
  final payloads = ClaudeMemoryStore();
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

SessionCreationPort _creation(_WiringEnv h) =>
    h.directory.creationFor(claudeProfile, claudeCredential);

Future<ClaudeLiveHandle> _open(_WiringEnv h, SessionRef ref) async {
  final handle =
      await h.directory.open(
            profile: claudeProfile,
            credential: claudeCredential,
            session: ref,
          )
          as ClaudeLiveHandle;
  addTearDown(handle.close);
  await until(() => handle.current.phase == SessionLivePhase.live, 'live view');
  return handle;
}

Future<(SessionRef, ClaudeLiveHandle)> _create(
  _WiringEnv h, {
  Selection? selection,
}) async {
  final created = await _creation(h).create(
    directory: h.target.project,
    title: 'Scenario',
    initialSelection: selection,
  );
  expect(created.outcome, SessionActionOutcome.accepted);
  final ref = created.session!;
  return (ref, await _open(h, ref));
}

Future<OutboxSubmission> _submit(ClaudeLiveHandle handle, String text) =>
    handle.outbox!.submit(
      session: handle.session,
      commandId: mintCommandId(),
      draft: PromptDraft(text: text),
      delivery: Delivery.immediate,
    );

Future<void> _sendTurn(ClaudeLiveHandle handle, String text) async {
  final before = handle.current.state!.timeline.whereType<TurnOutcome>().length;
  final submitted = await _submit(handle, text);
  expect(submitted.entry, isNotNull, reason: submitted.refusal);
  await until(
    () =>
        handle.current.state!.timeline.whereType<TurnOutcome>().length >
            before &&
        handle.current.state!.execution?.kind.known == ExecutionKind.idle &&
        !handle.canStop,
    'turn for $text',
  );
}

Future<void> _killRuns(ClaudeUnderTest target) async {
  for (final pid in target.runPids) {
    try {
      Process.killPid(pid, ProcessSignal.sigkill);
    } on Object {
      // Already gone.
    }
  }
  await until(() => target.runPids.isEmpty, 'run process dead');
}

ClaudeActionSource _actions(
  _WiringEnv h, {
  Locale locale = const Locale('en'),
}) {
  final actions = ClaudeActionSource(
    claudeProfile,
    claudeCredential,
    servers: h.servers,
    localizations: L10nBridge(locale: locale),
  );
  addTearDown(actions.close);
  return actions;
}

Future<SessionSummary?> _catalogRow(_WiringEnv h, SessionRef ref) async {
  final catalog = ClaudeCatalogSource(
    claudeProfile,
    claudeCredential,
    servers: h.servers,
    refreshInterval: Duration.zero,
  );
  try {
    final page = await catalog.list(SessionQuery()).result;
    return page.items.where((row) => row.info.ref == ref).firstOrNull;
  } finally {
    catalog.close();
  }
}

Future<List<String>> _userTexts(ClaudeLiveHandle handle) async => [
  for (final item in handle.current.state!.timeline.whereType<UserInput>())
    item.text,
];

Future<void> _appendMetGoal(
  ClaudeUnderTest target,
  SessionRef ref,
  String objective, {
  required String uuid,
}) async {
  final projects = Directory('${target.configRoot}/projects');
  File? transcript;
  await until(() {
    if (!projects.existsSync()) return false;
    transcript = projects
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('/${ref.nativeId}.jsonl'))
        .firstOrNull;
    return transcript?.readAsStringSync().endsWith('\n') == true;
  }, 'transcript for ${ref.nativeId}');
  final parent = jsonDecode(transcript!.readAsLinesSync().last) as Map;
  transcript!.writeAsStringSync(
    '${jsonEncode({
      'type': 'attachment',
      'uuid': uuid,
      'parentUuid': parent['uuid'],
      'sessionId': ref.nativeId,
      'timestamp': DateTime.now().toUtc().toIso8601String(),
      'attachment': {'type': 'goal_status', 'condition': objective, 'met': true},
    })}\n',
    mode: FileMode.append,
  );
}

void defineSharedClaudeWiringScenarios({
  required String label,
  required Future<ClaudeUnderTest> Function() start,
}) {
  group('$label wiring', () {
    late ClaudeUnderTest target;

    setUpAll(() async => target = await start());
    tearDownAll(() => target.stop());

    setUp(() {
      if (target.isFake) {
        target.setSignedIn(true);
        target.setAgents(const []);
      }
    });

    tearDown(() async {
      for (final pid in target.runPids) {
        try {
          Process.killPid(pid, ProcessSignal.sigkill);
        } on Object {
          // Already gone.
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });

    test(
      'rename and delete refuse while the session is held, then apply',
      () async {
        final h = _envOf(target);
        final (ref, handle) = await _create(h);
        await _sendTurn(handle, 'SCRIPT:text held');
        final actions = _actions(h);
        final row = await _catalogRow(h, ref);
        expect(row, isNotNull);
        expect(
          await actions.rename(row!, 'Denied while running'),
          SessionActionOutcome.rejected,
        );
        expect(await actions.delete(row), SessionActionOutcome.rejected);

        handle.close();
        await _killRuns(target);
        expect(
          await actions.rename(row, 'Renamed title'),
          SessionActionOutcome.accepted,
        );
        final renamed = await _catalogRow(h, ref);
        expect(renamed?.info.title, 'Renamed title');
        expect(await actions.delete(row), SessionActionOutcome.accepted);
        expect(await _catalogRow(h, ref), isNull);
        expect(await actions.delete(row), SessionActionOutcome.rejected);
      },
    );

    test(
      'continue in a copy cuts before a message and copies it all',
      () async {
        final h = _envOf(target);
        final (ref, handle) = await _create(h);
        await _sendTurn(handle, 'SCRIPT:text one');
        await _sendTurn(handle, 'SCRIPT:text two');
        final inputs = handle.current.state!.timeline
            .whereType<UserInput>()
            .toList();
        expect(inputs.map((item) => item.text), [
          'SCRIPT:text one',
          'SCRIPT:text two',
        ]);
        final secondId = inputs[1].id;

        final actions = _actions(h, locale: const Locale('pt'));
        handle.close();
        await _killRuns(target);
        final row = (await _catalogRow(h, ref))!;
        expect(
          await actions.rename(row, 'Base title'),
          SessionActionOutcome.accepted,
        );
        final titled = (await _catalogRow(h, ref))!;
        expect(titled.info.title, 'Base title');

        final partial = await actions.fork(titled, before: secondId);
        expect(partial.outcome, SessionActionOutcome.accepted);
        final copyRef = partial.session!;
        final listed = await _catalogRow(h, copyRef);
        expect(listed?.info.title, 'Base title (cópia)');
        final copy = await _open(h, copyRef);
        expect(await _userTexts(copy), ['SCRIPT:text one']);

        final whole = await actions.fork(titled);
        expect(whole.outcome, SessionActionOutcome.accepted);
        final copyAll = await _open(h, whole.session!);
        expect(await _userTexts(copyAll), [
          'SCRIPT:text one',
          'SCRIPT:text two',
        ]);
      },
    );

    test(
      'undo of files restores the checkpoint and keeps the conversation',
      () async {
        final h = _envOf(target);
        final (_, handle) = await _create(
          h,
          selection: const Selection(permissionMode: 'acceptEdits'),
        );
        await _sendTurn(handle, 'SCRIPT:write');
        await _sendTurn(handle, 'SCRIPT:edit');
        final file = File('${target.project}/sample.txt');
        expect(file.readAsStringSync(), 'after\n');
        final turns = handle.turnActions;
        expect(turns, isNotNull);
        expect(turns!.state.filesOnly, isTrue);
        expect(
          turns.unavailable(SessionTurnAction.redoNext),
          SessionTurnUnavailable.noRevert,
        );
        expect(
          turns.unavailable(SessionTurnAction.redoAll),
          SessionTurnUnavailable.noRevert,
        );
        final inputs = handle.current.state!.timeline
            .whereType<UserInput>()
            .toList();
        final result = await turns.stage(inputs.last.id, id: mintCommandId());
        expect(result.applied, isTrue, reason: '${result.receipt?.error}');
        await until(
          () => file.readAsStringSync() == 'before\n',
          'file restored',
        );
        expect(
          await _userTexts(handle),
          containsAll(['SCRIPT:write', 'SCRIPT:edit']),
        );
      },
    );

    test('compact sends /compact as a prompt and leaves a notice', () async {
      final h = _envOf(target);
      final (_, handle) = await _create(h);
      await _sendTurn(handle, 'SCRIPT:text');
      final turns = handle.turnActions!;
      final result = await turns.compact(id: mintCommandId());
      expect(result.applied, isTrue, reason: '${result.receipt?.error}');
      await until(
        () =>
            handle.current.state!.timeline.any(
              (item) =>
                  item is Notice &&
                  item.kind.known == NoticeKind.compaction &&
                  item.status.known == ItemStatus.completed,
            ) &&
            handle.current.state!.execution?.kind.known == ExecutionKind.idle &&
            // The state is read live; this follows with the next update.
            !turns.state.compacting,
        'compaction notice',
      );
      expect((await _userTexts(handle)).last, '/compact');
    });

    test(
      'goal sets /goal as a prompt; pause, resume and clear stay hidden',
      () async {
        final h = _envOf(target);
        final (_, handle) = await _create(h);
        final goals = handle.goals;
        expect(goals, isNotNull);
        expect(goals!.capabilities.keys, [
          GoalCapabilities.start,
          GoalCapabilities.startAgain,
        ]);
        expect(
          goals.capabilities[GoalCapabilities.startAgain]?.isAvailable,
          isTrue,
        );
        expect(goals.accepts('  '), isFalse);
        expect(goals.accepts('x' * 4001), isFalse);
        expect(goals.accepts('a\nb'), isFalse);
        expect(goals.accepts('/clear'), isFalse);
        for (final word in ['clear', ' Pause ', 'RESUME']) {
          expect(goals.accepts(word), isFalse, reason: word);
        }
        expect(goals.accepts('clear the cache'), isTrue);
        expect(goals.accepts('Ship the release'), isTrue);
        expect(
          await goals.act(SessionGoalAction.clear),
          SessionGoalOutcome.unavailable,
        );
        expect(
          await goals.act(SessionGoalAction.pause),
          SessionGoalOutcome.unavailable,
        );
        await until(() => goals.canAct, 'goal can act');
        const objective = 'Say that 17 times 23 is 391.';
        expect(
          await goals.act(SessionGoalAction.start, objective: objective),
          SessionGoalOutcome.done,
        );
        await until(
          () =>
              handle.current.state!.timeline.whereType<UserInput>().any(
                (item) => item.text == '/goal $objective',
              ) &&
              handle.current.state!.goal?.goal?.objective == objective,
          'goal prompt and state',
        );
        expect(
          handle.current.state!.goal!.goal!.status.known,
          GoalStatus.active,
        );
        const replacement = 'Say that 6 times 7 is 42.';
        await until(() => goals.canAct, 'goal can start again');
        expect(
          await goals.act(SessionGoalAction.start, objective: replacement),
          SessionGoalOutcome.done,
        );
        await until(
          () =>
              handle.current.state!.timeline.whereType<UserInput>().any(
                (item) => item.text == '/goal $replacement',
              ) &&
              handle.current.state!.goal?.goal?.objective == replacement,
          'replacement goal prompt and state',
        );
      },
    );

    test('capabilities hide what Claude Code does not offer', () async {
      final h = _envOf(target);
      final (_, handle) = await _create(h);
      expect(
        handle.usageCapabilities.keys,
        containsAll([
          UsageCapabilities.tokens,
          UsageCapabilities.cost,
          UsageCapabilities.context,
        ]),
      );
      expect(
        identical(handle.usageCapabilities, handle.usageCapabilities),
        isTrue,
      );
      expect(
        handle.usageCapabilities.containsKey(UsageCapabilities.quota),
        isFalse,
      );
      expect(handle is SessionShellSource, isFalse);
      expect(handle is SessionSideQuestionSource, isFalse);
      expect(handle.shells, isNull);
      expect(handle.turnActions, isNotNull);
      handle.close();
      expect(handle.usageCapabilities, isEmpty);
    });
  });
}

void defineFakeClaudeWiringScenarios() {
  group('fake-only Claude wiring', () {
    late FakeClaudeTarget target;

    setUp(() async {
      target = await FakeClaudeTarget.start();
    });
    test(
      'a met goal settles on the live result and stays complete on reopen',
      () async {
        final h = _envOf(target);
        final (ref, handle) = await _create(h);
        final goals = handle.goals!;
        await until(() => goals.canAct);
        const objective = 'Finish SCRIPT:slow';
        expect(
          await goals.act(SessionGoalAction.start, objective: objective),
          SessionGoalOutcome.done,
        );
        expect(handle.current.state!.goal!.goal!.isActive, isTrue);
        final projects = Directory('${target.configRoot}/projects');
        File? transcript;
        await until(() {
          if (!projects.existsSync()) return false;
          transcript = projects
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('/${ref.nativeId}.jsonl'))
              .firstOrNull;
          return transcript?.readAsStringSync().endsWith('\n') == true;
        });
        final parent = jsonDecode(transcript!.readAsLinesSync().last) as Map;
        final met = jsonEncode({
          'type': 'attachment',
          'uuid': '00000000-0000-4000-8000-000000000023',
          'parentUuid': parent['uuid'],
          'sessionId': ref.nativeId,
          'timestamp': DateTime.now().toUtc().toIso8601String(),
          'attachment': {
            'type': 'goal_status',
            'condition': objective,
            'met': true,
          },
        });
        transcript!.writeAsStringSync('$met\n', mode: FileMode.append);
        await until(
          () =>
              handle.current.state!.goal?.goal?.status.known ==
              GoalStatus.complete,
          'goal settled',
        );
        handle.close();
        final reopened = await _open(_envOf(target), ref);
        expect(
          reopened.current.state!.goal?.goal?.status.known,
          GoalStatus.complete,
        );
      },
    );
    test(
      'a typed /goal command shows the goal at once and reads met later',
      () async {
        final h = _envOf(target);
        final (ref, handle) = await _create(h);
        // They are offered once the server's Claude Code told of them.
        await until(() => handle.commands != null, 'commands');
        final commands = handle.commands;
        const rawObjective = 'Finish token=abc123 SCRIPT:slow';
        final objective = redactCredentialText(rawObjective);
        expect(
          await commands!.run(name: 'goal', arguments: rawObjective),
          SessionCommandOutcome.accepted,
        );
        await until(
          () =>
              handle.current.state!.goal?.goal?.objective == objective &&
              handle.current.state!.goal?.goal?.status.known ==
                  GoalStatus.active,
          'optimistic goal from a typed command',
        );
        await _appendMetGoal(
          target,
          ref,
          rawObjective,
          uuid: '00000000-0000-4000-8000-000000000031',
        );
        await until(
          () =>
              handle.current.state!.goal?.goal?.status.known ==
              GoalStatus.complete,
          'typed command goal met',
        );
      },
    );
    test(
      'a typed /goal prompt shows the goal at once and reads met later',
      () async {
        final h = _envOf(target);
        final (ref, handle) = await _create(h);
        const objective = 'Finish the second release SCRIPT:slow';
        final submitted = await _submit(handle, '/goal $objective');
        expect(submitted.entry, isNotNull, reason: submitted.refusal);
        await until(
          () =>
              handle.current.state!.goal?.goal?.objective == objective &&
              handle.current.state!.goal?.goal?.status.known ==
                  GoalStatus.active,
          'optimistic goal from a typed prompt',
        );
        await _appendMetGoal(
          target,
          ref,
          objective,
          uuid: '00000000-0000-4000-8000-000000000032',
        );
        await until(
          () =>
              handle.current.state!.goal?.goal?.status.known ==
              GoalStatus.complete,
          'typed prompt goal met',
        );
      },
    );
    test(
      'an untitled session follows the list and keeps its SSH project',
      () async {
        final h = _envOf(target);
        final made = await _creation(h).create(directory: target.project);
        final ref = made.session!;
        final handle = await _open(h, ref);
        void checkProject(ClaudeLiveHandle live) {
          final root = live.current.state!.info!.project!.canonicalDirectory;
          expect(root, target.project);
          expect(live.terminalFor(root)?.canOpen, isTrue);
        }

        checkProject(handle);
        await _sendTurn(handle, 'SCRIPT:text initial title');
        final row = (await _catalogRow(h, ref))!;
        expect(row.info.title, isNot('Claude Code'));
        expect(handle.current.state!.info!.title, row.info.title);
        checkProject(handle);
        const png =
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
        File(
          '${target.project}/favicon.png',
        ).writeAsBytesSync(base64Decode(png));
        final catalog = ClaudeCatalogSource(
          claudeProfile,
          claudeCredential,
          servers: h.servers,
        );
        addTearDown(catalog.close);
        final project = (await catalog.projects().result).single;
        expect((await catalog.read(ref).result).info.title, row.info.title);
        expect(project.ref, row.info.project);
        expect(project.icon?.data?.contentAsBytes(), base64Decode(png));
        handle.close();
        final reopened = await _open(h, ref);
        expect(reopened.current.state!.info!.title, row.info.title);
        checkProject(reopened);
      },
    );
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

    test('a foreign-held session still continues in a copy', () async {
      final h = _envOf(target);
      final (ref, handle) = await _create(h);
      await _sendTurn(handle, 'SCRIPT:text foreign');
      final actions = _actions(h);
      handle.close();
      await _killRuns(target);
      target.setAgents([
        {
          'pid': 424242,
          'sessionId': ref.nativeId,
          'cwd': target.project,
          'status': 'busy',
          'kind': 'interactive',
        },
      ]);
      final readOnly = await _open(h, ref);
      expect(readOnly.outbox, isNull);
      expect(readOnly.turnActions, isNull);
      expect(readOnly.goals?.canAct, isFalse);
      expect(readOnly.workStop, isNull);
      final row = (await _catalogRow(h, ref))!;
      final copy = await actions.fork(row);
      expect(copy.outcome, SessionActionOutcome.accepted);
      expect(await _catalogRow(h, copy.session!), isNotNull);
      final opened = await _open(h, copy.session!);
      expect(await _userTexts(opened), ['SCRIPT:text foreign']);
    });

    test('a background task can be stopped through the work port', () async {
      final h = _envOf(target);
      final (_, handle) = await _create(h);
      final submitted = await _submit(handle, 'SCRIPT:background');
      expect(submitted.entry, isNotNull, reason: submitted.refusal);
      WorkItem? running;
      await until(() {
        running = handle.current.state!.work
            .where((item) => item.canStop == true)
            .firstOrNull;
        return running != null;
      }, 'running background task');
      expect(running!.status.known, WorkStatus.running);
      final port = handle.workStop;
      expect(port, isNotNull);
      expect(
        await port!.stop(running!.id, id: mintCommandId()),
        SessionWorkStopOutcome.accepted,
      );
      await until(
        () => handle.current.state!.work.any(
          (item) =>
              item.id == running!.id &&
              item.status.known == WorkStatus.cancelled &&
              item.canStop != true,
        ),
        'background task stopped',
      );
      expect(port.isStopping(running!.id), isFalse);
    });

    test('task tools update the canonical plan', () async {
      final h = _envOf(target);
      final (_, handle) = await _create(h);
      await _sendTurn(handle, 'SCRIPT:taskcreate');
      await until(
        () =>
            handle.current.state!.plan?.entries.length == 1 &&
            handle.current.state!.plan!.entries.single.title == 'Record a task',
        'plan created',
      );
      expect(
        handle.current.state!.plan!.entries.single.status.known,
        PlanStatus.pending,
      );
      await _sendTurn(handle, 'SCRIPT:taskupdate');
      await until(
        () =>
            handle.current.state!.plan?.entries.single.status.known ==
            PlanStatus.completed,
        'plan completed',
      );
      expect(
        handle.planCapabilities[PlanCapabilities.observe]?.isAvailable,
        isTrue,
      );
    });

    test('usage reaches the canonical view with estimated cost', () async {
      final h = _envOf(target);
      final (_, handle) = await _create(h);
      await _sendTurn(handle, 'SCRIPT:text one');
      await _sendTurn(handle, 'SCRIPT:text two');
      SessionUsageView view() => resolveLiveSessionUsage(
        state: handle.current.state,
        selection: handle.selectionState,
        capabilities: handle.usageCapabilities,
      );
      await until(() {
        final current = view();
        return current.cost?.amount != null && current.contextUsed != null;
      }, 'usage and context');
      final current = view();
      expect(current.supportsTokens, isTrue);
      expect(current.supportsContext, isTrue);
      expect(current.supportsCost, isTrue);
      expect(current.supportsQuota, isFalse);
      expect(current.cost!.estimated, isTrue);
      // Keeping the original creation watch gives both turns a cost baseline.
      expect(current.cost!.amount, 0.005);
      expect(
        handle.current.state!.usage.any(
          (observation) =>
              observation.scope.known == UsageScope.turn &&
              observation.tokens?.input == 1000,
        ),
        isTrue,
      );
    });
  });
}
