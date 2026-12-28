import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/push/push_ports.dart';
import '../endpoints/endpoint_transport.dart';

/// Null for a server whose harness pushes nothing to a phone. A profile saved
/// before a harness was chosen is OpenCode.
PushServer? createPushServer(
  EndpointProfile profile,
  EndpointCredential credential,
) =>
    (profile.harnessKind ?? 'opencode') != 'opencode' ||
        profile.endpoint.scheme == 'ssh' ||
        // A phone reaches this computer by an address of its own.
        profile.isLocal
    ? null
    : OpenCodePushServer(
        createEndpointTransport(
          endpoint: profile.endpoint,
          headers: basicEndpointHeaders(
            endpoint: profile.endpoint,
            username: 'opencode',
            secret: () => credential.secret,
          ),
        ),
      );

final class OpenCodePushServer implements PushServer {
  OpenCodePushServer(this._transport)
    : _client = OpenCodePushClient(_transport);

  final EndpointHttpTransport _transport;
  final OpenCodePushClient _client;

  @override
  Future<({PushSupport support, bool registered, bool paused})> read(
    String device,
  ) async {
    final read = await _client.read();
    return (
      support: switch (read.support) {
        OpenCodePushSupport.offered => PushSupport.offered,
        OpenCodePushSupport.missing => PushSupport.missing,
        OpenCodePushSupport.unauthorized => PushSupport.unauthorized,
        OpenCodePushSupport.unknown => PushSupport.unreachable,
      },
      registered: read.devices.contains(device),
      paused: read.allPaused || read.paused.contains(device),
    );
  }

  @override
  Future<({String? secret, bool refused})> register({
    required String device,
    required String url,
    required ({String private, String public}) keys,
    required DateTime until,
    required bool attentionOnly,
  }) async {
    final answer = await _client.register(
      id: device,
      url: Uri.parse(url),
      publicKey: keys.public,
      until: until,
      name: 'CodeWalk (Android)',
      attentionOnly: attentionOnly,
    );
    final key = answer.serverKey;
    if (key == null) {
      return (
        secret: null,
        refused: answer.outcome == OpenCodePushOutcome.refused,
      );
    }
    try {
      final secret = OpenCodePushKeys(
        private: keys.private,
        public: keys.public,
      ).agree(key, device);
      return (secret: secret, refused: false);
    } on FormatException {
      return (secret: null, refused: true);
    }
  }

  @override
  Future<void> remove(String device) => _client.remove(device);

  @override
  void close() {
    _client.dispose();
    _transport.close();
  }
}

final class OpenCodePushOpener implements PushOpener {
  const OpenCodePushOpener();

  /// The most bytes OpenCode puts in one message.
  static const _largest = 2600;

  @override
  ({String private, String public}) newKeys() {
    final keys = OpenCodePushKeys.generate();
    return (private: keys.private, public: keys.public);
  }

  @override
  Uint8List sample() {
    final random = Random.secure();
    final secret = base64.encode([
      for (var i = 0; i < 32; i++) random.nextInt(256),
    ]);
    return utf8.encode(
      jsonEncode({'box': OpenCodePushBox.seal(secret, '', 'x' * _largest)}),
    );
  }

  @override
  AttentionPush? open(
    Uint8List content, {
    required String secret,
    required String device,
    required HostId host,
  }) {
    if (content.length > 16 * 1024) return null;
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(content));
    } on FormatException {
      return null;
    }
    if (json case {'box': final String box}) {
      final text = OpenCodePushBox.open(secret, device, box);
      return text == null
          ? null
          : openCodePushMessage(
              text,
              endpoint: (id) =>
                  SessionRef(host, HarnessInstanceId(host.value), id),
            );
    }
    return null;
  }
}
