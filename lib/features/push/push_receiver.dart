import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';

import '../../app/app_preferences_controller.dart';
import '../../platform/push/push_ledger.dart';
import '../../platform/push/push_store.dart';
import '../../platform/sessions/session_mute_store.dart';
import '../../shared/attention/attention.dart';
import '../../shared/l10n/l10n_bridge.dart';
import '../../shared/push/push_ports.dart';
import '../attention/attention_text.dart';

/// Shows and takes back what servers push (#688), in the app or, with it
/// closed, in the engine the system starts for a message.
final class PushReceiver {
  PushReceiver({
    required this.store,
    required this.ledger,
    required this.opener,
    required this.port,
    required this.preferences,
    required this.mutes,
    required this.localizations,
    this.shows,
    this.told,
    this.shown,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final PushStore store;
  final PushLedger ledger;
  final PushOpener opener;
  final PushNoticePort port;
  final AppPreferencesController preferences;
  final SessionMuteStore mutes;
  final L10nBridge localizations;

  /// Whether the running app has the item's conversation in front, and whether
  /// it told the user of it already.
  final bool Function(AttentionItem item)? shows;
  final bool Function(AttentionItem item, DateTime at)? told;

  /// Tells the running app that the notification of an id is up.
  final void Function(String id)? shown;
  final DateTime Function() _now;

  /// Handles a message for the server [profileId]. False when it could not be
  /// opened, being of nobody this phone registered with, or came before.
  Future<bool> receive(String profileId, Uint8List content) {
    // One after the other: a clear may follow its notice at once.
    final result = _queue.then((_) => _receive(profileId, content));
    _queue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<void> _queue = Future.value();

  Future<bool> _receive(String profileId, Uint8List content) async {
    final registration = await store.read(profileId);
    final secret = registration?.secret;
    if (secret == null || !preferences.attentionPush) return false;
    final device = await store.madeDevice();
    if (device == null) return false;
    if (!mutes.loaded) await mutes.initialize();
    if (!mutes.loaded) return false;
    final host = HostId(profileId);
    final push = opener.open(
      content,
      secret: secret,
      device: device,
      host: host,
    );
    if (push == null) return false;
    switch (push) {
      case AttentionPushClear():
        final gone = await ledger.clear(host, push);
        // As one that takes nothing back, which may be a repeated one.
        if (gone.isEmpty) return true;
        for (final id in gone) {
          await port.cancelPushed(id);
        }
      case AttentionPushNotice():
        // A repeated one is no sign of life.
        if (!await ledger.isNew(host, push)) return false;
        await _show(host, push);
    }
    await store.update(
      profileId,
      (saved) => saved.copyWith(lastAt: _now().toUtc()),
    );
    return true;
  }

  /// Removes what is up of [host], or of every server.
  Future<void> clear([HostId? host]) {
    // After the one being shown, which is not written down yet.
    final result = _queue.then((_) => _clear(host));
    _queue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<void> _clear(HostId? host) async {
    final shown = await ledger.shown(host);
    for (final id in shown) {
      await port.cancelPushed(id);
    }
    await ledger.dismiss(shown);
  }

  Future<void> _show(HostId host, AttentionPushNotice push) async {
    final request = push.request;
    final item = AttentionItem(
      id: request == null
          ? attentionTurnId(push.session)
          : attentionAskId(push.asker, request),
      kind: switch (push.kind) {
        AttentionPushKind.approval => AttentionKind.approval,
        AttentionPushKind.question => AttentionKind.question,
        AttentionPushKind.failed => AttentionKind.failed,
        AttentionPushKind.finished => AttentionKind.finished,
      },
      session: push.session,
      asker: push.asker,
      title: push.title,
    );
    final mode = preferences.attentionMode(item.kind);
    // Also what is not shown is kept: a new engine gets the last messages
    // again, and what the app told is taken back by the server too.
    if (told?.call(item, push.time) ?? false) {
      await ledger.show(host, push, item.id);
      return;
    }
    if (mode == AttentionMode.off ||
        mutes.isMuted(push.session) ||
        (shows?.call(item) ?? false)) {
      await ledger.show(host, push, item.id);
      // One of an earlier turn may still be up.
      await port.cancelPushed(item.id);
      await ledger.dismiss({item.id});
      return;
    }
    await port.showPushed(
      attentionNotice(
        localizations.current,
        item,
        target: push.session,
        detail: push.detail,
        hidden: preferences.attentionHideContent,
        sound: mode == AttentionMode.sound,
      ),
    );
    // Kept only once it is up: the engine may end at any moment.
    await ledger.show(host, push, item.id);
    shown?.call(item.id);
  }
}
