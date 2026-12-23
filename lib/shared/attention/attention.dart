import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;

/// What asks for the user's attention (#309).
enum AttentionKind { approval, question, failed, finished }

/// How the notifications of one [AttentionKind] arrive.
enum AttentionMode { sound, silent, off }

/// The kind of a pending request; one this app does not know still waits for
/// the user, as an approval.
AttentionKind attentionKindOf(InteractionKind? kind) => switch (kind) {
  InteractionKind.question || InteractionKind.form => AttentionKind.question,
  _ => AttentionKind.approval,
};

/// One cause that asks for the user, held while the cause lasts.
final class AttentionItem {
  const AttentionItem({
    required this.id,
    required this.kind,
    required this.session,
    required this.asker,
    this.title = '',
    this.directory,
    this.outcomeKnown = true,
    this.request,
  });

  /// Names the cause across reads, reconnects and views.
  final String id;
  final AttentionKind kind;

  /// The conversation, and the session that asks: itself or a sub-agent.
  final SessionRef session;
  final SessionRef asker;

  /// The conversation's title, empty when it is not known.
  final String title;

  /// The conversation's project, when it is known.
  final String? directory;

  /// Whether the endpoint said how the turn ended.
  final bool outcomeKnown;

  /// The pending request, when it was read. An answer from a notification
  /// (#691) checks it again before it sends anything.
  final InteractionRequest? request;
}

/// What one system notification shows and where its tap leads.
final class AttentionNotice {
  const AttentionNotice({
    required this.id,
    required this.kind,
    required this.title,
    required this.body,
    required this.route,
    this.sound = true,
  });
  final String id;
  final AttentionKind kind;
  final String title;
  final String body;
  final String route;
  final bool sound;
}

String attentionAskId(SessionRef asker, String request) =>
    jsonEncode(['ask', asker.storageKey, request]);

/// A session that waits without saying which request it waits for.
String attentionWaitId(SessionRef asker, AttentionKind kind) =>
    jsonEncode(['wait', asker.storageKey, kind.name]);

/// The end of a turn: a newer one takes the place of the last.
String attentionTurnId(SessionRef session) =>
    jsonEncode(['turn', session.storageKey]);

/// The number the system knows [id] by: the same in every process, so a
/// receiver outside the app writes over the same notification (#688).
int attentionSlot(String id) {
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(id)) {
    hash ^= byte;
    // Multiplied in halves, which a browser's numbers hold exactly.
    hash =
        ((hash & 0xffff) * 0x01000193 +
            ((((hash >> 16) * 0x01000193) & 0xffff) << 16)) &
        0xffffffff;
  }
  return hash & 0x7fffffff;
}

String attentionRoute(SessionRef session) => Uri(
  pathSegments: ['', 's', session.host.value, session.nativeId],
).toString();

/// What the system gives back at a tap: ids only, never content.
String attentionPayload(AttentionNotice notice) =>
    jsonEncode({'v': 1, 'id': notice.id, 'route': notice.route});

/// The route of [payload], or null when this app did not write it.
String? attentionPayloadRoute(String? payload) {
  if (payload == null || payload.length > 16 * 1024) return null;
  try {
    return switch (jsonDecode(payload)) {
      {'v': 1, 'route': final String route} when route.startsWith('/s/') =>
        route,
      _ => null,
    };
  } on FormatException {
    return null;
  }
}

/// Whether the user looks at the app: it has the focus. On Android the
/// notification shade and a permission dialog only make it inactive, while a
/// window or a tab without focus elsewhere is not looked at.
bool appAttended(AppLifecycleState? state) => switch (state) {
  null || AppLifecycleState.resumed => true,
  AppLifecycleState.inactive =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android,
  _ => false,
};

enum AttentionPermission {
  granted,

  /// Not granted, and the app may ask for it.
  askable,

  /// Only a tap of the user may ask for it, as in a browser.
  needsGesture,
  denied,

  /// Nothing here can show a notification.
  unavailable,
}

/// Where notifications show, for what the settings say and offer.
enum AttentionSurface { android, macOS, desktop, browser, phoneBrowser }

/// The words the system itself shows outside a notification's text.
final class AttentionLabels {
  const AttentionLabels({
    required this.kinds,
    required this.silent,
    required this.open,
  });
  final Map<AttentionKind, String> kinds;
  final String silent;
  final String open;
}

/// The notifications of the system or the browser. Only a platform
/// implementation talks to them; tests stand in for it.
abstract interface class AttentionNoticePort {
  AttentionSurface get surface;

  /// Gets ready with the current [labels]; called again when they change.
  Future<void> prepare(AttentionLabels labels);

  /// The route of the notification that opened the app, asked once at the
  /// start. The ones an earlier run left are removed after it.
  Future<String?> launchTap();

  /// The routes of the notifications tapped while the app runs; the app was
  /// brought to the front already.
  Stream<String> get taps;

  Future<AttentionPermission> permission();
  Future<AttentionPermission> request();

  /// Opens the system's own settings of this app's notifications, where it
  /// has them ([AttentionSurface.android] and [AttentionSurface.macOS]).
  Future<void> openSystemSettings();

  /// Shows [notice], in the place of the one with its id. It throws when the
  /// system has no notification service.
  Future<void> show(AttentionNotice notice);

  /// Removes one notification. Windows cannot remove a single one of an app
  /// without a package: there all leave once none is wanted.
  Future<void> withdraw(String id);
  Future<void> withdrawAll();
  void dispose();
}
