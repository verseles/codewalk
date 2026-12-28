import 'dart:io';

import 'package:codewalk/platform/media/media_controls_io.dart';
import 'package:codewalk/platform/media/media_controls_mpris.dart';
import 'package:codewalk/shared/media/media_controls.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

NowPlaying _now({
  int token = 1,
  bool playing = true,
  Duration position = const Duration(seconds: 5),
  Duration duration = const Duration(minutes: 1),
}) => NowPlaying(
  token: token,
  title: 'Song',
  stopLabel: 'Stop',
  video: false,
  playing: playing,
  canPlay: true,
  position: position,
  duration: duration,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the runners\' channel', () {
    const channel = ChannelMediaControls.channel;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('tells what plays and hears what is pressed', () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'start' ? 36 : null;
      });
      final port = ChannelMediaControls();
      expect(await port.start(), 36);
      final presses = <MediaCommand>[];
      port.commands.listen(presses.add);
      await port.show(_now());
      expect(calls.last.method, 'show');
      expect(calls.last.arguments, {
        'token': 1,
        'title': 'Song',
        'stopLabel': 'Stop',
        'video': false,
        'playing': true,
        'preparing': false,
        'holdForeground': false,
        'canPlay': true,
        'positionMs': 5000,
        'durationMs': 60000,
      });
      for (final arguments in <Object?>[
        {'token': 1, 'action': 'pause'},
        {'token': 1, 'action': 'seek', 'positionMs': 1500},
        {'token': 1, 'action': 'launch'},
        {'action': 'play'},
        null,
      ]) {
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall('command', arguments)),
          (_) {},
        );
      }
      await pumpEventQueue();
      expect(presses.map((press) => press.action), [
        MediaAction.pause,
        MediaAction.seek,
      ]);
      expect(presses.last.position, const Duration(milliseconds: 1500));
      await port.dispose();
      expect(calls.last.method, 'clear');
    });

    test('a runner without it is no failure', () async {
      final port = ChannelMediaControls();
      expect(await port.start(), isNull);
      await port.show(_now());
      await port.clear();
      await port.dispose();
    });

    test('reports Android serviceState events', () async {
      messenger.setMockMethodCallHandler(channel, (_) async => 36);
      final port = ChannelMediaControls(controlsReadAloud: true);
      expect(port.controlsReadAloud, isTrue);
      await port.start();
      final events = <MediaServiceEvent>[];
      port.serviceEvents.listen(events.add);
      for (final args in [
        {'token': 1, 'state': 'foreground'},
        {'token': 1, 'state': 'failed', 'reason': 'notAllowed'},
        {'token': 1, 'state': 'stopped'},
        {'token': 1, 'state': 'unknown'},
      ]) {
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall('serviceState', args)),
          (_) {},
        );
      }
      await pumpEventQueue();
      expect(events.map((e) => (e.token, e.state, e.reason)), [
        (1, MediaServiceState.foreground, null),
        (1, MediaServiceState.failed, 'notAllowed'),
        (1, MediaServiceState.stopped, null),
      ]);
      await port.dispose();
    });
  });

  group('MPRIS', () {
    late DBusServer server;
    late DBusClient desktop;
    late MprisMediaControls port;
    late DateTime clock;
    final presses = <MediaCommand>[];
    late DBusRemoteObject remote;
    const player = 'org.mpris.MediaPlayer2.Player';

    setUp(() async {
      server = DBusServer();
      final address = await server.listenAddress(
        DBusAddress.unix(dir: Directory.systemTemp),
      );
      desktop = DBusClient(address);
      clock = DateTime(2026);
      port = MprisMediaControls(
        connect: () => DBusClient(address),
        clock: () => clock,
      );
      presses.clear();
      port.commands.listen(presses.add);
      remote = DBusRemoteObject(
        desktop,
        name: MprisMediaControls.busName,
        path: DBusObjectPath('/org/mpris/MediaPlayer2'),
      );
    });
    tearDown(() async {
      await port.dispose();
      await desktop.close();
      await server.close();
    });

    Future<void> call(String method, [List<DBusValue> values = const []]) =>
        remote.callMethod(
          player,
          method,
          values,
          replySignature: DBusSignature(''),
        );

    test('is on the bus only while there is something to control', () async {
      expect(await desktop.nameHasOwner(MprisMediaControls.busName), isFalse);
      await port.show(_now());
      expect(await desktop.nameHasOwner(MprisMediaControls.busName), isTrue);
      final about = await remote.getAllProperties('org.mpris.MediaPlayer2');
      expect(about['Identity'], const DBusString('CodeWalk'));
      final now = await remote.getAllProperties(player);
      expect(now['PlaybackStatus'], const DBusString('Playing'));
      final metadata = now['Metadata']!.asStringVariantDict();
      expect(metadata['xesam:title'], const DBusString('Song'));
      expect(metadata['mpris:length'], const DBusInt64(60000000));
      clock = clock.add(const Duration(seconds: 2));
      expect(
        await remote.getProperty(player, 'Position'),
        const DBusInt64(7000000),
      );
      await port.clear();
      expect(await desktop.nameHasOwner(MprisMediaControls.busName), isFalse);
      await port.show(_now(token: 2));
      expect(await desktop.nameHasOwner(MprisMediaControls.busName), isTrue);
    });

    test('tells what it can do', () async {
      await port.show(_now());
      final interfaces = (await remote.introspect()).interfaces;
      final found = interfaces.singleWhere((one) => one.name == player);
      expect(
        found.methods.map((method) => method.name),
        containsAll(['PlayPause', 'Seek', 'SetPosition']),
      );
      expect(found.signals.single.name, 'Seeked');
      expect(
        found.properties.map((property) => property.name),
        contains('Metadata'),
      );
    });

    test('hears every button', () async {
      await port.show(_now());
      for (final method in ['Play', 'Pause', 'PlayPause', 'Stop', 'Next']) {
        await call(method);
      }
      await call('Seek', const [DBusInt64(3000000)]);
      final track = DBusObjectPath('/com/verseles/codewalk/track/1');
      await call('SetPosition', [track, const DBusInt64(9000000)]);
      // Another track's, and past the end.
      await call('SetPosition', [
        DBusObjectPath('/com/verseles/codewalk/track/9'),
        const DBusInt64(1),
      ]);
      await call('SetPosition', [track, const DBusInt64(99000000)]);
      expect(presses.map((press) => press.action), [
        MediaAction.play,
        MediaAction.pause,
        MediaAction.toggle,
        MediaAction.stop,
        MediaAction.seek,
        MediaAction.seek,
      ]);
      expect(presses.last.position, const Duration(seconds: 9));
      expect(presses[4].position, const Duration(seconds: 8));
      await expectLater(
        call('Dance'),
        throwsA(isA<DBusUnknownMethodException>()),
      );
    });

    test('tells what changed, and a jump', () async {
      await port.show(_now());
      final changes = <Map<String, DBusValue>>[];
      final jumps = <int>[];
      remote.propertiesChanged.listen(
        (signal) => changes.add(signal.changedProperties),
      );
      DBusRemoteObjectSignalStream(
        object: remote,
        interface: player,
        name: 'Seeked',
      ).listen((signal) => jumps.add(signal.values.single.asInt64()));
      await desktop.ping();
      await pumpEventQueue();
      await port.show(_now(playing: false));
      await port.show(
        _now(playing: false, position: const Duration(seconds: 30)),
      );
      await desktop.ping();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(changes.single, {'PlaybackStatus': const DBusString('Paused')});
      expect(jumps, [30000000]);
    });

    test('without a session bus there are no controls', () async {
      final alone = MprisMediaControls(
        connect: () => throw const SocketException('no bus'),
      );
      await alone.show(_now());
      await alone.clear();
      await alone.dispose();
    });
  });
}
