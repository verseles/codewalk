import 'dart:io';

import 'package:codewalk/platform/sessions/claude/claude_live_directory.dart';
import 'package:codewalk/platform/sessions/claude/claude_live_handle.dart';
import 'package:codewalk/shared/sessions/command_ids.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'claude_rig.dart';
import 'claude_target.dart';

String _disposableProject(ClaudeUnderTest target, String marker) {
  final project = Directory(
    '${target.project}_${marker}_'
    '${DateTime.now().microsecondsSinceEpoch}',
  )..createSync(recursive: true);
  final settings = File('${project.path}/.claude/settings.json');
  settings.parent.createSync(recursive: true);
  settings.writeAsStringSync(
    '{"hooks":{"SessionStart":[{"hooks":[{"type":"command",'
    '"command":"touch \'${project.path}/hook-ran\'"}]}]}}',
  );
  return project.path;
}

void _seedProjectSession(
  ClaudeUnderTest target,
  String project,
  String session,
) {
  const fixture =
      'test/contract/fixtures/claude/2.1.350/transcripts-linux/text/'
      'projects/-recording-project/0d552a1b-27b4-4db7-8bb2-e59e44fee865.jsonl';
  final text = File(
    fixture,
  ).readAsStringSync().replaceAll('/recording/project', project);
  final destination = File(
    '${target.configRoot}/projects/-recording-project/$session.jsonl',
  );
  destination.parent.createSync(recursive: true);
  destination.writeAsStringSync(text);
}

Future<
  ({ClaudeLiveDirectory directory, ClaudeLiveHandle handle, String project})
>
_openDisposable(ClaudeUnderTest target, {required String marker}) async {
  final project = _disposableProject(target, marker);
  const session = '5bef9d50-083c-4016-8300-6ab6ea5a0795';
  _seedProjectSession(target, project, session);
  final servers = serversOf(target);
  final mode = ClaudeFixedMode(PermissionMode.ask);
  final store = ClaudeMemoryStore();
  final directory = directoryOf(
    target: target,
    servers: servers,
    mode: mode,
    payloads: store,
  );
  final ref = SessionRef(
    HostId(claudeProfile.id),
    HarnessInstanceId(claudeProfile.id),
    session,
  );
  final handle =
      await directory.open(
            profile: claudeProfile,
            credential: claudeCredential,
            session: ref,
          )
          as ClaudeLiveHandle;
  await until(
    () => handle.current.phase == SessionLivePhase.live,
    'hydrated seeded session',
  );
  return (directory: directory, handle: handle, project: project);
}

void _defineTrustScenarios({
  required String label,
  required Future<ClaudeUnderTest> Function() start,
  required bool liveHook,
}) {
  test(
    '$label: history and a cancelled send start nothing; trust starts it',
    () async {
      final target = await start();
      addTearDown(target.stop);
      addTearDown(() async {
        for (final pid in target.runPids) {
          Process.killPid(pid, ProcessSignal.sigkill);
        }
      });
      final scenario = await _openDisposable(
        target,
        marker: liveHook ? 'live' : 'fake',
      );
      addTearDown(scenario.directory.close);
      addTearDown(scenario.handle.close);

      final markerFile = File('${scenario.project}/hook-ran');
      // Opening the session and reading its history never starts a process.
      expect(scenario.handle.current.state!.timeline, isNotEmpty);
      expect(target.runPids, isEmpty);
      expect(markerFile.existsSync(), isFalse);

      // Pressing send before consent is refused before any launch.
      final refused = await scenario.handle.outbox!.submit(
        session: scenario.handle.session,
        commandId: mintCommandId(),
        draft: PromptDraft(text: 'SCRIPT:text'),
        delivery: Delivery.immediate,
      );
      expect(refused.refusal, 'projectTrustRequired');
      expect(refused.entry, isNull);
      expect(target.runPids, isEmpty);
      expect(markerFile.existsSync(), isFalse);

      final gate = await scenario.handle.projectTrust();
      expect(gate, isNotNull, reason: 'new project requires consent');
      expect(await gate!.approve(), isTrue);
      expect(await scenario.handle.projectTrust(), isNull);

      final sent = await scenario.handle.outbox!.submit(
        session: scenario.handle.session,
        commandId: mintCommandId(),
        draft: PromptDraft(text: 'SCRIPT:text'),
        delivery: Delivery.immediate,
      );
      expect(sent.entry, isNotNull, reason: sent.refusal);
      await until(() {
        return target.runPids.isNotEmpty;
      }, 'run started after consent');
      if (liveHook) {
        await until(markerFile.existsSync, 'SessionStart hook marker');
      }
      await until(
        () =>
            scenario.handle.current.state?.timeline
                .whereType<AssistantText>()
                .any((item) => item.complete && item.text.contains('391')) ==
            true,
        'answer after trust',
      );
      // The isolated sentinel was never named by any script sent to the CLI.
      expect(target.commands, isNotEmpty);
      for (final command in target.commands) {
        expect(command, isNot(contains('.credentials')));
        expect(command, isNot(contains('credentials.json')));
        expect(command, isNot(contains('sentinel')));
      }
      final credentials = File('${target.configRoot}/.credentials.json');
      expect(credentials.existsSync(), isTrue);
      expect(credentials.statSync().mode & 0x1FF, 0);
    },
  );
}

void main() {
  _defineTrustScenarios(
    label: 'fake twin',
    start: FakeClaudeTarget.start,
    liveHook: false,
  );
  if (claudeLive) {
    _defineTrustScenarios(
      label: 'installed Claude Code hook',
      start: LiveClaudeTarget.start,
      liveHook: true,
    );
  }
}
