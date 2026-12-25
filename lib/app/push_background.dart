import 'package:flutter/widgets.dart';

import '../features/attention/attention_text.dart';
import '../features/push/push_receiver.dart';
import '../platform/notifications/attention_notices.dart';
import '../platform/push/push_distributor.dart';
import '../platform/push/push_ledger.dart';
import '../platform/push/push_opencode.dart';
import '../platform/push/push_secrets.dart';
import '../platform/push/push_store.dart';
import '../platform/sessions/session_mute_store.dart';
import '../platform/storage/metadata_store.dart';
import '../platform/storage/preferences_backend.dart';
import '../shared/attention/attention.dart';
import '../shared/l10n/generated/v2_localizations.dart';
import '../shared/l10n/l10n_bridge.dart';
import '../shared/push/push_ports.dart';
import 'app_preferences_controller.dart';

/// What the system starts, without any screen, to deliver a push while the app
/// is closed (#688). It only shows and removes notifications: it never talks
/// to a server.
void runPushBackground() {
  final distributor = platformPushDistributor();
  final notices = platformAttentionNotices();
  if (distributor == null || notices is! PushNoticePort) return;
  final port = notices! as PushNoticePort;
  final store = PushStore(SecurePushSecrets());
  var queue = Future<void>.value();
  distributor.events.listen((event) {
    if (event is! PushReceived) return;
    queue = queue
        .then((_) => _deliver(event, store, notices, port))
        .catchError((Object _) {});
  });
}

/// The settings are read for each message: the app may have changed them.
Future<void> _deliver(
  PushReceived event,
  PushStore store,
  AttentionNoticePort notices,
  PushNoticePort port,
) async {
  final metadata = V2MetadataStore(backend: PreferencesMetadataBackend());
  final preferences = AppPreferencesController(store: metadata);
  final mutes = SessionMuteStore(store: metadata);
  try {
    await preferences.initialize();
    await mutes.initialize();
    final localizations = L10nBridge(
      locale:
          preferences.locale ??
          resolveV2LocaleList(
            WidgetsBinding.instance.platformDispatcher.locales,
            V2Localizations.supportedLocales,
          ),
    );
    await notices.prepare(attentionLabels(localizations.current));
    await PushReceiver(
      store: store,
      ledger: PushLedger(store: metadata),
      opener: const OpenCodePushOpener(),
      port: port,
      preferences: preferences,
      mutes: mutes,
      localizations: localizations,
    ).receive(event.profileId, event.content);
  } finally {
    preferences.dispose();
    mutes.dispose();
  }
}
