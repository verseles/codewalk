import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';

/// What the distributor, the other app that carries the pushes, tells (#688).
sealed class PushEvent {
  const PushEvent(this.profileId);

  /// The saved server it is for.
  final String profileId;
}

/// Where to post from now on.
final class PushAddressed extends PushEvent {
  const PushAddressed(super.profileId, this.url);
  final String url;
}

final class PushReceived extends PushEvent {
  const PushReceived(super.profileId, this.content);
  final Uint8List content;
}

/// It no longer delivers for that server, or never began to.
final class PushEnded extends PushEvent {
  const PushEnded(
    super.profileId, {
    this.needsVapid = false,
    this.unregistered = false,
  });

  /// It carries only the browsers' own kind of push, which no harness sends.
  final bool needsVapid;

  /// One that was in use ended, instead of a new one that failed.
  final bool unregistered;
}

/// The distributor of the system. Only a platform implementation talks to it.
abstract interface class PushDistributor {
  Stream<PushEvent> get events;

  /// Uses the one in use or the one the user picks, when there are several.
  /// False without any.
  Future<bool> choose();

  /// Has it deliver for [profileId]; the address comes as a [PushAddressed],
  /// also again when nothing changed.
  Future<void> register(String profileId);

  /// Stops delivering for [profileId]. The system forgets the user's choice
  /// with the last one: [keepChoice] makes it again, for what comes next.
  Future<void> unregister(String profileId, {bool keepChoice = false});

  /// Whether any app of that kind is installed, and whether one is in use.
  Future<({bool any, bool inUse})> state();
}

enum PushSupport { offered, missing, unauthorized, unreachable }

/// A server that can notify a phone while the app is closed: the capability
/// `attention.push`. Its messages are opened by [PushOpener].
abstract interface class PushServer {
  /// Whether it can, whether it knows this phone and whether it paused it.
  /// Only reads.
  Future<({PushSupport support, bool registered, bool paused})> read(
    String device,
  );

  /// Tells it to post to [url] until [until]. Returns what opens the messages;
  /// without it, whether it said no or may not have been told.
  Future<({String? secret, bool refused})> register({
    required String device,
    required String url,
    required ({String private, String public}) keys,
    required DateTime until,
    required bool attentionOnly,
  });
  Future<void> remove(String device);
  void close();
}

typedef PushServerFactory =
    PushServer? Function(
      EndpointProfile profile,
      EndpointCredential credential,
    );

/// The keys and messages of the harnesses that push.
abstract interface class PushOpener {
  ({String private, String public}) newKeys();

  /// The largest message a server sends, sealed so that only this phone could
  /// open it, to test that a distributor carries it whole.
  Uint8List sample();

  /// What [content] tells, or null when [secret] does not open it or it tells
  /// nothing to show.
  AttentionPush? open(
    Uint8List content, {
    required String secret,
    required String device,
    required HostId host,
  });
}

/// Posts [content] to the phone's own address: whether it was taken.
typedef PushPost = Future<bool> Function(String url, Uint8List content);
