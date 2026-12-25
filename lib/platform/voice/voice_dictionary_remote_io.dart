import 'dart:async';
import 'dart:convert';

import 'package:codewalk_net/codewalk_net_io.dart';

import '../../shared/voice/voice_dictionary_sync.dart';

VoiceDictionaryRemote? createVoiceDictionaryRemote() =>
    KvVoiceDictionaryRemote();

/// `kv.helio.me`, a public store without accounts: `GET`, `PUT` and `DELETE`
/// of one JSON document per key.
final class KvVoiceDictionaryRemote implements VoiceDictionaryRemote {
  KvVoiceDictionaryRemote({EndpointHttpTransport Function()? transport})
    : _transport =
          transport ??
          (() => IoEndpointHttpTransport(
            endpoint: Uri.parse('https://kv.helio.me'),
            connectionTimeout: const Duration(seconds: 10),
            headerTimeout: const Duration(seconds: 15),
          ));

  final EndpointHttpTransport Function() _transport;

  /// What the service takes.
  static const _maxBytes = 1900000;
  static const _deadline = Duration(seconds: 30);

  Future<(int, List<int>)> _send(
    String method,
    String key, [
    Object? json,
  ]) async {
    final transport = _transport();
    final cancellation = RequestCancellation();
    try {
      return await () async {
        final response = await transport.send(
          TransportRequest(
            method: method,
            path: '/$key',
            headers: {
              'Accept': 'application/json',
              if (json != null) 'Content-Type': 'application/json',
            },
            body: json == null ? null : utf8.encode(jsonEncode(json)),
          ),
          cancellation: cancellation,
        );
        final bytes = await response.readBytes(maxBytes: _maxBytes * 2);
        return (response.statusCode, bytes);
      }().timeout(_deadline);
    } finally {
      cancellation.cancel();
      transport.close();
    }
  }

  @override
  Future<({Object? json})?> read(String key) async {
    final (status, body) = await _send('GET', key);
    if (status == 404) return null;
    if (status != 200) throw StateError('read answered $status');
    try {
      if (jsonDecode(utf8.decode(body)) case {'json': final json}) {
        return (json: json);
      }
    } on FormatException {
      // As below.
    }
    // Not the service: a page of the network in between, say.
    throw StateError('read answered something else');
  }

  @override
  Future<void> write(String key, Object json) async {
    final (status, _) = await _send('PUT', key, json);
    if (status != 200) throw StateError('write answered $status');
  }

  @override
  Future<void> delete(String key) async {
    final (status, _) = await _send('DELETE', key);
    if (status != 200 && status != 404) {
      throw StateError('delete answered $status');
    }
  }
}
