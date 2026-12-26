import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../shared/voice/nvidia_tts_models.dart';
import '../../shared/voice/read_aloud.dart';
import 'gemini_voice_io.dart';
import 'nvidia_grpc_io.dart' show NvidiaConnect;
import 'nvidia_tts_io.dart';
import 'openrouter_voice_io.dart';

/// The cloud providers' speech over HTTPS (#541): OpenAI-compatible
/// servers, ElevenLabs, NVIDIA Speech NIM, Gemini and OpenRouter. Keys go only in the headers
/// each provider expects; errors carry a status, never text or keys.
final class CloudSpeech implements SpeechSynthesizer, SpeechModelLister {
  CloudSpeech(
    this.provider, {
    HttpClient Function()? client,
    NvidiaConnect? nvidia,
  }) : _client = client ?? HttpClient.new,
       _nvidia = NvidiaTts(connect: nvidia);

  final SpeechProvider provider;
  final HttpClient Function() _client;
  final NvidiaTts _nvidia;
  late final _gemini = GeminiVoice(http: _client);
  late final _openRouter = OpenRouterVoice(http: _client);

  static const _connect = Duration(seconds: 10);
  static const _total = Duration(seconds: 45);
  static const _maxAudio = 16 * 1024 * 1024;

  static const defaultBase = speechDefaultBase;
  static const defaultModel = {
    SpeechProvider.openAi: 'gpt-4o-mini-tts',
    SpeechProvider.elevenLabs: 'eleven_multilingual_v2',
  };
  static const defaultVoice = {
    SpeechProvider.openAi: 'alloy',
    SpeechProvider.elevenLabs: '21m00Tcm4TlvDq8ikWAM',
  };

  /// The provider's route under [base], whether or not [base] ends in /v1.
  static Uri endpoint(String base, String path) {
    var root = base.trim();
    while (root.endsWith('/')) {
      root = root.substring(0, root.length - 1);
    }
    if (!root.endsWith('/v1')) root = '$root/v1';
    return Uri.parse('$root$path');
  }

  Uri _base(ReadAloudSettings settings, String path) {
    final base = settings.baseUrl ?? defaultBase[provider];
    if (base == null) throw const SpeechException(SpeechFailure.notConfigured);
    final Uri uri;
    try {
      uri = endpoint(base, path);
    } on FormatException {
      throw const SpeechException(SpeechFailure.notConfigured, 'address');
    }
    // Text and keys never travel in the clear beyond the local network.
    if (uri.host.isEmpty || !speechAddressSecure(uri)) {
      throw const SpeechException(SpeechFailure.notConfigured, 'address');
    }
    return uri;
  }

  /// Only a NIM of one's own may take no key.
  void _needKey(ReadAloudSettings settings, String? key) {
    if ((key == null || key.isEmpty) &&
        (provider != SpeechProvider.nim ||
            nvidiaHostedModel(settings) != null)) {
      throw const SpeechException(SpeechFailure.notConfigured);
    }
  }

  @override
  Future<SpeechAudio> synthesize(
    SpeechRequest request,
    SpeechCancel cancel,
  ) async {
    final text = request.text;
    // Longer text is refused rather than cut.
    if (text.runes.length > speechLongest[provider]!) {
      throw const SpeechException(SpeechFailure.tooLong);
    }
    final key = request.apiKey;
    final settings = request.settings;
    _needKey(settings, key);
    switch (provider) {
      case SpeechProvider.gemini:
        return _gemini.synthesize(request, cancel);
      case SpeechProvider.openRouter:
        return _openRouter.synthesize(request, cancel);
      case SpeechProvider.openAi:
        final body = utf8.encode(
          jsonEncode({
            'model': settings.model ?? defaultModel[provider],
            'input': text,
            'voice': settings.voice ?? defaultVoice[provider],
            'response_format': 'mp3',
            // 0.0–1.0, normal at 0.5: 0.5x to 2x.
            'speed': 0.5 * pow(4, settings.rate),
          }),
        );
        final bytes = await _send(
          'POST',
          _base(settings, '/audio/speech'),
          headers: {
            'authorization': 'Bearer $key',
            'content-type': 'application/json',
          },
          body: body,
          cancel: cancel,
        );
        return SpeechAudio(bytes, 'audio/mpeg');
      case SpeechProvider.elevenLabs:
        final voice = settings.voice ?? defaultVoice[provider]!;
        final uri = _base(
          settings,
          '/text-to-speech/${Uri.encodeComponent(voice)}',
        ).replace(queryParameters: {'output_format': 'mp3_44100_128'});
        final bytes = await _send(
          'POST',
          uri,
          headers: {'xi-api-key': key!, 'content-type': 'application/json'},
          body: utf8.encode(
            jsonEncode({
              'text': text,
              'model_id': settings.model ?? defaultModel[provider],
              // ElevenLabs takes 0.7–1.2.
              'voice_settings': {'speed': 0.7 + 0.5 * settings.rate},
            }),
          ),
          cancel: cancel,
        );
        return SpeechAudio(bytes, 'audio/mpeg');
      case SpeechProvider.nim:
        final hosted = nvidiaHostedModel(settings);
        if (hosted == nvidiaChatterbox) {
          return _nvidia.synthesize(request, cancel);
        }
        final boundary = 'codewalk${Random().nextInt(1 << 30)}';
        final fields = {
          'text': text,
          'language': _language(
            settings.voice,
            request.locale,
            hosted: hosted != null,
          ),
          'voice': ?settings.voice,
          // The hosted function is the model.
          if (hosted == null) 'model': ?settings.model,
        };
        final body = StringBuffer();
        fields.forEach((name, value) {
          body
            ..write('--$boundary\r\n')
            ..write('Content-Disposition: form-data; name="$name"\r\n\r\n')
            ..write(value)
            ..write('\r\n');
        });
        body.write('--$boundary--\r\n');
        final bytes = await _send(
          'POST',
          _base(settings, '/audio/synthesize'),
          headers: {
            if (key != null && key.isNotEmpty) 'authorization': 'Bearer $key',
            'content-type': 'multipart/form-data; boundary=$boundary',
          },
          body: utf8.encode(body.toString()),
          cancel: cancel,
          hosted: hosted != null,
        );
        return SpeechAudio(bytes, 'audio/wav');
      case SpeechProvider.edge || SpeechProvider.system:
        throw const SpeechException(SpeechFailure.unavailable);
    }
  }

  /// A NIM voice names its language (`Magpie-Multilingual.PT-BR.Aria`, or
  /// `English-US.Female-1` in the older ones); otherwise the app's, as Magpie
  /// takes it, then English, or a BCP 47 tag with a region for a server of
  /// one's own.
  static String _language(
    String? voice,
    String locale, {
    required bool hosted,
  }) {
    final known = {
      'English-US': 'en-US',
      'Spanish-US': 'es-US',
      'German-DE': 'de-DE',
      'French-FR': 'fr-FR',
      'Italian-IT': 'it-IT',
      'Mandarin-CN': 'zh-CN',
    };
    for (final entry in known.entries) {
      if (voice?.startsWith(entry.key) ?? false) return entry.value;
    }
    final named = nvidiaVoiceLocale(voice ?? '');
    if (named != null) return named;
    const magpie = {
      'ar': 'ar-XA',
      'de': 'de-DE',
      'en': 'en-US',
      'es': 'es-US',
      'fr': 'fr-FR',
      'hi': 'hi-IN',
      'it': 'it-IT',
      'ja': 'ja-JP',
      'ko': 'ko-KR',
      'pt': 'pt-BR',
      'vi': 'vi-VN',
      'zh': 'zh-CN',
    };
    return magpie[locale.split('-').first.toLowerCase()] ??
        (!hosted && locale.contains('-') ? locale : 'en-US');
  }

  @override
  Future<List<({String id, String label})>> models(
    SpeechRequest request,
  ) async {
    if (provider == SpeechProvider.openRouter) return _openRouter.speaking();
    if (nvidiaHostedModel(request.settings) != null) {
      return [for (final m in nvidiaTtsModels) (id: m.id, label: m.label)];
    }
    if (provider != SpeechProvider.gemini) return const [];
    _needKey(request.settings, request.apiKey);
    return _gemini.models(request.apiKey!, speech: true);
  }

  @override
  Future<SpeechModelTraits?> traits(SpeechRequest request) async =>
      provider == SpeechProvider.openRouter
      ? _openRouter.traits(request.settings)
      : null;

  @override
  Future<List<SpeechVoice>> voices(SpeechRequest request) async {
    final settings = request.settings;
    final key = request.apiKey;
    switch (provider) {
      case SpeechProvider.elevenLabs:
        if (key == null || key.isEmpty) {
          throw const SpeechException(SpeechFailure.notConfigured);
        }
        final bytes = await _send(
          'GET',
          _base(settings, '/voices'),
          headers: {'xi-api-key': key},
          cancel: SpeechCancel(),
        );
        final list = _object(bytes)['voices'];
        if (list is! List) {
          throw const SpeechException(SpeechFailure.rejected, 'answer');
        }
        return [
          for (final voice in list)
            if (voice is Map &&
                voice['voice_id'] is String &&
                voice['name'] is String)
              SpeechVoice(
                id: voice['voice_id'] as String,
                label: voice['name'] as String,
              ),
        ];
      case SpeechProvider.nim:
        _needKey(settings, key);
        final hosted = nvidiaHostedModel(settings);
        if (hosted == nvidiaChatterbox) return _listed(_nvidia.voices(key!));
        final bytes = await _send(
          'GET',
          _base(settings, '/audio/list_voices'),
          headers: {
            if (key != null && key.isNotEmpty) 'authorization': 'Bearer $key',
          },
          cancel: SpeechCancel(),
          hosted: hosted != null,
        );
        final json = _object(bytes);
        final voices = [
          for (final entry in json.entries)
            if (entry.value case {'voices': final List list})
              for (final voice in list)
                if (voice is String)
                  SpeechVoice(
                    id: voice,
                    label: voice,
                    // Its own, where all the languages come as one entry.
                    locale: nvidiaVoiceLocale(voice) ?? entry.key as String?,
                  ),
        ];
        return hosted == null ? voices : _listed(Future.value(voices));
      case SpeechProvider.gemini:
        return GeminiVoice.voices;
      case SpeechProvider.openRouter:
        return _openRouter.voices(settings);
      case SpeechProvider.openAi:
        return [
          for (final voice in const [
            'alloy',
            'ash',
            'ballad',
            'coral',
            'echo',
            'fable',
            'nova',
            'onyx',
            'sage',
            'shimmer',
          ])
            SpeechVoice(id: voice, label: voice),
        ];
      case SpeechProvider.edge || SpeechProvider.system:
        return const [];
    }
  }

  /// The JSON object a list of voices comes as.
  static Map<Object?, Object?> _object(List<int> bytes) {
    try {
      if (jsonDecode(utf8.decode(bytes))
          case final Map<Object?, Object?> json) {
        return json;
      }
    } on FormatException {
      // Something that is not the API answered.
    }
    throw const SpeechException(SpeechFailure.rejected, 'answer');
  }

  /// A hosted model always has voices, so an empty list is a failed one.
  static Future<List<SpeechVoice>> _listed(
    Future<List<SpeechVoice>> asked,
  ) async {
    final voices = await asked;
    if (voices.isNotEmpty) return voices;
    throw const SpeechException(SpeechFailure.rejected, 'answer');
  }

  /// With [hosted], a refusal is read as NVIDIA's own functions mean it.
  Future<Uint8List> _send(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    List<int>? body,
    required SpeechCancel cancel,
    bool hosted = false,
  }) async {
    try {
      return await send(
        _client(),
        method,
        uri,
        headers: headers,
        body: body,
        cancel: cancel,
      );
    } on SpeechException catch (error) {
      final status = error.status;
      if (!hosted || status == null) rethrow;
      throw SpeechException(nvidiaHttpFailure(status), error.detail, status);
    }
  }

  /// One bounded exchange with a voice service, on a [client] closed after
  /// it: no redirect, one deadline, and failures without the service's text,
  /// which only [refused] sees, for a bad request (400) alone, to tell what
  /// that status does not.
  static Future<Uint8List> send(
    HttpClient client,
    String method,
    Uri uri, {
    required Map<String, String> headers,
    List<int>? body,
    required SpeechCancel cancel,
    Duration total = _total,
    int maxBytes = _maxAudio,
    SpeechFailure? Function(String body)? refused,
    void Function(String? type)? onType,
  }) async {
    client.connectionTimeout = _connect;
    // A stop drops the connection at once.
    final forget = cancel.onCancel(() => client.close(force: true));
    try {
      // One deadline for the whole exchange, the body included.
      return await _exchange(
        client,
        method,
        uri,
        headers: headers,
        body: body,
        cancel: cancel,
        maxBytes: maxBytes,
        refused: refused,
        onType: onType,
      ).timeout(total);
    } on SpeechException {
      rethrow;
    } on TimeoutException {
      throw const SpeechException(SpeechFailure.offline, 'timeout');
    } on SocketException {
      throw const SpeechException(SpeechFailure.offline);
    } on HandshakeException {
      throw const SpeechException(SpeechFailure.offline, 'TLS');
    } on HttpException {
      throw const SpeechException(SpeechFailure.offline);
    } finally {
      forget();
      client.close(force: true);
    }
  }

  /// The start of a refusal's body, or what came of it: the status counts
  /// even when the body does not arrive.
  static Future<String> _refusal(HttpClientResponse response) async {
    final body = BytesBuilder(copy: false);
    try {
      await for (final chunk in response.timeout(const Duration(seconds: 5))) {
        body.add(chunk);
        if (body.length > 64 * 1024) break;
      }
    } on Exception {
      // Told by the status alone.
    }
    return utf8.decode(body.takeBytes(), allowMalformed: true);
  }

  static Future<Uint8List> _exchange(
    HttpClient client,
    String method,
    Uri uri, {
    required Map<String, String> headers,
    List<int>? body,
    required SpeechCancel cancel,
    required int maxBytes,
    SpeechFailure? Function(String body)? refused,
    void Function(String? type)? onType,
  }) async {
    final request = await client.openUrl(method, uri);
    // A key is for this host only: never follow a redirect with it.
    request.followRedirects = false;
    headers.forEach(request.headers.set);
    if (body != null) request.add(body);
    final response = await request.close();
    if (cancel.cancelled) {
      throw const SpeechException(SpeechFailure.unavailable, 'cancelled');
    }
    final status = response.statusCode;
    if (status < 200 || status >= 300) {
      // The connection closes with the client; its body is read only where the
      // service says there what its status does not.
      final told = refused != null && status == 400
          ? refused(await _refusal(response))
          : null;
      throw SpeechException(
        told ??
            switch (status) {
              401 || 403 => SpeechFailure.unauthorized,
              429 => SpeechFailure.rateLimited,
              413 => SpeechFailure.tooLong,
              _ => SpeechFailure.rejected,
            },
        'HTTP $status',
        status,
      );
    }
    onType?.call(response.headers.value(HttpHeaders.contentTypeHeader));
    final out = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (cancel.cancelled) {
        throw const SpeechException(SpeechFailure.unavailable, 'cancelled');
      }
      out.add(chunk);
      if (out.length > maxBytes) {
        throw const SpeechException(SpeechFailure.tooLong, 'audio');
      }
    }
    final bytes = out.takeBytes();
    if (bytes.isEmpty) {
      // What is only read is a list, never audio.
      throw method == 'GET'
          ? const SpeechException(SpeechFailure.rejected, 'answer')
          : const SpeechException(SpeechFailure.noAudio);
    }
    return bytes;
  }
}
