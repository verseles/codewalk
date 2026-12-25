import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

import '../../shared/attention/attention.dart';

/// The browser's notifications (#309). The page shows them itself, as a
/// worker's click would not bring its tab to the front.
AttentionNoticePort? platformAttentionNotices() => _BrowserNotices();

final class _BrowserNotices implements AttentionNoticePort {
  final _taps = StreamController<AttentionResponse>.broadcast();
  final _shown = <String, web.Notification>{};

  /// A phone's browser refuses a page's notification when it is built, so it
  /// is not tried there.
  static final bool _phone = const {
    TargetPlatform.android,
    TargetPlatform.iOS,
  }.contains(defaultTargetPlatform);
  static final bool _available = !_phone && globalContext.has('Notification');

  @override
  AttentionSurface get surface =>
      _phone ? AttentionSurface.phoneBrowser : AttentionSurface.browser;

  @override
  Future<void> prepare(AttentionLabels labels) async {}

  @override
  Future<AttentionResponse?> launchTap({Set<String> keep = const {}}) async =>
      null;

  // A page's own notifications have no buttons.
  @override
  bool get answers => false;

  @override
  Future<bool> locked() async => false;

  @override
  Stream<AttentionResponse> get taps => _taps.stream;

  static AttentionPermission _permission(String state) => switch (state) {
    'granted' => AttentionPermission.granted,
    'denied' => AttentionPermission.denied,
    _ => AttentionPermission.needsGesture,
  };

  @override
  Future<AttentionPermission> permission() async => _available
      ? _permission(web.Notification.permission)
      : AttentionPermission.unavailable;

  @override
  Future<AttentionPermission> request() async {
    if (!_available) return AttentionPermission.unavailable;
    await web.Notification.requestPermission().toDart;
    return permission();
  }

  @override
  Future<void> openSystemSettings() async {}

  @override
  Future<void> show(AttentionNotice notice) async {
    if (!_available) throw StateError('No notifications');
    final shown = web.Notification(
      notice.title,
      web.NotificationOptions(
        body: notice.body,
        tag: notice.id,
        icon: 'icons/Icon-192.png',
        silent: !notice.sound,
      ),
    );
    _shown[notice.id] = shown;
    shown.onclick = ((web.Event event) {
      event.preventDefault();
      web.window.focus();
      shown.close();
      if (!_taps.isClosed) _taps.add(AttentionResponse(notice.route));
    }).toJS;
  }

  @override
  Future<void> withdraw(String id) async => _shown.remove(id)?.close();

  @override
  Future<void> withdrawAll() async {
    for (final id in _shown.keys.toList()) {
      await withdraw(id);
    }
  }

  @override
  void dispose() => unawaited(_taps.close());
}
