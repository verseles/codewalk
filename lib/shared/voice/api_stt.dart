import 'package:flutter/foundation.dart' show mapEquals;

import 'read_aloud.dart' show speechAddressSecure;

/// A speech-to-text service the mic can send its recording to (#639).
enum SttApiService {
  openAi('OpenAI', 'https://api.openai.com', 'gpt-transcribe'),
  groq('Groq', 'https://api.groq.com/openai', 'whisper-large-v3-turbo'),

  /// NVIDIA's hosted models, over gRPC: only a few have an HTTP route.
  nvidia(
    'NVIDIA',
    'https://grpc.nvcf.nvidia.com',
    'parakeet-1_1b-rnnt-multilingual-asr',
  ),

  /// Google's Gemini API (#707).
  gemini(
    'Google Gemini',
    'https://generativelanguage.googleapis.com',
    'gemini-transcribe-1',
  ),

  /// The transcription models of many makers, some of them free (#708).
  openRouter(
    'OpenRouter',
    'https://openrouter.ai/api',
    'fish-audio/transcribe-2-pro:free',
  ),

  /// Any server with the OpenAI `/v1/audio/transcriptions` route.
  custom(null, null, 'whisper-1');

  const SttApiService(this.brand, this.address, this.model);

  /// The service's own name; null for the user's server.
  final String? brand;

  /// Where it is, when that is fixed.
  final String? address;

  /// The model asked for, when the user names none.
  final String model;

  /// Whether the user picks one of the service's own models.
  bool get choosesModel =>
      this == nvidia || this == gemini || this == openRouter;

  /// Whether it lists them only for a key.
  bool get listsForKey => this == gemini;
}

/// A model that a service offers, by the name the service gives it.
typedef SttApiModel = ({String id, String label});

/// Asks a service, with the key saved for it, for its models.
typedef SttModelLister =
    Future<List<SttApiModel>> Function(SttApiSettings settings, String? key);

/// NVIDIA's hosted models that take a whole recording, with the function each
/// is called by and the language it is asked for (#706). NVIDIA has no list
/// that a key of build.nvidia.com can read, so this one is from its model pages
/// of 2026-12-25; the ones it was retiring or that only stream are left out.
const nvidiaSttModels =
    <({String id, String label, String function, String language})>[
      (
        id: 'parakeet-1_1b-rnnt-multilingual-asr',
        label: 'Parakeet RNNT 1.1B multilingual',
        function: '71203149-d3b7-4460-8231-1be2543a1fca',
        // Any of its languages.
        language: 'multi',
      ),
      (
        id: 'parakeet-tdt-0_6b',
        label: 'Parakeet TDT 0.6B v3 (25 European languages)',
        function: '2b940e91-a70e-4483-a958-d50408b96589',
        // It tells the language by itself; this is the one its page sends.
        language: 'en-GB',
      ),
      (
        id: 'parakeet-tdt-0_6b-v2',
        label: 'Parakeet TDT 0.6B v2 (en-US)',
        function: 'd3fe9151-442b-4204-a70d-5fcc597fd610',
        language: 'en-US',
      ),
      (
        id: 'parakeet-ctc-1_1b-asr',
        label: 'Parakeet CTC 1.1B (en-US)',
        function: '1598d209-5e27-4d3c-8079-4751568b1081',
        language: 'en-US',
      ),
      (
        id: 'parakeet-ctc-0_6b-asr',
        label: 'Parakeet CTC 0.6B (en-US)',
        function: 'd8dd4e9b-fbf5-4fb0-9dba-8cf436c8d965',
        language: 'en-US',
      ),
      (
        id: 'parakeet-ctc-0_6b-es',
        label: 'Parakeet CTC 0.6B (es-US)',
        function: 'a9eeee8f-b509-4712-b19d-194361fa5f31',
        language: 'es-US',
      ),
      (
        id: 'parakeet-ctc-0_6b-vi',
        label: 'Parakeet CTC 0.6B (vi-VN)',
        function: 'f3dff2bb-99f9-403d-a5f1-f574a757deb0',
        language: 'vi-VN',
      ),
      (
        id: 'parakeet-ctc-0_6b-zh-cn',
        label: 'Parakeet CTC 0.6B (zh-CN)',
        function: '9add5ef7-322e-47e0-ad7a-5653fb8d259b',
        language: 'zh-CN',
      ),
      (
        id: 'parakeet-ctc-0_6b-zh-tw',
        label: 'Parakeet CTC 0.6B (zh-TW)',
        function: '8473f56d-51ef-473c-bb26-efd4f5def2bf',
        language: 'zh-TW',
      ),
      (
        id: 'conformer-ctc-asr',
        label: 'Conformer CTC (es-US)',
        function: '50124cf2-fb60-4a8c-9d25-d85b85199526',
        language: 'es-US',
      ),
    ];

/// Which service the mic uses and, for the user's own server, where it is.
/// The key is never part of it: it lives in the device's secure storage.
final class SttApiSettings {
  const SttApiSettings({
    this.service = SttApiService.openAi,
    this.baseUrl,
    this.model,
    this.models = const {},
  });

  final SttApiService service;

  /// The custom server's address and model; other services ignore both.
  final String? baseUrl;
  final String? model;

  /// The model picked in each service that has several, by the service's name,
  /// so a look at another one forgets nothing.
  final Map<String, String> models;

  SttApiSettings withService(SttApiService next) => SttApiSettings(
    service: next,
    baseUrl: baseUrl,
    model: model,
    models: models,
  );

  /// The same with [id] picked in the service shown.
  SttApiSettings withModel(String id) => SttApiSettings(
    service: service,
    baseUrl: baseUrl,
    model: model,
    models: {...models, service.name: id},
  );

  String? get address => service.address ?? baseUrl;

  /// The service's address, or null while it is missing, unreadable, or one
  /// that would carry the voice and the key in the clear.
  Uri? get uri {
    final uri = Uri.tryParse(address?.trim() ?? '');
    return uri == null || uri.host.isEmpty || !speechAddressSecure(uri)
        ? null
        : uri;
  }

  /// The model asked for: the one picked, unless this version no longer has it.
  String get modelId {
    final picked = service == SttApiService.custom
        ? model
        : models[service.name];
    return picked == null ||
            service == SttApiService.nvidia &&
                !nvidiaSttModels.any((m) => m.id == picked)
        ? service.model
        : picked;
  }

  bool get keyRequired => service != SttApiService.custom;

  /// What a saved key belongs to: its service and the origin it is sent to,
  /// so a key saved for one server never goes to another.
  String? get keyScope => switch (uri) {
    final uri? => 'dictation.${service.name}@${uri.origin}',
    null => null,
  };

  Map<String, Object?> toJson() => {
    'service': service.name,
    'baseUrl': ?baseUrl,
    'model': ?model,
    if (models.isNotEmpty) 'models': models,
  };

  /// Reads [json] tolerantly. A service this build does not know is never
  /// replaced by another one, nor by an address kept from before: it reads as
  /// a server of the user's own with no address, so the mic asks again.
  static SttApiSettings parse(Object? json) {
    const unset = SttApiSettings(service: SttApiService.custom);
    if (json is! Map) return unset;
    final service = SttApiService.values.asNameMap()[json['service']];
    if (service == null) return unset;
    String? text(String key) => switch (json[key]) {
      final String value when value.trim().isNotEmpty => value.trim(),
      _ => null,
    };
    return SttApiSettings(
      service: service,
      baseUrl: text('baseUrl'),
      model: text('model'),
      models: {
        if (json['models'] case final Map<Object?, Object?> models)
          for (final MapEntry(:key, :value) in models.entries)
            if ((key, value) case (
              final String service,
              final String id,
            ) when id.trim().isNotEmpty)
              service: id.trim(),
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SttApiSettings &&
      other.service == service &&
      other.baseUrl == baseUrl &&
      other.model == model &&
      mapEquals(other.models, models);

  @override
  int get hashCode => Object.hash(
    service,
    baseUrl,
    model,
    Object.hashAllUnordered(models.values),
  );
}
