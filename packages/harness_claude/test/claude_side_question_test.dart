import 'dart:convert';
import 'dart:io';

import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';

const _session = '00000000-0000-4000-8000-0000000000bb';

void main() {
  for (final shell in availableShells()) {
    group('[${shell.name}] a side question (#728)', () {
      late TestHarness harness;
      late File calls;
      setUp(() {
        harness = TestHarness.create(shell);
        addTearDown(harness.dispose);
        calls = File('${harness.temp.path}/calls');
        harness.env['FAKE_CLAUDE_INVOCATIONS'] = calls.path;
      });

      Future<({String? text, ClaudeSideFailure? failure})> ask(
        String question, {
        String session = _session,
        String? model,
        String? project,
      }) => askClaudeSideQuestion(
        harness.runs().shell,
        claudePath: harness.claudePath,
        sessionId: session,
        projectDir: project ?? harness.project.path,
        question: question,
        model: model,
      );

      test('is answered by a copy that can write and run nothing', () async {
        final answer = await ask("a'b \$HOME `id`", model: 'opus[1m]');
        expect(answer, (text: "`di` EMOH\$ b'a", failure: null));
        final argv = (jsonDecode(calls.readAsLinesSync().single) as List)
            .cast<String>();
        expect(argv, [
          '-p',
          '--resume',
          _session,
          '--fork-session',
          '--no-session-persistence',
          '--strict-mcp-config',
          '--tools',
          '',
          '--settings',
          '{"disableAllHooks":true}',
          '--output-format',
          'json',
          '--model',
          'opus[1m]',
        ]);
      });

      test('is read from a verbose Claude Code too', () async {
        expect((await ask('SCRIPT:verbose')).text, 'esobrev:TPIRCS');
      });

      test('without an answer says why', () async {
        expect((await ask('SCRIPT:lost')).failure, ClaudeSideFailure.notFound);
        expect(await ask('SCRIPT:error'), (
          text: null,
          failure: ClaudeSideFailure.failed,
        ));
        expect(
          (await ask('hi', project: '/no/such/folder')).failure,
          ClaudeSideFailure.failed,
        );
      });

      test('that cannot be asked starts nothing', () async {
        for (final answer in [
          await ask('hi', session: '--help'),
          await ask(' '),
          await ask('hi', project: '-x'),
        ]) {
          expect(answer.failure, ClaudeSideFailure.unavailable);
        }
        expect(calls.existsSync(), isFalse);
        await ask('hi', model: '--settings');
        expect(calls.readAsStringSync(), isNot(contains('--model')));
      });
    });
  }
}
