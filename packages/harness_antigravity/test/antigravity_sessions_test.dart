import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_antigravity/harness_antigravity.dart';
import 'package:test/test.dart';

import 'support/antigravity_harness.dart';

const host = HostId('test');
const harness = HarnessRef(host, HarnessInstanceId('agy'));
const id = CommandId('test');
SessionRef ref(String native) => SessionRef(host, harness.harness, native);
void accepted(CommandReceipt receipt) => expect(
  receipt.state.known,
  ReceiptState.accepted,
  reason: receipt.error?.rawType,
);

Future<void> until(bool Function() condition) async {
  final clock = Stopwatch()..start();
  while (!condition()) {
    if (clock.elapsed > const Duration(seconds: 6)) {
      fail('Session state did not settle');
    }
    await Future<void>.delayed(const Duration(milliseconds: 30));
  }
}

/// Runs [then] once, right after a run was ended.
final class _AfterStop implements AntigravityShell {
  _AfterStop(this._shell);
  final AntigravityShell _shell;
  Future<void> Function()? then;

  @override
  Future<AntigravityShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    final result = await _shell.run(
      script,
      args,
      stdin: stdin,
      timeout: timeout,
    );
    if (script == antigravityStopScript) {
      final next = then;
      then = null;
      await next?.call();
    }
    return result;
  }

  @override
  Future<AntigravityProcess> start(String script, List<String> args) =>
      _shell.start(script, args);
}

void main() {
  late AgyHarness h;
  late AntigravitySessions sessions;
  late AntigravityRuns runs;
  late ProjectRef project;
  late DateTime now;
  AntigravitySessions client({bool resolve = true}) => AntigravitySessions(
    runs: runs,
    harness: harness,
    agyPath: h.agy,
    startTimers: false,
    now: () => now,
    resolveLaunchDirectory: (dir) async => resolve ? dir : null,
  );
  List<AcpRequest> calls(String method) => File('${h.home}/calls')
      .readAsLinesSync()
      .map(AcpMessage.parse)
      .whereType<AcpRequest>()
      .where((m) => m.method == method)
      .toList();
  setUp(() {
    h = AgyHarness(extra: {'FULL': '1'});
    now = DateTime.now().toUtc();
    runs = AntigravityRuns(shell: h.shell);
    sessions = client();
    project = ProjectRef(host, h.project);
  });
  tearDown(() async {
    await sessions.close();
    await h.dispose();
  });

  group('without permission requests (#745)', () {
    late bool skip;
    AntigravitySessions skipping([
      String version = '1.6.4',
      bool Function()? wants,
      AntigravityShell? shell,
    ]) {
      final made = AntigravitySessions(
        runs: shell == null ? runs : AntigravityRuns(shell: shell),
        harness: harness,
        agyPath: h.agy,
        version: version,
        startTimers: false,
        now: () => now,
        resolveLaunchDirectory: (dir) async => dir,
        skipPermissions: (_) => wants?.call() ?? skip,
      );
      addTearDown(made.close);
      return made;
    }

    Future<bool> live(SessionRef s) async =>
        (await runs.listRuns(s.nativeId)).singleWhere((run) => run.alive).skips;
    // One short process each for creating and reading starts too, and asks.
    int started(String kind) => File(
      '${h.home}/started',
    ).readAsLinesSync().where((line) => line == kind).length;
    Future<void> finish(AntigravitySessions sessions, SessionRef s) async {
      accepted(await sessions.interrupt(s, id));
      await until(
        () =>
            sessions.store.peek(s)!.execution!.kind.known == ExecutionKind.idle,
      );
    }

    setUp(() => skip = true);

    test('a new conversation starts so, and Ask replaces it idle', () async {
      final sessions = skipping();
      final s = (await sessions.create(project: project)).ref;
      expect(await live(s), isTrue);
      expect(sessions.access(s), AntigravityAccess.settled);
      final first = sessions.liveRun(s)!.runId;

      accepted(await sessions.send(s, id, text: 'one'));
      expect(sessions.liveRun(s)!.runId, first);
      skip = false;
      expect(sessions.access(s), AntigravityAccess.nextStart);
      final refused = await sessions.send(s, id, text: 'two');
      expect(refused.error?.rawType ?? refused.reason, 'permissionsUnsettled');
      expect(sessions.liveRun(s)!.runId, first, reason: 'its turn goes on');
      expect(calls(AcpMethod.prompt), hasLength(1));

      await finish(sessions, s);
      accepted(await sessions.send(s, id, text: 'three'));
      expect(sessions.liveRun(s)!.runId, isNot(first));
      expect(await live(s), isFalse);
      expect(sessions.access(s), AntigravityAccess.settled);
    });

    test('a run that asks takes messages and is replaced once idle', () async {
      skip = false;
      final sessions = skipping();
      final s = (await sessions.create(project: project)).ref;
      expect(await live(s), isFalse);
      accepted(await sessions.send(s, id, text: 'one'));
      skip = true;
      accepted(await sessions.send(s, id, text: 'steer'));
      expect(await live(s), isFalse);
      expect(sessions.access(s), AntigravityAccess.nextStart);
      await finish(sessions, s);
      accepted(await sessions.send(s, id, text: 'two'));
      expect(await live(s), isTrue);

      // Another client reads it from the server.
      final other = skipping();
      other.watch(s);
      await other.finishCreating(s);
      expect(other.access(s), AntigravityAccess.settled);
    });

    test('Plan mode always asks', () async {
      final sessions = skipping();
      final s = (await sessions.create(
        project: project,
        selection: const Selection(modeId: 'plan'),
      )).ref;
      expect(await live(s), isFalse);
      expect(sessions.access(s), AntigravityAccess.settled);
      accepted(await sessions.setPermissionMode(s, 'default', id));
      accepted(await sessions.send(s, id, text: 'build'));
      expect(await live(s), isTrue);
      await finish(sessions, s);
      accepted(await sessions.setPermissionMode(s, 'plan', id));
      expect(sessions.access(s), AntigravityAccess.nextStart);
      accepted(await sessions.send(s, id, text: 'plan'));
      expect(await live(s), isFalse);
      expect(sessions.selection(s).modeId, 'plan');
    });

    test('where agy refuses it, the conversation asks', () async {
      File('${h.home}/noskip').createSync();
      final sessions = skipping();
      final created = await sessions.create(project: project);
      accepted(created.receipt);
      expect(await live(created.ref), isFalse);
      expect(sessions.access(created.ref), AntigravityAccess.asks);
      accepted(await sessions.send(created.ref, id, text: 'one'));
      expect(started('skip'), 1);
    });

    test('a failure of another cause is not taken for a refusal', () async {
      final sessions = skipping();
      final s = (await sessions.create(project: project)).ref;
      await sessions.liveRun(s)!.stop();
      File('${h.home}/noskip').createSync();
      File(h.agy).renameSync('${h.agy}.gone');
      expect(
        (await sessions.send(s, id, text: 'one')).state.known,
        isNot(ReceiptState.accepted),
      );
      expect(sessions.access(s), AntigravityAccess.settled);
    });

    test('an error of a live run is not taken for a refusal', () async {
      final sessions = skipping();
      final s = (await sessions.create(project: project)).ref;
      accepted(
        await sessions.select(
          s,
          const SelectionChange(selection: Selection(effort: 'low')),
          id,
        ),
      );
      await sessions.liveRun(s)!.stop();
      h.hook(r'''
if [ ! -e "$HOME/failed" ]; then
  : > "$HOME/failed"
  printf '{"jsonrpc":"2.0","id":%s,"error":{"code":-32603,"message":"no"}}\n' "$id"
  handled=1
fi
''');
      expect(
        (await sessions.send(s, id, text: 'one')).state.known,
        isNot(ReceiptState.accepted),
      );
      expect(File('${h.home}/failed').existsSync(), isTrue);
      expect(sessions.access(s), AntigravityAccess.settled);
      accepted(await sessions.send(s, id, text: 'one'));
      expect(await live(s), isTrue);
    });

    test('a run another client started meanwhile takes nothing', () async {
      final mine = skipping('1.6.4', () => false);
      final s = (await mine.create(project: project)).ref;
      await mine.liveRun(s)!.stop();
      final other = skipping()..watch(s);
      await other.finishCreating(s);
      accepted(await other.send(s, id, text: 'theirs'));
      expect(await live(s), isTrue);
      final refused = await mine.send(s, id, text: 'mine');
      expect(refused.error?.rawType ?? refused.reason, 'permissionsUnsettled');
      expect(calls(AcpMethod.prompt), hasLength(1));
    });

    test('nor does one started while mine was being replaced', () async {
      final shell = _AfterStop(h.shell);
      var wants = true;
      final mine = skipping('1.6.4', () => wants, shell);
      final s = (await mine.create(project: project)).ref;
      expect(await live(s), isTrue);
      wants = false;
      shell.then = () async {
        final other = skipping()..watch(s);
        await other.finishCreating(s);
        accepted(await other.send(s, id, text: 'theirs'));
      };
      final refused = await mine.send(s, id, text: 'mine');
      expect(shell.then, isNull);
      expect(refused.error?.rawType ?? refused.reason, 'permissionsUnsettled');
      expect(calls(AcpMethod.prompt), hasLength(1));
    });

    test('a version that may override an administrator asks', () async {
      final sessions = skipping('1.6.2');
      final s = (await sessions.create(project: project)).ref;
      expect(await live(s), isFalse);
      expect(sessions.access(s), AntigravityAccess.asks);
    });
  });

  test(
    'create, ordered config, steering, reattach, CAS, form and cancel',
    () async {
      final created = await sessions.create(
        project: project,
        selection: const Selection(
          modelId: 'gem',
          effort: 'low',
          modeId: 'plan',
        ),
      );
      accepted(created.receipt);
      final s = created.ref;
      expect(sessions.isAttached(s), isTrue);
      // The new run already reports the picked model.
      expect(calls(AcpMethod.setConfigOption).map((c) => c.params['value']), [
        'low',
        'plan',
      ]);
      expect(
        (await sessions.setPermissionMode(s, 'auto', id)).state.known,
        ReceiptState.rejected,
      );
      accepted(
        await sessions.send(
          s,
          id,
          text: 'run',
          images: [
            (bytes: [1, 2], mimeType: 'image/png'),
          ],
          resources: [
            (
              uri: Uri.file('/tmp/doc'),
              mimeType: 'text/plain',
              text: 'content',
            ),
          ],
        ),
      );
      expect(calls(AcpMethod.prompt).single.params['prompt'], hasLength(3));
      SessionState state() => sessions.store.peek(s)!;
      await until(() => state().interactions.isNotEmpty);
      final permission = state().interactions.single.id;
      expect(sessions.canAutoApprove(s, permission), isTrue);
      expect(await sessions.allowAll(s, clientAttached: false), isEmpty);
      accepted(await sessions.send(s, const CommandId('steer'), text: 'steer'));
      await until(
        () => state().timeline.whereType<AssistantText>().length == 2,
      );
      expect(state().timeline.whereType<TurnOutcome>(), isEmpty);
      await sessions.reattach(s);
      expect(sessions.selection(s).modeId, 'plan');
      expect(sessions.selection(s).effort, 'low');
      expect(state().interactions.single.id, permission);
      expect(state().timeline.whereType<UserInput>().map((i) => i.text), [
        'run',
        'steer',
      ]);
      final other = client();
      addTearDown(other.close);
      other.watch(s);
      await other.finishCreating(s);
      expect(other.isAttached(s), isTrue);
      expect(other.store.peek(s)!.interactions.single.id, permission);
      expect(other.request(s, permission), isNotNull);
      final answers = await Future.wait([
        sessions.answer(s, permission, ApprovalResponse('yes')),
        other.answer(s, permission, ApprovalResponse('no')),
      ]);
      expect(
        answers.where((r) => r.state.known == ReceiptState.accepted),
        hasLength(1),
      );
      await until(() => state().interactions.any((i) => i.form != null));
      await sessions.reattach(s);
      expect(await sessions.allowAll(s, clientAttached: true), isEmpty);
      expect(state().interactions.single.form, isNotNull);
      accepted(await sessions.interrupt(s, id));
      await until(() => state().execution?.kind.known == ExecutionKind.idle);
      expect(state().interactions, isEmpty);
      expect(
        state().timeline.whereType<TurnOutcome>().single.kind.known,
        OutcomeKind.interrupted,
      );
      final run = sessions.liveRun(s)!;
      expect(
        await run.sendAnswer('1', AcpResponse('1', {}).encode()),
        AntigravitySendOutcome.alreadyAnswered,
      );
      final attachment = await run.attach(
        cursor: AntigravityCursor(runId: 'old', offset: 12),
      );
      expect(await attachment.events.single, isA<AntigravityResyncRequired>());
      final short = await run.attach(
        cursor: AntigravityCursor(runId: run.runId, offset: 999999),
      );
      expect(await short.events.single, isA<AntigravityResyncRequired>());
      accepted(await sessions.stopRun(s, id));
      expect(sessions.isAttached(s), isFalse);
      expect(state().timeline.whereType<AssistantText>().single.text, 'saved');
    },
  );

  test('an idle watch refuses compact after attaching to a busy run', () async {
    final created = await sessions.create(project: project);
    accepted(created.receipt);
    final s = created.ref;
    accepted(await sessions.stopRun(s, const CommandId('stop')));

    final observer = client();
    addTearDown(observer.close);
    observer.watch(s);
    await observer.finishCreating(s);
    expect(observer.liveRun(s), isNull);
    expect(
      observer.commands(s).map((command) => command.id),
      contains('compact'),
    );
    expect(observer.store.peek(s)!.execution?.kind.known, ExecutionKind.idle);

    accepted(await sessions.send(s, id, text: 'active prompt'));
    await until(() => sessions.store.peek(s)!.interactions.isNotEmpty);
    final receipt = await observer.send(
      s,
      const CommandId('compact'),
      text: '/compact',
      advertisedCommand: 'compact',
    );

    expect(observer.isAttached(s), isTrue);
    expect(observer.store.peek(s)!.interactions, isNotEmpty);
    expect(receipt.state.known, ReceiptState.unavailable);
    expect(receipt.reason, 'sessionBusy');
    expect(calls(AcpMethod.prompt), hasLength(1));
  });

  test(
    'catalog is scoped; held external session is read-only until closed; fork opens a writable copy',
    () async {
      final pdir = Directory('${h.home}/.gemini/antigravity-cli/presence')
        ..createSync(recursive: true);
      final lockPath = '${pdir.path}/external.lock';
      File(lockPath).writeAsStringSync('');
      final holder = await Process.start('flock', [
        '-x',
        lockPath,
        'sh',
        '-c',
        'echo ready; read _',
      ]);
      addTearDown(() => holder.kill());
      await holder.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first;
      File('${h.home}/list').writeAsStringSync(
        jsonEncode({
          'sessions': [
            {
              'sessionId': 'external',
              'cwd': h.project,
              'title': 'Title',
              'updatedAt': '2026-12-21T00:00:00Z',
            },
            {'sessionId': 'elsewhere', 'cwd': '/elsewhere'},
            {'sessionId': 'missing', 'cwd': h.project},
          ],
        }),
      );
      final rows = await sessions.listSessions(
        directories: [h.project, h.project],
      );
      expect(rows, hasLength(2));
      expect(calls(AcpMethod.list).single.params['cwd'], h.project);
      final source = rows.first.summary.info.ref;
      expect(rows.first.summary.info.title, 'Title');
      expect(
        rows.first.summary.info.ownership.kind,
        OwnershipKind.runningElsewhere,
      );
      sessions.watch(source);
      await sessions.finishCreating(source);
      expect(sessions.isReadOnly(source), isTrue);
      expect(sessions.ownership(source)?.kind, OwnershipKind.runningElsewhere);
      expect(sessions.store.peek(source)!.timeline, hasLength(2));
      expect(
        (await sessions.send(source, id, text: 'no')).state.known,
        ReceiptState.unavailable,
      );
      expect(await runs.listRuns(), isEmpty);
      sessions.observeListed(source, title: 'Listed title');
      expect(sessions.store.peek(source)!.info!.title, 'Listed title');
      holder.stdin.writeln();
      expect(await holder.exitCode, 0);
      expect(await sessions.refreshOwnership(source), isTrue);
      expect(sessions.isReadOnly(source), isFalse);
      expect(sessions.ownership(source)?.kind, OwnershipKind.savedHistory);
      expect(await sessions.refreshOwnership(source), isFalse);
      accepted(await sessions.send(source, id, text: 'adopted'));
      expect(await runs.owned('external'), {'external'});
      accepted(await sessions.stopRun(source, const CommandId('stop-ext')));
      final reholder = await Process.start('flock', [
        '-x',
        lockPath,
        'sh',
        '-c',
        'echo ready; read _',
      ]);
      addTearDown(() => reholder.kill());
      await reholder.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first;
      expect(await sessions.refreshOwnership(source), isTrue);
      expect(sessions.isReadOnly(source), isTrue);
      reholder.stdin.writeln();
      expect(await reholder.exitCode, 0);
      expect(await sessions.refreshOwnership(source), isTrue);
      expect(sessions.isReadOnly(source), isFalse);
      final missing = ref('missing');
      sessions.watch(missing);
      await sessions.finishCreating(missing);
      expect(sessions.phase(missing), AntigravityWatchPhase.failed);
      expect(await sessions.listSessions(), hasLength(1));
      final copy = await sessions.fork(source);
      accepted(copy.receipt);
      expect(sessions.isReadOnly(copy.ref), isFalse);
      expect(await runs.listRuns(), hasLength(1));
      accepted(await sessions.setEffort(copy.ref, 'low', id));
      accepted(await sessions.send(copy.ref, id, text: 'first'));
      expect(calls(AcpMethod.resume).last.params['sessionId'], 'copy');
      expect(
        calls(AcpMethod.setConfigOption).map((c) => c.params['value']),
        contains('low'),
      );
      final listed = await clientList(runs, h);
      expect(
        listed.singleWhere((r) => r.summary.info.ref == copy.ref).run?.alive,
        isTrue,
      );
    },
  );

  test(
    'select claims a closed external session; a live owned run refuses writes once held elsewhere',
    () async {
      final pdir = Directory('${h.home}/.gemini/antigravity-cli/presence')
        ..createSync(recursive: true);
      final s = ref('closed-ext');
      sessions.watch(s, directory: h.project);
      await sessions.finishCreating(s);
      expect(sessions.ownership(s)?.kind, OwnershipKind.savedHistory);
      accepted(await sessions.setModel(s, 'gem', id));
      expect(sessions.ownership(s)?.kind, OwnershipKind.hostOwned);
      expect(sessions.ownership(s)?.proof?.source, 'antigravity-owned');
      accepted(await sessions.send(s, const CommandId('first'), text: 'hi'));
      expect(sessions.liveRun(s), isNotNull);
      final lockPath = '${pdir.path}/closed-ext.lock';
      File(lockPath).writeAsStringSync('');
      final holder = await Process.start('flock', [
        '-x',
        lockPath,
        'sh',
        '-c',
        'echo ready; read _',
      ]);
      addTearDown(holder.kill);
      await holder.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first;
      final refused = await sessions.send(
        s,
        const CommandId('blocked'),
        text: 'nope',
      );
      expect(refused.state.known, ReceiptState.unavailable);
      expect(refused.reason, 'heldExternally');
      expect(sessions.isReadOnly(s), isTrue);
      expect(sessions.ownership(s)?.kind, OwnershipKind.runningElsewhere);
      expect(sessions.ownership(s)?.proof?.source, 'antigravity-presence');
      expect(
        (await sessions.setModel(
          s,
          'other',
          const CommandId('sel-held'),
        )).reason,
        'heldExternally',
      );
      accepted(await sessions.stopRun(s, const CommandId('stop-held')));
      expect(sessions.liveRun(s), isNull);
      expect(sessions.isReadOnly(s), isTrue);
      holder.stdin.writeln();
      expect(await holder.exitCode, 0);
      expect(await sessions.refreshOwnership(s), isTrue);
      expect(sessions.isReadOnly(s), isFalse);
      expect(sessions.ownership(s)?.kind, OwnershipKind.hostOwned);
    },
  );

  test(
    'a fresh client reapplies the saved selection after a run stops',
    () async {
      final created = await sessions.create(
        project: project,
        selection: const Selection(
          modelId: 'gem',
          effort: 'low',
          modeId: 'plan',
        ),
      );
      accepted(created.receipt);
      final ref = created.ref;
      accepted(await sessions.stopRun(ref, const CommandId('stop')));
      final next = client();
      addTearDown(next.close);
      next.watch(ref);
      await next.finishCreating(ref);
      expect(next.selection(ref).modeId, 'plan');
      expect(next.selection(ref).effort, 'low');
      final before = calls(AcpMethod.setConfigOption).length;
      accepted(await next.send(ref, id, text: 'hello'));
      expect(
        calls(
          AcpMethod.setConfigOption,
        ).skip(before).map((c) => c.params['value']),
        ['low', 'plan'],
      );
    },
  );

  test(
    'stale saved selection falls back; create does not persist invalid selection',
    () async {
      await runs.own('s1', h.project);
      final saved = File('${h.session}/selection');
      saved.writeAsStringSync(
        jsonEncode({'model': 'gone', 'effort': 'bogus', 'mode': 'auto'}),
      );
      final s = ref('s1');
      sessions.watch(s);
      await sessions.finishCreating(s);
      expect(sessions.phase(s), AntigravityWatchPhase.live);
      expect(sessions.selection(s).modelId, isNot('gone'));
      expect(sessions.selection(s).effort, isNot('bogus'));
      expect(sessions.selection(s).modeId, isNot('auto'));
      accepted(await sessions.send(s, id, text: 'works'));
      accepted(await sessions.stopRun(s, const CommandId('stop')));
      saved.writeAsStringSync(
        jsonEncode({'model': 'gem', 'effort': 'bogus', 'mode': 'plan'}),
      );
      final next = client();
      addTearDown(next.close);
      next.watch(s);
      await next.finishCreating(s);
      expect(next.phase(s), AntigravityWatchPhase.live);
      expect(next.selection(s).modelId, 'gem');
      expect(next.selection(s).effort, isNot('bogus'));
      expect(next.selection(s).modeId, 'plan');
      saved.deleteSync();
      final bad = await sessions.create(
        project: project,
        selection: const Selection(modelId: 'gone'),
      );
      expect(bad.receipt.state.known, ReceiptState.uncertain);
      expect(
        File(
          '${h.home}/state/codewalk/antigravity/${bad.ref.nativeId}/selection',
        ).existsSync(),
        isFalse,
      );
    },
  );

  test(
    'Allow all only selects once; form decline; eviction skips busy and watched runs',
    () async {
      final created = await sessions.create(project: project);
      accepted(created.receipt);
      final s = created.ref;
      accepted(await sessions.send(s, id, text: 'hello'));
      await until(() => sessions.store.peek(s)!.interactions.isNotEmpty);
      accepted((await sessions.allowAll(s, clientAttached: true)).single);
      await until(
        () => sessions.store.peek(s)!.interactions.any((i) => i.form != null),
      );
      sessions.unwatch(s);
      now = now.add(const Duration(hours: 3));
      expect((await sessions.sweepIdleRuns()).stoppedRunIds, isEmpty);
      sessions.watch(s);
      await sessions.finishCreating(s);
      final form = sessions.store.peek(s)!.interactions.single;
      accepted(await sessions.answer(s, form.id, null, decline: true));
      await until(
        () =>
            sessions.store.peek(s)!.execution?.kind.known == ExecutionKind.idle,
      );
      expect((await sessions.sweepIdleRuns()).stoppedRunIds, isEmpty);
      sessions.unwatch(s);
      expect((await sessions.sweepIdleRuns()).stoppedRunIds, isEmpty);
      now = now.add(const Duration(hours: 3));
      expect((await sessions.sweepIdleRuns()).stoppedRunIds, hasLength(1));
      expect((await runs.listRuns()).single.alive, isFalse);
    },
  );

  test(
    'missing log resyncs from history and a restored log reattaches',
    () async {
      final created = await sessions.create(project: project);
      accepted(created.receipt);
      final s = created.ref;
      final run = sessions.liveRun(s)!;
      final out = File('${h.session}/${run.runId}/out.jsonl');
      final saved = out.readAsBytesSync();
      out.deleteSync();
      await sessions.reattach(s);
      expect(sessions.isAttached(s), isFalse);
      expect(
        sessions.store.peek(s)!.timeline.whereType<AssistantText>().single.text,
        'saved',
      );
      expect(sessions.commands(s).single.id, 'compact');
      out.writeAsBytesSync(saved);
      await sessions.reattach(s);
      expect(sessions.liveRun(s)?.runId, run.runId);
      expect(sessions.isAttached(s), isTrue);
      final adopted = await runs.launch(
        agyPath: h.agy,
        sessionId: s.nativeId,
        projectDir: h.project,
      );
      expect(adopted.launched, isFalse);
      expect(adopted.runId, run.runId);
    },
  );

  test('history page replays load without starting a run', () async {
    await runs.own('s1', h.project);
    final history = AntigravityHistory(
      runs: runs,
      harness: harness,
      agyPath: h.agy,
    );
    final page = await history.newest('s1', directory: h.project);
    expect(page.items.whereType<UserInput>().single.text, 'history');
    expect(page.items.whereType<AssistantText>().single.text, 'saved');
    expect(page.title, 'Saved title');
    expect(page.commands.single.id, 'compact');
    expect(page.usage?.context?.used, 120);
    expect(page.olderCursor, isNull);
    expect(page.features.load, isTrue);
    expect(page.features.resume, isTrue);
    expect(await runs.listRuns(), isEmpty);
    final loaded = await history.newest('s1');
    expect(loaded.items.whereType<AssistantText>().single.text, 'saved');
  });

  test('facade reports unavailable mutations and reads listed hints', () async {
    final created = await sessions.create(project: project);
    accepted(created.receipt);
    final s = created.ref;
    sessions.observeListed(s, title: 'Renamed', directory: h.project);
    expect(sessions.store.peek(s)!.info!.title, 'Renamed');
    expect(
      await sessions.rename(s, 'x'),
      AntigravityMutationOutcome.unavailable,
    );
    expect(await sessions.delete(s), AntigravityMutationOutcome.unavailable);
    for (final receipt in [
      await sessions.setAgent(s, 'a', id),
      await sessions.stopTask(s, id, const WorkId('w')),
      await sessions.rewindFiles(s, id, const ItemId('i')),
      await sessions.cancelQueued(s, id, const ItemId('i')),
    ]) {
      expect(receipt.state.known, ReceiptState.unavailable);
    }
    expect(sessions.canLoadOlder(s), isFalse);
    expect(sessions.isLoadingOlder(s), isFalse);
    await sessions.loadOlder(s);
    sessions.prioritize(s);
    sessions.apply(
      s,
      (meta) => SelectionChanged(meta: meta, selection: sessions.selection(s)),
    );
  });

  test('missing project refuses before creation', () async {
    final blocked = client(resolve: false);
    addTearDown(blocked.close);
    final result = await blocked.create(project: project);
    expect(result.receipt.state.known, ReceiptState.unavailable);
    expect(await runs.owned(), isEmpty);
  });

  test(
    'endpoint probe maps platform, login, version, protocol and cancellation',
    () async {
      final endpoint = Uri.parse('ssh://server:22');
      final secret = const SshAccess.password(
        user: 'test',
        password: 'test',
      ).encode();
      final prober = AntigravityEndpointProber(shell: h.shell);
      expect(
        (await prober.start(endpoint, secret).result).status,
        EndpointStatus.compatible,
      );
      final cancelled = prober.start(endpoint, secret)..cancel();
      expect((await cancelled.result).status, EndpointStatus.cancelled);
      for (final entry in [
        ({'LOGIN': 'out'}, EndpointStatus.harnessSignedOut),
        ({'VERSION': '1.6.0'}, EndpointStatus.belowMinimum),
        ({'PROTOCOL': '2'}, EndpointStatus.unrecognized),
      ]) {
        final fake = AgyHarness(extra: entry.$1);
        addTearDown(fake.dispose);
        final task = AntigravityEndpointProber(
          shell: fake.shell,
        ).start(endpoint, secret);
        expect((await task.result).status, entry.$2);
      }
      EndpointAssessment check(AcpJson json) => antigravityAssessment(
        AntigravityProbe.fromJson(json),
        AntigravityLogin.signedIn,
      );
      expect(check({'os': 'darwin'}).status, EndpointStatus.harnessMissing);
      expect(
        check({'os': 'darwin', 'agy': '/agy', 'version': '1.6.1'}).detail,
        EndpointDetail.unsupportedSystem,
      );
      expect(check({'os': 'linux'}).status, EndpointStatus.harnessMissing);
      expect(
        check({'os': 'linux', 'agy': '/agy', 'version': '1.6.0'}).status,
        EndpointStatus.belowMinimum,
      );
      expect(
        check({'os': 'linux', 'agy': '/agy', 'version': 'bad'}).status,
        EndpointStatus.unrecognized,
      );
      expect(
        check({'os': 'linux', 'agy': '/agy', 'version': '1.6.1'}).detail,
        EndpointDetail.cannotKeepRunning,
      );
      final probe = jsonEncode({
        'os': 'linux',
        'arch': 'x86_64',
        'home': '/home/me',
        'stateRoot': '/home/me/state',
        'agy': '/usr/bin/agy',
        'version': '1.6.1',
        'killUserProcesses': false,
        'linger': true,
        'sshConnectionSet': true,
        'apiKeyEnv': <String>[],
        'helpers': {
          'setsid': true,
          'perl': false,
          'systemd-run': false,
          'tail': true,
          'timeout': true,
          'flock': true,
          'mkfifo': true,
        },
      });
      final connection = _FakeSsh(probe: probe);
      HostConnection? adopted;
      final connected = await AntigravityEndpointProber(
        connector: (uri, access) async => connection,
        adopt: (connection, assessment, probe) => adopted = connection,
      ).start(endpoint, secret).result;
      expect(connected.status, EndpointStatus.compatible);
      expect(adopted, same(connection));
      expect(connection.closed, isFalse);
      final refused = _FakeSsh(probe: probe, signedOut: true);
      HostConnection? refusedAdopt;
      final signedOut = await AntigravityEndpointProber(
        connector: (uri, access) async => refused,
        adopt: (connection, assessment, probe) => refusedAdopt = connection,
      ).start(endpoint, secret).result;
      expect(signedOut.status, EndpointStatus.harnessSignedOut);
      expect(refusedAdopt, isNull);
      expect(refused.closed, isTrue);
    },
  );
}

final class _FakeSsh implements SshConnection {
  _FakeSsh({required this.probe, this.signedOut = false});
  final String probe;
  final bool signedOut;
  bool closed = false;
  final _done = Completer<void>();

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> close() async {
    closed = true;
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<SshRunResult> run(
    String command, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    if (command.contains('cw.login.2')) {
      final lines = [
        '{"jsonrpc":"2.0","id":"cw.login.1","result":{"protocolVersion":1,"agentCapabilities":{}}}',
        if (signedOut)
          '{"jsonrpc":"2.0","id":"cw.login.2","error":{"code":-32000,"message":"Authentication required"}}'
        else
          '{"jsonrpc":"2.0","id":"cw.login.2","result":{"sessions":[]}}',
      ];
      return SshRunResult(
        stdout: utf8.encode('${lines.join('\n')}\n'),
        stderr: const [],
        exitCode: 0,
      );
    }
    return SshRunResult(
      stdout: utf8.encode(probe),
      stderr: const [],
      exitCode: 0,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<List<AntigravityListing>> clientList(
  AntigravityRuns runs,
  AgyHarness h,
) => AntigravityHistory(runs: runs, harness: harness, agyPath: h.agy).list([]);
