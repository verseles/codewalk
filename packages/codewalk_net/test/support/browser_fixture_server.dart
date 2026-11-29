// VM side of the browser transport tests: two loopback servers on a
// different origin from the test page, so every request crosses CORS.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:stream_channel/stream_channel.dart';

Future<void> hybridMain(StreamChannel<Object?> channel) async {
  // The redirect target counts what reaches it; nothing should.
  var targetHits = 0;
  final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  target.listen((request) {
    targetHits++;
    _cors(request);
    request.response
      ..statusCode = 200
      ..write('reached');
    unawaited(request.response.close());
  });

  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final response = request.response;
    final path = request.uri.path;
    if (path != '/no-cors') _cors(request);
    if (request.method == 'OPTIONS') {
      response.statusCode = 204;
      await response.close();
      return;
    }
    switch (path) {
      case '/echo':
        final body = await utf8.decoder.bind(request).join();
        response.headers
          ..contentType = ContentType.json
          ..set('x-exposed', 'yes')
          ..set('x-hidden', 'no');
        response.write(
          jsonEncode({
            'method': request.method,
            'authorization': request.headers.value('authorization'),
            'cookie': request.headers.value('cookie'),
            'referer': request.headers.value('referer'),
            'custom': request.headers.value('x-custom'),
            'body': body,
          }),
        );
      case '/slow-echo':
        // Answers a second after the body arrives: past a short header
        // timeout, inside the upload timeout.
        final body = await utf8.decoder.bind(request).join();
        await Future<void>.delayed(const Duration(seconds: 1));
        response.write(body);
      case '/no-cors':
        response.write('hidden');
      case '/redirect':
        response.statusCode = 302;
        response.headers.set(
          'location',
          'http://127.0.0.1:${target.port}/reached',
        );
      case '/slow':
        await Future<void>.delayed(const Duration(seconds: 3));
        response.write('late');
      case '/stream':
        response.headers.contentType = ContentType('text', 'event-stream');
        response.bufferOutput = false;
        for (var index = 0; index < 3; index++) {
          response.write('data: tick$index\n\n');
          await response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        // Open past the recovery's 100 ms batch interval: frames still
        // buffered when a stream ends are dropped and resynced, by design.
        await Future<void>.delayed(const Duration(seconds: 1));
      case '/forever':
        response.headers.contentType = ContentType('text', 'event-stream');
        response.bufferOutput = false;
        response.write('data: first\n\n');
        await response.flush();
        // A comment every 100 ms: the server only learns the client went
        // away when a write fails, which settles done. The test awaits it.
        var open = true;
        final closed = response.done
            .then<void>((_) {}, onError: (Object _) {})
            .whenComplete(() => open = false);
        while (open) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          try {
            response.write(': ping\n\n');
          } on Object {
            break;
          }
        }
        await closed;
        channel.sink.add('foreverClosed');
        return;
      case '/big':
        response.write('x' * 4096);
      default:
        response.statusCode = 404;
    }
    await response.close();
  });

  channel.sink.add({'port': server.port});
  await for (final message in channel.stream) {
    if (message == 'targetHits') channel.sink.add(targetHits);
  }
  await server.close(force: true);
  await target.close(force: true);
}

void _cors(HttpRequest request) {
  request.response.headers
    ..set('access-control-allow-origin', '*')
    ..set('access-control-allow-methods', 'GET, POST, PUT, PATCH, DELETE')
    ..set(
      'access-control-allow-headers',
      'authorization, content-type, x-custom',
    )
    ..set('access-control-expose-headers', 'x-exposed');
}
