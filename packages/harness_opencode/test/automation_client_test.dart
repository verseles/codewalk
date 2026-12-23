import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

import 'history_test_data.dart' show historyHarness;
import 'support/scripted_transport.dart';

/// Source-shaped (`schema/src/automation.ts`, 2.6.7).
Map<String, Object?> automation({
  String id = 'aut_1',
  Object? trigger = const {'type': 'every', 'every': '5 minutes'},
  Object? action = const {
    'type': 'prompt',
    'prompt': 'Check',
    'to': {'session': 'ses_target'},
  },
  Object? status = 'active',
  Object? outcome,
  Object? output,
  bool? running,
  String project = 'prj_1',
  String name = 'Nightly',
}) => {
  'id': id,
  'name': name,
  'projectID': project,
  'sessionID': 'ses_creator',
  'directory': '/work',
  'trigger': trigger,
  'tz': 'America/Sao_Paulo',
  'action': action,
  'status': status,
  'nextDueAt': 1766448000000,
  'runCount': 3,
  'lastRunAt': 1766440000000,
  'lastOutcome': ?outcome,
  'lastOutput': ?output,
  'running': ?running,
  'state': {'token': 'state-secret'},
  'time': {'created': 1, 'updated': 2},
};

void main() {
  OpenCodeAutomationClient client(
    ScriptedTransport transport, {
    String version = '2.6.7',
  }) => OpenCodeAutomationClient(
    transport,
    harness: historyHarness,
    connectedVersion: version,
  );

  Future<Automation> read(
    Map<String, Object?> row, {
    String version = '2.6.7',
  }) async => (await client(
    ScriptedTransport(
      (_) => answer({
        'data': [row],
      }),
    ),
    version: version,
  ).list(directory: '/work')).single;

  test('reads the whole server with one request', () async {
    final transport = ScriptedTransport(
      (_) => answer({
        'data': [automation(running: true, outcome: 'fired')],
      }),
    );
    final row = (await client(transport).list(directory: '/work')).single;
    expect(transport.asked, ['GET api/experimental/automation']);
    expect((row.id, row.name, row.directory), ('aut_1', 'Nightly', '/work'));
    expect(row.groupKey, openCodeAutomationGroup('prj_1', '/other'));
    expect(row.kind.known, AutomationKind.prompt);
    expect(row.work, 'Check');
    expect(row.status.known, AutomationStatus.active);
    expect(row.running, isTrue);
    expect(row.canRunNow, isFalse);
    expect(row.runCount, 3);
    expect(row.nextRunAt, DateTime.utc(2025, 12, 23));
    expect(row.lastOutcome!.known, AutomationOutcome.ran);
    expect(row.conversation!.nativeId, 'ses_target');
    expect(row.runHeld, isFalse);
  });

  test('folders without a repository are groups of their own', () {
    expect(
      openCodeAutomationGroup('global', '/a'),
      isNot(openCodeAutomationGroup('global', '/b')),
    );
  });

  test('each trigger keeps what it says', () async {
    Future<AutomationTrigger> trigger(Object? value) async =>
        (await read(automation(trigger: value))).trigger;
    final at =
        await trigger({'type': 'at', 'at': '2026-10-27T09:00:00-03:00'})
            as AutomationAt;
    expect(at.at, DateTime.utc(2026, 10, 27, 12));
    final wall =
        await trigger({'type': 'at', 'at': '2026-10-27T09:00'}) as AutomationAt;
    // A time without a zone is never taken for this device's.
    expect((wall.at, wall.text), (null, '2026-10-27T09:00'));
    for (final (text, interval) in [
      ('90 seconds', const Duration(seconds: 90)),
      ('1 hour', const Duration(hours: 1)),
      ('2 weeks', const Duration(days: 14)),
      ('1.5 hours', null),
      ('infinity', null),
    ]) {
      final every =
          await trigger({'type': 'every', 'every': text}) as AutomationEvery;
      expect((every.text, every.interval), (text, interval));
    }
    final cron =
        await trigger({'type': 'cron', 'cron': '0 9 * * 1-5'})
            as AutomationCron;
    expect(cron.expression, '0 9 * * 1-5');
    final event = await read(
      automation(
        trigger: {
          'type': 'event',
          'server': 'ci',
          'event': 'done',
          'args': {'token': 'x'},
        },
      ),
    );
    final on = event.trigger as AutomationOnEvent;
    expect((on.server, on.event), ('ci', 'done'));
    expect(event.canRunNow, isFalse);
    expect((await trigger({'type': 'moon'}) as AutomationOther).type, 'moon');
    expect(await trigger(null), isA<AutomationOther>());
  });

  test('only the id is required, and unknown values stay open', () async {
    final bare = await read({'id': 'aut_9'});
    expect((bare.name, bare.work, bare.runCount), ('', '', 0));
    expect(bare.status.isKnown, isFalse);
    expect(bare.canRunNow, isFalse);
    final odd = await read(automation(status: 'dreaming', outcome: 'maybe'));
    expect(odd.status.value, 'dreaming');
    expect(odd.lastOutcome!.value, 'maybe');
    await expectLater(
      read({'name': 'no id'}),
      throwsA(isA<OpenCodeSessionReadException>()),
    );
  });

  test('outcomes', () async {
    for (final (native, outcome) in [
      ('fired', AutomationOutcome.ran),
      ('late', AutomationOutcome.late),
      ('skipped', AutomationOutcome.skipped),
      ('disabled', AutomationOutcome.turnedOff),
      ('failed', AutomationOutcome.failed),
      ('expired', AutomationOutcome.expired),
    ]) {
      final row = await read(automation(outcome: native));
      expect(row.lastOutcome!.known, outcome);
    }
  });

  test('the conversation is where the last message went', () async {
    const code = {'type': 'code', 'code': 'return 1'};
    final sent = await read(
      automation(
        action: code,
        output: 'Started subagent ses_aut_1_3\nchecked 3 builds',
      ),
    );
    expect(sent.conversation!.nativeId, 'ses_aut_1_3');
    expect(sent.lastOutput, 'checked 3 builds');
    expect(sent.runHeld, isTrue);
    final only = await read(automation(output: 'Prompted ses_target'));
    expect(only.lastOutput, isNull);
    final quiet = await read(automation(action: code, output: 'log'));
    expect(quiet.conversation!.nativeId, 'ses_creator');
    // What a command prints is its own.
    final shell = await read(
      automation(
        action: {'type': 'shell', 'command': 'make'},
        output: 'Prompted ses_other',
      ),
    );
    expect(shell.conversation!.nativeId, 'ses_creator');
    expect(shell.lastOutput, 'Prompted ses_other');
  });

  test('run now exists from 2.4.5 on', () async {
    expect((await read(automation(), version: '2.4.4')).canRunNow, isFalse);
    expect((await read(automation(), version: '2.4.5')).canRunNow, isTrue);
    expect((await read(automation(status: 'paused'))).canRunNow, isFalse);
  });

  test('credentials stay in the adapter', () async {
    const token = 'ghp_a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6';
    final row = await read(
      automation(
        name: 'with $token',
        action: {'type': 'shell', 'command': 'curl -H "X: $token" u'},
        output: '${'.' * 5000}password=hunter2hunter2 done',
      ),
    );
    expect(row.name, isNot(contains('a1B2')));
    expect(row.work, isNot(contains('a1B2')));
    expect(row.lastOutput, isNot(contains('hunter2')));
  });

  test('an empty list is asked once more for the project', () async {
    final transport = ScriptedTransport(
      (request) => request.path.contains('directory')
          ? answer({'_tag': 'ForbiddenError'}, status: 403)
          : answer({'data': <Object>[]}),
    );
    await expectLater(
      client(transport).list(directory: '/w x'),
      throwsA(
        isA<OpenCodeSessionReadException>().having(
          (e) => e.statusCode,
          'status',
          403,
        ),
      ),
    );
    expect(transport.asked, [
      'GET api/experimental/automation',
      'GET api/experimental/automation?directory=%2Fw+x',
    ]);
  });

  test('each action is one request, checked by its answer', () async {
    for (final (path, send) in [
      ('pause', (OpenCodeAutomationClient c) => c.pause('aut_1')),
      ('resume', (OpenCodeAutomationClient c) => c.resume('aut_1')),
      ('run', (OpenCodeAutomationClient c) => c.run('aut_1')),
    ]) {
      for (final (response, state) in [
        (answer({'data': automation()}), OpenCodeWriteState.accepted),
        (
          answer({'data': automation(id: 'aut_2')}),
          OpenCodeWriteState.uncertain,
        ),
        (page(), OpenCodeWriteState.refused),
        (answer('', status: 404), OpenCodeWriteState.refused),
        (answer('', status: 500), OpenCodeWriteState.uncertain),
      ]) {
        final transport = ScriptedTransport((_) => response);
        expect((await send(client(transport))).state, state);
        expect(transport.asked, [
          'POST api/experimental/automation/aut_1/$path',
        ]);
      }
    }
    final transport = ScriptedTransport((_) => noContent());
    expect(
      (await client(transport).remove('aut_1')).state,
      OpenCodeWriteState.accepted,
    );
    expect(transport.asked, ['DELETE api/experimental/automation/aut_1']);
  });

  test('a program may hold its answer past the usual deadline', () async {
    final transport = ScriptedTransport(
      (_) => Future.delayed(
        const Duration(milliseconds: 60),
        () => answer({'data': automation()}),
      ),
    );
    final slow = OpenCodeAutomationClient(
      transport,
      harness: historyHarness,
      connectedVersion: '2.6.7',
      deadline: const Duration(milliseconds: 10),
    );
    expect((await slow.run('aut_1')).state, OpenCodeWriteState.accepted);
    expect((await slow.pause('aut_1')).state, OpenCodeWriteState.uncertain);
  });
}
