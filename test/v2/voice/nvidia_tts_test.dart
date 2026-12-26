import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:codewalk/platform/voice/cloud_speech_io.dart';
import 'package:codewalk/platform/voice/nvidia_asr_io.dart' show NvidiaAsr;
import 'package:codewalk/platform/voice/nvidia_grpc_io.dart';
import 'package:codewalk/platform/voice/nvidia_tts_io.dart';
import 'package:codewalk/shared/voice/nvidia_tts_models.dart';
import 'package:codewalk/shared/voice/read_aloud.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http2/http2.dart';

// #733: the voices NVIDIA hosts, and why it refuses.

final class _RealHttp extends HttpOverrides {}

Uint8List _hex(String hex) => Uint8List.fromList([
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
]);

Matcher _fails(SpeechFailure failure) => throwsA(
  isA<SpeechException>()
      .having((e) => e.failure, 'failure', failure)
      .having((e) => '$e', 'text', isNot(contains('secret'))),
);

void main() {
  const magpie = ReadAloudSettings(provider: SpeechProvider.nim);
  final chatterbox = magpie.copyWith(model: nvidiaChatterbox.id);

  late ServerSocket grpc;
  late HttpServer http;
  late List<String> dialed;
  late List<({Map<String, String> headers, List<int> body})> calls;
  late List<HttpRequest> asked;
  late List<String> bodies;
  // Statuses, and the messages answered one a call; the last one stays.
  late (String, int) status;
  late List<Uint8List> answers;
  late (int, String) page;
  // Whether an answer ends with no gRPC status.
  late bool cut;

  setUp(() async {
    HttpOverrides.global = _RealHttp();
    dialed = [];
    calls = [];
    asked = [];
    bodies = [];
    status = ('200', 0);
    answers = [_hex('0a040100020012030a0178')];
    page = (200, '{}');
    cut = false;
    grpc = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    grpc.listen((socket) {
      ServerTransportConnection.viaSocket(socket).incomingStreams.listen((
        stream,
      ) async {
        var headers = <String, String>{};
        final body = <int>[];
        await for (final part in stream.incomingMessages) {
          if (part is HeadersStreamMessage) {
            headers = {
              for (final h in part.headers)
                utf8.decode(h.name): utf8.decode(h.value),
            };
          } else if (part is DataStreamMessage) {
            body.addAll(part.bytes);
          }
        }
        calls.add((headers: headers, body: body));
        stream.sendHeaders([Header.ascii(':status', status.$1)]);
        if (cut) {
          await stream.outgoingMessages.close();
          return;
        }
        if (status == ('200', 0)) {
          stream.sendData(
            grpcFrame(answers.length > 1 ? answers.removeAt(0) : answers.first),
          );
        }
        stream.sendHeaders([
          Header.ascii('grpc-status', '${status.$2}'),
          Header.ascii('grpc-message', 'account secret'),
        ], endStream: true);
      }, onError: (Object _) {});
    });
    http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    http.listen((request) async {
      bodies.add(await utf8.decodeStream(request));
      asked.add(request);
      request.response
        ..statusCode = page.$1
        ..write(page.$2);
      await request.response.close();
    });
  });
  tearDown(() async {
    await grpc.close();
    await http.close(force: true);
  });

  CloudSpeech nim() => CloudSpeech(
    SpeechProvider.nim,
    client: () =>
        HttpClient()
          ..connectionFactory = (_, _, _) =>
              Socket.startConnect(http.address, http.port),
    nvidia: (host, port, _) {
      dialed.add('$host:$port');
      return RawSocket.connect(grpc.address, grpc.port);
    },
  );

  SpeechRequest request(
    ReadAloudSettings settings, {
    String text = 'Olá, mundo',
    String? key = 'nvapi-test',
    String locale = 'pt-BR',
  }) => SpeechRequest(
    text: text,
    settings: settings,
    locale: locale,
    apiKey: key,
  );

  test('the models are listed for the hosted service alone', () async {
    final models = await nim().models(request(magpie, key: null));
    expect(
      [for (final m in models) m.id],
      ['magpie-tts-multilingual', 'chatterbox-multilingual-tts'],
    );
    final own = magpie.copyWith(baseUrl: 'http://10.0.0.2:9000');
    expect(await nim().models(request(own)), isEmpty);
    expect(asked, isEmpty);
  });

  test('a saved model that is none of them still reads with Magpie', () async {
    for (final model in [null, 'typed-by-hand', nvidiaMagpie.id]) {
      await nim().synthesize(
        request(magpie.copyWith(model: model)),
        SpeechCancel(),
      );
      expect(asked.last.uri.path, '/v1/audio/synthesize');
      expect(asked.last.headers.host, startsWith(nvidiaMagpie.function));
      expect(bodies.last, isNot(contains('name="model"')));
    }
    expect(calls, isEmpty);
    // One's own server takes the model typed for it.
    await nim().synthesize(
      request(magpie.copyWith(baseUrl: 'http://10.0.0.2:9000', model: 'mine')),
      SpeechCancel(),
    );
    expect(bodies.last, contains('name="model"\r\n\r\nmine'));
  });

  // The bytes are what NVIDIA's own proto files make.
  test('Chatterbox reads over gRPC, with the key in its header', () async {
    final audio = await nim().synthesize(request(chatterbox), SpeechCancel());
    expect(asked, isEmpty);
    expect(dialed, ['grpc.nvcf.nvidia.com:443']);
    final (:headers, :body) = calls.single;
    expect(headers[':path'], '/nvidia.riva.tts.RivaSpeechSynthesis/Synthesize');
    expect(headers['function-id'], 'ddacc747-1269-4fab-bfd9-8f593dead106');
    expect(headers['authorization'], 'Bearer nvapi-test');
    expect(
      body,
      grpcFrame(
        _hex(
          '0a0b4f6cc3a12c206d756e646f120570742d4252180120c4d8022a22436861747465'
          '72626f782d4d756c74696c696e6775616c2e70742d42522e4d616c65',
        ),
      ),
    );
    // The bare samples become a file.
    expect(audio.mimeType, 'audio/wav');
    expect(utf8.decode(audio.bytes.sublist(0, 4)), 'RIFF');
    expect(audio.bytes.sublist(24, 28), [0x44, 0xac, 0, 0]);
    expect(audio.bytes.sublist(44), [1, 0, 2, 0]);
  });

  test('Chatterbox speaks the voice picked, else the app language', () async {
    for (final (voice, locale, spoken) in [
      ('Chatterbox-Multilingual.sv-SE.Male', 'pt-BR', 'sv-SE'),
      // Another model's voice is not sent to it.
      ('Magpie-Multilingual.DE-DE.Aria', 'ja', 'ja-JP'),
      (null, 'bn', 'en-US'),
    ]) {
      await nim().synthesize(
        request(chatterbox.copyWith(voice: voice), locale: locale),
        SpeechCancel(),
      );
      final sent = latin1.decode(calls.last.body);
      expect(sent, contains('Chatterbox-Multilingual.$spoken.Male'));
      expect(sent, contains('\x12\x05$spoken'));
    }
  });

  test('a voice the service names otherwise is sent as chosen', () async {
    await nim().synthesize(
      request(chatterbox.copyWith(voice: 'Resemble-Lucy'), locale: 'fr'),
      SpeechCancel(),
    );
    final sent = latin1.decode(calls.last.body);
    expect(sent, contains('Resemble-Lucy'));
    expect(sent, contains('\x12\x05fr-FR'));
  });

  test('a piece with words and no sound fails the reading', () async {
    final heard = _hex('0a0101');
    final parts = ['${'word ' * 40}end.', '${'!? ' * 70}.', '${'more ' * 40}.'];
    final text = parts.join(' ');
    expect(speechPieces(text), hasLength(3));
    // Marks alone may have none.
    answers = [heard, Uint8List(0), heard];
    final audio = await nim().synthesize(
      request(chatterbox, text: text),
      SpeechCancel(),
    );
    expect(audio.bytes.sublist(44), [1, 1]);
    calls.clear();
    answers = [Uint8List(0), heard];
    await expectLater(
      nim().synthesize(request(chatterbox, text: text), SpeechCancel()),
      _fails(SpeechFailure.noAudio),
    );
    expect(calls, hasLength(1));
  });

  test('a connection that opens too late sends nothing', () async {
    late Completer<void> open;
    late Completer<RawSocket> opened;
    var dials = 0;
    Future<RawSocket> slow(String host, int port, SpeechCancel _) async {
      dials++;
      await open.future;
      final socket = await RawSocket.connect(grpc.address, grpc.port);
      opened.complete(socket);
      return socket;
    }

    // The server gets time to see a request, and the socket is let go.
    Future<void> nothingSent() async {
      open.complete();
      final socket = await opened.future;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(calls, isEmpty);
      expect(() => socket.remotePort, throwsA(isA<SocketException>()));
    }

    void again() {
      open = Completer();
      opened = Completer();
    }

    Future<Uint8List> call(SpeechCancel cancel, Duration total) =>
        NvidiaGrpc(slow).call(
          Uint8List(0),
          address: Uri.parse('https://grpc.nvcf.nvidia.com'),
          path: '/x',
          function: 'f',
          key: 'k',
          cancel: cancel,
          total: total,
          maxAnswer: 100,
          httpFailure: nvidiaHttpFailure,
          failure: (_) => SpeechFailure.rejected,
          read: (answer) => answer,
        );

    again();
    await expectLater(
      call(SpeechCancel(), const Duration(milliseconds: 20)),
      _fails(SpeechFailure.offline),
    );
    await nothingSent();

    again();
    final cancel = SpeechCancel();
    final stopped = expectLater(
      call(cancel, const Duration(seconds: 30)),
      _fails(SpeechFailure.unavailable),
    );
    await Future<void>.delayed(Duration.zero);
    cancel.cancel();
    await stopped;
    await nothingSent();

    // Dictation goes the same way.
    again();
    final hush = SpeechCancel();
    final dictated = expectLater(
      NvidiaAsr(connect: slow).transcribe(
        Uint8List(4),
        address: Uri.parse('https://grpc.nvcf.nvidia.com'),
        key: 'k',
        model: 'parakeet-tdt-0_6b',
        cancel: hush,
      ),
      _fails(SpeechFailure.unavailable),
    );
    await Future<void>.delayed(Duration.zero);
    hush.cancel();
    await dictated;
    await nothingSent();

    // Stopped before it starts: nobody is dialed.
    dials = 0;
    await expectLater(
      call(hush, const Duration(seconds: 30)),
      _fails(SpeechFailure.unavailable),
    );
    expect(dials, 0);
  });

  for (final (how, total) in [
    ('stop', const Duration(seconds: 30)),
    ('deadline', const Duration(milliseconds: 300)),
  ]) {
    test('a $how closes a connection stuck in its TLS', () async {
      final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(silent.close);
      final hello = Completer<void>();
      final closed = Completer<void>();
      // Hears the greeting and never answers it.
      silent.listen(
        (socket) => socket.listen(
          (_) => hello.isCompleted ? null : hello.complete(),
          onDone: closed.complete,
          onError: (Object _) => closed.complete(),
        ),
      );
      final cancel = SpeechCancel();
      final ended = expectLater(
        const NvidiaGrpc().call(
          Uint8List(0),
          address: Uri.parse('https://127.0.0.1:${silent.port}'),
          path: '/x',
          function: 'f',
          key: 'k',
          cancel: cancel,
          total: total,
          maxAnswer: 100,
          httpFailure: nvidiaHttpFailure,
          failure: (_) => SpeechFailure.rejected,
          read: (answer) => answer,
        ),
        _fails(
          how == 'stop' ? SpeechFailure.unavailable : SpeechFailure.offline,
        ),
      );
      await hello.future;
      if (how == 'stop') cancel.cancel();
      await ended;
      await closed.future.timeout(const Duration(seconds: 3));
    });
  }

  test('an answer cut before its status is trouble, not a refusal', () async {
    cut = true;
    await expectLater(
      nim().synthesize(request(chatterbox), SpeechCancel()),
      _fails(SpeechFailure.offline),
    );
  });

  test('an empty piece of the voice list is not a voice', () async {
    Uint8List listed(String subvoices) {
      List<int> entry(String name, String value) => protoField(2, [
        ...protoField(1, utf8.encode(name)),
        ...protoField(2, utf8.encode(value)),
      ]);
      return Uint8List.fromList(
        protoField(1, [
          ...entry('voice_name', 'Chatterbox'),
          ...entry('subvoices', subvoices),
        ]),
      );
    }

    for (final (subvoices, ids) in [
      ('pt-BR.Male:0, ,:3,', ['Chatterbox.pt-BR.Male']),
      ('', ['Chatterbox']),
    ]) {
      answers = [listed(subvoices)];
      final voices = await nim().voices(request(chatterbox));
      expect([for (final v in voices) v.id], ids);
    }
  });

  test('the voice services do not depend on dictation', () {
    for (final name in ['nvidia_tts', 'gemini_voice', 'openrouter_voice']) {
      final source = File('lib/platform/voice/${name}_io.dart');
      expect(
        source.readAsStringSync(),
        isNot(contains('api_speech_dictation_io.dart')),
      );
    }
  });

  test(
    'ElevenLabs without a list of voices failed; an empty one not',
    () async {
      Future<List<SpeechVoice>> voices() =>
          CloudSpeech(
            SpeechProvider.elevenLabs,
            client: () =>
                HttpClient()
                  ..connectionFactory = (_, _, _) =>
                      Socket.startConnect(http.address, http.port),
          ).voices(
            request(
              const ReadAloudSettings(provider: SpeechProvider.elevenLabs),
            ),
          );
      for (final body in ['', '{}', '{"voices":{}}', '[]', '<html>']) {
        page = (200, body);
        await expectLater(voices(), _fails(SpeechFailure.rejected));
      }
      page = (200, '{"voices":[]}');
      expect(await voices(), isEmpty);
      page = (200, '{"voices":[{"voice_id":"a","name":"A"}]}');
      expect((await voices()).single.id, 'a');
    },
  );

  test('a long text goes in pieces it reads whole, in order', () async {
    answers = [_hex('0a0101'), _hex('0a0102'), _hex('0a0103')];
    final long = [
      '${'word ' * 40}end.',
      '${'more ' * 40}end.',
      '${'last ' * 20}end.',
    ];
    final text = long.join(' ');
    final audio = await nim().synthesize(
      request(chatterbox, text: text),
      SpeechCancel(),
    );
    expect(calls, hasLength(3));
    expect(audio.bytes.sublist(44), [1, 2, 3]);
    expect(speechPieces(text), long);
  });

  test('pieces lose nothing and stay within the limit', () {
    for (final text in [
      'a' * 1200,
      'One, two; three: four. ' * 40,
      '今日は良い天気です。散歩に行きましょう。' * 30,
      '😀' * 300,
    ]) {
      final pieces = speechPieces(text);
      expect(pieces.length, greaterThan(1));
      String bare(String s) => s.replaceAll(RegExp(r'\s'), '');
      expect(bare(pieces.join()), bare(text));
      for (final piece in pieces) {
        expect(piece.runes.length, lessThanOrEqualTo(240));
        // Never half of a character.
        expect(utf8.decode(utf8.encode(piece)), piece);
      }
    }
    final japanese = speechPieces('今日は良い天気です。散歩に行きましょう。' * 30);
    expect(japanese.every((p) => p.length <= 60 && p.endsWith('。')), isTrue);
    expect(speechPieces(' \n '), isEmpty);
  });

  test('a stop between pieces sends no more text', () async {
    final cancel = SpeechCancel();
    final speech = CloudSpeech(
      SpeechProvider.nim,
      nvidia: (_, _, _) {
        if (calls.length == 1) cancel.cancel();
        return RawSocket.connect(grpc.address, grpc.port);
      },
    );
    await expectLater(
      speech.synthesize(request(chatterbox, text: 'a' * 1000), cancel),
      _fails(SpeechFailure.unavailable),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(calls, hasLength(1));
  });

  test('each model lists its own voices', () async {
    page = (
      200,
      '{"en-US,pt-BR":{"voices":["Magpie-Multilingual.PT-BR.Diego"]}}',
    );
    final spoken = (await nim().voices(request(magpie))).single;
    expect(
      (spoken.id, spoken.locale),
      ('Magpie-Multilingual.PT-BR.Diego', 'pt-BR'),
    );
    answers = [
      _hex(
        '0a700a076368617474657212160a0d6c616e67756167655f636f6465120570742d4252'
        '12260a09737562766f69636573121970742d42522e4d616c653a302c656e2d55532e4d'
        '616c653a3112250a0a766f6963655f6e616d65121743686174746572626f782d4d756c'
        '74696c696e6775616c',
      ),
    ];
    final voices = await nim().voices(request(chatterbox));
    expect(calls.single.headers[':path'], endsWith('/GetRivaSynthesisConfig'));
    expect(calls.single.body, [0, 0, 0, 0, 0]);
    expect(
      [for (final v in voices) (v.id, v.locale)],
      [
        ('Chatterbox-Multilingual.pt-BR.Male', 'pt-BR'),
        ('Chatterbox-Multilingual.en-US.Male', 'en-US'),
      ],
    );
  });

  test('a refusal over HTTP says its cause', () async {
    final own = magpie.copyWith(baseUrl: 'http://10.0.0.2:9000');
    for (final (code, hosted, mine) in [
      (401, SpeechFailure.unauthorized, SpeechFailure.unauthorized),
      (403, SpeechFailure.noAccess, SpeechFailure.unauthorized),
      (404, SpeechFailure.noAccess, SpeechFailure.rejected),
      (429, SpeechFailure.rateLimited, SpeechFailure.rateLimited),
      (500, SpeechFailure.offline, SpeechFailure.rejected),
    ]) {
      page = (code, 'account secret');
      for (final (settings, failure) in [(magpie, hosted), (own, mine)]) {
        await expectLater(
          nim().synthesize(request(settings), SpeechCancel()),
          _fails(failure),
          reason: '$code',
        );
        await expectLater(
          nim().voices(request(settings)),
          _fails(failure),
          reason: '$code',
        );
      }
    }
    // A hosted list with no voice, or that is none, is a failed one.
    for (final body in ['', '{}', '<html>', '[]']) {
      page = (200, body);
      await expectLater(
        nim().voices(request(magpie)),
        _fails(SpeechFailure.rejected),
      );
    }
    page = (200, '{}');
    expect(await nim().voices(request(own)), isEmpty);
    await http.close(force: true);
    await expectLater(
      nim().voices(request(magpie)),
      _fails(SpeechFailure.offline),
    );
  });

  test('a refusal over gRPC says its cause', () async {
    for (final (code, call, failure) in [
      ('200', 16, SpeechFailure.unauthorized),
      ('200', 7, SpeechFailure.noAccess),
      ('200', 5, SpeechFailure.noAccess),
      ('200', 8, SpeechFailure.rateLimited),
      for (final trouble in [2, 4, 13, 14, 15])
        ('200', trouble, SpeechFailure.offline),
      ('503', 0, SpeechFailure.offline),
      ('200', 3, SpeechFailure.rejected),
      ('401', 0, SpeechFailure.unauthorized),
      ('403', 0, SpeechFailure.noAccess),
      ('429', 0, SpeechFailure.rateLimited),
    ]) {
      status = (code, call);
      await expectLater(
        nim().synthesize(request(chatterbox), SpeechCancel()),
        _fails(failure),
        reason: '$code $call',
      );
      await expectLater(
        nim().voices(request(chatterbox)),
        _fails(failure),
        reason: '$code $call',
      );
    }
    status = ('200', 0);
    answers = [Uint8List(0)];
    await expectLater(
      nim().voices(request(chatterbox)),
      _fails(SpeechFailure.rejected),
    );
    await expectLater(
      nim().synthesize(request(chatterbox), SpeechCancel()),
      _fails(SpeechFailure.noAudio),
    );
    await grpc.close();
    await expectLater(
      nim().synthesize(request(chatterbox), SpeechCancel()),
      _fails(SpeechFailure.offline),
    );
  });

  test('without a key nothing is asked', () async {
    await expectLater(
      nim().synthesize(request(chatterbox, key: null), SpeechCancel()),
      _fails(SpeechFailure.notConfigured),
    );
    await expectLater(
      nim().voices(request(chatterbox, key: null)),
      _fails(SpeechFailure.notConfigured),
    );
    expect(dialed, isEmpty);
  });

  test('the documented voices carry their languages', () {
    expect(nvidiaMagpie.voices, hasLength(140));
    expect(nvidiaChatterbox.voices, hasLength(23));
    for (final model in nvidiaTtsModels) {
      final ids = {for (final v in model.voices) v.id};
      expect(ids, hasLength(model.voices.length));
      for (final voice in model.voices) {
        expect(model.owns(voice.id), isTrue);
        expect(voice.locale, nvidiaVoiceLocale(voice.id));
        expect(voice.locale, isNotNull);
      }
    }
  });
}
