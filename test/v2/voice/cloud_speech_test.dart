import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/voice/cloud_speech_io.dart';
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
      final body = await utf8.decodeStream(request);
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
}
