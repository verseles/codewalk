import 'dart:typed_data';

import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/app/attention_controller.dart';
import 'package:codewalk/features/push/push_controller.dart';
import 'package:codewalk/features/push/push_receiver.dart';
import 'package:codewalk/features/push/push_settings_card.dart';
import 'package:codewalk/platform/push/push_ledger.dart';
import 'package:codewalk/platform/push/push_store.dart';
import 'package:codewalk/platform/sessions/session_mute_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/attention/attention.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/l10n/l10n_bridge.dart';
import 'package:codewalk/shared/push/push_ports.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../sessions/fakes.dart';
import 'push_fakes.dart';

const _a = 'profile_a';
SessionRef _ref(String id) =>
    SessionRef(const HostId(_a), const HarnessInstanceId(_a), id);

final class _Rig {
  _Rig(this.tester) {
    final metadata = V2MetadataStore(backend: MemoryBackend());
    preferences = AppPreferencesController(store: metadata);
    mutes = SessionMuteStore(store: metadata);
    ledger = PushLedger(store: metadata, now: () => now);
    receiver = PushReceiver(
      store: store,
      ledger: ledger,
      opener: opener,
      port: notices,
      preferences: preferences,
      mutes: mutes,
      localizations: L10nBridge(),
      told: (item, _) => known.contains(item.id),
      shows: (item) => front.contains(item.session),
      shown: alerted.add,
      now: () => now,
    );
    push = controller();
  }

  PushController controller() => PushController(
    distributor: distributor,
    servers: (profile, _) => servers[profile.id],
    opener: opener,
    post: (url, content) async {
      posted.add(url);
      if (loses) return true;
      distributor.send(PushReceived(url.split('/').last, content));
      return true;
    },
    store: store,
    receiver: receiver,
    hosts: catalog.hosts,
    preferences: preferences,
    now: () => now,
  );

  final WidgetTester tester;
  final catalog = CatalogRig();
  DateTime now = DateTime.utc(2026, 1, 10);
  final secrets = FakePushSecrets();
  late final store = PushStore(secrets);
  final opener = FakeOpener();
  final notices = FakePushNotices();
  final distributor = FakeDistributor();
  final servers = {_a: FakePushServer()};
  final posted = <String>[];
  final known = <String>{};
  final front = <SessionRef>{};
  final alerted = <String>[];
  bool loses = false;
  late final AppPreferencesController preferences;
  late final SessionMuteStore mutes;
  late final PushLedger ledger;
  late final PushReceiver receiver;
  late final PushController push;

  FakePushServer get server => servers[_a]!;
  PushStatus? get status => push.entries.firstOrNull?.status;

  Future<void> start({bool on = true}) async {
    await catalog.save('a');
    await catalog.save('b');
    await catalog.sessions.initialize();
    await mutes.initialize();
    push.start();
    if (on) await push.setEnabled(true);
    await settle();
  }

  Future<void> settle([int seconds = 0]) async {
    for (var i = 0; i < 30; i++) {
      await tester.pump();
    }
    if (seconds > 0) await tester.pump(Duration(seconds: seconds));
    for (var i = 0; i < 30; i++) {
      await tester.pump();
    }
  }

  void dispose() {
    push.dispose();
    preferences.dispose();
    mutes.dispose();
    catalog.dispose();
  }
}

AttentionPushNotice _notice({
  int second = 1,
  AttentionPushKind kind = AttentionPushKind.approval,
}) => AttentionPushNotice(
  time: DateTime.utc(2026, 1, 9, 23, 0, second),
  id: kind == AttentionPushKind.approval ? 'per_1' : 'ses_a',
  kind: kind,
  session: _ref('ses_a'),
  asker: _ref('ses_child'),
  request: kind == AttentionPushKind.approval ? 'per_1' : null,
  title: 'Fix it',
  detail: 'shell: git push',
);

void main() {
  Future<_Rig> start(WidgetTester tester, {bool on = true}) async {
    final rig = _Rig(tester);
    addTearDown(rig.dispose);
    await rig.start(on: on);
    return rig;
  }

  testWidgets('off it asks nobody, on it registers once', (tester) async {
    final rig = await start(tester, on: false);
    expect(rig.distributor.calls, isEmpty);
    expect(rig.secrets.values, isEmpty);
    await rig.push.setEnabled(true);
    await rig.settle();
    // The other server's harness pushes nothing: it is not listed.
    expect([for (final e in rig.push.entries) e.profile.id], [_a]);
    expect(rig.status, PushStatus.on);
    expect(rig.distributor.calls, ['choose', 'register $_a']);
    expect(rig.posted, ['https://relay.example/$_a']);
    final sent = rig.server.registered.single;
    expect(sent.url, 'https://relay.example/$_a');
    expect(sent.until, rig.now.add(PushController.life));
    expect(sent.attentionOnly, isFalse);
    expect(rig.server.closes, 1);
    // A return finds everything as it was: nothing is sent again.
    rig.push.refresh();
    await rig.settle();
    expect(rig.server.registered, hasLength(1));
    expect(rig.posted, hasLength(1));
    // Half of its life later it is renewed.
    rig.now = rig.now.add(const Duration(days: 16));
    rig.push.refresh();
    await rig.settle();
    expect(rig.server.registered, hasLength(2));
    expect(rig.posted, hasLength(1));
    // Forgotten by the server.
    rig.server.devices.clear();
    rig.push.refresh();
    await rig.settle();
    expect(rig.server.registered, hasLength(3));
  });

  testWidgets('says why a server cannot', (tester) async {
    final rig = await start(tester, on: false);
    Future<PushStatus?> now(void Function() change) async {
      change();
      rig.push.refresh();
      await rig.settle(31);
      return rig.status;
    }

    await rig.push.setEnabled(true);
    expect(
      await now(() => rig.server.support = PushSupport.missing),
      PushStatus.unsupported,
    );
    expect(
      await now(() => rig.server.support = PushSupport.unauthorized),
      PushStatus.needsSignIn,
    );
    expect(
      await now(() => rig.server.support = PushSupport.unreachable),
      PushStatus.unreachable,
    );
    rig.server
      ..support = PushSupport.offered
      ..devices.clear();
    await rig.push.setEnabled(false);
    await rig.settle();
    expect(rig.push.entries, isEmpty);
    rig.distributor.address = PushEnded.new;
    await rig.push.setEnabled(true);
    await rig.settle();
    expect(rig.status, PushStatus.noDistributor);
    expect(
      await now(
        () => rig.distributor.address = (id) => PushEnded(id, needsVapid: true),
      ),
      PushStatus.distributorUnfit,
    );
    expect(
      await now(() => rig.distributor.address = (_) => null),
      PushStatus.testFailed,
    );
    expect(
      await now(
        () =>
            rig.distributor.address = (id) =>
                PushAddressed(id, 'http://relay.example/$id'),
      ),
      PushStatus.distributorUnfit,
    );
    // None installed, and none picked among several.
    expect(
      await now(() => rig.distributor.present = false),
      PushStatus.noDistributor,
    );
    await rig.push.setEnabled(false);
    await rig.settle();
    await rig.push.setEnabled(true);
    await rig.settle();
    expect(
      await now(
        () => rig.distributor
          ..present = true
          ..address = (_) => null,
      ),
      PushStatus.noDistributor,
    );
    // Picked, though it never answered.
    rig.distributor.address = PushEnded.new;
    await rig.push.setEnabled(false);
    await rig.settle();
    await rig.push.setEnabled(true);
    await rig.settle();
    expect(
      await now(
        () => rig.distributor
          ..chosen = false
          ..address = (_) => null,
      ),
      PushStatus.testFailed,
    );
    rig.distributor.chosen = true;
    // Taken by the relay and never brought back.
    expect(
      await now(() {
        rig.loses = true;
        rig.distributor.address = (id) =>
            PushAddressed(id, 'https://relay.example/$id');
      }),
      PushStatus.testFailed,
    );
    expect(rig.server.registered, isEmpty);
    expect(
      await now(() {
        rig
          ..loses = false
          ..server.secret = null;
      }),
      PushStatus.refused,
    );
    // Its answer was lost.
    expect(await now(() => rig.server.refuses = false), PushStatus.unreachable);
    expect(
      await now(() {
        rig.server
          ..secret = 'S'
          ..paused = true;
      }),
      PushStatus.paused,
    );
  });

  testWidgets('off again it leaves nothing behind', (tester) async {
    final rig = await start(tester);
    rig.opener.next = _notice();
    rig.distributor.send(PushReceived(_a, Uint8List(1)));
    await rig.settle();
    expect(rig.notices.up, hasLength(1));
    await rig.push.setEnabled(false);
    await rig.settle();
    expect(rig.distributor.calls.last, 'unregister $_a');
    expect(rig.server.devices, isEmpty);
    expect(await rig.store.read(_a), isNull);
    expect(rig.notices.up, isEmpty);
    // What still comes is of nobody.
    rig.distributor.send(PushReceived(_a, Uint8List(1)));
    await rig.settle();
    expect(rig.notices.up, isEmpty);
  });

  testWidgets('turned off while it waits it registers nothing', (tester) async {
    final rig = await start(tester, on: false);
    rig.distributor.address = (_) => null;
    await rig.push.setEnabled(true);
    await rig.settle();
    expect(rig.status, PushStatus.working);
    await rig.push.setEnabled(false);
    await rig.settle();
    expect(rig.push.entries, isEmpty);
    expect(rig.posted, isEmpty);
    expect(rig.server.registered, isEmpty);
    expect(await rig.store.profiles(), isEmpty);
    // On again: the end of the dropped one comes first.
    rig.distributor.address = (id) => PushEnded(id, unregistered: true);
    await rig.push.setEnabled(true);
    await rig.settle();
    expect(rig.status, PushStatus.working);
    rig.distributor.send(const PushAddressed(_a, 'https://relay.example/$_a'));
    await rig.settle();
    expect(rig.status, PushStatus.on);
  });

  testWidgets('a removed server and a new address', (tester) async {
    final rig = await start(tester);
    // The distributor moved it.
    rig.distributor.address = (id) =>
        PushAddressed(id, 'https://other.example/$id');
    rig.distributor.send(const PushAddressed(_a, 'https://other.example/$_a'));
    await rig.settle();
    expect(rig.server.registered.last.url, 'https://other.example/$_a');
    await rig.catalog.hosts.remove(
      rig.catalog.hosts.profiles.firstWhere((p) => p.id == _a),
    );
    await rig.settle();
    expect(rig.distributor.calls.last, 'unregister $_a');
    expect(await rig.store.profiles(), isEmpty);
    expect(rig.push.entries, isEmpty);
  });

  testWidgets('an address edited and an app started again', (tester) async {
    final rig = await start(tester);
    final profile = rig.catalog.hosts.profiles.firstWhere((p) => p.id == _a);
    final key = (await rig.store.read(_a))!.origin;
    // As a build that kept another address for it.
    await rig.store.write(
      PushRegistration(
        profileId: _a,
        origin: '$key/old',
        private: 'X',
        public: 'Y',
      ),
    );
    rig.push.refresh();
    await rig.settle(31);
    // The receiving app is still the chosen one.
    expect(rig.status, PushStatus.on);
    expect((await rig.store.read(_a))!.origin, profile.endpoint.toString());
    final sent = rig.server.registered.length;
    final again = rig.controller();
    addTearDown(again.dispose);
    again.start();
    await rig.settle();
    expect(again.entries.single.status, PushStatus.on);
    expect(rig.server.registered, hasLength(sent));
  });

  testWidgets('a new address without a password drops the old one', (
    tester,
  ) async {
    final rig = await start(tester);
    final hosts = rig.catalog.hosts;
    final profile = hosts.profiles.firstWhere((p) => p.id == _a);
    // Kept by address, as the real store does.
    rig.catalog.repository
      ..credentials.remove(_a)
      ..secrets.remove(_a);
    await hosts.updateProfile(
      profile,
      label: profile.label,
      endpoint: Uri.parse('https://moved.example/'),
      expectedRevision: hosts.catalogRevision,
    );
    await rig.settle();
    expect(await rig.store.read(_a), isNull);
    expect(rig.distributor.calls.last, 'unregister $_a');
  });

  testWidgets('a message shows once and is taken back', (tester) async {
    final rig = await start(tester);
    Future<void> receive(AttentionPush push) async {
      rig.opener.next = push;
      rig.distributor.send(PushReceived(_a, Uint8List(1)));
      await rig.settle();
    }

    await receive(_notice());
    final shown = rig.notices.up.values.single;
    // The same id as the running app gives it, so both are one.
    expect(shown.id, attentionAskId(_ref('ses_child'), 'per_1'));
    expect(shown.route, attentionRoute(_ref('ses_a')));
    expect(shown.title, 'Fix it');
    expect(shown.body, contains('git push'));
    expect(shown.actions, isEmpty);
    expect(rig.push.entries.single.lastAt, rig.now);
    await receive(_notice());
    expect(rig.notices.shows, 1);
    await receive(
      AttentionPushClear(
        time: DateTime.utc(2026, 1, 9, 23, 0, 2),
        ids: const ['per_1'],
      ),
    );
    expect(rig.notices.up, isEmpty);
    await receive(_notice(second: 2));
    expect(rig.notices.up, isEmpty);
  });

  testWidgets('what is not shown stays so, and is still taken back', (
    tester,
  ) async {
    final rig = await start(tester);
    Future<void> receive(AttentionPush push) async {
      rig.opener.next = push;
      rig.distributor.send(PushReceived(_a, Uint8List(1)));
      await rig.settle();
    }

    final id = attentionAskId(_ref('ses_child'), 'per_1');
    rig.front.add(_ref('ses_a'));
    await receive(_notice());
    rig.front.clear();
    // The same message again, in another engine.
    await receive(_notice());
    expect(rig.notices.up, isEmpty);
    expect(rig.alerted, isEmpty);
    // The end of the next turn, seen in front, takes the last one away.
    await receive(_notice(second: 1, kind: AttentionPushKind.finished));
    expect(rig.notices.up, hasLength(1));
    rig.front.add(_ref('ses_a'));
    await receive(_notice(second: 2, kind: AttentionPushKind.finished));
    expect(rig.notices.up, isEmpty);
    rig.front.clear();
    rig.alerted.clear();
    // One that the app told itself leaves with the server's clear.
    rig.known.add(id);
    await receive(_notice(second: 2));
    rig.notices.up[id] = AttentionNotice(
      id: id,
      kind: AttentionKind.approval,
      title: '',
      body: '',
      route: '',
    );
    await receive(
      AttentionPushClear(
        time: DateTime.utc(2026, 1, 9, 23, 0, 3),
        ids: const ['per_1'],
      ),
    );
    expect(rig.notices.up, isEmpty);
    rig.known.clear();
    await receive(_notice(second: 4));
    expect(rig.alerted, [id]);
  });

  testWidgets('it follows the choices of this phone', (tester) async {
    final rig = await start(tester);
    var second = 1;
    Future<int> receive([
      AttentionPushKind kind = AttentionPushKind.approval,
    ]) async {
      final before = rig.notices.shows;
      rig.opener.next = _notice(second: second++, kind: kind);
      rig.distributor.send(PushReceived(_a, Uint8List(1)));
      await rig.settle();
      return rig.notices.shows - before;
    }

    expect(await receive(), 1);
    rig.preferences.setAttentionHideContent(true);
    await rig.settle();
    expect(rig.notices.up, isEmpty);
    expect(await receive(), 1);
    expect(rig.notices.up.values.single.title, 'CodeWalk');
    expect(rig.notices.up.values.single.body, isNot(contains('git')));
    await rig.mutes.set(_ref('ses_a'), muted: true);
    expect(await receive(), 0);
    await rig.mutes.set(_ref('ses_a'), muted: false);
    rig.known.add(attentionAskId(_ref('ses_child'), 'per_1'));
    expect(await receive(), 0);
    // Ends of turns are not asked for when neither shows.
    expect(rig.server.registered.last.attentionOnly, isFalse);
    rig.preferences
      ..setAttentionMode(AttentionKind.finished, AttentionMode.off)
      ..setAttentionMode(AttentionKind.failed, AttentionMode.off);
    await rig.settle();
    expect(rig.server.registered.last.attentionOnly, isTrue);
    expect(await receive(AttentionPushKind.finished), 0);
  });

  testWidgets('the card says where each server stands', (tester) async {
    final rig = await start(tester, on: false);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          body: MultiProvider(
            providers: [
              ListenableProvider<PushController?>.value(value: rig.push),
              ListenableProvider<AttentionController?>.value(value: null),
            ],
            child: const SingleChildScrollView(child: PushSettingsCard()),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('settings_push_$_a')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('settings_toggle_push')));
    await rig.settle(1);
    expect(rig.preferences.attentionPush, isTrue);
    expect(find.text('On'), findsOneWidget);
    rig.opener.next = _notice();
    rig.distributor.send(PushReceived(_a, Uint8List(1)));
    await rig.settle();
    expect(find.textContaining('Last message:'), findsOneWidget);
  });
}
