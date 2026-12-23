import 'package:codewalk/features/sessions/composer_input.dart';
import 'package:codewalk/features/sessions/composer_large_actions.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/voice_instruction.dart';
import 'package:codewalk/shared/voice/speech_dictation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'voice_mode_support.dart';

final _mic = find.byKey(const ValueKey('composer-voice-button'));
final _voice = find.byKey(const ValueKey('composer-voice'));
final _send = find.byKey(const ValueKey('live-composer-send'));
final _cancel = find.byKey(const ValueKey('composer-large-cancel'));
final _stop = find.byKey(const ValueKey('live-stop'));
final _field = find.byKey(const ValueKey('live-composer-input'));
const _large = Size.square(composerLargeActionSize);
const _small = Size.square(composerActionSize);

// #667: the one large button of the car and voice mode's composer.
void main() {
  Future<VoiceModeRig> open(
    WidgetTester tester, {
    bool dictates = true,
    Size size = const Size(390, 844),
    double textScale = 1,
    Locale locale = const Locale('en'),
  }) async {
    final rig = await VoiceModeRig.mount(
      tester,
      on: true,
      dictates: dictates,
      size: size,
      textScale: textScale,
      locale: locale,
    );
    // The agent knows already.
    rig.voice.note(rig.ref, VoiceInstruction.on, delivered: true);
    return rig;
  }

  Future<void> listen(VoiceModeRig rig, WidgetTester tester) async {
    await tester.tap(_mic);
    await rig.pass(tester);
  }

  /// The words the recognizer has once the mic stops.
  Future<void> hear(
    VoiceModeRig rig,
    WidgetTester tester,
    String words, [
    SpeechDictationEnd end = SpeechDictationEnd.finished,
  ]) async {
    if (words.isNotEmpty) rig.dictation.words!(words, true);
    rig.dictation.end!(end);
    await rig.pass(tester);
  }

  testWidgets('listens, stops on the second tap, counts down and sends', (
    tester,
  ) async {
    final rig = await open(tester);
    expect(tester.getSize(_voice), _large);
    expect(_send, findsNothing);
    final place = tester.getCenter(_voice);
    await listen(rig, tester);
    expect(tester.getSize(_voice), _large);
    await tester.tap(_mic);
    await rig.pass(tester);
    expect(rig.dictation.stops, 1);
    expect(rig.sent, isEmpty);
    // The words may come only now, as a service gives them.
    await hear(rig, tester, 'run the tests');
    expect(rig.live.draft.text, 'run the tests');
    expect(tester.getSize(_cancel), _large);
    expect(tester.getCenter(_cancel), place);
    expect(_mic, findsNothing);
    await rig.pass(tester, const Duration(seconds: 1));
    await rig.pass(tester, const Duration(seconds: 1));
    expect(rig.sent, isEmpty);
    await rig.pass(tester, const Duration(seconds: 1));
    expect(rig.sent, ['🎙️ run the tests']);
    expect(rig.cues, ['sent']);
    expect(rig.live.draft.text, isEmpty);
    expect(tester.getCenter(_voice), place);
  });

  testWidgets('Cancel keeps the text, then Send counts down again', (
    tester,
  ) async {
    final rig = await open(tester);
    await listen(rig, tester);
    await tester.tap(_mic);
    await hear(rig, tester, 'run the tests');
    await tester.tap(_cancel);
    await rig.pass(tester, const Duration(seconds: 4));
    expect(rig.sent, isEmpty);
    expect(rig.live.draft.text, 'run the tests');
    expect(rig.cues, isEmpty, reason: 'the user took it back');
    expect(tester.getSize(_send), _large);
    expect(tester.getSize(_voice), _small);
    // More words, in the small mic beside it.
    await listen(rig, tester);
    expect(tester.getSize(_voice), _large);
    await tester.tap(_mic);
    await hear(rig, tester, 'twice');
    expect(rig.live.draft.text, 'run the tests twice');
    await tester.tap(_cancel);
    await rig.pass(tester);
    await tester.tap(_send);
    await rig.pass(tester);
    expect(_cancel, findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await rig.pass(tester, const Duration(seconds: 1));
    }
    expect(rig.sent, ['🎙️ run the tests twice']);
  });

  testWidgets('listening that ended by itself waits for the next tap', (
    tester,
  ) async {
    final rig = await open(tester);
    await listen(rig, tester);
    await hear(rig, tester, 'run the tests');
    await rig.pass(tester, const Duration(seconds: 4));
    expect(rig.sent, isEmpty);
    expect(_cancel, findsNothing);
    await tester.tap(_send);
    await rig.pass(tester);
    expect(_cancel, findsOneWidget);
    expect(rig.dictation.starts, 1);
    await tester.tap(_cancel);
    await rig.pass(tester);
  });

  testWidgets('a send while it listens keeps one mic', (tester) async {
    for (final (sending, counting) in [(true, false), (false, true)]) {
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          home: Scaffold(
            body: ComposerLargeActions(
              mic: (size) => SizedBox.square(key: key, dimension: size),
              send: const SizedBox(),
              stop: null,
              sending: sending,
              counting: counting,
              listening: true,
              hasContent: true,
              onCancel: () {},
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byKey(key)), _large);
    }
  });

  testWidgets('letting go of a held mic is its second tap', (tester) async {
    final rig = await open(tester);
    final hold = await tester.startGesture(tester.getCenter(_mic));
    await rig.pass(tester, const Duration(milliseconds: 300));
    expect(rig.dictation.starts, 1);
    await hold.up();
    await rig.pass(tester);
    expect(rig.dictation.stops, 1);
    await hear(rig, tester, 'run the tests');
    expect(_cancel, findsOneWidget);
    await tester.tap(_cancel);
    await rig.pass(tester);
  });

  testWidgets('nothing heard, or a failure, sends nothing and is heard', (
    tester,
  ) async {
    final rig = await open(tester);
    await listen(rig, tester);
    await tester.tap(_mic);
    await hear(rig, tester, '');
    await listen(rig, tester);
    await tester.tap(_mic);
    await hear(rig, tester, 'half', SpeechDictationEnd.failed);
    await rig.pass(tester, const Duration(seconds: 4));
    expect(rig.sent, isEmpty);
    expect(_cancel, findsNothing);
    expect(rig.cues, ['failed', 'failed']);
    // A draft that was there before is not sent by an empty dictation.
    rig.live.draft.text = 'typed';
    await rig.pass(tester);
    await listen(rig, tester);
    await tester.tap(_mic);
    await hear(rig, tester, '');
    await rig.pass(tester, const Duration(seconds: 4));
    expect(rig.sent, isEmpty);
  });

  testWidgets('a spoken send that can no longer go is heard', (tester) async {
    final rig = await open(tester);
    await listen(rig, tester);
    await tester.tap(_mic);
    await hear(rig, tester, 'run the tests');
    rig.show(rig.rest([rig.prompt('u0'), rig.text('a0')]), stale: true);
    await rig.pass(tester, const Duration(seconds: 1));
    for (var i = 0; i < 3; i++) {
      await rig.pass(tester, const Duration(seconds: 1));
    }
    expect(rig.sent, isEmpty);
    expect(rig.live.draft.text, 'run the tests');
    expect(rig.cues, ['failed']);
  });

  testWidgets('typed text goes at once, and a command never counts down', (
    tester,
  ) async {
    final rig = await open(tester);
    await tester.enterText(_field, 'typed');
    await rig.pass(tester);
    expect(tester.getSize(_send), _large);
    expect(tester.getSize(_voice), _small);
    await tester.tap(_send);
    await rig.pass(tester);
    expect(rig.sent, ['typed']);
    rig.live.draft
      ..dictated = true
      ..text = '/unknown thing';
    await rig.pass(tester);
    await tester.tap(_send);
    await rig.pass(tester);
    expect(_cancel, findsNothing);
    expect(rig.sent.last, '/unknown thing');
  });

  testWidgets('Stop stands beside the mic while the agent works', (
    tester,
  ) async {
    final rig = await open(tester);
    rig.handle.stopAvailable = true;
    rig.show(rig.run([rig.prompt('u0')]));
    await rig.pass(tester);
    expect(tester.getSize(_stop), _small);
    expect(tester.getSize(_voice), _large);
    expect(tester.getRect(_stop).right, lessThan(tester.getRect(_voice).left));
    await listen(rig, tester);
    expect(_stop, findsNothing);
    await hear(rig, tester, 'and more');
    expect(_stop, findsNothing);
    expect(tester.getSize(_send), _large);
  });

  testWidgets('where nothing dictates it is only Send', (tester) async {
    final rig = await open(tester, dictates: false);
    expect(_mic, findsNothing);
    expect(tester.getSize(_send), _large);
    await tester.enterText(_field, 'typed');
    await rig.pass(tester);
    await tester.tap(_send);
    await rig.pass(tester);
    expect(rig.sent, ['typed']);
  });

  testWidgets('the composer is as before without the mode or the choice', (
    tester,
  ) async {
    final rig = await open(tester);
    final actions = find.byKey(const ValueKey('composer-large-actions'));
    expect(actions, findsOneWidget);
    // A dictation lives through the change.
    await listen(rig, tester);
    rig.voice.update(rig.voice.settings.copyWith(largeMic: false));
    await rig.pass(tester);
    expect(actions, findsNothing);
    expect(tester.getSize(_voice), _small);
    expect(rig.dictation.cancels, 0);
    rig.dictation.words!('still here', false);
    await rig.pass(tester);
    expect(rig.live.draft.text, 'still here');
    // Its second tap only stops, as everywhere else.
    await tester.tap(_mic);
    await hear(rig, tester, 'still here');
    await rig.pass(tester, const Duration(seconds: 4));
    expect(rig.sent, isEmpty);
    expect(find.byIcon(Symbols.close), findsNothing);
  });

  for (final (size, locale) in [
    (const Size(360, 640), const Locale('en')),
    (const Size(640, 360), const Locale('en')),
    (const Size(360, 640), const Locale('ar')),
  ]) {
    testWidgets('fits $size with large text in $locale', (tester) async {
      final rig = await open(tester, size: size, textScale: 2, locale: locale);
      await listen(rig, tester);
      rig.dictation.words!(List.filled(40, 'word').join(' '), false);
      await rig.pass(tester);
      expect(tester.takeException(), isNull);
      final screen = Offset.zero & size;
      expect(screen.contains(tester.getCenter(_mic)), isTrue);
      await tester.tap(_mic);
      await hear(rig, tester, 'done');
      expect(tester.takeException(), isNull);
      expect(screen.contains(tester.getCenter(_cancel)), isTrue);
      await tester.tap(_cancel);
      await rig.pass(tester);
      rig.handle.stopAvailable = true;
      rig.live.draft.clear();
      rig.show(rig.run([rig.prompt('u0')]));
      await rig.pass(tester);
      expect(tester.takeException(), isNull);
      expect(screen.contains(tester.getCenter(_stop)), isTrue);
    });
  }
}
