import 'read_aloud.dart';

/// A text-to-speech model NVIDIA hosts (#733).
final class NvidiaTtsModel {
  const NvidiaTtsModel._({
    required this.id,
    required this.label,
    required this.function,
    required this.prefix,
  });

  final String id;
  final String label;

  /// NVIDIA's id for the hosted model, on its page.
  final String function;

  /// What the names of its voices start with.
  final String prefix;

  bool owns(String voice) => voice.startsWith(prefix);

  /// The voices NVIDIA documents for it, for when its list cannot be read.
  List<SpeechVoice> get voices => [
    for (final (name, locale)
        in identical(this, nvidiaMagpie) ? _magpieVoices : _chatterboxVoices)
      SpeechVoice(id: '$prefix$name', label: '$prefix$name', locale: locale),
  ];
}

/// Answers over HTTP, with the routes of a deployment.
const nvidiaMagpie = NvidiaTtsModel._(
  id: 'magpie-tts-multilingual',
  label: 'Magpie TTS Multilingual',
  function: '877104f7-e885-42b9-8de8-f6e4c6303969',
  prefix: 'Magpie-Multilingual.',
);

/// Documented over gRPC only.
const nvidiaChatterbox = NvidiaTtsModel._(
  id: 'chatterbox-multilingual-tts',
  label: 'Chatterbox Multilingual (Resemble AI)',
  function: 'ddacc747-1269-4fab-bfd9-8f593dead106',
  prefix: 'Chatterbox-Multilingual.',
);

/// The speech models with a hosted function on build.nvidia.com, read on
/// 2026-12-26. Left out: Magpie Zeroshot and Flow, whose pages give none, and
/// FastPitch and RadTTS, retired on 2025-07-30.
const nvidiaTtsModels = [nvidiaMagpie, nvidiaChatterbox];

/// The hosted model [settings] read with, Magpie unless another is picked;
/// null for a server of one's own, which has its own.
NvidiaTtsModel? nvidiaHostedModel(ReadAloudSettings settings) {
  const nim = SpeechProvider.nim;
  if (settings.provider != nim ||
      speechKeyScope(nim, settings.baseUrl) != speechKeyScope(nim, null)) {
    return null;
  }
  return nvidiaTtsModels.where((m) => m.id == settings.model).firstOrNull ??
      nvidiaMagpie;
}

/// The language a voice's name carries, as `pt-BR` in
/// `Magpie-Multilingual.PT-BR.Diego`.
String? nvidiaVoiceLocale(String voice) {
  final named = RegExp(
    r'(?:^|\.)([A-Za-z]{2})-([A-Z]{2})(?:\.|$)',
  ).firstMatch(voice);
  return named == null ? null : '${named[1]!.toLowerCase()}-${named[2]}';
}

// Both lists: "NVIDIA TTS NIM Support Matrix", Available Voices, updated
// 2026-11-30 and read on 2026-12-26:
// https://docs.nvidia.com/nim/speech/latest/reference/support-matrix/tts.html
final _magpieVoices = [
  for (final MapEntry(key: locale, value: names) in _magpieNames.entries)
    for (final name in names.split(' '))
      ('$locale.$name', nvidiaVoiceLocale(locale)),
];

const _magpieNames = {
  'EN-US':
      'Mia Mia.Neutral Mia.Calm Mia.Angry Mia.Sad Jason Jason.Neutral Jason.Calm Jason.Angry Jason.Happy Aria Aria.Neutral Aria.Calm Aria.Angry Aria.Sad Leo Leo.Neutral Leo.Calm Leo.Angry Leo.Sad Sofia Sofia.Neutral Sofia.Calm Sofia.Angry Sofia.Fearful Ray Ray.Neutral Ray.Calm Ray.Angry Ray.Fearful Diego Pascal Isabela Louise',
  'ES-US':
      'Isabela Isabela.Neutral Isabela.Calm Isabela.Sad Isabela.Angry Isabela.Happy Diego Diego.Neutral Diego.Calm Diego.Angry Diego.Happy Diego.PleasantSurprised Ray Jason Leo Pascal Mia Sofia Aria Louise',
  'FR-FR':
      'Louise Pascal Pascal.Neutral Pascal.Calm Pascal.Happy Pascal.Sad Ray Jason Leo Diego Mia Sofia Aria Isabela',
  'DE-DE': 'Pascal Mia Diego Jason Ray Leo Sofia Isabela Aria Louise',
  'ZH-CN': 'HouZhen Siwei Diego Pascal Long Jason Isabela Louise',
  'VI-VN':
      'Long Long.Neutral Long.Calm Long.Sad Jason Louise Pascal Isabela Siwei Ray Sofia Mia Phung',
  'IT-IT': 'Isabela Pascal Diego Jason Ray Leo Mia Sofia Louise',
  'HI-IN':
      'Siwei Leo Sofia Pascal Isabela Aria Louise Diego Long HouZhen Jason',
  'JA-JP': 'HouZhen Louise Isabela Ray Pascal Long Jason Siwei',
  'KO-KR': 'Louise Aria Pascal Diego Ray HouZhen Phung',
  'AR-XA': 'Sofia Ray Jason',
  'PT-BR': 'Diego Louise Isabela',
};

/// One voice for each language.
final _chatterboxVoices = [
  for (final locale in nvidiaChatterboxLocales) ('$locale.Male', locale),
];

const nvidiaChatterboxLocales = [
  'ar-SA',
  'da-DK',
  'de-DE',
  'el-GR',
  'en-US',
  'es-ES',
  'fi-FI',
  'fr-FR',
  'he-IL',
  'hi-IN',
  'it-IT',
  'ja-JP',
  'ko-KR',
  'ms-MY',
  'nl-NL',
  'nb-NO',
  'pl-PL',
  'pt-BR',
  'ru-RU',
  'sv-SE',
  'sw-KE',
  'tr-TR',
  'zh-CN',
];
