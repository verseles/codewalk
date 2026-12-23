import 'dart:async';
import 'dart:convert';

import 'package:codewalk_net/codewalk_net.dart';

/// Answers each request in turn with [handle] and keeps what was asked.
final class ScriptedTransport implements EndpointHttpTransport {
  ScriptedTransport(this.handle);
  final FutureOr<TransportResponse> Function(TransportRequest) handle;
  final requests = <TransportRequest>[];

  /// `METHOD path` of each request.
  List<String> get asked => [
    for (final request in requests) '${request.method} ${request.path}',
  ];

  @override
  Uri endpoint = Uri.parse('http://127.0.0.1/proxy/');
  @override
  bool isClosed = false;
  @override
  Future<TransportResponse> send(
    TransportRequest request, {
    RequestCancellation? cancellation,
  }) async {
    requests.add(request);
    return handle(request);
  }

  @override
  void close() => isClosed = true;
}

TransportResponse answer(
  Object? body, {
  int status = 200,
  String type = 'application/json',
}) => TransportResponse(
  statusCode: status,
  headers: {
    'content-type': [type],
  },
  body: Stream.value(utf8.encode(body is String ? body : jsonEncode(body))),
  cancel: () {},
);

TransportResponse noContent() => TransportResponse(
  statusCode: 204,
  headers: const {},
  body: const Stream.empty(),
  cancel: () {},
);

/// The SPA page OpenCode answers where it has no such route.
TransportResponse page() => answer('<html></html>', type: 'text/html');
