@TestOn('linux || mac-os')
library;

import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/endpoints/local_detect_io.dart';
import 'package:codewalk/platform/endpoints/local_prober_io.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/local.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_codex/harness_codex.dart';

/// A `codex` that keeps its "daemon" as a file, and an app-server of the test
/// behind its socket.
final class _Rig {
  _Rig() {
    bin.createSync();
    program('codex', r'''
echo "$*${CODEWALK_STATE_HOME+ leaked}" >> "$HOME/calls"
case "$*" in
  --version) echo 'codex-cli 0.165.0'; exit 0 ;;
  'app-server daemon start')
    [ ! -e "$HOME/broken" ] || { echo 'no luck, --api-key sk-secretsecretsecret' >&2; exit 1; }
    : > "$HOME/running" ;;
  'app-server daemon version')
    [ -e "$HOME/running" ] || { echo 'not running' >&2; exit 1; } ;;
  *) exit 64 ;;
esac
printf '{"status":"running","socketPath":"%s","appServerVersion":"0.173.0"}\n' "$HOME/s"
''');
  }

  final home = Directory(
    Directory.systemTemp.createTempSync('cw-codex-').resolveSymbolicLinksSync(),
  );
  late final bin = Directory('${home.path}/bin');
  HttpServer? _server;
  final refreshes = <bool>[];

  void program(String name, String text) {
    final file = File('${bin.path}/$name')
      ..writeAsStringSync('#!/bin/sh\n$text');
    Process.runSync('chmod', ['+x', file.path]);
  }

  Future<void> listen() async {
    final server = _server = await HttpServer.bind(
      InternetAddress('${home.path}/s', type: InternetAddressType.unix),
      0,
    );
    server.listen((request) async {
      // Closed with the server, by force.
      // ignore: close_sinks
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((message) {
        final call = jsonDecode(message as String) as Map<String, Object?>;
        if (call['id'] case final id?) {
          socket.add(
            jsonEncode({
              'id': id,
              'result': {'userAgent': 'codewalk/0.173.0 (Linux; arm64)'},
            }),
          );
        }
      });
    });
  }

  Future<HostConnection> open({bool refresh = false}) async {
    refreshes.add(refresh);
    return LocalHostConnection(
      LocalEnvironment(
        login: {'HOME': home.path, 'PATH': '${bin.path}:/usr/bin:/bin'},
        stateHome: '${home.path}/state',
      ),
    );
  }

  List<String> get calls {
    final file = File('${home.path}/calls');
    return file.existsSync() ? file.readAsLinesSync() : const [];
  }

  Future<EndpointAssessment> probe({required bool asked}) => createLocalProber(
    fresh: asked,
    open: open,
  )!.start(EndpointProfile.localEndpoint, 'local', harnessKind: 'codex').result;

  Future<void> close() async {
    await _server?.close(force: true);
    home.deleteSync(recursive: true);
  }
}

void main() {
  late _Rig rig;
  setUp(() => rig = _Rig());
  tearDown(() => rig.close());

  test('a passive check finds the daemon and never starts it', () async {
    final stopped = await rig.probe(asked: false);
    expect(
      (stopped.status, stopped.detail),
      (EndpointStatus.serviceUnavailable, EndpointDetail.notStarted),
    );
    expect(rig.calls, ['app-server daemon version']);

    File('${rig.home.path}/running').createSync();
    final found = await rig.probe(asked: false);
    expect(
      (found.status, found.version),
      (EndpointStatus.compatible, '0.173.0'),
    );
    expect(rig.calls, everyElement('app-server daemon version'));
  });

  test('one asked for starts it and speaks to it', () async {
    await rig.listen();
    final found = await rig.probe(asked: true);
    expect(
      (found.status, found.version),
      (EndpointStatus.compatible, '0.173.0'),
    );
    // Nothing of what CodeWalk tells its scripts reaches the daemon.
    expect(rig.calls, ['app-server daemon start']);
  });

  test('setup checks the installed CLI without a running daemon', () async {
    final result =
        await createLocalProber(
              fresh: true,
              startServices: false,
              open: rig.open,
            )!
            .start(EndpointProfile.localEndpoint, 'local', harnessKind: 'codex')
            .result;
    expect(
      (result.status, result.version),
      (EndpointStatus.belowMinimum, '0.165.0'),
    );
    expect(rig.calls, ['--version']);
    expect(rig.refreshes, [true]);
  });

  test('a start that fails says why, without credentials', () async {
    File('${rig.home.path}/broken').createSync();
    final found = await rig.probe(asked: true);
    expect(found.status, EndpointStatus.serviceFailed);
    expect(found.message, contains('no luck'));
    expect(found.message, isNot(contains('secretsecret')));
  });

  test('without the program there is nothing to start', () async {
    // The test's own machine may have one.
    if (Process.runSync('/bin/sh', [
          '-c',
          'PATH=/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin command -v codex',
        ]).exitCode ==
        0) {
      return;
    }
    File('${rig.bin.path}/codex').deleteSync();
    for (final asked in [false, true]) {
      expect(
        (await rig.probe(asked: asked)).status,
        EndpointStatus.harnessMissing,
      );
    }
  });

  test('its link comes over the socket, without SSH', () async {
    await rig.listen();
    final link = CodexLink.over(
      () async => CodexSsh.fromConnection(
        await rig.open(),
        startCommand: CodexSsh.localDaemonStart,
      ),
      clientVersion: '2',
    );
    addTearDown(link.close);
    expect((await link.ready()).serverVersion, '0.173.0');
    expect(link.phase, CodexLinkPhase.live);
  });

  test('tells which programs are here, by harness', () async {
    rig.program('agy', 'exit 0\n');
    expect(
      await detectLocalHarnesses(on: await rig.open()),
      containsAll(['codex', 'antigravity']),
    );
    expect(rig.calls, isEmpty);
  });
}
