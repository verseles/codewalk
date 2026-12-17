import 'read_aloud.dart' show speechAddressSecure;

/// A speech-to-text service the mic can send its recording to (#639).
enum SttApiService {
  openAi('OpenAI', 'https://api.openai.com', 'gpt-transcribe'),
  groq('Groq', 'https://api.groq.com/openai', 'whisper-large-v3-turbo'),

  /// NVIDIA's hosted Parakeet, over gRPC: it has no HTTP route.
  nvidia('NVIDIA', 'https://grpc.nvcf.nvidia.com', null),

  /// Any server with the OpenAI `/v1/audio/transcriptions` route.
  custom(null, null, 'whisper-1');

  const SttApiService(this.brand, this.address, this.model);

  /// The service's own name; null for the user's server.
  final String? brand;

  /// Where it is, when that is fixed.
  final String? address;

  /// The model asked for, when the user names none.
  final String? model;
}

/// Which service the mic uses and, for the user's own server, where it is.
/// The key is never part of it: it lives in the device's secure storage.
final class SttApiSettings {
  const SttApiSettings({
    this.service = SttApiService.openAi,
    this.baseUrl,
    this.model,
  });

  final SttApiService service;

  /// The custom server's address and model; other services ignore both.
  final String? baseUrl;
  final String? model;

  SttApiSettings withService(SttApiService next) =>
      SttApiSettings(service: next, baseUrl: baseUrl, model: model);

  String? get address => service.address ?? baseUrl;

  /// The service's address, or null while it is missing, unreadable, or one
  /// that would carry the voice and the key in the clear.
  Uri? get uri {
    final uri = Uri.tryParse(address?.trim() ?? '');
    return uri == null || uri.host.isEmpty || !speechAddressSecure(uri)
        ? null
        : uri;
  }

  String? get modelId =>
      service == SttApiService.custom ? model ?? service.model : service.model;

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
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SttApiSettings &&
      other.service == service &&
      other.baseUrl == baseUrl &&
      other.model == model;

  @override
  int get hashCode => Object.hash(service, baseUrl, model);
}
