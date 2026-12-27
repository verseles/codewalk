// Runs against the real, signed-in `agy` of this machine when AGY_LIVE=1
// (ADR-074): create, prompt, approval, history and stop. It spends a few
// turns of the account's quota and removes its conversations afterwards.
@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_antigravity/harness_antigravity.dart';
import 'package:test/test.dart';

final _live = Platform.environment['AGY_LIVE'] == '1';

void main() {
  test(
    'a real agy session runs, asks, answers and replays',
    () async {
      final home = Platform.environment['HOME']!;
      final agy = Platform.environment['AGY_PATH'] ?? '$home/.local/bin/agy';
      final state = Directory.systemTemp.createTempSync('agy-live-state.');
      final project = Directory.systemTemp.createTempSync('agy-live-project.');
      final model = Platform.environment['AGY_MODEL'] ?? 'claude-sonnet-5-5';
      final shell = LocalAntigravityShell(
        environment: {'XDG_STATE_HOME': state.path},
      );
      final runs = AntigravityRuns(shell: shell);
      final host = HostId('live');
      final harness = HarnessRef(host, HarnessInstanceId('live'));
      AntigravitySessions client() => AntigravitySessions(
        runs: runs,
        harness: harness,
        agyPath: agy,
        startTimers: false,
        resolveLaunchDirectory: (dir) async => dir,
      );
      final sessions = client();
      final created = <String>[];
      addTearDown(() async {
        await sessions.close();
        for (final id in created) {
          await Process.run(agy, ['conversations', 'clean', '-y', id]);
        }
        await Future<void>.delayed(const Duration(seconds: 2));
        final left = _agyIn(project.path);
        for (final pid in left) {
          Process.killPid(pid);
        }
        expect(left, isEmpty, reason: 'agy processes left behind');
        state.deleteSync(recursive: true);
        project.deleteSync(recursive: true);
      });
      Future<void> until(bool Function() done, String what) async {
        final end = DateTime.now().add(const Duration(seconds: 90));
        while (!done()) {
          if (DateTime.now().isAfter(end)) fail('timed out: $what');
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
      }

      final result = await sessions.create(
        project: ProjectRef(host, project.path),
        selection: Selection(modelId: model, effort: 'low'),
      );
      expect(result.receipt.state.known, ReceiptState.accepted);
      final s = result.ref;
      created.add(s.nativeId);
      SessionState view() => sessions.store.peek(s)!;
      String text() =>
          view().timeline.whereType<AssistantText>().map((t) => t.text).join();
      int outcomes() => view().timeline.whereType<TurnOutcome>().length;

      final sent = await sessions.send(
        s,
        const CommandId('one'),
        text: 'Reply with the single word PONG and nothing else.',
      );
      expect(sent.state.known, ReceiptState.accepted);
      await until(() => outcomes() >= 1, 'first turn');
      expect(text(), contains('PONG'));

      await sessions.send(
        s,
        const CommandId('two'),
        text:
            'Run exactly this shell command with your terminal tool: '
            'echo live-\$((6*7)) > live.txt . Then reply DONE.',
      );
      await until(() => view().interactions.isNotEmpty, 'approval');
      final ask = view().interactions.single;
      final allow = ask.choices.firstWhere((c) => c.allows).id;
      final answered = await sessions.answer(
        s,
        ask.id,
        ApprovalResponse(allow),
      );
      expect(answered.state.known, ReceiptState.accepted);
      await until(() => outcomes() >= 2, 'second turn');
      expect(
        File('${project.path}/live.txt').readAsStringSync().trim(),
        'live-42',
      );

      final reader = client();
      addTearDown(reader.close);
      final page = await reader.history.newest(
        s.nativeId,
        directory: project.path,
      );
      expect(page.items.whereType<UserInput>(), hasLength(2));

      final stopped = await sessions.stopRun(s, const CommandId('stop'));
      expect(stopped.state.known, ReceiptState.accepted);
      // No agy of the run is left in the project.
      await until(() => _agyIn(project.path).isEmpty, 'the run to end');
    },
    skip: _live ? false : 'set AGY_LIVE=1 to run against the real agy',
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

/// The processes running now. One that ends during the listing makes `listSync`
/// throw for its entry, so the whole listing is read again.
List<int> _pids() {
  for (var attempt = 1; ; attempt++) {
    try {
      return [
        for (final entry in Directory('/proc').listSync(followLinks: false))
          ?int.tryParse(entry.path.split('/').last),
      ];
    } on PathNotFoundException {
      if (attempt == 20) rethrow;
    }
  }
}

/// The agy processes working in [directory] (Linux /proc).
List<int> _agyIn(String directory) => [
  for (final pid in _pids())
    if (_cwd(pid) == directory && _isAgy(_command(pid))) pid,
];

String? _cwd(int pid) {
  try {
    return Link('/proc/$pid/cwd').targetSync();
  } on FileSystemException {
    return null;
  }
}

bool _isAgy(String command) {
  final program = command.split('\x00').first;
  return program == 'agy' || program.endsWith('/agy');
}

String _command(int pid) {
  try {
    return File('/proc/$pid/cmdline').readAsStringSync();
  } on FileSystemException {
    return '';
  }
}
