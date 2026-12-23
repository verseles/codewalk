import '../l10n/generated/v2_localizations.dart';

/// What the car and voice mode tells the agent (#667), in the user's own
/// words: how to answer while it is on, and that it is over.
enum VoiceInstruction { on, off }

String voiceInstructionText(
  VoiceInstruction instruction,
  V2Localizations l10n,
) => switch (instruction) {
  VoiceInstruction.on => l10n.voiceModeInstructionOn,
  VoiceInstruction.off => l10n.voiceModeInstructionOff,
};

/// Every wording this app sends, in all its languages: the text itself tells
/// an instruction from what the user wrote, so a message says nothing the
/// user cannot see.
final _known = <String, VoiceInstruction>{
  for (final locale in V2Localizations.supportedLocales)
    for (final instruction in VoiceInstruction.values)
      voiceInstructionText(instruction, lookupV2Localizations(locale)):
          instruction,
};

/// The user's words in [text], and the instruction that ends it, if any.
/// The words are empty for a message that is only one.
({String text, VoiceInstruction? instruction}) splitVoiceInstruction(
  String text,
) {
  final end = text.trimRight();
  if (_known[end.trimLeft()] case final alone?) {
    return (text: '', instruction: alone);
  }
  for (final MapEntry(key: known, :value) in _known.entries) {
    if (end.endsWith('\n\n$known')) {
      return (
        text: end.substring(0, end.length - known.length - 2),
        instruction: value,
      );
    }
  }
  return (text: text, instruction: null);
}

/// [text] ending with [instruction], once, in place of any other: a last
/// paragraph, so mentions keep their places and a title its first words.
String withVoiceInstruction(
  String text,
  VoiceInstruction instruction,
  V2Localizations l10n,
) {
  final split = splitVoiceInstruction(text);
  if (split.instruction == instruction) return text;
  final note = voiceInstructionText(instruction, l10n);
  return split.text.trim().isEmpty ? note : '${split.text}\n\n$note';
}
