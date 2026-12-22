import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_antigravity/harness_antigravity.dart';
import 'package:test/test.dart';

import 'support/antigravity_harness.dart';

const _harness = HarnessRef(HostId('test'), HarnessInstanceId('agy'));
const _answer = Duration(seconds: 30);

/// Records what each script was given, and can answer in its place.
final class _RecordingShell implements AntigravityShell {
  _RecordingShell(this.inner);
  final AntigravityShell inner;
  final calls = <({String script, List<String> args, Duration? timeout})>[];

  @override
  Future<AntigravityShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) {
    calls.add((script: script, args: args, timeout: timeout));
    return inner.run(script, args, stdin: stdin, timeout: timeout);
  }

  @override
  Future<AntigravityProcess> start(String script, List<String> args) =>
      inner.start(script, args);
}

void main() {
  late AgyHarness h;
  late AntigravityRuns runs;
  late AntigravityRun run;
  var ids = 0;

  setUp(() {
    h = AgyHarness(extra: {'FULL': '1'});
    addTearDown(h.dispose);
    runs = AntigravityRuns(shell: h.shell);
  });

  void hook(String body) => h.hook(body);
  void slow(String value) => h.slow(value);
  void go() => h.go();
  Future<void> reached() => h.reached();
  List<String> delivered() => h.delivered();

  AcpRequest config(String id, String value) => AcpRequest(
    'cw.x.${++ids}',
    AcpMethod.setConfigOption,
    {'sessionId': 's1', 'configId': id, 'value': value},
  );
  List<AcpRequest> pair() => [
    config('model', 'other'),
    config('thought_level', 'low'),
  ];

  List<String> stages() => [
    for (final entry in Directory(h.run).listSync())
      if (entry.path.contains('/.write.')) entry.path,
  ];

  Future<void> launch() async {
    await runs.own('s1', h.project);
    run = await runs.launch(
      agyPath: h.agy,
      sessionId: 's1',
      runId: 'r1',
      projectDir: h.project,
    );
  }

  Future<Process> hold() async {
    final dir = Directory('${h.home}/.gemini/antigravity-cli/presence')
      ..createSync(recursive: true);
    final lock = File('${dir.path}/s1.lock')..writeAsStringSync('');
    final holder = await Process.start('flock', [
      '-x',
      lock.path,
      'sh',
      '-c',
      'echo ready; read _',
    ]);
    addTearDown(holder.kill);
    await holder.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first;
    return holder;
  }

  group('the session lock', () {
    test('covers the whole exchange', () async {
      await launch();
      slow('other');
      final exchange = run.exchange(pair(), answerTimeout: _answer);
      await reached();
      // Another client, or this one after a dropped connection.
      var read = false;
      final journal = run.journal().whenComplete(() => read = true);
      final prompt = run.sendLine(
        AcpRequest('cw.y.1', AcpMethod.prompt, {'sessionId': 's1'}).encode(),
      );
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(read, isFalse);
      go();
      expect((await exchange).held, isFalse);
      expect(await prompt, AntigravitySendOutcome.written);
      final seen = (await journal).entries;
      expect(seen.where((entry) => !entry.sent).length, greaterThan(1));
      await eventually(() => delivered().length == 3, 'prompt');
      expect(delivered(), ['other', 'low', AcpMethod.prompt]);
    });

    test('is waited for by reads from before the exchange has it', () async {
      await launch();
      // This process owns the lock, as a slow writer of another client.
      final stat = File('/proc/$pid/stat').readAsStringSync();
      final ticks = stat.substring(stat.lastIndexOf(')') + 2).split(' ')[19];
      final boot = File('/proc/sys/kernel/random/boot_id').readAsStringSync();
      final lock = Directory('${h.session}/lock')..createSync();
      File(
        '${lock.path}/owner',
      ).writeAsStringSync('${boot.trim()} $pid $ticks\n');
      slow('other');
      final exchange = run.exchange(pair(), answerTimeout: _answer);
      await eventually(() => stages().isNotEmpty, 'stage');
      final journals = [for (var i = 0; i < 3; i++) run.journal()];
      await Future<void>.delayed(const Duration(milliseconds: 500));
      lock.deleteSync(recursive: true);
      await reached();
      go();
      await exchange;
      for (final journal in await Future.wait(journals)) {
        expect(journal.entries.where((entry) => entry.sent), hasLength(2));
      }
    });

    test('is given up at once to a cancel or a stop', () async {
      await launch();
      slow('other');
      final exchange = run.exchange(pair(), answerTimeout: _answer);
      await reached();
      final clock = Stopwatch()..start();
      expect(
        await run.sendLine(
          AcpNotification(AcpMethod.cancel, {'sessionId': 's1'}).encode(),
        ),
        AntigravitySendOutcome.written,
      );
      expect(clock.elapsed, lessThan(const Duration(seconds: 4)));
      final left = await exchange;
      expect(left.journal.entries.where((entry) => !entry.sent), isEmpty);
      go();
      await eventually(() => delivered().length == 2, 'cancel');
      expect(delivered(), ['other', AcpMethod.cancel], reason: 'no effort');

      slow('other');
      final second = run.exchange(pair(), answerTimeout: _answer);
      await reached();
      clock.reset();
      expect(await run.stop(), isTrue);
      expect(clock.elapsed, lessThan(const Duration(seconds: 8)));
      await second;
      expect(
        Directory(h.session).listSync().map((entry) => entry.path),
        everyElement(isNot(contains('.yield.'))),
      );
    });

    test('is given up to a prompt before that times out', () async {
      await launch();
      slow('other');
      final exchange = run.exchange(
        pair(),
        answerTimeout: const Duration(seconds: 60),
      );
      await reached();
      final prompt = AcpRequest('cw.y.1', AcpMethod.prompt, {
        'sessionId': 's1',
      }).encode();
      // Its turn comes, but the change it waited for has no answer yet.
      expect(await run.sendLine(prompt), AntigravitySendOutcome.unanswered);
      final (:journal, held: _) = await exchange;
      go();
      await eventually(
        () async => (await run.journal(journal)).entries.isNotEmpty,
        'late reply',
      );
      expect(await run.sendLine(prompt), AntigravitySendOutcome.written);
      await eventually(() => delivered().length == 2, 'prompt');
      expect(delivered(), ['other', AcpMethod.prompt]);
    });

    test('is recovered when the exchange dies', () async {
      await launch();
      slow('other');
      final exchange = expectLater(
        run.exchange(pair(), answerTimeout: _answer),
        throwsA(AntigravitySendOutcome.uncertain),
      );
      await reached();
      // Killed while it still copies, it leaves a run that is not read again.
      await eventually(
        () => !File('${h.run}/.writing').existsSync(),
        'end of the copy',
      );
      final owner = File('${h.session}/lock/owner').readAsStringSync();
      Process.killPid(int.parse(owner.split(' ')[1]), ProcessSignal.sigkill);
      await exchange;
      expect(stages(), isEmpty);
      go();
      expect(
        (await run.journal()).entries.where((entry) => entry.sent),
        hasLength(1),
      );
    });
  });

  group('an exchange that wrote a call is uncertain when', () {
    Future<void> uncertain() => expectLater(
      run.exchange(pair(), answerTimeout: const Duration(seconds: 5)),
      throwsA(AntigravitySendOutcome.uncertain),
    );

    test('its journal cannot be read', () async {
      await launch();
      hook('rm -f "\$HOME"/state/codewalk/antigravity/s1/r1/base');
      await uncertain();
    });

    test('its journal cannot be decoded', () async {
      await launch();
      hook('echo not-json');
      await uncertain();
    });

    test('the run ends before its next call', () async {
      await launch();
      hook('''
printf '{"jsonrpc":"2.0","result":{},"id":%s}\\n' "\$id"
kill -KILL \$\$
''');
      await uncertain();
    });

    test('the session is no longer owned at its next call', () async {
      await launch();
      hook('rm -f "\$HOME"/state/codewalk/antigravity/s1/owned');
      await uncertain();
    });
  });

  test('a failed first call was not written', () async {
    await launch();
    File('${h.session}/owned').deleteSync();
    await expectLater(
      run.exchange(pair(), answerTimeout: _answer),
      throwsA(AntigravitySendOutcome.rejected),
    );
    File('${h.session}/owned').createSync();
    await run.stop();
    await expectLater(
      run.exchange(pair(), answerTimeout: _answer),
      throwsA(AntigravitySendOutcome.dead),
    );
  });

  test('a reply counts only once its line is complete', () async {
    await launch();
    hook('''
case "\$line" in *'"value":"other"'*)
  printf '{"jsonrpc":"2.0","result":{},"id":%s}' "\$id"
  : > "\$HOME/reached"
  while [ ! -e "\$HOME/go" ]; do sleep 0.02; done
  echo
  handled=1 ;;
esac
''');
    final exchange = run.exchange(pair(), answerTimeout: _answer);
    await reached();
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(
      File('${h.run}/in.jsonl').readAsLinesSync(),
      hasLength(1),
      reason: 'the reply has no end yet',
    );
    go();
    final (:journal, held: _) = await exchange;
    expect(journal.entries.where((entry) => !entry.sent), hasLength(2));
  });

  test('a reply is found behind a large stream', () async {
    await launch();
    hook('''
case "\$line" in *'"value":"other"'*)
  yes '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s1","text":"\u00e9\u00e9\u00e9"}}' | head -n 60000 ;;
esac
''');
    final (:journal, held: _) = await run.exchange(
      pair(),
      answerTimeout: _answer,
    );
    expect(journal.entries.length, 60004);
    expect(delivered(), ['other', 'low']);
  });

  test('its time limits grow with the calls and nest', () async {
    await launch();
    final shell = _RecordingShell(h.shell);
    final recorded = await AntigravityRuns(
      shell: shell,
    ).open(sessionId: 's1', runId: 'r1');
    await recorded.exchange(pair(), answerTimeout: _answer);
    final call = shell.calls.single;
    final limit = int.parse(call.args.last);
    // Lock, then a write and an answer for each call.
    expect(limit, greaterThanOrEqualTo(15 + 2 * (31 + 30)));
    expect(call.timeout!.inSeconds, greaterThan(limit + 15));
  });

  test('an exchange past its limit leaves no stage behind', () async {
    await launch();
    slow('other');
    final input = pair().map((call) => '${call.encode()}\n').join();
    final result = await h.execute(antigravityExchangeScript, [
      's1',
      'r1',
      '${utf8.encode(input).length}',
      '',
      '30',
      '0',
      '0',
      '0',
      '2',
    ], input: input);
    expect(result.exitCode, 1);
    expect(stages(), hasLength(1), reason: 'the writer still uses it');
    go();
    await eventually(() => stages().isEmpty, 'cleanup');
    expect(delivered(), ['other', 'low']);
  });

  test('pruning removes old write stages', () async {
    await launch();
    final old = Directory('${h.run}/.write.old')..createSync();
    final recent = Directory('${h.run}/.write.new')..createSync();
    await Process.run('touch', ['-d', '20 minutes ago', old.path]);
    await runs.prune();
    expect(old.existsSync(), isFalse);
    expect(recent.existsSync(), isTrue);
  });

  test('a broken saved selection does not hide the session', () async {
    await launch();
    final saved = File('${h.session}/selection')
      ..writeAsBytesSync([...utf8.encode('{"model":"gem"}'), 0, 0, 65]);
    var state = await runs.session('s1');
    expect(state.owned, isTrue);
    expect(state.runs.single.alive, isTrue);
    expect(() => jsonDecode(state.selection!), throwsFormatException);
    await Process.run('chmod', ['000', saved.path]);
    state = await runs.session('s1');
    expect(state.runs.single.alive, isTrue);
    saved.deleteSync();
    Directory(saved.path).createSync();
    expect((await runs.session('s1')).selection, isNull);
  });

  group('a session', () {
    late AntigravitySessions sessions;
    late SessionRef ref;

    Future<void> create({Duration answerTimeout = _answer}) async {
      sessions = AntigravitySessions(
        runs: runs,
        harness: _harness,
        agyPath: h.agy,
        startTimers: false,
        controlAnswerTimeout: answerTimeout,
        resolveLaunchDirectory: (dir) async => dir,
      );
      addTearDown(sessions.close);
      final created = await sessions.create(
        project: ProjectRef(_harness.host, h.project),
      );
      expect(created.receipt.state.known, ReceiptState.accepted);
      ref = created.ref;
    }

    Future<CommandReceipt> pick({String? model = 'other'}) => sessions.select(
      ref,
      SelectionChange(
        selection: Selection(modelId: model, effort: 'low'),
      ),
      CommandId('pick${++ids}'),
    );
    Object? saved() {
      final file = File('${h.session}/selection');
      return file.existsSync() ? jsonDecode(file.readAsStringSync()) : null;
    }

    test('interrupts and stops without waiting for a slow pick', () async {
      await create();
      await sessions.send(ref, const CommandId('go'), text: 'work');
      slow('other');
      final picking = pick();
      await reached();
      final clock = Stopwatch()..start();
      final interrupted = await sessions.interrupt(ref, const CommandId('i'));
      expect(interrupted.state.known, ReceiptState.accepted);
      expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
      expect((await picking).state.known, ReceiptState.uncertain);
      go();
      await eventually(() => delivered().contains(AcpMethod.cancel), 'cancel');
      expect(delivered(), isNot(contains('low')));

      slow('low');
      final again = pick();
      await reached();
      clock.reset();
      final stopped = await sessions.stopRun(ref, const CommandId('s'));
      expect(stopped.state.known, ReceiptState.accepted);
      expect(clock.elapsed, lessThan(const Duration(seconds: 10)));
      await again;
      expect((await runs.listRuns('s1')).single.alive, isFalse);
    });

    test('saves the model when the effort is never answered', () async {
      await create(answerTimeout: const Duration(seconds: 2));
      slow('low');
      final receipt = await pick();
      expect(receipt.state.known, ReceiptState.uncertain);
      expect(sessions.selection(ref).modelId, 'other');
      expect(saved(), isNull, reason: 'the reply may still come');
      await sessions.stopRun(ref, const CommandId('s'));
      expect(sessions.selection(ref).modelId, 'other');
      expect(saved(), containsPair('model', 'other'));
      expect(saved(), containsPair('effort', isNull));
    });

    test('keeps the first call when a CLI opens before the next', () async {
      await create();
      slow('other');
      final picking = pick();
      await reached();
      await hold();
      go();
      final receipt = await picking;
      expect(receipt.reason, 'heldExternally');
      expect(delivered(), isNot(contains('low')));
      expect(sessions.selection(ref).modelId, 'other');
      expect(sessions.isHeldExternally(ref), isTrue);
      expect(saved(), containsPair('model', 'other'));
    });

    test('without a run saves no pick while a CLI holds it', () async {
      await create();
      await sessions.stopRun(ref, const CommandId('s'));
      expect((await pick(model: null)).state.known, ReceiptState.accepted);
      final before = saved();
      await hold();
      final receipt = await pick();
      expect(receipt.reason, 'heldExternally');
      expect(saved(), before);
      expect(sessions.isReadOnly(ref), isTrue);
      expect(sessions.selection(ref).modelId, 'gem');
    });
  });
}
