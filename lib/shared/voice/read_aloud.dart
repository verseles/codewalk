import 'dart:convert';
import 'dart:typed_data';

/// Where a message's words are turned into speech (#541).
enum SpeechProvider {
  /// Microsoft Edge's read-aloud voices, through its unofficial protocol;
  /// the default, with no account.
  edge,

  /// The device's own engine (Android, macOS, Windows).
  system,

  /// Any server with the OpenAI `/v1/audio/speech` route.
  openAi,
  elevenLabs,

  /// NVIDIA Speech NIM: the voices NVIDIA hosts, or a deployment of one's own.
  nim,

  /// Google's Gemini API (#707).
  gemini,

  /// The speech models of many makers, some of them free (#708).
  openRouter;

  /// Whether the text leaves the device for a third party.
  bool get cloud => this != system;

  /// Whether it needs an API key the user saves.
  bool get keyed => cloud && this != edge;

  /// Whether the user picks one of the service's own models, at its one
  /// address.
  bool get listsModels => this == gemini || this == openRouter;

  static SpeechProvider? parse(Object? value) =>
      SpeechProvider.values.where((p) => p.name == value).firstOrNull;
}

/// The read-aloud choices, saved together (keys never: they live in the
/// device's secure storage).
final class ReadAloudSettings {
  const ReadAloudSettings({
    this.enabled = true,
    this.provider = SpeechProvider.edge,
    this.voice,
    this.rate = 0.5,
    this.pitch = 1.0,
    this.baseUrl,
    this.model,
    this.testPhrase,
    this.instructions,
  });

  final bool enabled;
  final SpeechProvider provider;

  /// The provider's voice; null for its default (Edge: by locale).
  final String? voice;

  /// 0.0 to 1.0, 0.5 the provider's normal speed.
  final double rate;

  /// 0.5 to 2.0, for the device's engine only.
  final double pitch;
  final String? baseUrl;
  final String? model;
  final String? testPhrase;

  /// How the voice should sound, in words, for the models that take it.
  final String? instructions;

  ReadAloudSettings copyWith({
    bool? enabled,
    SpeechProvider? provider,
    String? voice,
    bool clearVoice = false,
    double? rate,
    double? pitch,
    String? baseUrl,
    bool clearBaseUrl = false,
    String? model,
    bool clearModel = false,
    String? testPhrase,
    bool clearTestPhrase = false,
    String? instructions,
    bool clearInstructions = false,
  }) => ReadAloudSettings(
    enabled: enabled ?? this.enabled,
    provider: provider ?? this.provider,
    voice: clearVoice ? null : voice ?? this.voice,
    rate: rate ?? this.rate,
    pitch: pitch ?? this.pitch,
    baseUrl: clearBaseUrl ? null : baseUrl ?? this.baseUrl,
    model: clearModel ? null : model ?? this.model,
    testPhrase: clearTestPhrase ? null : testPhrase ?? this.testPhrase,
    instructions: clearInstructions ? null : instructions ?? this.instructions,
  );

  Map<String, Object?> toJson() => {
    'v': 1,
    'enabled': enabled,
    'provider': provider.name,
    'voice': ?voice,
    'rate': rate,
    'pitch': pitch,
    'baseUrl': ?baseUrl,
    'model': ?model,
    'testPhrase': ?testPhrase,
    'instructions': ?instructions,
  };

  /// Reads [raw] tolerantly: a field of the wrong type keeps its default,
  /// and malformed JSON gives null.
  static ReadAloudSettings? decode(String? raw) {
    if (raw == null) return null;
    Object? json;
    try {
      json = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (json is! Map) return null;
    final map = json;
    String? text(String key) {
      final value = map[key];
      return value is String && value.trim().isNotEmpty ? value : null;
    }

    double number(String key, double fallback, double min, double max) {
      final value = map[key];
      return value is num && value.isFinite
          ? value.toDouble().clamp(min, max)
          : fallback;
    }

    const defaults = ReadAloudSettings();
    return ReadAloudSettings(
      enabled: json['enabled'] is bool
          ? json['enabled'] as bool
          : defaults.enabled,
      provider: SpeechProvider.parse(json['provider']) ?? defaults.provider,
      voice: text('voice'),
      rate: number('rate', defaults.rate, 0, 1),
      pitch: number('pitch', defaults.pitch, 0.5, 2),
      baseUrl: text('baseUrl'),
      model: text('model'),
      testPhrase: text('testPhrase'),
      instructions: text('instructions'),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ReadAloudSettings &&
      other.enabled == enabled &&
      other.provider == provider &&
      other.voice == voice &&
      other.rate == rate &&
      other.pitch == pitch &&
      other.baseUrl == baseUrl &&
      other.model == model &&
      other.testPhrase == testPhrase &&
      other.instructions == instructions;

  @override
  int get hashCode => Object.hash(
    enabled,
    provider,
    voice,
    rate,
    pitch,
    baseUrl,
    model,
    testPhrase,
    instructions,
  );
}

/// Why a reading failed, each with its own message.
enum SpeechFailure {
  offline,
  unauthorized,

  /// The service answers, but not to this key for this voice (#733).
  noAccess,
  rateLimited,
  tooLong,
  noAudio,
  rejected,
  notConfigured,
  unavailable,

  /// The device refused its sound, as during a call (#667).
  busy,
}

final class SpeechException implements Exception {
  const SpeechException(this.failure, [this.detail, this.status]);
  final SpeechFailure failure;

  /// A status code or a short provider note, never message text or keys.
  final String? detail;

  /// The HTTP status, when one answered.
  final int? status;

  @override
  String toString() =>
      'SpeechException(${failure.name}${detail == null ? '' : ': $detail'})';
}

/// One voice a provider offers.
final class SpeechVoice {
  const SpeechVoice({required this.id, required this.label, this.locale});
  final String id;
  final String label;
  final String? locale;
}

/// Lets a running synthesis know it is no longer wanted.
final class SpeechCancel {
  bool _cancelled = false;
  final _actions = <void Function()>[];
  bool get cancelled => _cancelled;

  /// Runs [action] once this is cancelled, at once if it already is, as a
  /// request that drops its connection; the returned function forgets it,
  /// once the connection is done anyway.
  void Function() onCancel(void Function() action) {
    if (_cancelled) {
      action();
      return () {};
    }
    _actions.add(action);
    return () => _actions.remove(action);
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final action in List.of(_actions)) {
      action();
    }
    _actions.clear();
  }
}

/// Whether a provider's [address] may carry message text and keys: https,
/// or plain http only to this device, the local network or a tailnet.
bool speechAddressSecure(Uri address) {
  if (address.scheme == 'https') return true;
  if (address.scheme != 'http') return false;
  final host = address.host.toLowerCase();
  if (host == 'localhost' ||
      host == '::1' ||
      host.endsWith('.local') ||
      host.endsWith('.ts.net')) {
    return true;
  }
  final parts = host.split('.').map(int.tryParse).toList();
  if (parts.length == 4 &&
      parts.every((part) => part != null && part >= 0 && part <= 255)) {
    final a = parts[0]!;
    final b = parts[1]!;
    return a == 127 ||
        a == 10 ||
        (a == 192 && b == 168) ||
        (a == 172 && b >= 16 && b <= 31) ||
        // Carrier-grade NAT, where tailnets live.
        (a == 100 && b >= 64 && b <= 127);
  }
  // IPv6 unique local and link-local addresses.
  return host.contains(':') &&
      (host.startsWith('fc') ||
          host.startsWith('fd') ||
          host.startsWith('fe80'));
}

/// Audio a provider made, ready to play.
final class SpeechAudio {
  const SpeechAudio(this.bytes, this.mimeType);
  final Uint8List bytes;
  final String mimeType;
}

/// What a request carries to a provider.
final class SpeechRequest {
  const SpeechRequest({
    required this.text,
    required this.settings,
    required this.locale,
    this.apiKey,
    this.tail,
  });

  final String text;
  final ReadAloudSettings settings;

  /// The app's language, for a default voice.
  final String locale;
  final String? apiKey;

  /// What a text cut to fit ends with; without it, a longer one is refused.
  final String? tail;
}

/// The longest text each service reads in one message, in characters; the
/// device's engine has no limit.
const speechLongest = {
  // Its 64 KiB at four bytes a character.
  SpeechProvider.edge: 16000,
  SpeechProvider.openAi: 4096,
  SpeechProvider.elevenLabs: 10000,
  // It takes 2,000, but refuses to answer with more than 4 MB, some 95 s.
  SpeechProvider.nim: 1200,
  // What fits the audio of one answer.
  SpeechProvider.gemini: 1200,
  // Some of its models take less, which its catalog says.
  SpeechProvider.openRouter: 4000,
};

/// Voices to ask for in words, as the owner chose them (#708); the models
/// read English best, so they are not translated.
const speechStyles = [
  'Deep natural male',
  'Young articulate male',
  'Deep authoritative male',
  'Smooth relaxed male',
  'Rich mature male',
  'Deep gravelly male',
  'Clear professional male',
  'Warm energetic male',
  'Casual natural male',
  'Youthful easygoing male',
  'Bright expressive female',
  'Warm professional female',
  'Confident natural female',
  'Enthusiastic clear female',
  'Gentle articulate female',
  'Soft nuanced female',
  'Confident conversational female',
  'Wise mature female',
  'Clear educational female',
  'Friendly expressive female',
];

/// Turns text into audio bytes: Edge and the cloud providers.
abstract interface class SpeechSynthesizer {
  Future<SpeechAudio> synthesize(SpeechRequest request, SpeechCancel cancel);
  Future<List<SpeechVoice>> voices(SpeechRequest request);
}

/// The speeds a model takes, 1 being its normal one.
typedef SpeechSpeeds = ({double min, double max});

/// Whether a model has named voices and takes a description of one, and the
/// speeds it takes, if any.
typedef SpeechModelTraits = ({
  bool voices,
  bool instructions,
  SpeechSpeeds? speed,
});

/// A service that lists its models, by id and name.
abstract interface class SpeechModelLister {
  Future<List<({String id, String label})>> models(SpeechRequest request);

  /// What the model in use takes; null when the service does not say.
  Future<SpeechModelTraits?> traits(SpeechRequest request);
}

/// The device's own speech engine; it speaks itself, offline voices only.
abstract interface class NativeSpeechEngine {
  bool get available;
  Future<List<SpeechVoice>> voices();

  /// Opens the platform's speech settings; false when there is no destination.
  Future<bool> openSettings();

  /// Speaks [text] sentence by sentence and completes when it ends, is
  /// stopped or fails. [language] picks a voice when [voice] is null; with
  /// [resume], the same [text] continues from the sentence it stopped at.
  Future<void> speak(
    String text, {
    String? voice,
    String? language,
    required double rate,
    required double pitch,
    bool resume = false,
  });
  Future<void> stop();
}

/// The API keys of the keyed providers, in the device's secure storage.
/// Saved API keys, each for one [speechKeyScope].
abstract interface class SpeechKeyStore {
  Future<String?> read(String scope);
  Future<void> write(String scope, String? key);
}

/// The model a service that lists them reads with when none is picked.
const speechDefaultModel = {
  SpeechProvider.gemini: 'gemini-3.8-flash-lite-tts',
  SpeechProvider.openRouter: 'fish-audio/s3-pro:free',
};

/// The address a service is reached at when none is set.
const speechDefaultBase = {
  SpeechProvider.openAi: 'https://api.openai.com',
  SpeechProvider.elevenLabs: 'https://api.elevenlabs.io',
  // The function of its Magpie TTS Multilingual, which has the routes of a
  // deployment (its page on build.nvidia.com, 2026-12-25).
  SpeechProvider.nim:
      'https://877104f7-e885-42b9-8de8-f6e4c6303969.invocation.api.nvcf.nvidia.com',
  SpeechProvider.gemini: 'https://generativelanguage.googleapis.com',
  SpeechProvider.openRouter: 'https://openrouter.ai/api',
};

/// What a saved key belongs to: its service and the origin it is sent to,
/// so a key saved for one server never goes to another (#541).
String speechKeyScope(SpeechProvider provider, String? baseUrl) {
  final base = baseUrl ?? speechDefaultBase[provider];
  final uri = base == null ? null : Uri.tryParse(base.trim());
  if (uri == null ||
      uri.host.isEmpty ||
      (uri.scheme != 'http' && uri.scheme != 'https')) {
    return provider.name;
  }
  // The origin keeps IPv6 hosts in brackets, so no two origins share one.
  return '${provider.name}@${uri.origin}';
}
