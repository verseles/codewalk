@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:codewalk/platform/sessions/antigravity/antigravity_live_directory.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_models.dart';
import 'package:codewalk/shared/sessions/command_ids.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/prompt_outbox.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_selection.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

import 'antigravity_rig.dart';

/// agy reads a conversation once per process, and each turn saves what the
/// process knows. A run that CodeWalk left idle must not answer after another
/// program continued the conversation: it would erase what was said there.
void main() {
  late AgyHarness harness;
  late GatedAgyShell shell;
  late AntigravityLiveDirectory directory;
  late AntigravityRuns runs;
  late SessionRef ref;
  late SessionLiveHandle handle;

  setUp(() {
    harness = AgyHarness();
    addTearDown(harness.dispose);
    shell = GatedAgyShell(harness.shell);
    runs = AntigravityRuns(shell: harness.shell);
    directory = directoryOf(
      servers: serversFor(harness, shell: shell),
      mode: AgyFixedMode(PermissionMode.ask),
      payloads: AgyMemoryStore(),
    );
    addTearDown(directory.close);
  });

  Future<void> open() async {
    handle = await directory.open(
      profile: antigravityProfile,
      credential: antigravityCredential,
      session: ref,
    );
    addTearDown(handle.close);
    await until(() => handle.current.phase == SessionLivePhase.live, 'live');
  }

  Future<void> create() async {
    final created = await directory
        .creationFor(antigravityProfile, antigravityCredential)
        .create(directory: harness.project);
    ref = created.session!;
    await open();
  }

  Iterable<String> user() =>
      handle.current.state!.timeline.whereType<UserInput>().map((i) => i.text);
  Iterable<String> agent() => handle.current.state!.timeline
      .whereType<AssistantText>()
      .map((i) => i.text);

  Future<OutboxEntry> send(String text) async {
    final sent = await handle.outbox!.submit(
      session: ref,
      commandId: mintCommandId(),
      draft: PromptDraft(text: text),
      delivery: Delivery.steer,
    );
    expect(sent.refusal, isNull);
    return sent.entry!;
  }

  Future<void> turn(String text, {String? answer}) async {
    final entry = await send(text);
    expect(
      entry.state,
      anyOf(SubmissionKind.admitted, SubmissionKind.delivered),
      reason: entry.reason,
    );
    await until(
      () =>
          agent().lastOrNull == (answer ?? 'reply:$text') &&
          handle.current.state!.execution?.kind.known == ExecutionKind.idle,
      'reply to $text, not ${agent().toList()}',
    );
  }

  Future<List<AntigravityRunState>> alive() async => [
    for (final run in await runs.listRuns(ref.nativeId))
      if (run.alive) run,
  ];

  Iterable<Object?> values(String method, String key) => harness
      .written(ref.nativeId)
      .where((call) => call.method == method)
      .map((call) => call.params[key]);
  int prompts() => values(AcpMethod.prompt, 'prompt').length;

  /// The other program answers well after the last turn here.
  Future<void> continued(String text) async {
    await Future<void>.delayed(const Duration(seconds: 3));
    await harness.externalTurn(ref.nativeId, text);
  }

  Future<void> pick(String model, String variant) => handle.selectModel(
    modelId: model,
    providerId: antigravityProvider,
    variant: variant,
    id: mintCommandId(),
  );

  test('a send keeps the turn of another program', () async {
    await create();
    await pick('claude-sonnet-5-5', 'high');
    await turn('one');
    final first = (await alive()).single.runId;
    await continued('two');

    await turn('recall', answer: 'knows:one|two');
    expect(harness.said(ref.nativeId), ['one', 'two', 'recall']);
    expect(user(), ['one', 'two', 'recall']);
    expect(prompts(), 2, reason: 'each message was written once');
    expect((await alive()).single.runId, isNot(first));
    // The new run starts at the account's default.
    expect(values(AcpMethod.setConfigOption, 'value'), [
      'claude-sonnet-5-5',
      'high',
      'claude-sonnet-5-5',
      'high',
    ]);
    expect(handle.selectionState.selection?.modelId, 'claude-sonnet-5-5');
    // It knows everything now.
    final second = (await alive()).single.runId;
    await turn('recall', answer: 'knows:one|two|recall');
    expect((await alive()).single.runId, second);
  });

  test('a pick starts over from the turn of another program', () async {
    await create();
    await turn('one');
    final first = (await alive()).single.runId;
    await continued('two');

    await pick('claude-sonnet-5-5', 'high');
    expect(handle.selectionState.phase, SessionSelectionPhase.idle);
    expect(handle.selectionState.notice, SessionSelectionNotice.none);
    expect(handle.selectionState.selection?.modelId, 'claude-sonnet-5-5');
    expect((await alive()).single.runId, isNot(first));
    expect(values(AcpMethod.setConfigOption, 'value'), [
      'claude-sonnet-5-5',
      'high',
    ]);
    expect(user(), ['one', 'two']);
    await turn('recall', answer: 'knows:one|two');
    expect(harness.said(ref.nativeId), ['one', 'two', 'recall']);
  });

  test('reopening shows that turn and ends nothing', () async {
    await create();
    await turn('one');
    final first = (await alive()).single.runId;
    handle.close();
    await continued('two');

    await open();
    expect(user(), ['one', 'two']);
    expect(agent().last, 'knows:one|two');
    expect((await alive()).single.runId, first, reason: 'only being viewed');
    expect(handle.canChangeSelection, isTrue);
    // Several looks at the run later it is still so, without reading again.
    final loads = shell.scripts
        .where((script) => script == antigravityOneshotScript)
        .length;
    await Future<void>.delayed(const Duration(seconds: 6));
    expect(
      shell.scripts.where((script) => script == antigravityOneshotScript),
      hasLength(loads),
    );
    expect((await alive()).single.runId, first);

    await turn('recall', answer: 'knows:one|two');
    expect(harness.said(ref.nativeId), ['one', 'two', 'recall']);
    expect((await alive()).single.runId, isNot(first));
  });

  test('an open conversation shows that turn by itself', () async {
    await create();
    await turn('one');
    await continued('two');
    await until(() => user().length == 2, 'the external turn');
    expect(user(), ['one', 'two']);
    // And the next one, as nothing here was written meanwhile.
    await harness.externalTurn(ref.nativeId, 'three');
    await until(() => user().length == 3, 'the second external turn');
    expect(user(), ['one', 'two', 'three']);
    expect(await alive(), hasLength(1));
  });

  test('its own turns never end a run or cost more trips', () async {
    await create();
    final first = (await alive()).single.runId;
    // agy may log the last step after its reply.
    File('${harness.fakeState}/lag').writeAsStringSync('1');
    Future<List<String>> trips(Future<void> Function() action) async {
      // Past what the last action still caused.
      await Future<void>.delayed(const Duration(milliseconds: 3500));
      final before = shell.scripts.length;
      await action();
      return shell.scripts
          .skip(before)
          // Seen every five seconds, whatever happens.
          .where((script) => script != antigravitySessionScript)
          .toList();
    }

    for (final text in ['one', 'two', 'three']) {
      final used = await trips(() async {
        final entry = await send(text);
        expect(entry.state, isNot(SubmissionKind.uncertain));
      });
      expect(used.where((script) => script != antigravityJournalScript), [
        antigravityStatusScript,
        antigravityHeldScript,
        antigravityWriteScript,
      ]);
      // A reply that comes later is read once more.
      final reads = used.length - 3;
      printOnFailure('$reads journal reads');
      expect(reads, inInclusiveRange(1, 2));
      await until(() => agent().lastOrNull == 'reply:$text', 'reply');
    }
    final used = await trips(() => pick('claude-sonnet-5-5', 'high'));
    expect(used, [antigravityExchangeScript, antigravitySelectionScript]);
    await turn('four');
    expect((await alive()).single.runId, first);
    expect(await runs.listRuns(ref.nativeId), hasLength(1));
  });

  test('a busy run takes the message whatever was added', () async {
    await create();
    await send('slow');
    await until(() => agent().lastOrNull == 'working', 'working turn');
    final first = (await alive()).single.runId;
    await continued('two');

    await turn('hello', answer: 'hello');
    expect((await alive()).single.runId, first);
    expect(await runs.listRuns(ref.nativeId), hasLength(1));
    expect(prompts(), 2);
  });

  test('without a transcript a run is used as it is', () async {
    await create();
    await turn('one');
    final first = (await alive()).single.runId;
    await continued('two');
    harness.transcripts(ref.nativeId).deleteSync(recursive: true);
    await turn('recall', answer: 'knows:one');
    expect((await alive()).single.runId, first);
  });

  test('two devices sending after it write each message once or not', () async {
    await create();
    await turn('one');
    final second = directoryOf(
      servers: serversFor(harness),
      mode: AgyFixedMode(PermissionMode.ask),
      payloads: AgyMemoryStore(),
    );
    addTearDown(second.close);
    final other = await second.open(
      profile: antigravityProfile,
      credential: antigravityCredential,
      session: ref,
    );
    addTearDown(other.close);
    await until(() => other.current.phase == SessionLivePhase.live, 'live');
    await continued('two');

    Future<OutboxEntry> from(SessionLiveHandle device, String text) async =>
        (await device.outbox!.submit(
          session: ref,
          commandId: mintCommandId(),
          draft: PromptDraft(text: text),
          delivery: Delivery.steer,
        )).entry!;
    final entries = await Future.wait([
      from(handle, 'mine'),
      from(other, 'yours'),
    ]);
    final written = [
      for (final prompt in values(AcpMethod.prompt, 'prompt'))
        ((prompt! as List).single as Map)['text'],
    ];
    for (final entry in entries) {
      expect(
        entry.state,
        written.contains(entry.text)
            ? isNot(SubmissionKind.rejected)
            : SubmissionKind.rejected,
        reason: '${entry.text}: ${entry.reason}',
      );
      expect(
        written.where((text) => text == entry.text).length,
        lessThanOrEqualTo(1),
      );
    }
    expect(written.skip(1), isNotEmpty, reason: 'one of them got through');
    await until(
      () => harness.said(ref.nativeId).length == 1 + written.length,
      'the turns',
    );
    expect(harness.said(ref.nativeId).take(2), ['one', 'two']);
  });

  test('a message is refused if the run ends before it is written', () async {
    await create();
    await turn('one');
    final live = (await alive()).single;
    // The writer finds what another client left of the run it waited for.
    shell.before = (script) async {
      if (script != antigravityWriteScript) return;
      Process.killPid(live.pid, ProcessSignal.sigkill);
      while ((await alive()).isNotEmpty) {}
    };
    final entry = await send('lost?');
    expect(entry.state, SubmissionKind.rejected, reason: entry.reason);
    expect(entry.reason, 'runDead');
    expect(prompts(), 1);
    shell.before = null;
    await turn('recall', answer: 'knows:one');
  });

  for (final (what, failing) in [
    ('cannot be ended', antigravityStopScript),
    ('cannot be replaced', antigravityLaunchScript),
    ('is replaced as the connection drops', antigravityExchangeScript),
  ]) {
    test('a message is refused, not uncertain, if the run $what', () async {
      await create();
      await turn('one');
      await continued('two');
      if (failing == antigravityExchangeScript) {
        shell.loses = (script) => script == failing;
      } else {
        shell.fails = (script) => script == failing ? 1 : null;
      }
      final entry = await send('lost?');
      expect(entry.state, SubmissionKind.rejected, reason: entry.reason);
      expect(prompts(), 1);
      expect(harness.said(ref.nativeId), ['one', 'two']);

      shell
        ..loses = null
        ..fails = null;
      await until(() => handle.current.phase == SessionLivePhase.live, 'live');
      await turn('recall', answer: 'knows:one|two');
      expect(harness.said(ref.nativeId), ['one', 'two', 'recall']);
    });
  }
}
