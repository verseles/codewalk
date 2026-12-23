import 'package:codewalk/features/sessions/session_subagent_capsule.dart';
import 'package:codewalk/shared/media/audio_playback.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/session_turn_actions.dart';
import 'package:codewalk/shared/sessions/voice_instruction.dart';
import 'package:codewalk/shared/voice/speech_dictation.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' hide FormField;
import 'package:flutter_test/flutter_test.dart';

import 'composer_fakes.dart';
import 'voice_mode_support.dart';

final _button = find.byKey(const ValueKey('voice-mode-button'));
final _mic = find.byKey(const ValueKey('composer-voice-button'));

InteractionRequest _permission(
  SessionRef ref,
  String id, {
  String title = 'Run the tests',
  bool automatic = false,
}) => InteractionRequest(
  id: InteractionId(id),
  owner: SessionOwner(ref),
  kind: const OpenValue.known(InteractionKind.permission),
  title: title,
  autoApprovable: automatic,
  choices: [
    ApprovalChoice(
      id: 'once',
      label: 'Once',
      allows: true,
      scope: const OpenValue.known(ApprovalScope.once),
      resolutionScope: const OpenValue.known(ResolutionScope.request),
    ),
  ],
);

final class _AllowAll extends EditablePermissionModePolicy {
  @override
  bool get loaded => true;
  @override
  bool get hasPersistenceError => false;
  @override
  bool get overridesUnreadable => false;
  @override
  SessionPermissionModeState effectiveFor(SessionRef session) =>
      const SessionPermissionModeState(
        mode: PermissionMode.allowAll,
        source: PermissionModeSource.global,
      );
  @override
  Future<bool> setSessionMode(SessionRef session, PermissionMode mode) async =>
      false;
  @override
  Future<bool> clearSessionMode(SessionRef session) async => false;
  @override
  Future<void> clearPersistenceError() async {}
}

final class _Turns implements SessionTurnActionPort {
  @override
  SessionTurnState state = const SessionTurnState(
    revert: RevertState(kind: OpenValue.known(RevertKind.none)),
  );

  void stageAt(ItemId boundary) => state = SessionTurnState(
    revert: RevertState(
      kind: const OpenValue.known(RevertKind.staged),
      boundary: boundary,
    ),
  );

  @override
  SessionTurnUnavailable? unavailable(SessionTurnAction action) => null;

  @override
  Future<SessionTurnResult> stage(
    ItemId boundary, {
    required CommandId id,
  }) async {
    stageAt(boundary);
    return const SessionTurnResult(applied: true);
  }

  @override
  Future<SessionTurnResult> redoNext({required CommandId id}) async =>
      const SessionTurnResult();
  @override
  Future<SessionTurnResult> redoAll({required CommandId id}) async =>
      const SessionTurnResult();
  @override
  Future<SessionTurnResult> compact({required CommandId id}) async =>
      const SessionTurnResult();
  @override
  Future<void> refresh() async {}
}

// #667: the car and voice mode in an open conversation.
void main() {
  group('telling the agent', () {
    testWidgets('a tap turns it on and says so, steered, past the draft', (
      tester,
    ) async {
      final rig = await VoiceModeRig.mount(tester);
      rig.live.draft.text = 'half a thought';
      await tester.tap(_button);
      await rig.pass(tester, const Duration(milliseconds: 900));
      expect(rig.voice.active, isTrue);
      expect(rig.sent, isEmpty);
      await rig.pass(tester, const Duration(milliseconds: 200));
      expect(rig.outbox.calls, ['submit ${_id(rig)} steer ${_on()}']);
      expect(rig.live.draft.text, 'half a thought');
      // The next prompt says nothing more.
      await rig.live.composer.send('go on');
      expect(rig.sent.last, 'go on');
    });

    testWidgets('changing one\'s mind sends nothing', (tester) async {
      final rig = await VoiceModeRig.mount(tester);
      await tester.tap(_button);
      await rig.pass(tester, const Duration(milliseconds: 400));
      await tester.tap(_button);
      await rig.pass(tester, const Duration(seconds: 2));
      expect(rig.voice.active, isFalse);
      expect(rig.sent, isEmpty);
    });

    testWidgets('off goes only where on went', (tester) async {
      final rig = await VoiceModeRig.mount(tester, on: true);
      // Turned on elsewhere: told with the next prompt, never alone.
      await rig.pass(tester, const Duration(seconds: 2));
      expect(rig.sent, isEmpty);
      await rig.live.composer.send('hello', dictated: true);
      expect(rig.sent.single, '🎙️ hello\n\n${_on()}');
      await tester.tap(_button);
      await rig.pass(tester, const Duration(milliseconds: 1200));
      expect(rig.sent.last, en.voiceModeInstructionOff);
      expect(rig.sent, hasLength(2));
    });

    testWidgets('a conversation with no prompt yet waits for the first', (
      tester,
    ) async {
      final rig = await VoiceModeRig.mount(tester, state: VoiceModeRig.empty);
      await tester.tap(_button);
      await rig.pass(tester, const Duration(seconds: 2));
      expect(rig.sent, isEmpty);
      await rig.live.composer.send('first');
      expect(rig.sent.single, 'first\n\n${_on()}');
    });

    testWidgets('waits for the connection, and for the mic', (tester) async {
      final rig = await VoiceModeRig.mount(tester);
      final state = rig.rest([rig.prompt('u0'), rig.text('a0')]);
      rig.show(state, stale: true);
      await rig.pass(tester);
      await tester.tap(_button);
      await rig.pass(tester, const Duration(seconds: 3));
      expect(rig.sent, isEmpty);
      await tester.tap(_mic, warnIfMissed: false);
      rig.show(state);
      await rig.pass(tester);
      if (rig.dictation.starts == 0) {
        await tester.tap(_mic);
        await rig.pass(tester);
      }
      rig.dictation.words!('and more', false);
      await rig.pass(tester);
      final early = rig.sent.length;
      rig.dictation.words!('and more', true);
      rig.dictation.end!(SpeechDictationEnd.finished);
      await rig.pass(tester);
      expect(early, lessThanOrEqualTo(1));
      expect(rig.sent, [_on()]);
      expect(rig.live.draft.text, 'and more');
    });

    testWidgets('a refused one goes with the next prompt', (tester) async {
      final rig = await VoiceModeRig.mount(tester);
      rig.outbox.submitRefusal = 'notPersisted';
      await tester.tap(_button);
      await rig.pass(tester, const Duration(milliseconds: 1200));
      expect(rig.sent, [_on()]);
      rig.outbox.submitRefusal = null;
      await rig.live.composer.send('/compact');
      expect(rig.sent.last, '/compact');
      await rig.live.composer.send('next');
      expect(rig.sent.last, 'next\n\n${_on()}');
    });
  });

  group('what a prompt was told', () {
    testWidgets('is owed again once it is rejected or taken back', (
      tester,
    ) async {
      final rig = await VoiceModeRig.mount(tester, on: true);
      final composer = rig.live.composer;
      rig.outbox.submitState = SubmissionKind.rejected;
      await composer.send('one');
      expect(rig.voice.pendingFor(rig.ref), VoiceInstruction.on);
      rig.outbox
        ..submitState = SubmissionKind.admitted
        ..onCancel = (entry) => entryOf(
          entry.session,
          entry.commandId.value,
          entry.messageId,
          entry.text,
          entry.delivery,
          SubmissionKind.cancelled,
          takenBack: true,
        );
      await composer.send('two', dictated: true);
      expect(rig.voice.pendingFor(rig.ref), isNull);
      await composer.takeBack(composer.entries.single.commandId);
      await rig.pass(tester);
      expect(rig.live.draft.text, 'two');
      expect(rig.voice.pendingFor(rig.ref), VoiceInstruction.on);
    });

    testWidgets('goes again with a prompt sent again, once', (tester) async {
      final rig = await VoiceModeRig.mount(tester, on: true);
      final composer = rig.live.composer;
      rig.outbox.submitState = SubmissionKind.uncertain;
      await composer.send('one');
      final id = composer.entries.single.commandId;
      expect(rig.voice.pendingFor(rig.ref), isNull);
      await composer.sendAgain(id);
      expect(rig.sent, ['one\n\n${_on()}', 'one\n\n${_on()}']);
      rig.voice.setActive(false);
      await composer.sendAgain(composer.entries.single.commandId);
      expect(rig.sent.last, 'one\n\n${en.voiceModeInstructionOff}');
    });

    testWidgets('is owed again once a prompt of unknown fate is discarded', (
      tester,
    ) async {
      final rig = await VoiceModeRig.mount(tester, on: true);
      final composer = rig.live.composer;
      rig.outbox.submitState = SubmissionKind.uncertain;
      await composer.send('one');
      expect(rig.voice.pendingFor(rig.ref), isNull);
      await composer.discard(composer.entries.single.commandId);
      expect(rig.voice.pendingFor(rig.ref), VoiceInstruction.on);
      await composer.send('two');
      rig.voice.setActive(false);
      await composer.discard(composer.entries.single.commandId);
      // It may have arrived, so the agent hears that the mode ended.
      expect(rig.voice.pendingFor(rig.ref), VoiceInstruction.off);
    });

    testWidgets('is owed again once its message is undone', (tester) async {
      final rig = await VoiceModeRig.mount(tester, on: true);
      await rig.live.composer.send('one');
      final port = _Turns();
      rig.handle.turnActions = port;
      final first = rig.prompt('u0');
      final told = rig.prompt('u1', text: 'one\n\n${_on()}');
      rig.show(rig.rest([first, rig.text('a0'), told, rig.text('a1')]));
      await rig.pass(tester);
      await rig.live.turn.stageUndo(target: first);
      expect(rig.voice.pendingFor(rig.ref), VoiceInstruction.on);
      expect(rig.live.draft.text, 'ask u0');
    });

    testWidgets('never makes a staged undo final', (tester) async {
      final rig = await VoiceModeRig.mount(tester);
      final port = _Turns()..stageAt(const ItemId('u0'));
      rig.handle.turnActions = port;
      rig.show(rig.rest([rig.prompt('u0'), rig.text('a0')]));
      await rig.pass(tester);
      expect(rig.live.composer.canSend, isTrue);
      await tester.tap(_button);
      await rig.pass(tester, const Duration(seconds: 2));
      expect(rig.sent, isEmpty);
      expect(await rig.live.composer.sendVoiceInstruction(), isFalse);
    });
  });

  group('the button', () {
    testWidgets('stays out of sub-agents and read-only views', (tester) async {
      await VoiceModeRig.mount(tester, child: true);
      expect(_button, findsNothing);
      await VoiceModeRig.mount(tester, sends: false);
      expect(_button, findsNothing);
    });

    testWidgets('sits right above the robot, with room for both', (
      tester,
    ) async {
      final rig = await VoiceModeRig.mount(tester, size: const Size(390, 640));
      List<TimelineItem> items() => [
        for (var i = 0; i < 30; i++) rig.text('m$i', says: 'Message $i'),
      ];
      rig.show(rig.rest(items()));
      await rig.pass(tester, const Duration(milliseconds: 500));
      Rect rect(Finder finder) => tester.getRect(finder);
      final last = find.text('Message 29');
      expect(rect(last).bottom, lessThanOrEqualTo(rect(_button).top));
      rig.show(rig.withRobot(items()));
      await rig.pass(tester, const Duration(milliseconds: 500));
      await rig.pass(tester, const Duration(milliseconds: 500));
      final robot = find.byType(SessionSubagentCapsule);
      expect(rect(_button).bottom, lessThanOrEqualTo(rect(robot).top));
      expect(rect(robot).top - rect(_button).bottom, lessThan(12));
      expect(rect(last).bottom, lessThanOrEqualTo(rect(_button).top));
    });

    testWidgets('offers a send word once, off the composer', (tester) async {
      final rig = await VoiceModeRig.mount(tester);
      final balloon = find.byKey(const ValueKey('voice-mode-balloon'));
      await tester.tap(_button);
      await rig.pass(tester);
      expect(find.text(en.voiceModeSendWordHint), findsOneWidget);
      expect(
        tester.getRect(balloon).bottom,
        lessThanOrEqualTo(tester.getRect(_button).top),
      );
      await tester.tap(
        find.byKey(const ValueKey('voice-mode-balloon-dismiss')),
      );
      await rig.pass(tester);
      expect(balloon, findsNothing);
      await tester.tap(_button);
      await rig.pass(tester);
      await tester.tap(_button);
      await rig.pass(tester);
      expect(rig.voice.active, isTrue);
      expect(balloon, findsNothing);
      await rig.pass(tester, const Duration(seconds: 2));
    });

    testWidgets('its balloon fits a small phone with large text', (
      tester,
    ) async {
      final rig = await VoiceModeRig.mount(
        tester,
        size: const Size(360, 640),
        textScale: 2,
      );
      await rig.reader.update(rig.reader.settings.copyWith(enabled: false));
      await tester.tap(_button);
      await rig.pass(tester, const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text(en.voiceModeTurnOn));
      await rig.pass(tester);
      await tester.tap(find.text(en.voiceModeTurnOn));
      expect(rig.reader.settings.enabled, isTrue);
    });

    testWidgets('is right to left where the app is', (tester) async {
      final rig = await VoiceModeRig.mount(
        tester,
        locale: const Locale('ar'),
        size: const Size(360, 640),
        textScale: 2,
      );
      expect(tester.getCenter(_button).dx, lessThan(180));
      rig.voice.setActive(true);
      await rig.pass(tester, const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
    });
  });

  group('reading', () {
    testWidgets('what was here is not read; the turn\'s answer is, once', (
      tester,
    ) async {
      final rig = await VoiceModeRig.mount(tester, on: true);
      await rig.settle(tester);
      expect(rig.read, isEmpty);
      final asked = [rig.prompt('u0'), rig.text('a0'), rig.prompt('u1')];
      rig.show(rig.run([...asked, rig.text('a1', complete: false)]));
      await rig.settle(tester);
      expect(rig.read, isEmpty);
      rig.show(rig.rest([...asked, rig.text('a1')]));
      await rig.settle(tester);
      expect(rig.read, ['Answer a1.']);
      expect(
        tester.getSize(find.byKey(const ValueKey('read-aloud-pause'))),
        const Size.square(72),
      );
      await rig.finish(tester);
      await rig.settle(tester);
      expect(rig.read, hasLength(1));
    });

    testWidgets('an answer that ended under a page opened mid-turn is read', (
      tester,
    ) async {
      late VoiceModeRig rig;
      rig = await VoiceModeRig.mount(tester, on: true);
      rig.show(rig.run([rig.prompt('u0'), rig.text('a0', complete: false)]));
      await rig.settle(tester);
      rig.show(rig.rest([rig.prompt('u0'), rig.text('a0')]));
      await rig.settle(tester);
      expect(rig.read, isEmpty, reason: 'a0 was here before');
      rig.show(rig.run([rig.prompt('u0'), rig.text('a0'), rig.prompt('u1')]));
      await rig.settle(tester);
      rig.show(
        rig.rest([
          rig.prompt('u0'),
          rig.text('a0'),
          rig.prompt('u1'),
          rig.text('a1'),
        ]),
      );
      await rig.settle(tester);
      expect(rig.read, ['Answer a1.']);
    });

    testWidgets('a queued turn does not hide the answer before it', (
      tester,
    ) async {
      final rig = await VoiceModeRig.mount(tester, on: true);
      final turn = [rig.prompt('u0'), rig.text('a0'), rig.prompt('u1')];
      final queued = pendingRow(rig.ref, 'msg_0009', en.voiceModeInstructionOn);
      rig.show(rig.run(turn, pending: [queued]));
      await rig.pass(tester);
      final delivered = UserInput(
        meta: _meta(rig, queued.id),
        text: queued.text,
        delivery: const OpenValue.known(DeliveryState.delivered),
      );
      rig.show(rig.run([...turn, rig.text('a1'), delivered]));
      await rig.settle(tester);
      expect(rig.read, ['Answer a1.']);
      await rig.finish(tester);
      rig.show(rig.rest([...turn, rig.text('a1'), delivered, rig.text('a2')]));
      await rig.settle(tester);
      expect(rig.read, ['Answer a1.', 'Answer a2.']);
    });

    testWidgets('waits for the mic and for the app to be seen', (tester) async {
      final rig = await VoiceModeRig.mount(tester, on: true);
      final asked = [rig.prompt('u0'), rig.text('a0'), rig.prompt('u1')];
      rig.show(rig.run(asked));
      await rig.pass(tester);
      await tester.tap(_mic);
      await rig.pass(tester);
      expect(rig.live.micBusy.value, isTrue);
      rig.show(rig.rest([...asked, rig.text('a1')]));
      await rig.settle(tester);
      expect(rig.read, isEmpty);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      rig.dictation.end!(SpeechDictationEnd.finished);
      await rig.pass(tester);
      expect(rig.live.micBusy.value, isFalse);
      await rig.settle(tester);
      expect(rig.read, isEmpty);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      rig.show(rig.rest([...asked, rig.text('a1')]));
      await rig.settle(tester);
      expect(rig.read, ['Answer a1.']);
    });

    testWidgets('a new prompt drops an answer still waiting', (tester) async {
      final rig = await VoiceModeRig.mount(tester, on: true);
      final asked = [rig.prompt('u0'), rig.text('a0'), rig.prompt('u1')];
      rig.show(rig.run(asked));
      await rig.pass(tester);
      rig.show(rig.rest([...asked, rig.text('a1')]));
      await rig.pass(tester, const Duration(milliseconds: 200));
      await rig.live.composer.send('next');
      await rig.settle(tester);
      expect(rig.read, isEmpty);
    });

    testWidgets('a stopped or failed turn is not read, and a failure heard', (
      tester,
    ) async {
      final rig = await VoiceModeRig.mount(tester, on: true);
      final asked = [rig.prompt('u0'), rig.text('a0'), rig.prompt('u1')];
      for (final outcome in [
        ExecutionOutcomeKind.interrupted,
        ExecutionOutcomeKind.failed,
      ]) {
        rig.show(rig.run(asked));
        await rig.pass(tester);
        rig.show(rig.rest([...asked, rig.text('a1')], outcome: outcome));
        await rig.settle(tester);
      }
      expect(rig.read, isEmpty);
      expect(rig.cues, ['failed']);
    });

    testWidgets('a sound the device refuses is asked for again', (
      tester,
    ) async {
      final rig = await VoiceModeRig.mount(tester, on: true);
      rig
        ..asksFocus = true
        ..focus.grants = false;
      final asked = [rig.prompt('u0'), rig.text('a0'), rig.prompt('u1')];
      rig.show(rig.run(asked));
      await rig.pass(tester);
      rig.show(rig.rest([...asked, rig.text('a1')]));
      await rig.settle(tester);
      expect(rig.focus.taken, 1);
      expect(rig.read, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
      rig.focus.grants = true;
      await rig.pass(tester, const Duration(seconds: 5));
      await rig.settle(tester);
      expect(rig.read, ['Answer a1.']);
      expect(rig.player.played.last, startsWith('read-aloud:'));
      await rig.reader.stop();
      await rig.settle(tester);
      expect(rig.read, hasLength(1));
    });

    testWidgets('an answer with no words points at the screen', (tester) async {
      final rig = await VoiceModeRig.mount(tester, on: true);
      final asked = [rig.prompt('u0'), rig.text('a0'), rig.prompt('u1')];
      rig.show(rig.run(asked));
      await rig.pass(tester);
      rig.show(rig.rest([...asked, rig.text('a1', says: '```\nx = 1\n```')]));
      await rig.settle(tester);
      expect(rig.read, [en.voiceModeOnScreen]);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('waits for an attachment that plays', (tester) async {
      final rig = await VoiceModeRig.mount(tester, on: true);
      final asked = [rig.prompt('u0'), rig.text('a0'), rig.prompt('u1')];
      rig.player.emit(
        const AudioPlaybackState(
          activeId: 'attachment',
          status: AudioPlaybackStatus.playing,
        ),
      );
      rig.show(rig.run(asked));
      await rig.pass(tester);
      rig.show(rig.rest([...asked, rig.text('a1')]));
      await rig.settle(tester);
      expect(rig.read, isEmpty);
      rig.player.emit(const AudioPlaybackState());
      await rig.pass(tester);
      await rig.settle(tester);
      expect(rig.read, ['Answer a1.']);
    });

    testWidgets('off, or with Read aloud off, nothing is read', (tester) async {
      final rig = await VoiceModeRig.mount(tester);
      final asked = [rig.prompt('u0'), rig.text('a0'), rig.prompt('u1')];
      rig.show(rig.run(asked));
      await rig.pass(tester);
      rig.show(rig.rest([...asked, rig.text('a1')]));
      await rig.settle(tester);
      expect(rig.read, isEmpty);
      await rig.reader.update(rig.reader.settings.copyWith(enabled: false));
      await tester.tap(_button);
      await rig.pass(tester);
      expect(find.textContaining(en.voiceModeNothingRead), findsOneWidget);
      expect(find.textContaining(en.readAloudEdgeNotice), findsOneWidget);
      await tester.tap(find.text(en.voiceModeTurnOn));
      await rig.pass(tester);
      expect(rig.reader.settings.enabled, isTrue);
      expect(find.byKey(const ValueKey('voice-mode-balloon')), findsNothing);
      await rig.pass(tester, const Duration(seconds: 2));
      expect(rig.read, isEmpty, reason: 'a1 was here before the mode');
    });
  });

  group('requests', () {
    testWidgets('are announced once, and only a tap answers them', (
      tester,
    ) async {
      final rig = await VoiceModeRig.mount(tester, on: true);
      final items = [rig.prompt('u0'), rig.text('a0'), rig.prompt('u1')];
      final ask = _permission(
        rig.ref,
        'p1',
        title: 'Run API_KEY=sk-abcdefghijklmnopqrstuvwxyz0123456789 make',
      );
      rig.show(rig.run(items, asks: [ask]));
      await rig.settle(tester);
      final said = rig.read.single;
      expect(said, contains('The agent asks for permission: Run'));
      expect(said, isNot(contains('sk-abc')));
      expect(said, endsWith(en.voiceModeAnswerThere));
      // Answered while it is read: the reading has nothing more to say.
      rig.show(rig.run(items));
      await rig.pass(tester);
      expect(rig.reader.active, isNull);
      rig.show(rig.run(items, asks: [ask]));
      await rig.settle(tester);
      expect(rig.read, hasLength(1));
      expect(rig.handle.replies, isEmpty);
    });

    testWidgets('a question is read with its options', (tester) async {
      final rig = await VoiceModeRig.mount(tester, on: true);
      final ask = InteractionRequest(
        id: const InteractionId('q1'),
        owner: SessionOwner(rig.ref),
        kind: const OpenValue.known(InteractionKind.question),
        title: 'Which one?',
        form: FormSpec(
          fields: [
            FormField(
              key: 'a',
              kind: const OpenValue.known(FormFieldKind.singleSelect),
              title: 'Which one?',
              options: const [
                FormOption(value: '1', label: 'Blue'),
                FormOption(value: '2', label: 'Red'),
              ],
            ),
            FormField(
              key: 'b',
              kind: const OpenValue.known(FormFieldKind.string),
              title: 'Hidden',
              hidden: true,
            ),
          ],
        ),
      );
      rig.show(rig.run([rig.prompt('u0')], asks: [ask]));
      await rig.settle(tester);
      expect(
        rig.read.single,
        'The agent asks: Which one?\nOptions: Blue, Red.\n'
        'Answer on the screen.',
      );
    });

    testWidgets('one that Allow all settles is not announced', (tester) async {
      final rig = await VoiceModeRig.mount(
        tester,
        on: true,
        permissions: _AllowAll(),
      );
      final items = [rig.prompt('u0')];
      final ask = _permission(rig.ref, 'p1', automatic: true);
      rig.show(rig.run(items, asks: [ask]));
      await rig.pass(tester, const Duration(seconds: 3));
      rig.show(rig.run(items));
      await rig.settle(tester);
      expect(rig.read, isEmpty);
      // One it could not settle still is.
      rig.show(rig.run(items, asks: [ask]));
      await rig.pass(tester, const Duration(milliseconds: 5100));
      expect(rig.read, hasLength(1));
    });

    testWidgets('a card that just came up takes no tap for a second', (
      tester,
    ) async {
      final rig = await VoiceModeRig.mount(tester, on: true);
      rig.show(rig.run([rig.prompt('u0')], asks: [_permission(rig.ref, 'p1')]));
      await rig.pass(tester);
      final once = find.text(en.livePermissionAllowOnce);
      await tester.tap(once, warnIfMissed: false);
      await rig.pass(tester, const Duration(milliseconds: 1100));
      expect(rig.handle.replies, isEmpty);
      await tester.tap(once);
      await rig.pass(tester);
      expect(rig.handle.replies, hasLength(1));
    });
  });

  testWidgets('a sound for each prompt the server took, and each refused', (
    tester,
  ) async {
    final rig = await VoiceModeRig.mount(tester, on: true);
    await rig.live.composer.send('one');
    await rig.pass(tester);
    expect(rig.cues, ['sent']);
    rig.outbox.submitRefusal = 'full';
    await rig.live.composer.send('two');
    await rig.pass(tester);
    expect(rig.cues, ['sent', 'failed']);
  });
}

String _on() => en.voiceModeInstructionOn;

/// The id of the only command sent.
String _id(VoiceModeRig rig) => rig.outbox.calls.first.split(' ')[1];

ItemMeta _meta(VoiceModeRig rig, ItemId id) => ItemMeta(
  id: id,
  generation: 'live',
  status: const OpenValue.known(ItemStatus.completed),
  source: SourceProvenance(
    harness: rig.ref.harnessRef,
    version: '2.0.22',
    nativeType: 'live',
  ),
);
