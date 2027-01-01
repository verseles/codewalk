import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/endpoints/local_detect_io.dart';
import 'package:codewalk/platform/endpoints/local_prober_io.dart';
import 'package:codewalk/platform/sessions/codex/windows_codex.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../packages/harness_codex/test/support/fake_app_server.dart';

/// `codex app-server proxy` with [server] behind it.
final class _Relay implements Process, StreamConsumer<List<int>> {
  _Relay(this.server);
  final FakeAppServer server;
  final _exit = Completer<int>();
  @override
  // Closed by the channel.
  // ignore: close_sinks
  late final IOSink stdin = IOSink(this);
  @override
  Stream<List<int>> get stdout => server.input;
  @override
  Stream<List<int>> get stderr => const Stream.empty();
  @override
  Future<int> get exitCode => _exit.future;
  @override
  int get pid => 1;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => false;
  @override
  Future<void> addStream(Stream<List<int>> stream) =>
      stream.forEach(server.add);
  @override
  Future<void> close() async {
    await server.close();
    if (!_exit.isCompleted) _exit.complete(0);
  }

  bool get ended => _exit.isCompleted;
}

/// Codex for Windows on a computer of the test.
final class _Rig {
  static const _program = r'C:\Users\me\.local\bin\codex.cmd';
  static const _managed =
      r'C:\Users\me\.codex\packages\app-server-daemon\current\bin\codex.exe';
  bool installed = true;
  bool running = false;
  bool managed = true;
  final relayed = <String>[];
  String? refusal;
  final calls = <(String, Duration)>[];
  final relays = <_Relay>[];
  final made = <WindowsCodex>[];

  WindowsCodex codex() {
    final codex = WindowsCodex(
      find: (name) async => installed && name == 'codex' ? _program : null,
      run: (program, arguments, {timeout = const Duration(seconds: 15)}) async {
        expect(program, _program);
        calls.add((arguments.join(' '), timeout));
        SshRunResult said(String out, [String err = '', int code = 0]) =>
            SshRunResult(
              stdout: utf8.encode(out),
              stderr: utf8.encode(err),
              exitCode: code,
            );
        if (arguments case ['--version']) return said('codex-cli 0.180.0\r\n');
        if (arguments.last == 'start') {
          if (refusal case final refusal?) return said('', refusal, 1);
          running = true;
        }
        return running
            ? said(
                jsonEncode({
                  'status': 'started',
                  'managedCodexPath': _managed,
                  'socketPath':
                      r'C:\Users\me\.codex\app-server-control\app-server-control.sock',
                  'appServerVersion': '0.180.0',
                }),
              )
            : said('', 'Error: failed to connect to socket', 1);
      },
      start: (program, arguments) async {
        expect(arguments, ['app-server', 'proxy']);
        relayed.add(program);
        if (program == _managed && !managed) {
          throw const ProcessException(_managed, ['app-server', 'proxy']);
        }
        final relay = _Relay(FakeAppServer());
        relays.add(relay);
        return relay;
      },
    );
    made.add(codex);
    return codex;
  }

  Future<EndpointAssessment> probe({
    bool fresh = false,
    bool startServices = true,
  }) =>
      createLocalProber(
            fresh: fresh,
            startServices: startServices,
            windowsCodex: codex,
            // Nothing of Codex may need a POSIX shell there.
            open: ({refresh = false}) => throw StateError('a shell'),
          )!
          .start(EndpointProfile.localEndpoint, 'windows', harnessKind: 'codex')
          .result;

  List<String> get asked => [for (final (call, _) in calls) call];
}

Matcher _fails(CodexSshFailure failure) => throwsA(
  isA<CodexSshException>().having((e) => e.failure, 'failure', failure),
);

void main() {
  late _Rig rig;
  setUp(() => rig = _Rig());

  test('a passive check finds the daemon and never starts it', () async {
    final stopped = await rig.probe();
    expect(
      (stopped.status, stopped.detail),
      (EndpointStatus.serviceUnavailable, EndpointDetail.notStarted),
    );
    rig.running = true;
    final found = await rig.probe();
    expect(
      (found.status, found.version),
      (EndpointStatus.compatible, '0.180.0'),
    );
    expect(rig.asked, everyElement('app-server daemon version'));
    expect(rig.relays, isEmpty);
  });

  test('setup asks the program its version and starts nothing', () async {
    final found = await rig.probe(fresh: true, startServices: false);
    expect(
      (found.status, found.version),
      (EndpointStatus.compatible, '0.180.0'),
    );
    expect(rig.asked, ['--version']);
  });

  test('one asked for starts it, speaks through the relay and ends '
      'it', () async {
    final found = await rig.probe(fresh: true);
    expect(found.status, EndpointStatus.compatible);
    // The first start copies hundreds of megabytes.
    expect(rig.calls, [
      ('app-server daemon start', const Duration(minutes: 3)),
    ]);
    await rig.made.last.close();
    expect(rig.relays.single.ended, isTrue);
  });

  test('a start that is refused says why', () async {
    rig.refusal =
        'Error: start the Windows daemon from a non-elevated terminal; '
        'token=abcdefghijkl';
    final found = await rig.probe(fresh: true);
    expect(found.status, EndpointStatus.serviceFailed);
    expect(found.message, contains('non-elevated terminal'));
    expect(found.message, isNot(contains('abcdefghijkl')));
  });

  test('without the program there is nothing to start', () async {
    rig.installed = false;
    for (final (fresh, starts) in [
      (false, true),
      (true, false),
      (true, true),
    ]) {
      expect(
        (await rig.probe(fresh: fresh, startServices: starts)).status,
        EndpointStatus.harnessMissing,
      );
    }
    await expectLater(
      CodexSsh.on(rig.codex()).open(),
      _fails(CodexSshFailure.codexNotFound),
    );
    expect(rig.calls, isEmpty);
  });

  test('its link is live, without icons, and closing it ends the '
      'relay', () async {
    final link = CodexLink.over(
      () async => CodexSsh.on(rig.codex()),
      clientVersion: '2',
    );
    expect((await link.ready()).serverVersion, isNotNull);
    expect(await link.projectIcons(['/x', r'C:\x']), isEmpty);
    await link.close();
    expect(rig.relays.single.ended, isTrue);
  });

  test('the relay runs from the daemon\'s copy, so that the user\'s stays '
      'free', () async {
    final codex = CodexSsh.on(rig.codex());
    await codex.open();
    expect(rig.relayed, [_Rig._managed]);
    rig.managed = false;
    await codex.open();
    expect(rig.relayed.skip(1), [_Rig._managed, _Rig._program]);
    await codex.close();
    expect(rig.relays.map((relay) => relay.ended), everyElement(isTrue));
  });

  test('closing it stops waiting for a start', () async {
    final codex = WindowsCodex(
      find: (_) async => 'codex',
      run: (_, _, {timeout = Duration.zero}) =>
          Completer<SshRunResult>().future,
      start: (_, _) => throw StateError('started'),
    );
    final opening = expectLater(
      CodexSsh.on(codex).open(),
      _fails(CodexSshFailure.disconnected),
    );
    await codex.close();
    await opening;
    await expectLater(
      codex.openChannel(),
      _fails(CodexSshFailure.disconnected),
    );
  });

  test('tells the programs here, of what runs on this system', () async {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(
      await detectLocalHarnesses(find: (name) async => 'C:\\bin\\$name.exe'),
      {'opencode', 'codex'},
    );
    expect(
      await detectLocalHarnesses(
        find: (name) async => name == 'codex' ? r'C:\bin\codex.cmd' : null,
      ),
      {'codex'},
    );
  });
}
