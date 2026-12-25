import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:codewalk/platform/voice/api_speech_dictation_io.dart';
import 'package:codewalk/platform/voice/cloud_speech_io.dart';
import 'package:codewalk/shared/voice/api_stt.dart';
import 'package:codewalk/shared/voice/read_aloud.dart';
import 'package:flutter_test/flutter_test.dart';

final class _RealHttp extends HttpOverrides {}

typedef _Asked = ({String line, String host, HttpHeaders headers, String body});

/// The services as this app asks them, answered by a server on this device
/// whatever the address.
void main() {
  late HttpServer server;
  late List<_Asked> asked;
  late (int, List<int>) answer;

  setUp(() async {
    HttpOverrides.global = _RealHttp();
    asked = [];
    answer = (200, utf8.encode('audio'));
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final body = await const Utf8Decoder(
        allowMalformed: true,
      ).bind(request).join();
      asked.add((
        line: '${request.method} ${request.uri}',
        host: request.headers.host!,
        headers: request.headers,
        body: body,
      ));
      final (status, bytes) = answer;
      request.response
        ..statusCode = status
        ..add(bytes);
      await request.response.close();
    });
  });
  tearDown(() => server.close(force: true));

  CloudSpeech speech(SpeechProvider provider) => CloudSpeech(
    provider,
    client: () =>
        HttpClient()
          ..connectionFactory = (_, _, _) =>
              Socket.startConnect(server.address, server.port),
  );

  SttApiClient dictation() => SttApiClient(
    http: () =>
        HttpClient()
          ..connectionFactory = (_, _, _) =>
              Socket.startConnect(server.address, server.port),
  );

  SpeechRequest request(
    ReadAloudSettings settings, {
    String? key = 'the-key',
    String locale = 'pt-BR',
  }) => SpeechRequest(
    text: 'Olá, mundo',
    settings: settings,
    locale: locale,
    apiKey: key,
  );

  Matcher fails(SpeechFailure failure) => throwsA(
    isA<SpeechException>().having((e) => e.failure, 'failure', failure),
  );

  group('NVIDIA (#706)', () {
    const hosted = ReadAloudSettings(provider: SpeechProvider.nim);

    test('its own address, voices and languages with a key alone', () async {
      final nim = speech(SpeechProvider.nim);
      final audio = await nim.synthesize(request(hosted), SpeechCancel());
      expect(utf8.decode(audio.bytes), 'audio');
      expect(asked.single.line, 'POST /v1/audio/synthesize');
      expect(asked.single.host, endsWith('.invocation.api.nvcf.nvidia.com'));
      expect(asked.single.headers.value('authorization'), 'Bearer the-key');
      String field(String name) => RegExp(
        'name="$name"\r\n\r\n(.*)\r\n',
      ).firstMatch(asked.last.body)![1]!;
      expect((field('text'), field('language')), ('Olá, mundo', 'pt-BR'));
      expect(asked.single.body, isNot(contains('name="voice"')));
      // The voice names the language, whatever the app's.
      for (final (voice, language) in [
        ('Magpie-Multilingual.DE-DE.Aria', 'de-DE'),
        ('Magpie-Multilingual.EN-US.Jason.Happy', 'en-US'),
        ('Italian-IT.Female-1', 'it-IT'),
      ]) {
        await nim.synthesize(
          request(hosted.copyWith(voice: voice)),
          SpeechCancel(),
        );
        expect((field('voice'), field('language')), (voice, language));
      }
      for (final (locale, language) in [
        ('es', 'es-US'),
        ('ar', 'ar-XA'),
        ('ja', 'ja-JP'),
        ('ru', 'en-US'),
        ('ru-RU', 'en-US'),
      ]) {
        await nim.synthesize(request(hosted, locale: locale), SpeechCancel());
        expect(field('language'), language);
      }
      answer = (
        200,
        utf8.encode(
          '{"en-US,pt-BR":{"voices":["Magpie-Multilingual.PT-BR.Aria"]}}',
        ),
      );
      final voices = await nim.voices(request(hosted));
      expect(voices.single.id, 'Magpie-Multilingual.PT-BR.Aria');
      expect(asked.last.line, 'GET /v1/audio/list_voices');
    });

    test('the key is optional only for a server of one\'s own', () async {
      final nim = speech(SpeechProvider.nim);
      await expectLater(
        nim.synthesize(request(hosted, key: null), SpeechCancel()),
        fails(SpeechFailure.notConfigured),
      );
      await expectLater(
        nim.voices(request(hosted, key: null)),
        fails(SpeechFailure.notConfigured),
      );
      await expectLater(
        nim.synthesize(
          request(
            hosted.copyWith(baseUrl: speechDefaultBase[SpeechProvider.nim]),
            key: null,
          ),
          SpeechCancel(),
        ),
        fails(SpeechFailure.notConfigured),
      );
      expect(asked, isEmpty);
      final own = hosted.copyWith(baseUrl: 'http://10.0.0.2:9000');
      await nim.synthesize(request(own, key: null), SpeechCancel());
      expect(asked.single.host, '10.0.0.2');
      expect(asked.single.headers.value('authorization'), isNull);
      await nim.synthesize(
        request(own, key: null, locale: 'ru-RU'),
        SpeechCancel(),
      );
      expect(asked.last.body, contains('ru-RU'));
      // A key saved for one is never read for the other.
      expect(
        speechKeyScope(SpeechProvider.nim, null),
        isNot(speechKeyScope(SpeechProvider.nim, own.baseUrl)),
      );
    });
  });

  group('Gemini (#707)', () {
    const gemini = ReadAloudSettings(provider: SpeechProvider.gemini);
    Object? sent() => jsonDecode(asked.last.body);
    List<int> json(Object? value) => utf8.encode(jsonEncode(value));
    Object? said(List<Object?> parts, {String finish = 'STOP'}) => {
      'candidates': [
        {
          'content': {'parts': parts},
          'finishReason': finish,
        },
      ],
    };
    Object? sound(List<int> bytes, String mime) => {
      'inlineData': {'mimeType': mime, 'data': base64Encode(bytes)},
    };

    test('reads with the default voice, and either kind of audio', () async {
      final speaker = speech(SpeechProvider.gemini);
      final wav = [...utf8.encode('RIFF'), 1, 2, 3, 4];
      answer = (200, json(said([sound(wav, 'audio/wav')])));
      final whole = await speaker.synthesize(request(gemini), SpeechCancel());
      expect(whole.bytes, wav);
      expect(whole.mimeType, 'audio/wav');
      expect(
        asked.single.line,
        'POST /v1beta/models/gemini-3.8-flash-lite-tts:generateContent',
      );
      expect(asked.single.host, 'generativelanguage.googleapis.com');
      expect(asked.single.headers.value('x-goog-api-key'), 'the-key');
      expect(asked.single.headers.value('authorization'), isNull);
      expect(sent(), {
        'contents': [
          {
            'role': 'user',
            'parts': [
              {'text': 'Olá, mundo'},
            ],
          },
        ],
        'generationConfig': {
          'responseModalities': ['AUDIO'],
          'speechConfig': {
            'voiceConfig': {'voice': 'Kore'},
          },
        },
      });
      // An older model takes the voice by another name and sends samples.
      answer = (
        200,
        json(
          said([
            sound([1, 2, 3, 4], 'audio/L16;codec=pcm;rate=16000'),
          ]),
        ),
      );
      final bare = await speaker.synthesize(
        request(
          gemini.copyWith(model: 'gemini-3.1-flash-tts-preview', voice: 'Puck'),
        ),
        SpeechCancel(),
      );
      expect(utf8.decode(bare.bytes.sublist(0, 4)), 'RIFF');
      expect(bare.bytes.sublist(24, 28), [0x80, 0x3e, 0, 0]);
      expect(bare.bytes.sublist(44), [1, 2, 3, 4]);
      expect(asked.last.body, contains('"voiceName":"Puck"'));
    });

    test('a refused key, a block and a cut answer are told apart', () async {
      final speaker = speech(SpeechProvider.gemini);
      Future<void> gives((int, List<int>) next, SpeechFailure failure) async {
        answer = next;
        await expectLater(
          speaker.synthesize(request(gemini), SpeechCancel()),
          fails(failure),
        );
      }

      await expectLater(
        speaker.synthesize(request(gemini, key: null), SpeechCancel()),
        fails(SpeechFailure.notConfigured),
      );
      expect(asked, isEmpty);
      const bad = {
        'error': {
          'details': [
            {'reason': 'API_KEY_INVALID'},
          ],
        },
      };
      await gives((400, json(bad)), SpeechFailure.unauthorized);
      await gives((400, json({})), SpeechFailure.rejected);
      await gives((
        400,
        json({
          'error': {'message': 'the text said API_KEY_INVALID'},
        }),
      ), SpeechFailure.rejected);
      await gives((503, json(bad)), SpeechFailure.rejected);
      await gives((
        200,
        json(
          said([
            {
              'inlineData': {'mimeType': 'audio/wav', 'data': '***'},
            },
          ]),
        ),
      ), SpeechFailure.rejected);
      await gives((
        200,
        json(said([], finish: 'SAFETY')),
      ), SpeechFailure.rejected);
      await gives((429, json({})), SpeechFailure.rateLimited);
      await gives((200, utf8.encode('<html>')), SpeechFailure.rejected);
      await gives((
        200,
        json({
          'promptFeedback': {'blockReason': 'SAFETY'},
        }),
      ), SpeechFailure.rejected);
      await gives((
        200,
        json(said([], finish: 'MAX_TOKENS')),
      ), SpeechFailure.tooLong);
      await gives((200, json(said([]))), SpeechFailure.noAudio);
    });

    test('lists only the models that speak, or that hear', () async {
      Map<String, Object?> model(String id, [String? label]) => {
        'name': 'models/$id',
        'displayName': ?label,
        'supportedGenerationMethods': ['generateContent'],
      };
      answer = (
        200,
        json({
          'models': [
            model('gemini-3.8-flash-tts', 'Gemini 3.8 Flash TTS'),
            model('gemini-3.5-flash-lite'),
            model('gemini-transcribe-1'),
            model('gemini-3-pro-image'),
            model('gemini-nano-banana-3'),
            model('gemini-omni-1.2-flash'),
            model('gemini-decision-1'),
            model('gemma-4'),
            {
              'name': 'models/gemini-live',
              'supportedGenerationMethods': ['bidiGenerateContent'],
            },
          ],
        }),
      );
      expect(await speech(SpeechProvider.gemini).models(request(gemini)), [
        (id: 'gemini-3.8-flash-tts', label: 'Gemini 3.8 Flash TTS'),
      ]);
      expect(asked.single.line, 'GET /v1beta/models?pageSize=1000');
      const settings = SttApiSettings(service: SttApiService.gemini);
      final hears = await dictation().models(settings, 'the-key');
      expect(
        [for (final m in hears) m.id],
        ['gemini-transcribe-1', 'gemini-3.5-flash-lite'],
      );
      expect(asked.last.headers.value('x-goog-api-key'), 'the-key');
    });

    test('dictates with its own model, or a general one', () async {
      final pcm = Uint8List.fromList([1, 0, 2, 0]);
      Future<String> dictate(SttApiSettings settings) =>
          dictation().transcribe(pcm, settings, 'the-key', SpeechCancel());
      const settings = SttApiSettings(service: SttApiService.gemini);
      answer = (
        200,
        json(
          said([
            {
              'audioTranscription': {'text': ' bom dia '},
            },
          ]),
        ),
      );
      expect(await dictate(settings), 'bom dia');
      expect(
        asked.single.line,
        'POST /v1beta/models/gemini-transcribe-1:generateContent',
      );
      expect(asked.single.body, contains('"mode":"VERBATIM"'));
      expect(asked.single.body, isNot(contains('systemInstruction')));
      expect(asked.single.body, contains('"mimeType":"audio/wav"'));
      answer = (
        200,
        json(
          said([
            {'text': 'hmm', 'thought': true},
            {'text': 'boa noite'},
          ]),
        ),
      );
      final general = settings.withModel('gemini-3.5-flash-lite');
      expect(await dictate(general), 'boa noite');
      expect(asked.last.body, contains('verbatim transcript'));
      expect(asked.last.body, contains('"thinkingLevel":"MINIMAL"'));
      await dictate(settings.withModel('gemini-4-neon'));
      expect(asked.last.body, contains('"thinkingLevel":"LOW"'));
      await dictate(settings.withModel('gemini-3.8-flash'));
      expect(asked.last.body, contains('"thinkingLevel":"LOW"'));
      await dictate(settings.withModel('gemini-2.5-flash'));
      expect(asked.last.body, isNot(contains('thinkingLevel')));
      answer = (503, json({}));
      await expectLater(dictate(settings), fails(SpeechFailure.unavailable));
    });
  });

  group('OpenRouter (#708)', () {
    const router = ReadAloudSettings(provider: SpeechProvider.openRouter);
    Map<String, Object?> model(
      String id,
      Map<String, Object?> takes, {
      int? longest,
    }) => {
      'id': id,
      'name': 'Name of $id',
      'input_modalities': [
        {'type': 'text', 'max_characters': ?longest},
      ],
      'output_modalities': [
        {'type': 'speech', 'supported_parameters': takes},
      ],
    };
    Object? one(List<String> values) => {'type': 'enum', 'values': values};
    final catalog = utf8.encode(
      jsonEncode({
        'data': [
          model('a/paid', {
            'voice': one(['alloy', 'nova']),
            'response_format': one(['mp3', 'pcm']),
            'speed': {'type': 'range', 'min': 0.7, 'max': 1.2},
          }),
          model('fish-audio/s3-pro:free', {
            'voice': {'type': 'unknown'},
            'instructions': {'type': 'unknown'},
            'response_format': one(['mp3', 'pcm']),
          }),
          model('heygen/voice:free', {
            'voice': one(['nadine', 'pt-PT-Ana', 'en-Bo']),
            'response_format': one(['pcm']),
          }, longest: 20),
          'junk',
        ],
      }),
    );

    /// Reads with [settings], the catalog answered first.
    Future<(SpeechAudio, Map<Object?, Object?>)> read(
      CloudSpeech speaker,
      ReadAloudSettings settings,
    ) async {
      answer = (200, catalog);
      await speaker.traits(request(settings));
      answer = (200, [1, 2, 3, 4]);
      final audio = await speaker.synthesize(request(settings), SpeechCancel());
      return (audio, jsonDecode(asked.last.body) as Map);
    }

    test('each model is sent only what the catalog says it takes', () async {
      final speaker = speech(SpeechProvider.openRouter);
      const warm = 'Warm energetic male';
      final chosen = router.copyWith(instructions: warm, voice: 'nova');
      var (audio, sent) = await read(speaker, chosen);
      expect(sent, {
        'model': 'fish-audio/s3-pro:free',
        'input': 'Olá, mundo',
        'instructions': warm,
        'response_format': 'mp3',
      });
      expect(audio.mimeType, 'audio/mpeg');
      // The key goes with the text alone, and the catalog is read once.
      expect(
        [for (final a in asked) (a.line, a.headers.value('authorization'))],
        [
          ('GET /api/v1/audio/speech/models', null),
          ('POST /api/v1/audio/speech', 'Bearer the-key'),
        ],
      );
      expect(asked.last.host, 'openrouter.ai');

      (_, sent) = await read(
        speaker,
        chosen.copyWith(model: 'a/paid', rate: 1),
      );
      expect((sent['voice'], sent['speed']), ('nova', 1.2));
      expect(sent.containsKey('instructions'), isFalse);

      // No voice chosen, or one of another model: one of the language; and
      // bare samples become a file.
      (audio, sent) = await read(
        speaker,
        chosen.copyWith(model: 'heygen/voice:free'),
      );
      expect((sent['voice'], sent['response_format']), ('pt-PT-Ana', 'pcm'));
      expect(utf8.decode(audio.bytes.sublist(0, 4)), 'RIFF');
      expect(audio.bytes.sublist(24, 28), [0x44, 0xac, 0, 0]);
      expect(audio.bytes.sublist(44), [1, 2, 3, 4]);
      expect(asked, hasLength(4));
    });

    test('free models first, and what each one takes', () async {
      final speaker = speech(SpeechProvider.openRouter);
      answer = (503, const []);
      await expectLater(
        speaker.models(request(router, key: null)),
        fails(SpeechFailure.rejected),
      );
      // A failed catalog is asked for again.
      answer = (200, catalog);
      final models = await speaker.models(request(router, key: null));
      expect(
        [for (final m in models) m.id],
        ['fish-audio/s3-pro:free', 'heygen/voice:free', 'a/paid'],
      );
      Future<SpeechModelTraits?> traits(String? id) =>
          speaker.traits(request(router.copyWith(model: id)));
      expect(await traits(null), (
        voices: false,
        instructions: true,
        speed: null,
      ));
      expect(await traits('a/paid'), (
        voices: true,
        instructions: false,
        speed: (min: 0.7, max: 1.2),
      ));
      expect(await traits('gone'), isNull);
      final voices = await speaker.voices(
        request(router.copyWith(model: 'heygen/voice:free')),
      );
      expect([for (final v in voices) v.id], ['nadine', 'pt-PT-Ana', 'en-Bo']);
    });

    test('a long answer is cut to the model; a stop ends the wait', () async {
      final speaker = speech(SpeechProvider.openRouter);
      answer = (200, utf8.encode('{"data":[]}'));
      final small = router.copyWith(model: 'heygen/voice:free');
      SpeechRequest long(String? tail) => SpeechRequest(
        text: 'One. Two is here and longer.',
        settings: small,
        locale: 'ja',
        apiKey: 'the-key',
        tail: tail,
      );
      await expectLater(
        speaker.synthesize(long('More.'), SpeechCancel()),
        fails(SpeechFailure.rejected),
      );
      // Stopped while the catalog comes: no text is sent.
      answer = (200, catalog);
      final cancel = SpeechCancel();
      final stopped = speaker.synthesize(long('More.'), cancel);
      cancel.cancel();
      await expectLater(stopped, fails(SpeechFailure.unavailable));
      await speaker.traits(request(small));
      expect(asked.where((a) => a.line.startsWith('POST')), isEmpty);
      answer = (200, [1, 2]);
      await speaker.synthesize(long('More.'), SpeechCancel());
      final sent = jsonDecode(asked.last.body) as Map;
      expect((sent['input'], sent['voice']), ('One.\nMore.', 'en-Bo'));
    });

    test('a model gone, a text too long and no key ask for nothing', () async {
      final speaker = speech(SpeechProvider.openRouter);
      answer = (200, catalog);
      Future<void> refused(
        ReadAloudSettings settings,
        SpeechFailure failure, {
        String? key = 'the-key',
        String text = 'Olá',
      }) => expectLater(
        speaker.synthesize(
          SpeechRequest(
            text: text,
            settings: settings,
            locale: 'pt-BR',
            apiKey: key,
          ),
          SpeechCancel(),
        ),
        fails(failure),
      );
      await refused(router, SpeechFailure.notConfigured, key: null);
      expect(asked, isEmpty);
      await refused(router.copyWith(model: 'gone'), SpeechFailure.rejected);
      await refused(
        router.copyWith(model: 'heygen/voice:free'),
        SpeechFailure.tooLong,
        text: 'a' * 21,
      );
      expect(asked, hasLength(1));
    });

    test('dictates, with the free models first', () async {
      const settings = SttApiSettings(service: SttApiService.openRouter);
      answer = (
        200,
        utf8.encode(
          '{"data":[{"id":"a/paid","name":"A"},'
          '{"id":"m/x:batch","name":"X"},'
          '{"id":"z/one:free","name":"Z (free)"}]}',
        ),
      );
      final models = await dictation().models(settings, 'the-key');
      expect(asked.single.headers.value('authorization'), isNull);
      expect([for (final m in models) m.id], ['z/one:free', 'a/paid']);
      expect(
        asked.single.line,
        'GET /api/v1/models?output_modalities=transcription',
      );
      answer = (200, utf8.encode('{"text":" oi "}'));
      final words = await dictation().transcribe(
        Uint8List.fromList([1, 0]),
        settings,
        'the-key',
        SpeechCancel(),
      );
      expect(words, 'oi');
      expect(asked.last.line, 'POST /api/v1/audio/transcriptions');
      expect(asked.last.headers.value('authorization'), 'Bearer the-key');
      expect(asked.last.body, contains('fish-audio/transcribe-2-pro:free'));
      expect(asked.last.body, isNot(contains('response_format')));
    });
  });
}
