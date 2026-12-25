import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:window_manager/window_manager.dart';

import '../../shared/attention/attention.dart';
import 'attention_background_io.dart';

/// The system's notifications (#309, ADR-076).
AttentionNoticePort? platformAttentionNotices() =>
    switch (defaultTargetPlatform) {
      TargetPlatform.android ||
      TargetPlatform.linux ||
      TargetPlatform.macOS ||
      TargetPlatform.windows => PluginAttentionNotices(),
      _ => null,
    };

/// The application's id, which its installed icon is named by.
const _iconName = 'com.verseles.codewalk';
const _silentChannel = 'attention_silent';

/// How the system of [platform] shows [notice].
@visibleForTesting
NotificationDetails attentionNoticeDetails(
  AttentionNotice notice,
  AttentionLabels labels,
  TargetPlatform platform,
) => switch (platform) {
  TargetPlatform.android => NotificationDetails(
    android: AndroidNotificationDetails(
      notice.sound ? 'attention_${notice.kind.name}' : _silentChannel,
      notice.sound ? labels.kinds[notice.kind]! : labels.silent,
      importance: notice.sound ? _importance(notice.kind) : Importance.low,
      priority: !notice.sound
          ? Priority.low
          : notice.kind == AttentionKind.finished
          ? Priority.defaultPriority
          : Priority.high,
      playSound: notice.sound,
      enableVibration: notice.sound,
      silent: notice.alerted,
      styleInformation: BigTextStyleInformation(notice.body),
      // A locked screen that hides sensitive content shows only the app.
      visibility: NotificationVisibility.private,
      tag: notice.id,
      actions: [
        for (final action in notice.actions)
          AndroidNotificationAction(
            action.id,
            action.label,
            // Android asks to unlock before it opens an app.
            showsUserInterface: action.opensApp,
            // It leaves once the answer is known to have been taken.
            cancelNotification: false,
            inputs: [
              if (action.kind == AttentionActionKind.reply)
                AndroidNotificationActionInput(label: action.label),
            ],
          ),
      ],
    ),
  ),
  TargetPlatform.macOS => NotificationDetails(
    macOS: DarwinNotificationDetails(
      presentAlert: true,
      presentBanner: true,
      presentList: true,
      presentBadge: false,
      presentSound: notice.sound,
    ),
  ),
  TargetPlatform.windows => NotificationDetails(
    windows: WindowsNotificationDetails(
      audio: notice.sound ? null : WindowsNotificationAudio.silent(),
    ),
  ),
  _ => NotificationDetails(
    linux: LinuxNotificationDetails(
      defaultActionName: labels.open,
      suppressSound: !notice.sound,
      // GNOME plays nothing without a named sound.
      sound: notice.sound ? ThemeLinuxSound('message-new-instant') : null,
      icon: ThemeLinuxIcon(_iconName),
    ),
  ),
};

Importance _importance(AttentionKind kind) => kind == AttentionKind.finished
    ? Importance.defaultImportance
    : Importance.high;

/// flutter_local_notifications behind the port.
final class PluginAttentionNotices
    implements AttentionNoticePort, PushNoticePort {
  PluginAttentionNotices({
    FlutterLocalNotificationsPlugin? plugin,
    TargetPlatform? platform,
    Future<void> Function()? raise,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
       _platform = platform ?? defaultTargetPlatform,
       _raise = raise ?? _raiseWindow;

  final FlutterLocalNotificationsPlugin _plugin;
  final TargetPlatform _platform;
  final Future<void> Function() _raise;
  final _taps = StreamController<AttentionResponse>.broadcast();
  AttentionBackgroundPort? _background;
  final _shown = <String>{};
  late AttentionLabels _labels;
  Future<void>? _ready;

  /// Whether the Linux service reads markup in a body.
  bool _markup = false;

  @override
  AttentionSurface get surface => switch (_platform) {
    TargetPlatform.android => AttentionSurface.android,
    TargetPlatform.macOS => AttentionSurface.macOS,
    _ => AttentionSurface.desktop,
  };

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  MacOSFlutterLocalNotificationsPlugin? get _macOS => _plugin
      .resolvePlatformSpecificImplementation<
        MacOSFlutterLocalNotificationsPlugin
      >();

  @override
  Future<void> prepare(AttentionLabels labels) async {
    _labels = labels;
    await (_ready ??= _initialize());
    if (_platform != TargetPlatform.android) return;
    // Created before the first notification, so the system lists them.
    await _android?.createNotificationChannel(
      AndroidNotificationChannel(
        _silentChannel,
        labels.silent,
        importance: Importance.low,
        playSound: false,
        enableVibration: false,
      ),
    );
    for (final kind in AttentionKind.values) {
      await _android?.createNotificationChannel(
        AndroidNotificationChannel(
          'attention_${kind.name}',
          labels.kinds[kind]!,
          importance: _importance(kind),
        ),
      );
    }
  }

  /// The plugin starts once. Without a session bus its own subscriptions
  /// fail apart from the call on Linux, so all of it runs in a zone.
  Future<void> _initialize() {
    final done = Completer<void>();
    void fail(Object error, StackTrace stack) {
      if (!done.isCompleted) done.completeError(error, stack);
    }

    runZonedGuarded(() async {
      final ready = await _plugin.initialize(
        settings: InitializationSettings(
          android: const AndroidInitializationSettings('ic_stat_codewalk'),
          macOS: const DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
          linux: LinuxInitializationSettings(defaultActionName: _labels.open),
          windows: const WindowsInitializationSettings(
            appName: 'CodeWalk',
            // What CodeWalk 1 registered, so Windows keeps one entry.
            appUserModelId: 'com.codewalk.app',
            guid: '1f111f3e-6f5e-4fca-9ba2-2c9f8f9ddc7a',
          ),
        ),
        onDidReceiveNotificationResponse: _tapped,
        onDidReceiveBackgroundNotificationResponse:
            _platform == TargetPlatform.android
            ? attentionBackgroundResponse
            : null,
      );
      // macOS answers with the permission, which is not asked for here.
      if (ready == false && _platform != TargetPlatform.macOS) {
        throw StateError('No notifications');
      }
      if (!done.isCompleted) done.complete();
    }, fail);
    return done.future;
  }

  void _tapped(NotificationResponse response) {
    final tap = _read(response);
    if (tap == null) return;
    unawaited(_raise().then((_) => _add(tap)));
  }

  AttentionResponse? _read(NotificationResponse? response) => attentionResponse(
    response?.payload,
    action: response?.actionId,
    input: response?.input,
  );

  void _add(AttentionResponse tap) {
    if (!_taps.isClosed) _taps.add(tap);
  }

  /// Android and macOS bring the app to the front by themselves.
  static Future<void> _raiseWindow() async {
    if (defaultTargetPlatform != TargetPlatform.linux &&
        defaultTargetPlatform != TargetPlatform.windows) {
      return;
    }
    try {
      await windowManager.ensureInitialized();
      if (await windowManager.isMinimized()) await windowManager.restore();
      await windowManager.show();
      await windowManager.focus();
    } on Object {
      // The compositor may only mark the window; the page opens anyway.
    }
  }

  @override
  Stream<AttentionResponse> get taps => _taps.stream;

  /// Only Android both shows buttons that open the app and asks to unlock
  /// before it does.
  @override
  bool get answers => _platform == TargetPlatform.android;

  static const _lock = MethodChannel('com.verseles.codewalk/v2-device-lock');

  @override
  Future<bool> locked() async {
    if (_platform != TargetPlatform.android) return false;
    try {
      return await _lock.invokeMethod<bool>('locked') ?? true;
    } on Object {
      return true;
    }
  }

  @override
  Future<AttentionResponse?> launchTap({Set<String> keep = const {}}) async {
    await _ready;
    AttentionResponse? tap;
    if (answers && !_taps.isClosed) {
      _background ??= AttentionBackgroundPort(_add);
    }
    if (surface != AttentionSurface.desktop) {
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        tap = _read(launch!.notificationResponse);
      }
    }
    // Nothing of an earlier run is followed any more, so an answered request
    // would stay on screen.
    if (keep.isEmpty) {
      await _plugin.cancelAll();
    } else {
      for (final active in await _plugin.getActiveNotifications()) {
        final id = active.id;
        if (id == null || keep.contains(active.tag)) continue;
        await _plugin.cancel(id: id, tag: active.tag);
      }
    }
    return tap;
  }

  @override
  Future<AttentionPermission> permission() async {
    await _ready;
    switch (_platform) {
      case TargetPlatform.android:
        final enabled = await _android?.areNotificationsEnabled();
        return enabled ?? false
            ? AttentionPermission.granted
            : AttentionPermission.askable;
      case TargetPlatform.macOS:
        final enabled = (await _macOS?.checkPermissions())?.isEnabled;
        return enabled ?? false
            ? AttentionPermission.granted
            : AttentionPermission.askable;
      case TargetPlatform.linux:
        // Throws without a notification service.
        final linux = _plugin
            .resolvePlatformSpecificImplementation<
              LinuxFlutterLocalNotificationsPlugin
            >();
        _markup = (await linux!.getCapabilities()).bodyMarkup;
        return AttentionPermission.granted;
      default:
        return AttentionPermission.granted;
    }
  }

  @override
  Future<AttentionPermission> request() async {
    await _ready;
    final granted = switch (_platform) {
      TargetPlatform.android =>
        await _android?.requestNotificationsPermission(),
      TargetPlatform.macOS => await _macOS?.requestPermissions(
        alert: true,
        sound: true,
      ),
      _ => true,
    };
    return granted ?? false
        ? AttentionPermission.granted
        : AttentionPermission.denied;
  }

  @override
  Future<void> openSystemSettings() async {
    await _ready;
    await _android?.openAppNotificationSettings();
    await _macOS?.openAppNotificationSettings();
  }

  @override
  Future<void> show(AttentionNotice notice) async {
    await showPushed(notice);
    _shown.add(notice.id);
  }

  @override
  Future<void> showPushed(AttentionNotice notice) async {
    await _ready;
    await _plugin.show(
      id: attentionSlot(notice.id),
      title: notice.title,
      body: _markup
          ? const HtmlEscape(HtmlEscapeMode.element).convert(notice.body)
          : notice.body,
      notificationDetails: attentionNoticeDetails(notice, _labels, _platform),
      payload: attentionPayload(notice),
    );
  }

  @override
  Future<void> cancelPushed(String id) async {
    _shown.remove(id);
    await _plugin.cancel(id: attentionSlot(id), tag: id);
  }

  @override
  Future<void> withdraw(String id) async {
    // On Android a push may have shown it (#688).
    if (!_shown.remove(id) && _platform != TargetPlatform.android) return;
    await _plugin.cancel(id: attentionSlot(id), tag: id);
    // Windows removes a single one only for an app with a package.
    if (_platform == TargetPlatform.windows && _shown.isEmpty) {
      await _plugin.cancelAll();
    }
  }

  /// Only the ones shown here: on Android the updater has its own.
  @override
  Future<void> withdrawAll() async {
    for (final id in _shown.toList()) {
      await withdraw(id);
    }
  }

  @override
  void dispose() {
    _background?.close();
    unawaited(_taps.close());
  }
}
