import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:codewalk/features/settings/voice_api_section.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/voice/api_speech_dictation_io.dart';
import 'package:codewalk/platform/voice/local_speech_dictation_io.dart';
import 'package:codewalk/platform/voice/nvidia_asr_io.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/voice/api_stt.dart';
import 'package:codewalk/shared/voice/local_stt.dart';
import 'package:codewalk/shared/voice/memory_speech_keys.dart';
import 'package:codewalk/shared/voice/read_aloud.dart';
import 'package:codewalk/shared/voice/speech_dictation.dart';
import 'package:codewalk/shared/voice/stt_model_catalog.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http2/http2.dart';

import '../storage/storage_fakes.dart';

final class _NoModels implements SttModelStore {
  @override
  bool supports(SttModel model) => true;
  @override
  Future<bool> installed(SttModel model) async => false;
  @override
  Future<void> install(
    SttModel model, {
    void Function(int received, int total)? onProgress,
  }) async {}
  @override
  void cancel() {}
  @override
  Future<void> remove(SttModel model) async {}
  @override
  String directory(SttModel model) => '/models/${model.id}';
  @override
  Future<String?> recorder() async => 'pw-record';
  @override
  Future<bool> fits(SttModel model) async => true;
}

final class _Recorder implements SttRecorder {
  // Closed with the test.
  // ignore: close_sinks
  final audio = StreamController<Uint8List>();
  int opens = 0, closes = 0, sampleRate = 16000;

  @override
  Future<SttCapture> open({required bool Function() abandoned}) async {
    opens++;
    return SttCapture(audio.stream, () async => closes++)
      ..sampleRate = sampleRate;
  }
}

final class _Client extends SttApiClient {
  final sent = <(int, SttApiSettings, String?)>[];
  Object answer = 'hello there';
  Completer<void>? waiting;
  SpeechCancel? cancel;

  @override
  Future<String> transcribe(
    Uint8List pcm,
    SttApiSettings settings,
    String? key,
    SpeechCancel cancel,
  ) async {
    this.cancel = cancel;
    sent.add((pcm.length, settings, key));
    await waiting?.future;
    if (answer case final String words) return words;
    throw answer;
  }
}

/// [milliseconds] of a loud 16 kHz square wave.
Uint8List _sound(int milliseconds, {int rate = 16000}) {
  final out = ByteData(milliseconds * rate ~/ 1000 * 2);
  for (var i = 0; i < out.lengthInBytes; i += 2) {
    out.setInt16(i, i % 80 < 40 ? 8000 : -8000, Endian.little);
  }
  return out.buffer.asUint8List();
}

Matcher _fails(SpeechFailure failure) => throwsA(
  isA<SpeechException>().having((e) => e.failure, 'failure', failure),
);

Uint8List _hex(String value) => Uint8List.fromList([
  for (var i = 0; i < value.length; i += 2)
    int.parse(value.substring(i, i + 2), radix: 16),
]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  LocalSttController controller({
    SttApiSettings? api,
    MemorySpeechKeys? keys,
    V2MetadataStore? metadata,
  }) {
    final c = LocalSttController(
      _NoModels(),
      keys: keys,
      metadata: metadata,
      deviceLocales: () => const [],
    );
    if (api != null) unawaited(c.chooseApi(api));
    return c;
  }

  group('the settings', () {
    test('a custom address is encrypted, or near', () {
      Uri? uri(String? address) =>
          SttApiSettings(service: SttApiService.custom, baseUrl: address).uri;
      expect(uri('https://stt.example.com/v1'), isNotNull);
      expect(uri('http://localhost:9000'), isNotNull);
      expect(uri('http://192.168.1.5:9000'), isNotNull);
      for (final bad in [
        null,
        '',
        'stt',
        'http://stt.example.com',
        'ftp://a',
      ]) {
        expect(uri(bad), isNull, reason: '$bad');
      }
    });

    test('a key belongs to one service and origin', () {
      String? scope(SttApiService service, [String? address]) =>
          SttApiSettings(service: service, baseUrl: address).keyScope;
      expect({
        scope(SttApiService.openAi),
        scope(SttApiService.groq),
        scope(SttApiService.nvidia),
        scope(SttApiService.custom, 'https://api.openai.com'),
        scope(SttApiService.custom, 'https://a.example.com/v1'),
        scope(SttApiService.custom, 'https://a.example.com:8443/v1'),
      }, hasLength(6));
      // A fixed service never takes the custom address.
      expect(
        scope(SttApiService.openAi, 'https://evil.example.com'),
        scope(SttApiService.openAi),
      );
    });

    test('a model this version does not have is the default (#706)', () {
      String id(Object? json) => SttApiSettings.parse(json).modelId;
      const own = 'parakeet-1_1b-rnnt-multilingual-asr';
      expect(id({'service': 'nvidia'}), own);
      expect(
        id({
          'service': 'nvidia',
          'models': {'nvidia': 'gone'},
        }),
        own,
      );
      expect(
        id({
          'service': 'nvidia',
          'models': {'nvidia': ' conformer-ctc-asr ', 'groq': 3},
        }),
        'conformer-ctc-asr',
      );
    });

    test('the choice and the service are kept, the key apart', () async {
      final metadata = V2MetadataStore(backend: FakeMetadataBackend());
      final keys = MemorySpeechKeys();
      final c = controller(metadata: metadata, keys: keys);
      await c.choose(SttChoice.api);
      await c.chooseApi(const SttApiSettings(service: SttApiService.groq));
      expect(c.apiKeySaved, isFalse);
      expect(await c.saveApiKey('gsk-secret'), isTrue);
      expect(c.apiKeySaved, isTrue);
      final stored = await metadata.read(LocalSttController.settingsKey);
      expect('$stored', isNot(contains('secret')));

      final again = controller(metadata: metadata, keys: keys);
      await again.refresh();
      expect(again.choice, SttChoice.api);
      expect(again.api.service, SttApiService.groq);
      expect(await again.readApiKey(), 'gsk-secret');
      await again.chooseApi(again.api.withService(SttApiService.openAi));
      expect(await again.readApiKey(), isNull);
    });

    test('a choice from before this service keeps working', () async {
      final metadata = V2MetadataStore(backend: FakeMetadataBackend());
      await metadata.write(
        LocalSttController.settingsKey,
        jsonEncode({'engine': 'parakeet', 'language': 'pt'}),
      );
      final c = controller(metadata: metadata);
      await c.refresh();
      expect(c.choice, SttChoice.parakeet);
      expect(c.api, const SttApiSettings());
      // A service of a newer version sends nothing to another one.
      final unknown = SttApiSettings.parse({
        'service': 'new',
        'baseUrl': 'https://mine.example.com',
      });
      expect((unknown.uri, unknown.model), (null, null));
    });
  });

  group('the dictation', () {
    late LocalSttController c;
    late _Recorder recorder;
    late _Client client;
    late ApiSpeechDictation dictation;
    late List<(String, bool)> words;
    late List<SpeechDictationEnd> ends;

    setUp(() async {
      c = controller();
      await c.choose(SttChoice.api);
      await c.saveApiKey('sk-test');
      recorder = _Recorder();
      client = _Client();
      dictation = ApiSpeechDictation(c, recorder: recorder, client: client);
      words = [];
      ends = [];
    });

    Future<bool> start() => dictation.start(
      onWords: (text, done) => words.add((text, done)),
      onLevel: (_) {},
      onEnd: ends.add,
    );

    Future<void> speak([int milliseconds = 500]) async {
      recorder.audio.add(_sound(milliseconds, rate: recorder.sampleRate));
      await pumpEventQueue();
    }

    test('sends the recording once, after the stop', () async {
      expect(await start(), isTrue);
      await speak();
      await speak();
      expect(client.sent, isEmpty);
      await dictation.stop();
      expect(client.sent, [(32000, c.api, 'sk-test')]);
      expect(words, [('hello there', true)]);
      expect(ends, [SpeechDictationEnd.finished]);
      expect(recorder.closes, 1);
    });

    test('another rate is sent as 16 kHz', () async {
      recorder.sampleRate = 48000;
      await start();
      await speak(1000);
      await dictation.stop();
      expect(client.sent.single.$1, closeTo(32000, 1000));
    });

    test('without a key the page opens and nothing records', () async {
      await c.saveApiKey(null);
      expect(await start(), isFalse);
      expect(ends, [SpeechDictationEnd.needsSetup]);
      expect(recorder.opens, 0);
    });

    test(
      'a failing key store fails closed without recording or upload',
      () async {
        final broken = LocalSttController(
          _NoModels(),
          keys: _ThrowingKeys(),
          metadata: V2MetadataStore(backend: FakeMetadataBackend()),
          deviceLocales: () => const [],
        );
        await broken.choose(SttChoice.api);
        final strict = ApiSpeechDictation(
          broken,
          recorder: recorder,
          client: client,
        );
        ends.clear();
        expect(
          await strict.start(
            onWords: (text, done) => words.add((text, done)),
            onLevel: (_) {},
            onEnd: ends.add,
          ),
          isFalse,
        );
        expect(ends, [SpeechDictationEnd.failed]);
        expect(recorder.opens, 0);
        expect(client.sent, isEmpty);
      },
    );

    test('a cancel drops the recording, or the request', () async {
      await start();
      await speak();
      await dictation.cancel();
      expect(client.sent, isEmpty);

      recorder = _Recorder();
      dictation = ApiSpeechDictation(c, recorder: recorder, client: client);
      client.waiting = Completer();
      await start();
      await speak();
      final stopping = dictation.stop();
      await pumpEventQueue();
      expect(client.sent, hasLength(1));
      await dictation.cancel();
      expect(client.cancel!.cancelled, isTrue);
      client.waiting!.complete();
      await stopping;
      expect(words, isEmpty);
      expect(ends, [SpeechDictationEnd.finished, SpeechDictationEnd.finished]);
    });

    test('silence is not sent', () async {
      await start();
      recorder.audio.add(Uint8List(32000));
      await pumpEventQueue();
      await dictation.stop();
      expect(client.sent, isEmpty);
      expect(ends, [SpeechDictationEnd.nothingHeard]);
    });

    test('each failure says why', () async {
      for (final (answer, end) in [
        (
          const SpeechException(SpeechFailure.unauthorized),
          SpeechDictationEnd.keyRefused,
        ),
        (
          const SpeechException(SpeechFailure.rejected),
          SpeechDictationEnd.refused,
        ),
        (
          const SpeechException(SpeechFailure.rateLimited),
          SpeechDictationEnd.rateLimited,
        ),
        (
          const SpeechException(SpeechFailure.unavailable),
          SpeechDictationEnd.serviceDown,
        ),
        (
          const SpeechException(SpeechFailure.offline),
          SpeechDictationEnd.offline,
        ),
        (
          const SpeechException(SpeechFailure.tooLong),
          SpeechDictationEnd.tooLong,
        ),
        ('', SpeechDictationEnd.nothingHeard),
      ]) {
        recorder = _Recorder();
        dictation = ApiSpeechDictation(
          c,
          recorder: recorder,
          client: client..answer = answer,
        );
        ends.clear();
        await start();
        await speak();
        await dictation.stop();
        expect(ends, [end]);
        expect(words, isEmpty);
      }
    });
  });

  group('the OpenAI route', () {
    late HttpServer server;
    late Map<String, String> headers;
    late String path;
    late Uint8List body;
    late (int, String) answer;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        path = request.uri.path;
        headers = {
          for (final name in ['authorization', 'content-type'])
            name: request.headers.value(name) ?? '',
        };
        body = await request
            .fold(BytesBuilder(), (all, chunk) => all..add(chunk))
            .then((all) => all.takeBytes());
        request.response.statusCode = answer.$1;
        if (answer.$1 == 302) {
          request.response.headers.set('location', 'http://127.0.0.1/else');
        }
        request.response.write(answer.$2);
        await request.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    SttApiClient client() => SttApiClient(
      http: () =>
          HttpOverrides.runWithHttpOverrides(HttpClient.new, _RealHttp()),
    );
    SttApiSettings settings([String? model]) => SttApiSettings(
      service: SttApiService.custom,
      baseUrl: 'http://127.0.0.1:${server.port}/v1',
      model: model,
    );

    test('a WAV file, the model and the key', () async {
      answer = (200, jsonEncode({'text': ' olá '}));
      final pcm = _sound(100);
      expect(
        await client().transcribe(
          pcm,
          settings('my-model'),
          'secret',
          SpeechCancel(),
        ),
        'olá',
      );
      expect(path, '/v1/audio/transcriptions');
      expect(headers['authorization'], 'Bearer secret');
      final text = latin1.decode(body);
      expect(text, contains('name="model"\r\n\r\nmy-model\r\n'));
      expect(text, contains('filename="speech.wav"'));
      final wav = text.indexOf('RIFF');
      expect(body.sublist(wav + 44, wav + 44 + pcm.length), pcm);
      // A server of one's own may need no key.
      await client().transcribe(pcm, settings(), null, SpeechCancel());
      expect(headers['authorization'], '');
      expect(latin1.decode(body), contains('\r\n\r\nwhisper-1\r\n'));
    });

    test('each answer is told apart', () async {
      for (final (status, text, failure) in [
        (401, '', SpeechFailure.unauthorized),
        (429, '', SpeechFailure.rateLimited),
        (404, '', SpeechFailure.rejected),
        (400, 'secret detail', SpeechFailure.rejected),
        // Followed, the key would go elsewhere.
        (302, '', SpeechFailure.rejected),
        (503, '', SpeechFailure.unavailable),
        (200, '<html>', SpeechFailure.rejected),
        (200, '{"other":1}', SpeechFailure.rejected),
      ]) {
        answer = (status, text);
        await expectLater(
          client().transcribe(_sound(10), settings(), 'k', SpeechCancel()),
          _fails(failure),
          reason: '$status',
        );
      }
      final gone = settings();
      await server.close(force: true);
      await expectLater(
        client().transcribe(_sound(10), gone, 'k', SpeechCancel()),
        _fails(SpeechFailure.offline),
      );
    });
  });

  group('the NVIDIA route', () {
    // Both written by NVIDIA's own Python client.
    test('the messages are what its client writes and reads', () {
      expect(
        recognizeRequest(Uint8List.fromList([1, 2, 3, 4]), language: 'pt-BR'),
        _hex('0a12080110807d1a0570742d4252200138015801120401020304'),
      );
      final answer = _hex(
        '0a100a0c0a056f6cc3a120150000003f10010a090a070a056d756e646f',
      );
      expect(recognizedText(grpcFrame(answer)), 'olá mundo');
      expect(recognizedText(grpcFrame(Uint8List(0))), '');
    });

    test('a broken message is refused, never read past its end', () {
      for (final bad in [
        Uint8List(0),
        Uint8List.fromList([1, 0, 0, 0, 0]),
        Uint8List.fromList([0, 0, 0, 0, 9, 1]),
        grpcFrame(_hex('0a7f01')),
        grpcFrame(_hex('0b')),
        grpcFrame(_hex('0affffffffffffffffff7f')),
      ]) {
        expect(() => recognizedText(bad), throwsFormatException);
      }
    });

    late ServerSocket server;
    late Map<String, String> headers;
    late List<int> received;
    late (String, Uint8List?, int) answer;

    setUp(() async {
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((socket) {
        ServerTransportConnection.viaSocket(socket).incomingStreams.listen((
          stream,
        ) async {
          received = [];
          await for (final message in stream.incomingMessages) {
            if (message is HeadersStreamMessage) {
              headers = {
                for (final h in message.headers)
                  utf8.decode(h.name): utf8.decode(h.value),
              };
            } else if (message is DataStreamMessage) {
              received.addAll(message.bytes);
            }
          }
          final (status, data, code) = answer;
          stream.sendHeaders([Header.ascii(':status', status)]);
          if (data != null) stream.sendData(grpcFrame(data));
          stream.sendHeaders([
            Header.ascii('grpc-status', '$code'),
            Header.ascii('grpc-message', 'account secret'),
          ], endStream: true);
        }, onError: (Object _) {});
      });
    });
    tearDown(() => server.close());

    Future<String> ask(
      Uint8List pcm, {
      SpeechCancel? cancel,
      String model = 'parakeet-1_1b-rnnt-multilingual-asr',
    }) =>
        NvidiaAsr(
          connect: (_, _, _) => RawSocket.connect(server.address, server.port),
        ).transcribe(
          pcm,
          address: Uri.parse('https://grpc.nvcf.nvidia.com'),
          key: 'nvapi-test',
          model: model,
          cancel: cancel ?? SpeechCancel(),
        );

    test('one call with the key and the function', () async {
      answer = ('200', _hex('0a090a070a056d756e646f'), 0);
      // Three minutes, past every flow-control window.
      expect(await ask(_sound(180000)), 'mundo');
      expect(received.length, greaterThan(180 * 32000));
      expect(headers['authorization'], 'Bearer nvapi-test');
      expect(headers['function-id'], startsWith('71203149-'));
      expect(headers[':authority'], 'grpc.nvcf.nvidia.com');
    });

    test(
      'each model is its own function; an unknown one asks nobody',
      () async {
        answer = ('200', _hex('0a090a070a056d756e646f'), 0);
        for (final model in nvidiaSttModels) {
          await ask(_sound(10), model: model.id);
          expect(headers['function-id'], model.function);
          expect(latin1.decode(received), contains(model.language));
        }
        final functions = {for (final m in nvidiaSttModels) m.function};
        expect(functions, hasLength(nvidiaSttModels.length));
        headers = {};
        await expectLater(
          ask(_sound(10), model: 'gone'),
          _fails(SpeechFailure.notConfigured),
        );
        expect(headers, isEmpty);
      },
    );

    test('each status is told apart, without its message', () async {
      for (final (status, code, failure) in [
        ('200', 16, SpeechFailure.unauthorized),
        ('200', 7, SpeechFailure.unauthorized),
        ('200', 8, SpeechFailure.rateLimited),
        ('200', 5, SpeechFailure.rejected),
        ('200', 14, SpeechFailure.unavailable),
        ('403', 0, SpeechFailure.unauthorized),
        ('502', 0, SpeechFailure.unavailable),
      ]) {
        answer = (status, null, code);
        await expectLater(
          ask(_sound(10)),
          throwsA(
            isA<SpeechException>()
                .having((e) => e.failure, 'failure', failure)
                .having((e) => '$e', 'text', isNot(contains('secret'))),
          ),
          reason: '$status $code',
        );
      }
    });

    test('a cancel ends the call at once', () async {
      final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(silent.close);
      // Hold every accepted socket open: a dropped one can end the exchange
      // as offline before the cancel arrives.
      final held = <Socket>[];
      addTearDown(() {
        for (final socket in held) {
          socket.destroy();
        }
      });
      silent.listen(held.add);
      final cancel = SpeechCancel();
      final asked =
          NvidiaAsr(
            connect: (_, _, _) =>
                RawSocket.connect(silent.address, silent.port),
          ).transcribe(
            _sound(10),
            address: Uri.parse('https://grpc.nvcf.nvidia.com'),
            key: 'k',
            model: 'parakeet-tdt-0_6b',
            cancel: cancel,
          );
      final failed = expectLater(asked, _fails(SpeechFailure.unavailable));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      cancel.cancel();
      await failed;
    });
  });

  testWidgets('Gemini lists its models once its key is saved (#707)', (
    tester,
  ) async {
    final keys = MemorySpeechKeys();
    final asked = <(SttApiService, String?)>[];
    var fails = true;
    Completer<void>? gate;
    final c = LocalSttController(
      _NoModels(),
      keys: keys,
      listModels: (settings, key) async {
        asked.add((settings.service, key));
        await gate?.future;
        if (fails) throw const SpeechException(SpeechFailure.offline);
        return const [(id: 'gemini-x', label: 'Gemini X')];
      },
    );
    addTearDown(c.dispose);
    await c.choose(SttChoice.api);
    await c.chooseApi(const SttApiSettings(service: SttApiService.gemini));
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: c,
            builder: (_, _) =>
                SingleChildScrollView(child: VoiceApiSection(controller: c)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Finder by(String key) => find.byKey(ValueKey(key));
    expect(find.text('gemini-transcribe-1'), findsOneWidget);
    expect(by('voice-api-address'), findsNothing);
    expect(tester.widget<ListTile>(by('voice-api-models')).onTap, isNull);
    await tester.enterText(by('voice-api-key'), 'a-key');
    await tester.pump();
    await tester.tap(by('voice-api-key-save'));
    await tester.pumpAndSettle();
    expect(asked, isEmpty);
    await tester.tap(by('voice-api-models'));
    await tester.pumpAndSettle();
    expect(find.text('Could not load the models'), findsOneWidget);
    fails = false;
    await tester.tap(by('voice-api-models'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gemini X'));
    await tester.pumpAndSettle();
    expect(c.api.modelId, 'gemini-x');
    expect(asked.last, (SttApiService.gemini, 'a-key'));

    // Another service meanwhile is not kept waiting, nor given that list.
    final hold = gate = Completer<void>();
    await tester.tap(by('voice-api-models'));
    await tester.pump();
    await tester.tap(by('voice-api-service'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('NVIDIA').last);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.widget<ListTile>(by('voice-api-models')).onTap, isNotNull);
    hold.complete();
    await tester.pumpAndSettle();
    expect(find.text('Gemini X'), findsNothing);
  });

  testWidgets('the page sets up a service, then a server of one\'s own', (
    tester,
  ) async {
    final keys = MemorySpeechKeys();
    final c = controller(keys: keys);
    await c.choose(SttChoice.api);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: c,
            builder: (_, _) =>
                SingleChildScrollView(child: VoiceApiSection(controller: c)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Finder by(String key) => find.byKey(ValueKey(key));
    expect(by('voice-api-address'), findsNothing);
    expect(find.text('Save a key to use it with the mic.'), findsOneWidget);
    expect(find.textContaining('sent to OpenAI'), findsOneWidget);

    await tester.enterText(by('voice-api-key'), 'sk-one');
    await tester.pump();
    await tester.tap(by('voice-api-key-save'));
    await tester.pumpAndSettle();
    expect(by('voice-api-ready'), findsOneWidget);
    expect(find.text('sk-one'), findsNothing);

    await tester.tap(by('voice-api-service'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Your own server (OpenAI-compatible)').last);
    await tester.pumpAndSettle();
    expect(by('voice-api-waiting'), findsOneWidget);
    await tester.enterText(by('voice-api-address'), 'http://stt.example.com');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      find.text('Use https for addresses outside this device or network'),
      findsOneWidget,
    );
    await tester.enterText(by('voice-api-address'), 'https://stt.example.com');
    await tester.enterText(by('voice-api-model'), 'mine');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    // Its key is optional, and OpenAI's is not its own.
    expect(by('voice-api-ready'), findsOneWidget);
    expect(await c.readApiKey(), isNull);
    expect(c.api.modelId, 'mine');
    expect(find.textContaining('sent to stt.example.com'), findsOneWidget);

    // NVIDIA's models are picked from its list; only the key is typed (#706).
    await tester.tap(by('voice-api-service'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('NVIDIA').last);
    await tester.pumpAndSettle();
    expect(by('voice-api-address'), findsNothing);
    expect(find.text('Parakeet RNNT 1.1B multilingual'), findsOneWidget);
    await tester.tap(by('voice-api-models'));
    await tester.pumpAndSettle();
    final vietnamese = find.text('Parakeet CTC 0.6B (vi-VN)');
    await tester.scrollUntilVisible(
      vietnamese,
      80,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(vietnamese);
    await tester.pumpAndSettle();
    await tester.tap(vietnamese);
    await tester.pumpAndSettle();
    expect(c.api.modelId, 'parakeet-ctc-0_6b-vi');
    expect(find.text('Parakeet CTC 0.6B (vi-VN)'), findsOneWidget);
    // Each service keeps its own, and so does the user's server.
    await c.chooseApi(c.api.withService(SttApiService.openAi));
    expect(c.api.modelId, 'gpt-transcribe');
    await c.chooseApi(c.api.withService(SttApiService.custom));
    expect((c.api.modelId, c.api.baseUrl), ('mine', 'https://stt.example.com'));
    final kept = SttApiSettings.parse(jsonDecode(jsonEncode(c.api.toJson())));
    expect(kept, c.api);
    expect(
      kept.withService(SttApiService.nvidia).modelId,
      'parakeet-ctc-0_6b-vi',
    );
  });
}

final class _RealHttp extends HttpOverrides {}

final class _ThrowingKeys implements SpeechKeyStore {
  @override
  Future<String?> read(String scope) => throw StateError('locked keychain');

  @override
  Future<void> write(String scope, String? key) =>
      throw StateError('locked keychain');
}
