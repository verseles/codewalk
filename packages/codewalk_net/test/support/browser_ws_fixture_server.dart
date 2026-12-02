import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:stream_channel/stream_channel.dart';

/// Loopback WebSocket fixture for Chrome tests of [WebEndpointWebSocketTransport].
Future<void> hybridMain(StreamChannel<Object?> channel) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  unawaited(
    server.forEach((request) async {
      if (request.uri.path == '/refuse') {
        request.response.statusCode = HttpStatus.forbidden;
        await request.response.close();
        return;
      }
      if (!WebSocketTransformer.isUpgradeRequest(request)) {
        request.response.statusCode = HttpStatus.badRequest;
        await request.response.close();
        return;
      }
      final socket = await WebSocketTransformer.upgrade(request);
      final ticket = request.uri.queryParameters['ticket'] ?? '';
      // Replay text + 0x00 cursor control frame + echo inbound messages.
      socket.add('replay:$ticket');
      final meta = utf8.encode(jsonEncode({'cursor': 42}));
      socket.add(<int>[0, ...meta]);
      socket.listen((dynamic message) {
        if (message is String) {
          if (message == 'close-1012') {
            unawaited(socket.close(1012, 'location shut down'));
            return;
          }
          socket.add('echo:$message');
        } else if (message is List<int>) {
          socket.add(message);
        }
      }, onError: (_) {});
    }),
  );
  channel.sink.add({'port': server.port});
  await channel.stream.drain<void>();
  await server.close(force: true);
}
