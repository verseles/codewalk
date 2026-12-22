import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_antigravity/harness_antigravity.dart';
import 'package:test/test.dart';

import 'support/antigravity_harness.dart';

const _harness = HarnessRef(HostId('test'), HarnessInstanceId('agy'));

/// Every command is a round trip on a phone network.
final class _CountingShell implements AntigravityShell {
  _CountingShell(this.inner);
  final AntigravityShell inner;
  int trips = 0;

  @override
  Future<AntigravityShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) {
    trips++;
    return inner.run(script, args, stdin: stdin, timeout: timeout);
  }

  @override
  Future<AntigravityProcess> start(String script, List<String> args) {
    trips++;
    return inner.start(script, args);
  }
}

void main() {
  late AgyHarness h;
  late _CountingShell shell;
  late AntigravitySessions sessions;

  AntigravitySessions client() {
    final made = AntigravitySessions(
      runs: AntigravityRuns(shell: shell),
      harness: _harness,
      agyPath: h.agy,
      startTimers: false,
      resolveLaunchDirectory: (dir) async => dir,
    );
    addTearDown(made.close);
    return made;
  }

  void use([Map<String, String> extra = const {}]) {
    h = AgyHarness(extra: {'FULL': '1', ...extra});
    addTearDown(h.dispose);
    shell = _CountingShell(h.shell);
    sessions = client();
  }

  Iterable<Object?> sent() => File('${h.home}/calls')
      .readAsLinesSync()
      .map(AcpMessage.parse)
      .whereType<AcpRequest>()
      .where((call) => call.method == AcpMethod.setConfigOption)
      .map((call) => call.params['value']);

  Object? saved() =>
      jsonDecode(File('${h.session}/selection').readAsStringSync());

  Future<SessionRef> create([Selection? selection]) async {
    final created = await sessions.create(
      project: ProjectRef(_harness.host, h.project),
      selection: selection,
    );
    expect(created.receipt.state.known, ReceiptState.accepted);
    expect(sessions.isAttached(created.ref), isTrue);
    return created.ref;
  }

  var ids = 0;
  Future<CommandReceipt> pick(
    SessionRef ref,
    Selection selection, [
    AntigravitySessions? on,
  ]) => (on ?? sessions).select(
    ref,
    SelectionChange(selection: selection),
    CommandId('pick${ids++}'),
  );

  Future<Process> hold(String id) async {
    final dir = Directory('${h.home}/.gemini/antigravity-cli/presence')
      ..createSync(recursive: true);
    final lock = File('${dir.path}/$id.lock')..writeAsStringSync('');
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

  test('creating stays within its server trips', () async {
    use();
    await create();
    expect(sent(), isEmpty, reason: 'the run already has its defaults');
    expect(shell.trips, lessThanOrEqualTo(6));
  });

  test('creating with a selection stays within its server trips', () async {
    use();
    final ref = await create(
      const Selection(modelId: 'other', effort: 'high', modeId: 'plan'),
    );
    // `high` is what the run reports, but another model resets it.
    expect(sent(), ['other', 'high', 'plan']);
    expect(shell.trips, lessThanOrEqualTo(8));
    expect(sessions.selection(ref).modelId, 'other');
    expect(saved(), {'model': 'other', 'effort': 'high', 'mode': 'plan'});
  });

  test('one pick sends only what changes, in a bounded trip count', () async {
    use();
    final ref = await create();
    Future<void> expectPick(Selection selection, List<String> values) async {
      final (before, trips) = (sent().length, shell.trips);
      final receipt = await pick(ref, selection);
      expect(receipt.state.known, ReceiptState.accepted);
      expect(sent().skip(before), values);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(shell.trips - trips, lessThanOrEqualTo(3));
    }

    await expectPick(const Selection(modelId: 'other', effort: 'high'), [
      'other',
      'high',
    ]);
    await expectPick(const Selection(modelId: 'other', effort: 'low'), ['low']);
    await expectPick(const Selection(modeId: 'plan'), ['plan']);
    await expectPick(const Selection(modelId: 'other', effort: 'low'), []);
    expect(saved(), {'model': 'other', 'effort': 'low', 'mode': 'plan'});

    // The journal stayed consistent: another client reads the same run.
    final other = client()..watch(ref);
    final trips = shell.trips;
    await other.finishCreating(ref);
    expect(shell.trips - trips, lessThanOrEqualTo(4));
    expect(other.liveRun(ref)?.runId, sessions.liveRun(ref)?.runId);
    expect(other.selection(ref).modelId, 'other');
    expect(other.selection(ref).effort, 'low');
  });

  test('a refused effort keeps the model the run took', () async {
    use({'REFUSE': 'low'});
    final ref = await create();
    final receipt = await pick(
      ref,
      const Selection(modelId: 'other', effort: 'low', modeId: 'plan'),
    );
    expect(receipt.state.known, ReceiptState.rejected);
    expect(sent(), ['other', 'low'], reason: 'nothing follows a refusal');
    expect(sessions.selection(ref).modelId, 'other');
    expect(sessions.selection(ref).effort, isNot('low'));
    expect(saved(), containsPair('model', 'other'));
    expect(saved(), containsPair('effort', isNull));
  });

  test('a pick writes nothing to a conversation held elsewhere', () async {
    use();
    final ref = await create();
    final holder = await hold(ref.nativeId);
    for (final selection in const [
      Selection(modelId: 'other', effort: 'low'),
      Selection(modelId: 'gem'),
    ]) {
      final receipt = await pick(ref, selection);
      expect(receipt.state.known, ReceiptState.unavailable);
      expect(receipt.reason, 'heldExternally');
    }
    expect(sent(), isEmpty);
    expect(sessions.isReadOnly(ref), isTrue);
    expect(sessions.selection(ref).modelId, 'gem');
    holder.stdin.writeln();
    await holder.exitCode;
  });

  test('a new run is not resumed after an unusable first reply', () async {
    use();
    final runs = AntigravityRuns(shell: h.shell);
    await runs.own('s1', h.project);
    final run = await runs.launch(
      agyPath: h.agy,
      sessionId: 's1',
      projectDir: h.project,
    );
    // `fork` stands for a first reply that is not a usable initialize.
    final (:journal, held: _) = await run.exchange(
      [
        AcpRequest('cw.t.1', AcpMethod.fork, const {'sessionId': 's1'}),
        AcpRequest('cw.t.2', AcpMethod.resume, const {'sessionId': 's1'}),
      ],
      answerTimeout: const Duration(seconds: 5),
      feature: 'resume',
    );
    expect(journal.entries.map((entry) => entry.sent), [true, false]);
    // A call without an answer ends the exchange at its own deadline.
    final (journal: silent, held: _) = await run.exchange(
      [AcpRequest('cw.t.3', 'unknown/method', const {})],
      after: journal,
      answerTimeout: const Duration(seconds: 1),
    );
    expect(silent.entries.single.sent, isTrue);
    await run.stop();
    await expectLater(
      run.exchange([
        AcpRequest('cw.t.4', AcpMethod.resume, const {}),
      ], answerTimeout: const Duration(seconds: 1)),
      throwsA(AntigravitySendOutcome.dead),
    );
  });
}
