@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/local.dart';
import 'package:harness_codex/harness_codex.dart';
import 'package:harness_codex/src/web_socket_messages.dart';
import 'package:test/test.dart';

import 'support/fake_app_server.dart';

/// A server behind a relay that does not tell when it goes.
final class _Relayed implements RelayedByteChannel {
  _Relayed(this.server);
  final FakeAppServer server;
  @override
  Stream<List<int>> get input => server.input;
  @override
  void add(List<int> bytes) => server.add(bytes);
  @override
  Future<void> close() => server.close();
}

void main() {
  test('speaks to the app-server through the relay of a program', () async {
    final temp = Directory.systemTemp.createTempSync('cw relay ');
    addTearDown(() => temp.deleteSync(recursive: true));
    final relay = File('test/support/fake_relay.dart').absolute.path;
    const arguments = ['app-server', 'proxy'];
    final Process process;
    if (Platform.isWindows) {
      // As WinGet or npm put it there: a script that runs the real program.
      File('${temp.path}\\codex.cmd').writeAsStringSync(
        '@echo off\r\n"${Platform.resolvedExecutable}" "$relay" %*\r\n',
      );
      final host = WindowsHost(searchPath: [temp.path]);
      process = await host.start((await host.find('codex'))!, arguments);
    } else {
      process = await Process.start(Platform.resolvedExecutable, [
        relay,
        ...arguments,
      ]);
    }
    addTearDown(() => process.kill(ProcessSignal.sigkill));
    final channel = ProcessChannel(
      process,
      patience: const Duration(seconds: 20),
    );
    final client = await CodexAppServerClient.connect(
      channel,
      clientVersion: '2',
      timeout: const Duration(seconds: 60),
    );
    expect(client.serverVersion, '0.180.0');
    expect(client.onWindows, isTrue);
    expect((await client.call('any', {}))['platformOs'], 'windows');
    await client.close();
    await channel.close();
    expect(await channel.exitCode, 0);
    if (Platform.isWindows) {
      final relayed = int.parse(client.codexHome!);
      expect(WindowsHost.process(relayed).started, isNull);
    }
  });

  test('only a relayed channel is written to while nothing is said', () async {
    for (final relayed in [true, false]) {
      final server = FakeAppServer();
      final socket = WebSocketMessages(
        relayed ? _Relayed(server) : server,
        pulse: const Duration(milliseconds: 10),
      );
      socket.messages.listen((_) {}, onError: (Object _) {});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.pongs, isEmpty, reason: 'before the upgrade');
      await socket.open();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(server.pongs, relayed ? isNotEmpty : isEmpty);
      await socket.close();
      final count = server.pongs.length;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.pongs, hasLength(count));
    }
  });
}
