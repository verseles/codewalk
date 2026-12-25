import 'dart:async';
import 'dart:typed_data';

import 'package:codewalk/platform/push/push_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/attention/attention.dart';
import 'package:codewalk/shared/push/push_ports.dart';
import 'package:codewalk_core/codewalk_core.dart';

final class FakePushSecrets implements PushSecrets {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<void> remove(String key) async => values.remove(key);
}

final class MemoryBackend implements MetadataBackend {
  final values = <String, Object>{};
  @override
  Future<Object?> read(String key) async => values[key];
  @override
  Future<void> write(String key, Object value) async => values[key] = value;
  @override
  Future<void> remove(String key) async => values.remove(key);
}

final class FakeDistributor implements PushDistributor {
  final _events = StreamController<PushEvent>.broadcast(sync: true);
  final calls = <String>[];
  bool present = true;

  /// What it answers to a registration; null stays silent.
  PushEvent? Function(String id) address = (id) =>
      PushAddressed(id, 'https://relay.example/$id');

  void send(PushEvent event) => _events.add(event);

  @override
  Stream<PushEvent> get events => _events.stream;
  @override
  Future<bool> choose() async {
    calls.add('choose');
    return chosen = present;
  }

  /// As the connector: the choice leaves with the last registration, and
  /// without one a registration is not answered.
  bool chosen = false;
  final _delivers = <String>{};
  @override
  Future<({bool any, bool inUse})> state() async =>
      (any: present, inUse: chosen);

  @override
  Future<void> register(String profileId) async {
    calls.add('register $profileId');
    if (!chosen) return;
    _delivers.add(profileId);
    final answer = address(profileId);
    if (answer != null) scheduleMicrotask(() => send(answer));
  }

  @override
  Future<void> unregister(String profileId, {bool keepChoice = false}) async {
    calls.add('unregister $profileId');
    _delivers.remove(profileId);
    if (_delivers.isEmpty && !keepChoice) chosen = false;
  }
}

final class FakePushServer implements PushServer {
  PushSupport support = PushSupport.offered;
  final devices = <String>{};
  bool paused = false;
  String? secret = 'SECRET';
  bool refuses = true;
  final registered = <({String url, DateTime until, bool attentionOnly})>[];
  int closes = 0;

  @override
  Future<({PushSupport support, bool registered, bool paused})> read(
    String device,
  ) async =>
      (support: support, registered: devices.contains(device), paused: paused);

  @override
  Future<({String? secret, bool refused})> register({
    required String device,
    required String url,
    required ({String private, String public}) keys,
    required DateTime until,
    required bool attentionOnly,
  }) async {
    if (secret != null) devices.add(device);
    registered.add((url: url, until: until, attentionOnly: attentionOnly));
    return (secret: secret, refused: refuses);
  }

  @override
  Future<void> remove(String device) async => devices.remove(device);
  @override
  void close() => closes++;
}

/// Opens whatever it is given as what [next] says.
final class FakeOpener implements PushOpener {
  AttentionPush? next;
  String? opened;
  @override
  ({String private, String public}) newKeys() => (private: 'A', public: 'B');
  @override
  Uint8List sample() => Uint8List.fromList([1, 2, 3]);
  @override
  AttentionPush? open(
    Uint8List content, {
    required String secret,
    required String device,
    required HostId host,
  }) {
    opened = '$secret $host';
    return next;
  }
}

final class FakePushNotices implements PushNoticePort {
  final up = <String, AttentionNotice>{};
  int shows = 0;
  @override
  Future<void> showPushed(AttentionNotice notice) async {
    shows++;
    up[notice.id] = notice;
  }

  @override
  Future<void> cancelPushed(String id) async => up.remove(id);
}
