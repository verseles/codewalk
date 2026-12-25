import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../shared/attention/attention.dart';

const _portName = 'cw2.attention';

/// How long the app has to say that it took the button.
const _answerWait = Duration(seconds: 2);

/// Receives in the app the buttons that do not open it (#691): the plugin
/// tells of them in an engine of its own, which never sends anything.
final class AttentionBackgroundPort {
  AttentionBackgroundPort(this.received) {
    // A former engine of this process may have left its name behind.
    IsolateNameServer.removePortNameMapping(_portName);
    IsolateNameServer.registerPortWithName(_port.sendPort, _portName);
    _port.listen(_told);
  }

  final void Function(AttentionResponse response) received;
  final _port = ReceivePort();

  void _told(Object? message) {
    if (message case [
      final String payload,
      final String action,
      final int deadline,
      final SendPort taken,
    ]) {
      // The other side gave up by then and said that nothing was sent.
      if (DateTime.now().millisecondsSinceEpoch >= deadline) return;
      final response = attentionResponse(payload, action: action);
      // The others open the app and arrive there by themselves.
      if (response?.action != AttentionActionKind.refuse.name) return;
      taken.send(true);
      received(response!);
    }
  }

  void close() {
    IsolateNameServer.removePortNameMapping(_portName);
    _port.close();
  }
}

/// Hands a button to the running app. Without one nothing is sent, and the
/// notification says to open it.
@pragma('vm:entry-point')
Future<void> attentionBackgroundResponse(NotificationResponse response) async {
  final payload = response.payload;
  final action = response.actionId;
  if (payload == null || action == null) return;
  final app = IsolateNameServer.lookupPortByName(_portName);
  if (app != null) {
    final taken = ReceivePort();
    // The app's own limit is shorter, so both never act.
    final deadline = DateTime.now().add(_answerWait ~/ 2);
    app.send([
      payload,
      action,
      deadline.millisecondsSinceEpoch,
      taken.sendPort,
    ]);
    final heard = await taken.first
        .then((_) => true)
        .timeout(_answerWait, onTimeout: () => false);
    taken.close();
    if (heard) return;
  }
  final tap = attentionResponse(payload, action: action);
  final ask = tap?.ask;
  if (tap == null || ask == null) return;
  WidgetsFlutterBinding.ensureInitialized();
  await FlutterLocalNotificationsPlugin().show(
    id: attentionSlot(tap.id),
    title: 'CodeWalk',
    body: ask.unsent,
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        'attention_silent',
        'CodeWalk',
        importance: Importance.low,
        priority: Priority.low,
        playSound: false,
        enableVibration: false,
        visibility: NotificationVisibility.private,
        tag: tap.id,
        styleInformation: BigTextStyleInformation(ask.unsent),
      ),
    ),
    payload: attentionPayload(
      AttentionNotice(
        id: tap.id,
        kind: AttentionKind.approval,
        title: 'CodeWalk',
        body: ask.unsent,
        route: tap.route,
      ),
    ),
  );
}
