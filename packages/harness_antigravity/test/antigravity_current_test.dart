import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_antigravity/harness_antigravity.dart';
import 'package:harness_antigravity/src/antigravity_current_script.dart';
import 'package:test/test.dart';

import 'support/antigravity_harness.dart';

const _harness = HarnessRef(HostId('test'), HarnessInstanceId('agy'));

/// Does something once, right before a script runs, or answers in its place.
final class _InterposingShell implements AntigravityShell {
  _InterposingShell(this.inner);
  final AntigravityShell inner;
  String? at;
  Future<void> Function()? meanwhile;
  int? Function(String script)? fails;

  @override
  Future<AntigravityShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    if (script == at) {
      at = null;
      await meanwhile!();
    }
    if (fails?.call(script) case final code?) {
      return AntigravityShellResult(
        exitCode: code,
        stdout: const [],
        stderr: const [],
      );
    }
    return inner.run(script, args, stdin: stdin, timeout: timeout);
  }

  @override
  Future<AntigravityProcess> start(String script, List<String> args) =>
      inner.start(script, args);
}

void main() {
  late AgyHarness h;
  late AntigravityRun run;
  var ids = 0;

  AcpRequest config([String value = 'plan']) => AcpRequest(
    'cw.x.${++ids}',
    AcpMethod.setConfigOption,
    {'sessionId': 's1', 'configId': 'mode', 'value': value},
  );
  AcpRequest prompt([String text = 'hi']) =>
      AcpRequest('cw.x.${++ids}', AcpMethod.prompt, {
        'sessionId': 's1',
        'prompt': [
          {'type': 'text', 'text': text},
        ],
      });
  final cancel = AcpNotification(AcpMethod.cancel, const {
    'sessionId': 's1',
  }).encode();

  late Directory rd;
  File log(String name) => File('${rd.path}/$name');
  String get(String name) => log(name).readAsStringSync();
  Directory logs() => Directory(
    '${h.home}/.gemini/antigravity-cli/brain/s1/.system_generated/logs',
  );
  File transcript() => File('${logs().path}/transcript.jsonl');

  /// Whatever the run did last, it was a minute ago.
  DateTime quiet() {
    final at = DateTime.fromMillisecondsSinceEpoch(
      DateTime.now().millisecondsSinceEpoch ~/ 1000 * 1000 - 60000,
    );
    log('out.jsonl').setLastModifiedSync(at);
    return at;
  }

  /// Some program adds a step, [seconds] after the run's last line.
  void step(int seconds) {
    final at = quiet().add(Duration(seconds: seconds));
    logs().createSync(recursive: true);
    transcript()
      ..writeAsStringSync('not even json\n')
      ..setLastModifiedSync(at);
  }

  Future<bool> stale() async => (await run.state()).stale;

  Future<void> replied(AcpRequest call) => eventually(
    () => get('out.jsonl').contains('"id":"${call.id}"'),
    'reply to ${call.method}',
  );

  void say(String kind) => log('out.jsonl').writeAsStringSync(
    '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s1",'
    '"update":{"sessionUpdate":"$kind","title":"x"}}}\n',
    mode: FileMode.append,
  );
  String sizes() =>
      '${log('in.jsonl').lengthSync()} ${log('out.jsonl').lengthSync()} ';
  Future<void> recorded() => eventually(
    () => log('worked').existsSync() && get('worked').startsWith(sizes()),
    'record',
  );

  /// Ends the watchdog: a run of an older CodeWalk has no record either, and
  /// none is made of the times that a test sets.
  Future<void> unwatch() async {
    final agent = (await run.state()).pid;
    // Also what the watchdog just started, which could still write a record.
    await eventually(() async {
      final found = await Process.run('ps', [
        '-o',
        'pid=,stat=',
        '-s',
        '$agent',
      ]);
      final others = [
        for (final line in const LineSplitter().convert('${found.stdout}'))
          if (line.trim().split(RegExp(' +')) case [
            final pid,
            final stat,
          ] when pid != '$agent' && !stat.startsWith('Z'))
            int.parse(pid),
      ];
      others.forEach(Process.killPid);
      return others.isEmpty;
    }, 'end of the watchdog');
    for (final name in ['worked', 'looked']) {
      if (log(name).existsSync()) log(name).deleteSync();
    }
  }

  /// A live run that answered a call and has nothing to do.
  Future<void> launch({
    bool watched = false,
    Map<String, String> extra = const {},
  }) async {
    h = AgyHarness(
      extra: {'FULL': '1', 'CODEWALK_AGY_WATCHDOG_INTERVAL': '60', ...extra},
    );
    addTearDown(h.dispose);
    final runs = AntigravityRuns(shell: h.shell);
    await runs.own('s1', h.project);
    run = await runs.launch(
      agyPath: h.agy,
      sessionId: 's1',
      runId: 'r1',
      projectDir: h.project,
    );
    rd = Directory(h.run);
    final first = config();
    expect(await run.sendLine(first.encode()), AntigravitySendOutcome.written);
    await replied(first);
    if (!watched) await unwatch();
  }

  test('a later step refuses prompts and changes, unwritten', () async {
    await launch();
    step(3);
    expect(await stale(), isTrue);
    final before = get('in.jsonl');
    expect(await run.sendLine(prompt().encode()), AntigravitySendOutcome.stale);
    await expectLater(
      run.exchange([config()], answerTimeout: const Duration(seconds: 5)),
      throwsA(AntigravitySendOutcome.stale),
    );
    expect(get('in.jsonl'), before);
    expect(
      rd.listSync().map((entry) => entry.path.split('/').last),
      everyElement(isNot(startsWith('.writ'))),
    );
    expect(Directory('${h.session}/lock').existsSync(), isFalse);
    expect((await run.state()).alive, isTrue);

    // A new run introduces itself, and stopping never asks.
    await run.exchange(
      [AcpRequest.initialize('cw.x.${++ids}')],
      answerTimeout: const Duration(seconds: 5),
      feature: 'resume',
    );
    step(3);
    expect(await run.sendLine(cancel), AntigravitySendOutcome.written);
  });

  test('its own last step may come a little later', () async {
    await launch();
    for (final seconds in [-30, 0, 2]) {
      step(seconds);
      expect(await stale(), isFalse, reason: '$seconds');
    }
    expect(
      await run.sendLine(prompt().encode()),
      AntigravitySendOutcome.written,
    );
  });

  test('a run that owes a reply is busy, whatever was added', () async {
    await launch();
    final turn = prompt();
    await run.sendLine(turn.encode());
    await eventually(
      () => get('out.jsonl').contains('request_permission'),
      'permission',
    );
    step(30);
    expect(await stale(), isFalse);
    // An answered change does not hide the open turn.
    final change = config();
    await run.exchange([change], answerTimeout: const Duration(seconds: 5));
    step(30);
    expect(await stale(), isFalse);
    expect(
      await run.sendAnswer('1', AcpResponse('1', const {}).encode()),
      AntigravitySendOutcome.written,
    );
    await run.sendLine(cancel);
    await replied(turn);
    step(30);
    expect(await stale(), isTrue);
  });

  test('a run that owes the reply to a change is busy', () async {
    await launch();
    h.slow('default');
    final change = config('default');
    await run.sendLine(change.encode());
    await h.reached();
    step(30);
    expect(await stale(), isFalse);
    // Nothing that builds on the selection is written meanwhile.
    final before = get('in.jsonl');
    expect(
      await run.sendLine(prompt().encode()),
      AntigravitySendOutcome.unanswered,
    );
    await expectLater(
      run.exchange([config()], answerTimeout: const Duration(seconds: 5)),
      throwsA(AntigravitySendOutcome.unanswered),
    );
    expect(get('in.jsonl'), before);
    expect(await run.sendLine(cancel), AntigravitySendOutcome.written);
    h.go();
    await replied(change);
    step(30);
    expect(await stale(), isTrue);
    h.slow('default');
    log('worked').writeAsStringSync('');
    transcript().deleteSync();
    await run.sendLine(config('default').encode());
    await h.reached();
    await run.stop();
    expect(await run.sendLine(prompt().encode()), AntigravitySendOutcome.dead);
  });

  test('a reply counts once its line is whole', () async {
    await launch();
    h.slow('default');
    final change = config('default');
    await run.sendLine(change.encode());
    await h.reached();
    void write(String text) =>
        log('out.jsonl').writeAsStringSync(text, mode: FileMode.append);
    write('{"jsonrpc":"2.0","result":{},"id":"${change.id}"}');
    expect(
      await run.sendLine(prompt().encode()),
      AntigravitySendOutcome.unanswered,
    );
    write('\n');
    expect(
      await run.sendLine(prompt().encode()),
      AntigravitySendOutcome.written,
    );
  });

  test('a text cut within a character hides no reply', () async {
    await launch(extra: {'LC_ALL': 'C.UTF-8'});
    final width = utf8.encode(prompt('\u00e7').encode()).indexOf(0xC3);
    final turn = prompt('${'x' * (199 - width)}\u00e7\u00e7');
    expect(utf8.encode(turn.encode()).indexOf(0xC3), 199);
    await run.sendLine(turn.encode());
    await run.sendLine(cancel);
    await replied(turn);
    step(30);
    expect(await stale(), isTrue);
  });

  test('replies that come out of order are all waited for', () async {
    await launch();
    // The run takes what is written, and the test answers for it.
    File('${h.home}/silent').writeAsStringSync('');
    void answer(AcpRequest call) => log('out.jsonl').writeAsStringSync(
      '{"jsonrpc":"2.0","result":{"stopReason":"end_turn"},"id":"${call.id}"}\n',
      mode: FileMode.append,
    );
    final turns = [for (var i = 0; i < 4; i++) prompt()];
    // What a turn logged before a call is no reply to it.
    answer(turns.first);
    for (final turn in turns) {
      expect(await run.sendLine(turn.encode()), AntigravitySendOutcome.written);
    }
    turns.skip(1).forEach(answer);
    step(30);
    expect(await stale(), isFalse);
    // Without a place for every call, the whole output counts.
    final offsets = get('offsets');
    log('offsets').writeAsStringSync('0\n', mode: FileMode.append);
    expect(await stale(), isTrue);
    log('offsets').writeAsStringSync(offsets);
    expect(await stale(), isFalse);
    answer(turns.first);
    step(30);
    expect(await stale(), isTrue);
  });

  test('a turn is seen also when the run soon announces something', () async {
    await launch(watched: true);
    // The other program has to read the conversation and to answer.
    await Future<void>.delayed(const Duration(milliseconds: 3500));
    logs().createSync(recursive: true);
    transcript().writeAsStringSync('{}\n');
    say('usage_update');
    expect(await stale(), isTrue);
    // It stays so once the watchdog looked.
    const look = Duration(milliseconds: 2500);
    await Future<void>.delayed(look);
    say('available_commands_update');
    await Future<void>.delayed(look);
    expect(await stale(), isTrue);
    // Without news, the record is left alone.
    final at = log('worked').lastModifiedSync();
    await Future<void>.delayed(const Duration(milliseconds: 4500));
    expect(log('worked').lastModifiedSync(), at);
    say('agent_message_chunk');
    await recorded();
    expect(await stale(), isFalse);
  });

  test('a line logged during a look is looked at again', () async {
    h = AgyHarness();
    addTearDown(h.dispose);
    rd = Directory('${h.home}/rd')..createSync();
    log('in.jsonl').writeAsStringSync('');
    log('out.jsonl').writeAsStringSync('');
    File('${h.home}/stat')
      ..writeAsStringSync(r'''#!/bin/sh
/usr/bin/stat "$@"
[ -e "$HOME/logged" ] || { : > "$HOME/logged"; sleep 0.05; echo work >> "$HOME/rd/out.jsonl"; sleep 0.05; }
''')
      ..setLastModifiedSync(DateTime(2020));
    await Process.run('chmod', ['700', '${h.home}/stat']);
    await Process.run('touch', ['-d', '1 minute ago', log('in.jsonl').path]);
    await Process.run('touch', ['-d', '1 minute ago', log('out.jsonl').path]);
    const script = 'rd=\$1\n${antigravityShWork}record_work\nrecord_work\n';
    expect((await h.execute(script, [rd.path])).exitCode, 0);
    expect(get('worked'), startsWith('0 5 '));
  });

  test('what an idle run announces hides no step', () async {
    await launch(watched: true);
    await recorded();
    final at = quiet().millisecondsSinceEpoch ~/ 1000;
    log('worked').writeAsStringSync('${sizes()}$at\n');
    step(30);
    say('available_commands_update');
    say('session_info_update');
    say('usage_update');
    expect(await stale(), isTrue);
    // The watchdog keeps the older time too.
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    expect(get('worked'), endsWith(' $at\n'));
    expect(await stale(), isTrue);
    // A turn it starts by itself is its own.
    say('agent_message_chunk');
    expect(await stale(), isFalse);
    await eventually(() => !get('worked').endsWith(' $at\n'), 'new record');
  });

  test('a transcript that cannot be trusted changes nothing', () async {
    await launch();
    expect(logs().existsSync(), isFalse);
    expect((await run.state()).lastStep, 0);
    expect(await stale(), isFalse, reason: 'missing');

    Future<void> check(String what, bool expected) async =>
        expect(await stale(), expected, reason: what);
    step(30);
    await check('plain', true);

    await Process.run('chmod', ['000', transcript().path]);
    await check('unreadable', false);
    await Process.run('chmod', ['600', transcript().path]);
    await check('readable again', true);

    final at = transcript().lastModifiedSync();
    await Process.run('truncate', ['-s', '256M', transcript().path]);
    transcript().setLastModifiedSync(at);
    await check('large', true);
    await Process.run('truncate', ['-s', '+1', transcript().path]);
    transcript().setLastModifiedSync(at);
    await check('oversized', false);

    step(30);
    transcript().setLastModifiedSync(
      DateTime.now().add(const Duration(hours: 1)),
    );
    await check('from the future', false);

    step(30);
    var path = h.home;
    for (final name in [
      '.gemini',
      'antigravity-cli',
      'brain',
      's1',
      '.system_generated',
      'logs',
      'transcript.jsonl',
    ]) {
      path = '$path/$name';
      final moved = '${h.home}/moved';
      final isFile = name.endsWith('.jsonl');
      isFile ? File(path).renameSync(moved) : Directory(path).renameSync(moved);
      Link(path).createSync(moved);
      await check('symlinked $name', false);
      Link(path).deleteSync();
      isFile ? File(moved).renameSync(path) : Directory(moved).renameSync(path);
      await check('restored $name', true);
    }
    transcript().deleteSync();
    Directory(transcript().path).createSync();
    await check('directory', false);
    expect(
      await run.sendLine(prompt().encode()),
      AntigravitySendOutcome.written,
    );
  });

  test('a run that ended is dead rather than behind', () async {
    await launch();
    step(30);
    await run.stop();
    expect(await stale(), isFalse);
    expect(await run.sendLine(prompt().encode()), AntigravitySendOutcome.dead);
  });

  group('a session', () {
    late _InterposingShell shell;
    late AntigravitySessions sessions;
    late SessionRef ref;

    AntigravitySessions client({Duration? checks}) {
      final made = AntigravitySessions(
        runs: AntigravityRuns(shell: shell),
        harness: _harness,
        agyPath: h.agy,
        startTimers: checks != null,
        runCheckInterval: checks ?? const Duration(seconds: 5),
        resolveLaunchDirectory: (dir) async => dir,
      );
      addTearDown(made.close);
      return made;
    }

    Future<void> use(AntigravitySessions on) async {
      run = on.liveRun(ref)!;
      rd = Directory('${h.session}/${run.runId}');
      await unwatch();
    }

    Future<void> create({Duration? checks}) async {
      h = AgyHarness(extra: {'FULL': '1'});
      addTearDown(h.dispose);
      shell = _InterposingShell(h.shell);
      sessions = client(checks: checks);
      final created = await sessions.create(
        project: ProjectRef(_harness.host, h.project),
      );
      ref = created.ref;
      await use(sessions);
    }

    Future<CommandReceipt> send(AntigravitySessions on) =>
        on.send(ref, CommandId('send${++ids}'), text: 'work');

    test('replaces a stale run also when it only finds it on launch', () async {
      await create();
      await sessions.stopRun(ref, const CommandId('stop'));
      // Another client starts one, and then another program goes on.
      final other = client()..watch(ref);
      await other.finishCreating(ref);
      expect((await send(other)).state.known, ReceiptState.accepted);
      await other.interrupt(ref, const CommandId('i'));
      await use(other);
      await eventually(() => get('out.jsonl').contains('cancelled'), 'end');
      step(30);
      final receipt = await send(sessions);
      expect(receipt.state.known, ReceiptState.accepted);
      expect(sessions.liveRun(ref)!.runId, isNot(run.runId));
      expect((await run.state()).alive, isFalse);
    });

    test('ends a stale run for a stop, not for the pick before it', () async {
      await create();
      step(30);
      await sessions.refresh(ref);
      expect(sessions.liveRun(ref), isNull);
      final picking = sessions.select(
        ref,
        const SelectionChange(selection: Selection(modeId: 'plan')),
        const CommandId('pick'),
      );
      final stopping = sessions.stopRun(ref, const CommandId('stop'));
      expect((await picking).state.known, ReceiptState.rejected);
      expect((await stopping).state.known, ReceiptState.accepted);
      final left = await AntigravityRuns(shell: shell).listRuns('s1');
      expect(left.single.alive, isFalse);
    });

    test('gives up on a run that stays behind', () async {
      await create();
      step(30);
      var stops = 0;
      shell.fails = (script) {
        if (script != antigravityStopScript) return null;
        stops++;
        return 4;
      };
      final receipt = await send(sessions);
      expect(receipt.reason, 'relaunchFailed');
      expect(stops, 3);
      expect(h.delivered(), isNot(contains(AcpMethod.prompt)));
    });

    test('says that it is held whatever fails then', () async {
      await create();
      step(30);
      final presence = Directory('${h.home}/.gemini/antigravity-cli/presence');
      late final Process holder;
      shell
        ..at = antigravitySessionScript
        ..meanwhile = () async {
          presence.createSync(recursive: true);
          final lock = File('${presence.path}/s1.lock')..writeAsStringSync('');
          holder = await Process.start('flock', [
            '-x',
            lock.path,
            'sh',
            '-c',
            'echo ready; read _',
          ]);
          addTearDown(holder.kill);
          await holder.stdout.first;
        }
        ..fails = (script) => script == antigravityOneshotScript ? 1 : null;
      final receipt = await send(sessions);
      expect(shell.at, isNull);
      expect(receipt.reason, 'heldExternally');
    });

    test('shows the other turn also when a send found it and failed', () async {
      await create(checks: const Duration(milliseconds: 300));
      Iterable<UserInput> said() =>
          sessions.store.peek(ref)!.timeline.whereType<UserInput>();
      expect(said(), isEmpty);
      // No look at the run comes before the send.
      shell.fails = (script) =>
          script == antigravitySessionScript || script == antigravityStopScript
          ? 1
          : null;
      await sessions.finishCreating(ref);
      step(30);
      final receipt = await send(sessions);
      expect(receipt.reason, 'relaunchFailed');
      shell.fails = null;
      await eventually(() => said().isNotEmpty, 'the other turn');
      expect(said().single.text, 'history');
      expect((await run.state()).alive, isTrue);
    });

    // An older CodeWalk writes without asking.
    for (final (name, script) in [
      ('it is looked at again', antigravityStatusScript),
      ('it is ended', antigravityStopScript),
    ]) {
      test('a run that got a prompt before $name goes on', () async {
        await create();
        step(30);
        shell
          ..at = script
          ..meanwhile = () async {
            final line = prompt().encode();
            final result = await h.execute(antigravityWriteScript, [
              's1',
              run.runId,
              '${utf8.encode(line).length}',
            ], input: line);
            expect(result.exitCode, 0);
            await eventually(
              () => get('out.jsonl').contains('request_permission'),
              'permission',
            );
          };
        final receipt = await sessions.select(
          ref,
          const SelectionChange(selection: Selection(modeId: 'plan')),
          const CommandId('pick'),
        );
        expect(shell.at, isNull);
        expect(receipt.state.known, ReceiptState.accepted);
        expect(sessions.liveRun(ref)?.runId, run.runId);
        expect((await run.state()).alive, isTrue);
        expect(sessions.selection(ref).modeId, 'plan');
        expect(sessions.store.peek(ref)!.interactions, isNotEmpty);
      });
    }
  });
}
