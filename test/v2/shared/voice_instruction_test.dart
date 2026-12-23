import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/dictation_mark.dart';
import 'package:codewalk/shared/sessions/voice_instruction.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

// #667: what the car and voice mode adds to the user's words.
void main() {
  final en = lookupV2Localizations(const Locale('en'));

  for (final locale in V2Localizations.supportedLocales) {
    test('$locale is told apart from the words, whatever the app speaks', () {
      final l10n = lookupV2Localizations(locale);
      for (final instruction in VoiceInstruction.values) {
        final text = withVoiceInstruction('Fix it.', instruction, l10n);
        expect(text, 'Fix it.\n\n${voiceInstructionText(instruction, l10n)}');
        expect(splitVoiceInstruction(text), (
          text: 'Fix it.',
          instruction: instruction,
        ));
        // Said once, in the first language.
        expect(withVoiceInstruction(text, instruction, en), text);
        final alone = withVoiceInstruction('', instruction, l10n);
        expect(splitVoiceInstruction(alone), (
          text: '',
          instruction: instruction,
        ));
        // Nothing a harness could take for a command.
        expect(slashLike(alone), isFalse);
      }
    });
  }

  test('the other instruction takes its place', () {
    final on = withVoiceInstruction('Hi', VoiceInstruction.on, en);
    expect(
      withVoiceInstruction(on, VoiceInstruction.off, en),
      'Hi\n\n${en.voiceModeInstructionOff}',
    );
  });

  test('words that only look like it stay', () {
    for (final text in [
      'Voice mode on: explain it',
      '${en.voiceModeInstructionOff} And more.',
      'inline ${en.voiceModeInstructionOff}',
      '',
    ]) {
      expect(splitVoiceInstruction(text), (text: text, instruction: null));
    }
  });

  test('a dictated prompt goes back to the field as the user said it', () {
    final mention = MentionRef(
      id: 'm',
      kind: const OpenValue.known(MentionKind.file),
      label: 'a.dart',
      target: 'a.dart',
      start: 4,
      end: 11,
    );
    final marked = markDictated('see @a.dart', [mention]);
    final sent = withVoiceInstruction(marked.text, VoiceInstruction.on, en);
    expect(sent, startsWith(dictationMark));
    final back = splitDictated(sent, marked.mentions);
    expect(back.text, 'see @a.dart');
    expect(back.dictated, isTrue);
    expect(back.mentions.single.start, 4);
    expect(splitDictated(en.voiceModeInstructionOn).text, isEmpty);
  });
}
