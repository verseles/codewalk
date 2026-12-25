import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:unifiedpush_platform_interface/data/failed_reason.dart';
import 'package:unifiedpush_platform_interface/unifiedpush_platform_interface.dart';

import '../../shared/push/push_ports.dart';

/// UnifiedPush, only on Android: another app the user picked carries the
/// pushes, and CodeWalk runs nothing for it (ADR-081).
PushDistributor? platformPushDistributor() =>
    defaultTargetPlatform == TargetPlatform.android
    ? UnifiedPushDistributor(UnifiedPushPlatform.instance)
    : null;

final class UnifiedPushDistributor implements PushDistributor {
  UnifiedPushDistributor(this._push) {
    _events = StreamController<PushEvent>.broadcast(
      onListen: () => _listen().ignore(),
    );
  }

  final UnifiedPushPlatform _push;
  late final StreamController<PushEvent> _events;
  Future<void>? _ready;

  @override
  Stream<PushEvent> get events => _events.stream;

  /// What came before anyone listened is delivered then, so it is asked for
  /// only once somebody does.
  Future<void> _listen() => _ready ??= _push
      .initializeCallback(
        onNewEndpoint: (endpoint, instance) =>
            _events.add(PushAddressed(instance, endpoint.url)),
        onRegistrationFailed: (reason, instance) => _events.add(
          PushEnded(instance, needsVapid: reason == FailedReason.vapidRequired),
        ),
        onUnregistered: (instance) =>
            _events.add(PushEnded(instance, unregistered: true)),
        onMessage: (message, instance) =>
            _events.add(PushReceived(instance, message.content)),
      )
      .onError<Object>((error, stack) {
        // Tried again with the next call.
        _ready = null;
        Error.throwWithStackTrace(error, stack);
      });

  @override
  Future<bool> choose() => _push.tryUseCurrentOrDefaultDistributor();

  @override
  Future<void> register(String profileId) async {
    await _listen();
    await _push.register(profileId, const [], null, null);
  }

  @override
  Future<void> unregister(String profileId, {bool keepChoice = false}) async {
    final chosen = keepChoice ? await _push.getDistributor() : null;
    await _push.unregister(profileId);
    if (chosen != null) await _push.saveDistributor(chosen);
  }

  @override
  Future<({bool any, bool inUse})> state() async => (
    any: (await _push.getDistributors(const [])).isNotEmpty,
    inUse: await _push.getDistributor() != null,
  );
}

/// Posts as a server does: JSON, once, without following a redirect.
Future<bool> postPush(String url, Uint8List content) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final request = await client.postUrl(Uri.parse(url))
      ..followRedirects = false
      ..headers.contentType = ContentType.json
      ..contentLength = content.length
      ..add(content);
    final answer = await request.close().timeout(const Duration(seconds: 15));
    return answer.statusCode >= 200 && answer.statusCode < 300;
  } on Object {
    return false;
  } finally {
    client.close(force: true);
  }
}
