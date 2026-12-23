import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_antigravity/harness_antigravity.dart';
import 'package:test/test.dart';

import 'support/antigravity_harness.dart';

const _harness = HarnessRef(HostId('test'), HarnessInstanceId('agy'));

/// Can delay a script, or answer in its place with an exit code.
final class _GatedShell implements AntigravityShell {
  _GatedShell(this.inner);
  final AntigravityShell inner;
  Future<void> Function(String script)? before;

  /// How the exchanges ended: the exit code and what was said.
  final exits = <String>[];

  /// Every script and its arguments, as asked.
  final calls = <({String script, List<String> args})>[];
  void Function(String script)? after;
  int? Function(String script)? fails;

  @override
  Future<AntigravityShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    calls.add((script: script, args: args));
    await before?.call(script);
    if (fails?.call(script) case final code?) {
      return AntigravityShellResult(
        exitCode: code,
        stdout: const [],
        stderr: const [],
      );
    }
    final result = await inner.run(
      script,
      args,
      stdin: stdin,
      timeout: timeout,
    );
    if (script == antigravityExchangeScript) {
      exits.add('${result.exitCode} ${result.stderrText.trim()}');
    }
    after?.call(script);
    return result;
  }

  @override
  Future<AntigravityProcess> start(String script, List<String> args) =>
      inner.start(script, args);
}

/// How the scripts record a process: boot, pid and start ticks.
String _identity(int pid) {
  final stat = File('/proc/$pid/stat').readAsStringSync();
  final ticks = stat.substring(stat.lastIndexOf(')') + 2).split(' ')[19];
  final boot = File('/proc/sys/kernel/random/boot_id').readAsStringSync();
  return '${boot.trim()} $pid $ticks';
}

void main() {
  late AgyHarness h;
  late _GatedShell shell;
  late AntigravityRuns runs;
  var ids = 0;

  setUp(() {
    h = AgyHarness(extra: {'FULL': '1'});
    addTearDown(h.dispose);
    shell = _GatedShell(h.shell);
    runs = AntigravityRuns(shell: shell);
  });

  Future<AntigravityRun> launch() async {
    await runs.own('s1', h.project);
    return runs.launch(
      agyPath: h.agy,
      sessionId: 's1',
      runId: 'r1',
      projectDir: h.project,
    );
  }

  AcpRequest config(String value) => AcpRequest(
    'cw.x.${++ids}',
    AcpMethod.setConfigOption,
    {'sessionId': 's1', 'configId': 'model', 'value': value},
  );

  /// An exchange of a live process that never gets to its calls.
  Directory startedExchange(int pid) {
    final stage = Directory('${h.run}/.write.held')..createSync();
    File('${stage.path}/exchange').writeAsStringSync('${_identity(pid)}\n');
    return stage;
  }

  group('waiting for an exchange', () {
    test('takes 15 seconds in all, also after getting the lock', () async {
      final run = await launch();
      startedExchange(pid);
      // Held for 8 seconds, let go once, and held again for good.
      final holder = await Process.start('sh', [
        '-c',
        r'''
own() { printf '%s %s %s\n' "$2" "$$" "$(sed 's/^.*) //' "/proc/$$/stat" | awk '{print $20}')" > "$1/owner"; }
mkdir "$1"; own "$1" "$2"; echo ready
sleep 8
rm "$1/owner"; rmdir "$1"
while [ ! -d "$1" ]; do :; done
while ! mkdir "$1" 2>/dev/null; do :; done
own "$1" "$2"; echo again
sleep 60
''',
        'sh',
        '${h.session}/lock',
        _identity(pid).split(' ').first,
      ]);
      addTearDown(holder.kill);
      final said = <String>[];
      final ready = Completer<void>();
      holder.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            said.add(line);
            if (!ready.isCompleted) ready.complete();
          });
      await ready.future;
      final clock = Stopwatch()..start();
      await expectLater(
        run.journal(),
        throwsA(
          isA<AntigravityRunException>().having((e) => e.exitCode, 'exit', 6),
        ),
      );
      expect(said, ['ready', 'again']);
      expect(clock.elapsed, greaterThan(const Duration(seconds: 13)));
      expect(clock.elapsed, lessThan(const Duration(seconds: 19)));
    });

    test('leaves an urgent word for it until it ended', () async {
      final run = await launch();
      final stage = startedExchange(pid);
      bool asked() => Directory(
        h.session,
      ).listSync().any((entry) => entry.path.contains('/.yield.'));
      final yielding = run.yieldExchange();
      await eventually(asked, 'marker');
      // Nothing holds the lock, so an exchange could take it at any time.
      for (var i = 0; i < 20; i++) {
        expect(asked(), isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      stage.deleteSync(recursive: true);
      await yielding;
      expect(asked(), isFalse);
      expect(Directory('${h.session}/lock').existsSync(), isFalse);
    });
  });

  test('a run that reads nothing is stopped despite its writer', () async {
    final run = await launch();
    h.slow('other');
    expect(
      await run.sendLine(config('other').encode()),
      AntigravitySendOutcome.written,
    );
    await h.reached();
    // More than a pipe may ever take: the writer keeps the lock for 30 seconds.
    final blocked = run.sendLine(
      AcpRequest('cw.y.1', AcpMethod.resume, {
        'sessionId': 's1',
        'text': 'x' * 1200000,
      }).encode(),
    );
    await eventually(
      () => File('${h.run}/.writing').existsSync(),
      'blocked writer',
    );
    final clock = Stopwatch()..start();
    expect(await run.stop(), isTrue);
    expect(clock.elapsed, lessThan(const Duration(seconds: 11)));
    expect((await runs.listRuns('s1')).single.alive, isFalse);
    // Part of the message may have been read.
    expect(await blocked, AntigravitySendOutcome.uncertain);
    expect(clock.elapsed, lessThan(const Duration(seconds: 13)));
  });

  test('a confirmed selection never replaces one of the same time', () async {
    final run = await launch();
    await run.stop();
    final input = File('${h.run}/in.jsonl');
    final copy = File('${h.session}/selection');
    Future<bool> save() => runs.saveSelection(
      's1',
      '{"model":"other"}',
      confirmed: true,
      read: (runId: 'r1', inSize: input.lengthSync()),
    );
    expect(await save(), isTrue);
    copy.writeAsStringSync('newer');
    final time = DateTime.now().subtract(const Duration(minutes: 1));
    input.setLastModifiedSync(time);
    copy.setLastModifiedSync(time);
    expect(await save(), isFalse);
    expect(copy.readAsStringSync(), 'newer');
    copy.setLastModifiedSync(time.subtract(const Duration(seconds: 2)));
    expect(await save(), isTrue);
    expect(copy.readAsStringSync(), contains('other'));
  });

  group('a session', () {
    late AntigravitySessions a;
    late SessionRef ref;

    AntigravitySessions client({
      Duration answerTimeout = const Duration(seconds: 30),
      AntigravityShell? shell,
      Duration? checks,
    }) {
      final made = AntigravitySessions(
        runs: shell == null ? runs : AntigravityRuns(shell: shell),
        harness: _harness,
        agyPath: h.agy,
        startTimers: checks != null,
        runCheckInterval: checks ?? const Duration(seconds: 5),
        controlAnswerTimeout: answerTimeout,
        resolveLaunchDirectory: (dir) async => dir,
      );
      addTearDown(made.close);
      return made;
    }

    Future<void> create({
      Duration answerTimeout = const Duration(seconds: 30),
    }) async {
      a = client(answerTimeout: answerTimeout);
      final created = await a.create(
        project: ProjectRef(_harness.host, h.project),
      );
      expect(created.receipt.state.known, ReceiptState.accepted);
      ref = created.ref;
    }

    Future<AntigravitySessions> join({
      AntigravityShell? shell,
      Duration? checks,
    }) async {
      final made = client(shell: shell, checks: checks)..watch(ref);
      await made.finishCreating(ref);
      expect(made.isAttached(ref), isTrue);
      return made;
    }

    Future<CommandReceipt> pick(AntigravitySessions on, Selection selection) =>
        on.select(
          ref,
          SelectionChange(selection: selection),
          CommandId('pick${++ids}'),
        );
    Future<CommandReceipt> send(AntigravitySessions on) =>
        on.send(ref, CommandId('send${++ids}'), text: 'work');

    (String?, String?, String?) shown(AntigravitySessions on) {
      final selection = on.selection(ref);
      expect(on.store.peek(ref)!.selection?.modelId, selection.modelId);
      expect(on.store.peek(ref)!.selection?.effort, selection.effort);
      return (selection.modelId, selection.effort, selection.modeId);
    }

    (Object?, Object?, Object?)? saved() {
      final file = File('${h.session}/selection');
      if (!file.existsSync()) return null;
      final value = jsonDecode(file.readAsStringSync()) as AcpJson;
      return (value['model'], value['effort'], value['mode']);
    }

    /// Exchanges that journal reads already wait for.
    int stages() => [
      // Not in the lock, which its holder may be removing.
      for (final run in Directory(h.session).listSync().whereType<Directory>())
        if (!run.path.endsWith('/lock'))
          for (final stage in run.listSync())
            if (File('${stage.path}/exchange').existsSync()) stage,
    ].length;

    group('stopped', () {
      test('right behind a pick lets it write nothing', () async {
        await create();
        h.slow('other');
        final clock = Stopwatch()..start();
        final picking = pick(a, const Selection(modelId: 'other'));
        final stopping = a.stopRun(ref, const CommandId('stop'));
        expect((await picking).state.known, ReceiptState.rejected);
        expect((await stopping).state.known, ReceiptState.accepted);
        expect(clock.elapsed, lessThan(const Duration(seconds: 8)));
        expect(h.delivered(), isNot(contains('other')));
        expect(shown(a), ('gem', 'high', 'default'));
        // The word was for that stop only.
        expect(
          (await pick(a, const Selection(effort: 'low'))).state.known,
          ReceiptState.accepted,
        );
      });

      test(
        'before the server knows of the exchange still hurries it',
        () async {
          await create();
          h.slow('other');
          // The exchange reaches the server after the first word to give up.
          final yielded = Completer<void>();
          final sent = Completer<void>();
          shell
            ..before = (script) async {
              if (script != antigravityExchangeScript) return;
              sent.complete();
              await yielded.future;
            }
            ..after = (script) {
              if (script == antigravityYieldScript && !yielded.isCompleted) {
                yielded.complete();
              }
            };
          final picking = pick(a, const Selection(modelId: 'other'));
          await sent.future;
          final clock = Stopwatch()..start();
          final stopped = await a.stopRun(ref, const CommandId('stop'));
          expect(stopped.state.known, ReceiptState.accepted);
          expect(clock.elapsed, lessThan(const Duration(seconds: 10)));
          expect((await picking).state.known, isNot(ReceiptState.accepted));
        },
      );

      test('in vain is not reported as stopped', () async {
        await create();
        shell.fails = (script) => script == antigravityStopScript ? 6 : null;
        final failed = await a.stopRun(ref, const CommandId('stop'));
        expect(failed.state.known, ReceiptState.rejected);
        expect(a.liveRun(ref), isNotNull);
        expect((await runs.listRuns('s1')).single.alive, isTrue);
        shell.fails = null;
        // A run that ended by itself needs no stop.
        Process.killPid((await runs.listRuns('s1')).single.pid);
        await eventually(
          () async => !(await runs.listRuns('s1')).single.alive,
          'end of the run',
        );
        final ended = await a.stopRun(ref, const CommandId('again'));
        expect(ended.state.known, ReceiptState.accepted);
        expect(a.liveRun(ref), isNull);
      });
    });

    /// What a pick that was not accepted says, and how each trip ended.
    String why(CommandReceipt receipt) =>
        '${receipt.id.value}: ${receipt.reason ?? receipt.error?.rawType}, '
        'exchanges ${shell.exits}';

    test('keeps what another client picked since', () async {
      await create();
      final b = await join();
      h.slow('other');
      final first = pick(a, const Selection(modelId: 'other', effort: 'low'));
      await h.reached();
      final second = pick(b, const Selection(modeId: 'plan'));
      await eventually(() => stages() == 2, 'second exchange');
      h.go();
      for (final receipt in await Future.wait([first, second])) {
        expect(
          receipt.state.known,
          ReceiptState.accepted,
          reason: why(receipt),
        );
      }
      for (final on in [a, b]) {
        expect(shown(on), ('other', 'low', 'plan'));
      }
      expect(saved(), ('other', 'low', 'plan'));

      h.slow('high');
      final third = pick(a, const Selection(effort: 'high'));
      await h.reached();
      final fourth = pick(b, const Selection(modelId: 'gem', effort: 'low'));
      await eventually(() => stages() == 2, 'fourth exchange');
      h.go();
      for (final receipt in await Future.wait([third, fourth])) {
        expect(
          receipt.state.known,
          ReceiptState.accepted,
          reason: why(receipt),
        );
      }
      for (final on in [a, b]) {
        expect(shown(on), ('gem', 'low', 'plan'));
      }
      expect(saved(), ('gem', 'low', 'plan'));
    });

    test('shows the level a run resets another model to', () async {
      await create();
      String options(String id, String now) => jsonEncode({
        'type': 'select',
        'id': id,
        'currentValue': now,
        'options': [
          for (final value
              in id == 'model' ? ['gem', 'other'] : ['high', 'low'])
            {'value': value},
        ],
      });
      // One reply reports model and level, one only acknowledges and is
      // followed by a report of the mode alone.
      h.hook('''
case "\$line" in
  *'"value":"other"'*)
    reply '{"configOptions":[${options('model', 'other')},${options('thought_level', 'low')}]}'
    handled=1 ;;
  *'"value":"gem"'*)
    reply '{}'
    printf '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s1","update":{"sessionUpdate":"current_mode_update","currentModeId":"plan"}}}\\n'
    handled=1 ;;
  *'"value":"accept-edits"'*)
    reply '{"configOptions":[${options('thought_level', 'high')}]}'
    handled=1 ;;
esac
''');
      await pick(a, const Selection(modelId: 'other'));
      expect(shown(a), ('other', 'low', 'default'));
      expect(saved(), ('other', 'low', 'default'));
      await pick(a, const Selection(modelId: 'gem', effort: 'high'));
      await eventually(() => a.selection(ref).modeId == 'plan', 'mode');
      expect(shown(a), ('gem', 'high', 'plan'));
      await pick(a, const Selection(modeId: 'accept-edits'));
      expect(shown(a), ('gem', 'high', 'accept-edits'));
    });

    /// Ends the run as it would by itself: nobody was asked.
    Future<void> end() async {
      final live = (await runs.listRuns('s1')).singleWhere((run) => run.alive);
      Process.killPid(live.pid);
      await eventually(
        () async => (await runs.listRuns('s1')).every((run) => !run.alive),
        'end of the run',
      );
    }

    group('a confirmed pick', () {
      test('is not saved over a newer one', () async {
        await create();
        final slowShell = _GatedShell(h.shell);
        final slow = await join(shell: slowShell);
        final reached = Completer<void>(), release = Completer<void>();
        slowShell.before = (script) async {
          if (script != antigravitySelectionScript || release.isCompleted) {
            return;
          }
          reached.complete();
          await release.future;
        };
        final first = pick(slow, const Selection(modelId: 'other'));
        await reached.future;
        final second = await pick(a, const Selection(modeId: 'plan'));
        expect(second.state.known, ReceiptState.accepted);
        expect(saved(), ('other', null, 'plan'));
        Object? kept;
        slowShell.after = (script) {
          if (script == antigravitySelectionScript) kept ??= saved();
        };
        release.complete();
        expect((await first).state.known, ReceiptState.accepted);
        expect(kept, ('other', null, 'plan'));
        await slow.close();
        await a.close();
        await end();
        final fresh = client()..watch(ref);
        await fresh.finishCreating(ref);
        expect(shown(fresh), ('other', null, 'plan'));
      });

      test('is saved with a later look when the lock was taken', () async {
        await create();
        final b = await join(checks: const Duration(milliseconds: 500));
        final lock = Directory('${h.session}/lock');
        final free = Completer<void>();
        shell.before = (script) async {
          if (script != antigravitySelectionScript || lock.existsSync()) return;
          lock.createSync();
          File('${lock.path}/owner').writeAsStringSync('${_identity(pid)}\n');
          free.complete();
        };
        await a.close();
        final clock = Stopwatch()..start();
        final picking = pick(b, const Selection(modelId: 'other'));
        await free.future;
        shell.before = null;
        // Nobody else is asked to hurry for it.
        while (clock.elapsed < const Duration(seconds: 3)) {
          expect(
            Directory(h.session).listSync().map((entry) => entry.path),
            everyElement(isNot(contains('/.yield.'))),
          );
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect((await picking).state.known, ReceiptState.accepted);
        expect(clock.elapsed, lessThan(const Duration(seconds: 10)));
        expect(saved(), isNull);
        lock.deleteSync(recursive: true);
        await eventually(() => saved() != null, 'saved selection');
        expect(saved(), ('other', null, 'default'));
      });

      test('does not keep a stop waiting to be saved', () async {
        await create();
        final b = await join(shell: h.shell);
        final held = Completer<void>();
        shell.before = (script) async {
          if (script != antigravitySelectionScript || held.isCompleted) return;
          held.complete();
          // By now another exchange has the lock, and keeps it.
          h.slow('plan');
          unawaited(pick(b, const Selection(modeId: 'plan')));
          await h.reached();
        };
        final picking = pick(a, const Selection(modelId: 'other'));
        await held.future;
        await h.reached();
        final clock = Stopwatch()..start();
        final stopped = await a.stopRun(ref, const CommandId('stop'));
        expect(stopped.state.known, ReceiptState.accepted);
        expect(clock.elapsed, lessThan(const Duration(seconds: 4)));
        expect((await picking).state.known, ReceiptState.accepted);
      });

      test('is saved after a stop that comes meanwhile', () async {
        await create();
        late final Future<CommandReceipt> stopping;
        shell.after = (script) {
          if (script != antigravityExchangeScript) return;
          stopping = a.stopRun(ref, const CommandId('stop'));
        };
        await pick(a, const Selection(modelId: 'other'));
        expect((await stopping).state.known, ReceiptState.accepted);
        final scripts = shell.calls.map((call) => call.script).toList();
        final stop = scripts.indexOf(antigravityStopScript);
        expect(scripts.take(stop), isNot(contains(antigravitySelectionScript)));
        expect(shown(a), ('other', null, 'default'));
        expect(saved(), ('other', null, 'default'));
      });

      test(
        'that could not be saved is what the next run starts with',
        () async {
          await create();
          shell.fails = (script) =>
              script == antigravitySelectionScript ? 1 : null;
          await pick(a, const Selection(modelId: 'other', effort: 'low'));
          await end();
          await a.refresh(ref);
          expect(shown(a), ('other', 'low', 'default'));
          expect(saved(), isNull);
          shell
            ..fails = null
            ..calls.clear();
          expect((await send(a)).state.known, ReceiptState.accepted);
          expect(shown(a), ('other', 'low', 'default'));
          // Never the defaults that the new run reports first.
          expect(
            [
              for (final call in shell.calls)
                if (call.script == antigravitySelectionScript)
                  (jsonDecode(call.args[1]) as AcpJson)['model'],
            ],
            ['other'],
          );
          expect(saved(), ('other', 'low', 'default'));
        },
      );
    });

    group('without a run', () {
      /// A device whose connection always works.
      Future<AntigravitySessions> other({Duration? checks}) async {
        final made = client(shell: h.shell, checks: checks)..watch(ref);
        await made.finishCreating(ref);
        return made;
      }

      test("another client's pick shows by itself, and is kept", () async {
        await create();
        await end();
        final b = await other(checks: const Duration(milliseconds: 200));
        final c = await other();
        await pick(c, const Selection(modelId: 'other', effort: 'low'));
        await eventually(
          () => b.selection(ref).modelId == 'other',
          "the other client's pick",
        );
        expect(shown(b), ('other', 'low', 'default'));
        await pick(b, const Selection(modeId: 'plan'));
        expect(saved(), ('other', 'low', 'plan'));
      });

      test('what is still owed is saved by itself', () async {
        await create();
        final b = await join(checks: const Duration(milliseconds: 200));
        await a.close();
        shell.fails = (script) =>
            script == antigravitySelectionScript ? 1 : null;
        await pick(b, const Selection(modelId: 'other'));
        await end();
        await eventually(
          () =>
              b.liveRun(ref) == null &&
              b.phase(ref) == AntigravityWatchPhase.live,
          'end',
        );
        expect(saved(), isNull);
        shell.fails = null;
        await eventually(() => saved() != null, 'saved selection');
        expect(saved(), ('other', null, 'default'));
        expect(shown(b), ('other', null, 'default'));
      });

      test('what is still owed starts no run over a newer pick', () async {
        await create();
        shell.fails = (script) =>
            script == antigravitySelectionScript ? 1 : null;
        await pick(a, const Selection(modelId: 'other'));
        await end();
        await a.refresh(ref);
        expect(shown(a), ('other', null, 'default'));
        final b = await other();
        await pick(b, const Selection(modelId: 'gem', effort: 'low'));
        shell.fails = null;
        expect((await send(a)).state.known, ReceiptState.accepted);
        expect(shown(a), ('gem', 'low', 'default'));
        expect(saved(), ('gem', 'low', 'default'));
      });

      test(
        'a run that takes half of a selection changes no saved one',
        () async {
          await create();
          await pick(
            a,
            const Selection(modelId: 'other', effort: 'low', modeId: 'plan'),
          );
          await end();
          await a.refresh(ref);
          h.hook('''
case "\$line" in *'"value":"low"'*)
  printf '{"jsonrpc":"2.0","error":{"code":-32602,"message":"no"},"id":%s}\\n' "\$id"
  handled=1 ;;
esac
''');
          expect((await send(a)).state.known, isNot(ReceiptState.accepted));
          expect(h.delivered(), contains('low'));
          expect(saved(), ('other', 'low', 'plan'));
          expect(shown(a), ('other', 'low', 'plan'));
        },
      );

      test('a lost connection leaves a pick open, but no message', () async {
        await create();
        await end();
        await a.refresh(ref);
        void lose(String lost) => shell.before = (script) async {
          if (script == lost) throw const SocketException('lost');
        };
        lose(antigravitySelectionScript);
        final picked = await pick(a, const Selection(modelId: 'other'));
        expect(picked.state.known, ReceiptState.uncertain);
        // The message was never written, whatever became of the new run.
        lose(antigravityExchangeScript);
        final sent = await send(a);
        expect(sent.state.known, ReceiptState.unavailable);
        expect(sent.reason, 'relaunchFailed');
        expect(h.delivered(), isNot(contains(AcpMethod.prompt)));
      });

      test("another client's saved pick survives a read", () async {
        await create();
        await pick(a, const Selection(modelId: 'other'));
        await end();
        final b = client()..watch(ref);
        await b.finishCreating(ref);
        await pick(b, const Selection(modelId: 'gem', effort: 'low'));
        expect(saved(), ('gem', 'low', 'default'));
        expect(shown(a), ('other', null, 'default'));
        await a.refresh(ref);
        expect(shown(a), ('gem', 'low', 'default'));
        expect(saved(), ('gem', 'low', 'default'));
      });

      test('it survives also a pick that was not saved', () async {
        await create();
        shell.fails = (script) =>
            script == antigravitySelectionScript ? 1 : null;
        await pick(a, const Selection(modelId: 'other'));
        shell.fails = null;
        await end();
        final b = client()..watch(ref);
        await b.finishCreating(ref);
        await pick(b, const Selection(effort: 'low'));
        expect(saved(), ('gem', 'low', 'default'));
        await a.refresh(ref);
        expect(shown(a), ('gem', 'low', 'default'));
        expect(saved(), ('gem', 'low', 'default'));
      });
    });

    group('with an unanswered pick', () {
      Future<void> unanswered() async {
        await create(answerTimeout: const Duration(seconds: 1));
        h.slow('other');
        final receipt = await pick(a, const Selection(modelId: 'other'));
        expect(receipt.state.known, ReceiptState.uncertain);
        expect(a.hasUnansweredSelection(ref), isTrue);
      }

      Future<void> expectHeld(AntigravitySessions on) async {
        expect(on.hasUnansweredSelection(ref), isTrue);
        expect((await send(on)).reason, 'selectionUnanswered');
        final again = await pick(on, const Selection(modeId: 'plan'));
        expect(again.reason, 'selectionUnanswered');
        expect(shown(on), ('gem', 'high', 'default'));
      }

      test('holds until the late reply, which is saved', () async {
        await unanswered();
        await expectHeld(a);
        await a.refresh(ref);
        await expectHeld(a);
        // Another client learns it from the journal.
        final b = await join();
        await expectHeld(b);
        expect(saved(), isNull);
        h.go();
        for (final on in [a, b]) {
          await eventually(() => !on.hasUnansweredSelection(ref), 'reply');
          expect(shown(on), ('other', null, 'default'));
        }
        await eventually(() => saved() != null, 'saved selection');
        expect(saved(), ('other', null, 'default'));
        expect(h.delivered(), isNot(contains(AcpMethod.prompt)));
        expect((await send(a)).state.known, ReceiptState.accepted);
      });

      test('refuses what another client sends before it knows', () async {
        await create(answerTimeout: const Duration(seconds: 1));
        final sender = await join(), picker = await join();
        h.slow('other');
        final receipt = await pick(a, const Selection(modelId: 'other'));
        expect(receipt.state.known, ReceiptState.uncertain);
        for (final on in [sender, picker]) {
          expect(on.hasUnansweredSelection(ref), isFalse);
        }
        final sent = await send(sender);
        expect(sent.state.known, ReceiptState.unavailable);
        expect(sent.reason, 'selectionUnanswered');
        final picked = await pick(picker, const Selection(modeId: 'plan'));
        expect(picked.state.known, ReceiptState.unavailable);
        expect(picked.reason, 'selectionUnanswered');
        for (final on in [sender, picker]) {
          expect(on.hasUnansweredSelection(ref), isTrue);
        }
        final input = File('${h.session}/${_runOf(h)}/in.jsonl');
        expect(input.readAsStringSync(), isNot(contains('"plan"')));
        expect(input.readAsStringSync(), isNot(contains(AcpMethod.prompt)));
        h.go();
        for (final on in [sender, picker]) {
          await eventually(() => !on.hasUnansweredSelection(ref), 'reply');
        }
        expect(
          (await pick(picker, const Selection(modeId: 'plan'))).state.known,
          ReceiptState.accepted,
        );
        expect((await send(sender)).state.known, ReceiptState.accepted);
        expect(shown(sender), ('other', null, 'plan'));
      });

      test('lets a stop pass as another client learns of it', () async {
        await create(answerTimeout: const Duration(seconds: 1));
        final b = await join();
        h.slow('other');
        await pick(a, const Selection(modelId: 'other'));
        await a.close();
        shell.calls.clear();
        late final Future<CommandReceipt> stopping;
        shell.before = (script) async {
          if (script != antigravityWriteScript) return;
          stopping = b.stopRun(ref, const CommandId('stop'));
        };
        expect((await send(b)).reason, 'selectionUnanswered');
        expect((await stopping).state.known, ReceiptState.accepted);
        final scripts = shell.calls.map((call) => call.script).toList();
        expect(
          scripts.take(scripts.indexOf(antigravityStopScript)),
          isNot(contains(antigravityJournalScript)),
        );
      });

      test('still takes stops, interrupts and answers', () async {
        await create(answerTimeout: const Duration(seconds: 1));
        final run = a.liveRun(ref)!;
        expect((await send(a)).state.known, ReceiptState.accepted);
        await eventually(
          () => a.store.peek(ref)!.interactions.isNotEmpty,
          'request',
        );
        h.slow('other');
        await pick(a, const Selection(modelId: 'other'));
        expect(a.hasUnansweredSelection(ref), isTrue);
        expect(
          await run.sendAnswer('1', AcpResponse('1', const {}).encode()),
          AntigravitySendOutcome.written,
        );
        expect(
          (await a.interrupt(ref, const CommandId('i'))).state.known,
          ReceiptState.accepted,
        );
        expect(
          (await a.stopRun(ref, const CommandId('s'))).state.known,
          ReceiptState.accepted,
        );
      });

      test('lets a stop pass before anything is read', () async {
        await unanswered();
        shell.calls.clear();
        final sending = send(a);
        final picking = pick(a, const Selection(modeId: 'plan'));
        final stopping = a.stopRun(ref, const CommandId('stop'));
        expect((await sending).state.known, isNot(ReceiptState.accepted));
        expect((await picking).state.known, isNot(ReceiptState.accepted));
        expect((await stopping).state.known, ReceiptState.accepted);
        final scripts = shell.calls.map((call) => call.script).toList();
        expect(
          scripts.take(scripts.indexOf(antigravityStopScript)),
          isNot(contains(antigravityJournalScript)),
        );
      });

      test('is given up with its run', () async {
        await unanswered();
        final given = await a.stopUnanswered(ref, const CommandId('give'));
        expect(given.state.known, ReceiptState.accepted);
        expect((await runs.listRuns('s1')).single.alive, isFalse);
        expect(a.hasUnansweredSelection(ref), isFalse);
        expect(shown(a), ('gem', 'high', 'default'));
        final again = await a.stopUnanswered(ref, const CommandId('again'));
        expect(again.reason, 'idle');
      });

      test('that is answered at last keeps the run and its prompt', () async {
        await unanswered();
        final run = a.liveRun(ref)!;
        shell.before = (script) async {
          if (script != antigravityStopScript) return;
          shell.before = null;
          h.go();
          final out = File('${h.session}/${_runOf(h)}/out.jsonl');
          await eventually(
            () => out.readAsLinesSync().last.contains('"result":{}'),
            'reply',
          );
          // Another device sends as soon as it may.
          expect(
            await run.sendLine(
              AcpRequest('cw.y.1', AcpMethod.prompt, {
                'sessionId': 's1',
                'prompt': [
                  {'type': 'text', 'text': 'work'},
                ],
              }).encode(),
            ),
            AntigravitySendOutcome.written,
          );
        };
        final given = await a.stopUnanswered(ref, const CommandId('give'));
        expect(given.reason, 'sessionBusy');
        expect((await runs.listRuns('s1')).single.alive, isTrue);
        expect(a.hasUnansweredSelection(ref), isFalse);
        expect(shown(a), ('other', null, 'default'));
      });

      test('settles when the run ends without a reply', () async {
        await unanswered();
        final stopped = await a.stopRun(ref, const CommandId('stop'));
        expect(stopped.state.known, ReceiptState.accepted);
        expect(a.hasUnansweredSelection(ref), isFalse);
        expect(shown(a), ('gem', 'high', 'default'));
        expect(saved(), ('gem', 'high', 'default'));
        expect((await send(a)).state.known, ReceiptState.accepted);
      });

      test('is saved later when nobody saw the reply', () async {
        await unanswered();
        await a.close();
        h.go();
        await eventually(
          () => File(
            '${h.session}/${_runOf(h)}/out.jsonl',
          ).readAsLinesSync().last.contains('"result":{}'),
          'reply',
        );
        expect(saved(), isNull);
        final b = await join();
        expect(shown(b), ('other', null, 'default'));
        expect(saved(), ('other', null, 'default'));
      });
    });
  });
}

String _runOf(AgyHarness h) => Directory(h.session)
    .listSync()
    .whereType<Directory>()
    .firstWhere((dir) => File('${dir.path}/meta').existsSync())
    .uri
    .pathSegments
    .lastWhere((segment) => segment.isNotEmpty);
