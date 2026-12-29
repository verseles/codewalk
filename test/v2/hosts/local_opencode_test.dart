@TestOn('linux || mac-os')
library;

import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/endpoints/local_opencode_io.dart';
import 'package:codewalk/platform/endpoints/local_prober_io.dart';
import 'package:codewalk/platform/endpoints/probe_factory_connected.dart'
    show createEndpointProber;
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:codewalk_ssh/local.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// An OpenCode service of the test, on a port of its own.
final class _Server {
  _Server(this._http, this.pid, this.password) : port = _http.port {
    _http.listen((request) async {
      seen.add('${request.method} ${request.uri.path}');
      final right = 'Basic ${base64Encode(utf8.encode('opencode:$password'))}';
      final response = request.response;
      if (request.headers.value('authorization') != right) {
        response.statusCode = 401;
      } else if (drops.remove(request.method) case final before?) {
        before();
        (await response.detachSocket(writeHeaders: false)).destroy();
        return;
      } else {
        response.headers.contentType = ContentType.json;
        response.write(
          jsonEncode({
            'version': version,
            'pid': pid,
            'urls': <String>[],
            'paths': {'tmp': '/tmp'},
          }),
        );
      }
      await response.close();
    });
  }

  static Future<_Server> open(int pid, {String password = 'pw-one'}) async =>
      _Server(await HttpServer.bind('127.0.0.1', 0), pid, password);

  final HttpServer _http;
  final int port;
  final int pid;
  final String password;
  String version = '2.6.7';
  final seen = <String>[];

  /// Requests it ends on, each after what it is given.
  final drops = <String, void Function()>{};

  String registration({String host = '127.0.0.1', int? pid}) => jsonEncode({
    'id': '$pid-$port',
    'version': version,
    'url': 'http://$host:$port',
    'pid': pid ?? this.pid,
    'password': password,
  });

  Future<void> close() => _http.close(force: true);
}

/// A computer whose `opencode` keeps a list of what it was asked. Starting the
/// service registers what the test prepared.
final class _Rig {
  _Rig() {
    Directory('${home.path}/bin').createSync();
    Directory('${home.path}/state/opencode').createSync(recursive: true);
    final program = File('${home.path}/bin/opencode')
      ..writeAsStringSync(r'''#!/bin/sh
echo "$*${CODEWALK_STATE_HOME+ leaked}" >> "$HOME/calls"
case "$*" in
  --version) cat "$HOME/version" 2>/dev/null || echo 'opencode v2.6.7' ;;
  'service get disabled') [ -e "$HOME/disabled" ] && echo true || echo false ;;
  'service start')
    [ ! -e "$HOME/broken" ] || { cat "$HOME/broken" >&2; exit 1; }
    sleep 0.2
    cp "$HOME/next" "$XDG_STATE_HOME/opencode/service.json" ;;
  *) exit 64 ;;
esac
''');
    Process.runSync('chmod', ['755', program.path]);
  }

  final home = Directory(
    Directory.systemTemp.createTempSync('cw-oc-').resolveSymbolicLinksSync(),
  );
  var now = DateTime(2026);
  final refreshes = <bool>[];

  late final service = LocalOpenCode(
    settle: const Duration(milliseconds: 20),
    now: () => now,
    open: ({bool refresh = false}) async {
      refreshes.add(refresh);
      return LocalHostConnection(
        LocalEnvironment(
          login: {
            'HOME': home.path,
            'PATH': '${home.path}/bin:/usr/bin:/bin',
            'XDG_STATE_HOME': '${home.path}/state',
          },
          stateHome: '${home.path}/state',
        ),
      );
    },
  );

  File file(String name) => File('${home.path}/$name');
  void register(String text) =>
      file('state/opencode/service.json').writeAsStringSync(text);
  void next(String text) => file('next').writeAsStringSync(text);
  List<String> get calls =>
      file('calls').existsSync() ? file('calls').readAsLinesSync() : const [];
  int get starts => calls.where((call) => call == 'service start').length;

  Future<EndpointAssessment> probe({required bool asked}) => createLocalProber(
    fresh: asked,
    openCode: service,
  )!.start(EndpointProfile.localEndpoint, 'local').result;
}

Future<int> _dead() async {
  final process = await Process.start('true', const []);
  await process.exitCode;
  return process.pid;
}

final _info = TransportRequest(method: 'GET', path: '/api/info');

void main() {
  late _Rig rig;
  setUp(() => rig = _Rig());
  tearDown(() => rig.home.deleteSync(recursive: true));

  /// A living process that calls itself OpenCode.
  Future<int> living() async {
    final process = await Process.start('bash', [
      '-c',
      'exec -a opencode-serve sleep 60',
    ]);
    addTearDown(process.kill);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return process.pid;
  }

  Future<_Server> serve({String password = 'pw-one', int? pid}) async {
    final server = await _Server.open(
      pid ?? await living(),
      password: password,
    );
    addTearDown(server.close);
    return server;
  }

  test('the factory keeps a setup check from starting the service', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final result = await createEndpointProber(
      fresh: true,
      startLocalServices: false,
      createLocal: ({bool fresh = false, bool startServices = true}) =>
          createLocalProber(
            fresh: fresh,
            startServices: startServices,
            openCode: rig.service,
          ),
    ).start(EndpointProfile.localEndpoint, 'local').result;
    expect(result.status, EndpointStatus.compatible);
    expect(rig.calls, ['--version']);
  });

  test('setup finds the CLI version without contacting the service', () async {
    final server = await serve();
    rig.register(server.registration());
    rig.file('version').writeAsStringSync('opencode v2.7.0');

    final result = await createLocalProber(
      fresh: true,
      startServices: false,
      openCode: rig.service,
    )!.start(EndpointProfile.localEndpoint, 'local').result;
    expect(
      (result.status, result.version),
      (EndpointStatus.compatible, '2.7.0'),
    );
    expect(rig.calls, ['--version']);
    expect(rig.refreshes, [true]);
    expect(server.seen, isEmpty);
  });

  test('only this computer gets the password', () {
    Uri? of(String url) => LocalOpenCodeRegistration.parse(
      jsonEncode({'url': url, 'pid': 42, 'password': 'x'}),
    )?.url;
    expect('${of('http://127.0.0.1:1')}', 'http://127.0.0.1:1');
    expect('${of('http://127.9.9.9:1')}', 'http://127.9.9.9:1');
    expect('${of('http://localhost:1')}', 'http://localhost:1');
    expect('${of('http://0.0.0.0:1')}', 'http://127.0.0.1:1');
    expect('${of('http://[::]:1')}', 'http://[::1]:1');
    expect('${of('http://[::1]:1')}', 'http://[::1]:1');
    for (final other in [
      'http://192.168.1.5:1',
      'http://example.com:1',
      'http://127.0.0.1.example.com:1',
      'http://localhost.example.com:1',
      'http://127.1:1',
      'https://127.0.0.1:1',
      'http://user@127.0.0.1:1',
      'http://127.0.0.1:1/?a',
      'file:///etc/passwd',
      '',
    ]) {
      expect(of(other), isNull, reason: other);
    }
  });

  test('one listening elsewhere is asked nothing and not replaced', () async {
    final server = await serve();
    rig.register(server.registration(host: '10.255.0.1', pid: await living()));
    for (final asked in [false, true]) {
      expect(
        (await rig.probe(asked: asked)).status,
        EndpointStatus.unreachable,
      );
    }
    expect(rig.starts, 0);
    expect(server.seen, isEmpty);
  });

  test('a passive look finds it and never starts it', () async {
    final stopped = await rig.probe(asked: false);
    expect(
      (stopped.status, stopped.detail),
      (EndpointStatus.serviceUnavailable, EndpointDetail.notStarted),
    );
    final passive = LocalOpenCodeTransport(rig.service);
    addTearDown(passive.close);
    await expectLater(passive.send(_info), throwsA(isA<TransportException>()));
    expect(rig.starts, 0);

    final server = await serve();
    rig.register(server.registration());
    final found = await rig.probe(asked: false);
    expect((found.status, found.version), (EndpointStatus.compatible, '2.6.7'));
    expect((await passive.send(_info)).statusCode, 200);
    expect(rig.starts, 0);
  });

  test('one start serves everyone who opens it', () async {
    final server = await serve();
    rig.next(server.registration());
    final opened = [
      for (var i = 0; i < 3; i++)
        LocalOpenCodeTransport(rig.service, starts: true),
    ];
    for (final transport in opened) {
      addTearDown(transport.close);
      expect(transport.endpoint, EndpointProfile.localEndpoint);
    }
    final answers = await Future.wait([
      for (final transport in opened) transport.send(_info),
      // A check meanwhile waits for it instead of calling it stopped.
      Future(() async {
        while (rig.starts == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        final found = await rig.probe(asked: false);
        return found.canUse ? null : found;
      }),
    ]);
    expect(answers.whereType<TransportResponse>(), hasLength(3));
    expect(answers.last, isNull);
    expect(rig.starts, 1);
    expect(rig.calls.join(), isNot(contains('leaked')));
  });

  test('stopped by the user it stays stopped until it is opened', () async {
    final server = await serve();
    rig
      ..next(server.registration())
      ..register(server.registration());
    final open = LocalOpenCodeTransport(rig.service, starts: true);
    addTearDown(open.close);
    await open.send(_info);
    await server.close();
    rig.file('state/opencode/service.json').deleteSync();
    await expectLater(open.send(_info), throwsA(isA<TransportException>()));
    expect(rig.starts, 0);
  });

  test('it follows a service that moved, without repeating a change', () async {
    final old = await serve();
    rig.register(old.registration());
    final transport = LocalOpenCodeTransport(rig.service);
    addTearDown(transport.close);
    await transport.send(_info);

    final moved = await serve(password: 'pw-two');
    await old.close();
    rig.register(moved.registration());
    expect((await transport.send(_info)).statusCode, 200);

    // It ends while it is asked, and another is there at once.
    for (final (method, answered) in [('GET', true), ('POST', false)]) {
      final from = await serve(password: 'from-$method');
      final to = await serve(password: 'to-$method');
      rig.register(from.registration());
      await transport.send(_info);
      from.drops[method] = () => rig.register(to.registration());
      final sending = transport.send(
        TransportRequest(method: method, path: '/api/thing'),
      );
      if (answered) {
        expect((await sending).statusCode, 200);
      } else {
        await expectLater(sending, throwsA(isA<TransportException>()));
      }
      expect(to.seen.where((call) => call.startsWith('POST')), isEmpty);
    }
    expect(rig.starts, 0);
  });

  test('one alive that does not answer is left alone', () async {
    final server = await serve();
    await server.close();
    rig
      ..next(server.registration())
      ..register(server.registration(pid: await living()));
    expect((await rig.probe(asked: true)).status, EndpointStatus.unreachable);
    expect(rig.starts, 0);
    // The number of a dead one may be another program's by now.
    final other = await Process.start('sleep', ['60']);
    addTearDown(other.kill);
    final fresh = await serve();
    rig
      ..next(fresh.registration())
      ..register(server.registration(pid: other.pid));
    expect((await rig.probe(asked: true)).status, EndpointStatus.compatible);
    expect(rig.starts, 1);
  });

  test('another process behind the address is not it', () async {
    final server = await serve();
    rig.register(server.registration(pid: await living()));
    final found = await rig.probe(asked: true);
    expect(found.canUse, isFalse);
    expect(rig.starts, 0);
  });

  test('what cannot run is not started', () async {
    rig.file('disabled').createSync();
    final off = await rig.probe(asked: true);
    expect(
      (off.status, off.detail),
      (EndpointStatus.serviceUnavailable, EndpointDetail.serviceDisabled),
    );
    rig.file('disabled').deleteSync();
    for (final (version, status) in [
      ('1.4.2', EndpointStatus.legacyServer),
      ('opencode v2.0.1', EndpointStatus.belowMinimum),
      ('hello', EndpointStatus.unrecognized),
    ]) {
      rig.file('version').writeAsStringSync('$version\n');
      expect((await rig.probe(asked: true)).status, status, reason: version);
    }
    expect(rig.starts, 0);
  });

  test('a failed start says why and rests before the next', () async {
    rig
        .file('broken')
        .writeAsStringSync('port 1 is taken --password=hunter2hunter2\n');
    final failed = await rig.probe(asked: true);
    expect(failed.status, EndpointStatus.serviceFailed);
    expect(failed.message, contains('port 1 is taken'));
    expect(failed.message, isNot(contains('hunter2')));
    expect(rig.starts, 1);

    final open = LocalOpenCodeTransport(rig.service, starts: true);
    addTearDown(open.close);
    await expectLater(open.send(_info), throwsA(isA<TransportException>()));
    expect(rig.starts, 1);
    rig.now = rig.now.add(const Duration(minutes: 1));
    await expectLater(open.send(_info), throwsA(isA<TransportException>()));
    expect(rig.starts, 2);
    // The user does not wait.
    rig.file('broken').deleteSync();
    final server = await serve();
    rig.next(server.registration());
    expect((await rig.probe(asked: true)).status, EndpointStatus.compatible);
  });

  test('a request given up does not wait for the start', () async {
    final server = await serve();
    rig.next(server.registration());
    final open = LocalOpenCodeTransport(rig.service, starts: true);
    addTearDown(open.close);
    final cancellation = RequestCancellation();
    final sending = open.send(_info, cancellation: cancellation);
    cancellation.cancel();
    await expectLater(
      sending,
      throwsA(
        isA<TransportException>().having(
          (error) => error.failure,
          'failure',
          TransportFailure.cancelled,
        ),
      ),
    );
    await rig.service.ensure();
  });

  test('below-minimum service is never cached as verified', () async {
    final server = await serve()
      ..version = '2.0.1';
    rig.register(server.registration());
    final found = await rig.probe(asked: false);
    expect(found.status, EndpointStatus.belowMinimum);
    expect(await rig.service.connection(), isNull);
    final passive = LocalOpenCodeTransport(rig.service);
    addTearDown(passive.close);
    await expectLater(passive.send(_info), throwsA(isA<TransportException>()));
  });

  test('stale registration never receives the password', () async {
    final server = await serve(pid: await _dead());
    rig.register(server.registration());
    final found = await rig.probe(asked: false);
    expect(found.detail, EndpointDetail.notStarted);
    expect(server.seen, isEmpty);

    final other = await Process.start('sleep', ['60']);
    addTearDown(other.kill);
    rig.register(server.registration(pid: other.pid));
    expect((await rig.probe(asked: false)).detail, EndpointDetail.notStarted);
    expect(server.seen, isEmpty);
  });

  test('cached verification drops when the process exits', () async {
    final process = await Process.start('bash', [
      '-c',
      'exec -a opencode-serve sleep 60',
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final server = await serve(pid: process.pid);
    rig.register(server.registration());
    expect((await rig.probe(asked: false)).status, EndpointStatus.compatible);
    final target = await rig.service.verifiedConnection();
    expect(target, isNotNull);
    final options = LocalOpenCode.loopbackOptions(
      pid: target!.registration.pid,
      pidStart: target.pidStart,
    );
    expect(
      options.findProxy!(Uri.parse('http://127.0.0.1:${server.port}/api/info')),
      'DIRECT',
    );
    await expectLater(
      options.connectionFactory!(
        Uri.parse('http://127.0.0.1:${server.port}/api/info'),
        '127.0.0.1',
        8888,
      ),
      throwsA(isA<SocketException>()),
    );
    await expectLater(
      options.connectionFactory!(
        Uri.parse('http://192.168.1.5:${server.port}/api/info'),
        null,
        null,
      ),
      throwsA(isA<SocketException>()),
    );
    final liveTask = await options.connectionFactory!(
      Uri.parse('http://127.0.0.1:${server.port}/api/info?check=1'),
      null,
      null,
    );
    (await liveTask.socket).destroy();

    process.kill(ProcessSignal.sigkill);
    await process.exitCode;
    expect(await rig.service.connection(), isNull);
    await expectLater(
      options.connectionFactory!(
        Uri.parse('http://127.0.0.1:${server.port}/api/info'),
        null,
        null,
      ),
      throwsA(isA<SocketException>()),
    );
  });

  test('failed start strips private ANSI codes and redacts secrets', () async {
    rig
        .file('broken')
        .writeAsStringSync(
          '\x1b[?25lport 1 is taken --password=hunter2hunter2\x1b[0m\n',
        );
    final failed = await rig.probe(asked: true);
    expect(failed.status, EndpointStatus.serviceFailed);
    expect(failed.message, contains('port 1 is taken'));
    expect(failed.message, isNot(contains('[?25l')));
    expect(failed.message, isNot(contains('hunter2')));
  });

  test(
    'websocket stays open on password rotation with same pid and url',
    () async {
      final pid = await living();
      final ws = await HttpServer.bind('127.0.0.1', 0);
      addTearDown(() => ws.close(force: true));
      final sockets = <WebSocket>[];
      ws.listen((request) async {
        if (request.uri.path == '/api/info') {
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'version': '2.6.7',
              'pid': pid,
              'urls': <String>[],
              'paths': {'tmp': '/tmp'},
            }),
          );
          await request.response.close();
          return;
        }
        final upgraded = await WebSocketTransformer.upgrade(request);
        sockets.add(upgraded);
        upgraded.listen(upgraded.add);
      });
      String reg(String pw, String id) => jsonEncode({
        'id': id,
        'version': '2.6.7',
        'url': 'http://127.0.0.1:${ws.port}',
        'pid': pid,
        'password': pw,
      });
      rig.register(reg('pw-one', 'id-one'));
      final transport = LocalOpenCodeWebSocketTransport(rig.service);
      addTearDown(transport.close);
      final first = await transport.connect('/ws?ticket=1');
      rig.register(reg('pw-two', 'id-two'));
      final second = await transport.connect('/ws?ticket=2');
      await first.sendText('ping');
      expect(
        await first.messages.first,
        isA<WebSocketText>().having((m) => m.text, 'text', 'ping'),
      );
      await second.sendText('pong');
      expect(
        await second.messages.first,
        isA<WebSocketText>().having((m) => m.text, 'text', 'pong'),
      );
      await first.close();
      await second.close();
    },
  );

  test('failed process inspection neither sends password nor starts', () async {
    final server = await serve();
    rig.register(server.registration());
    final ps = File('${rig.home.path}/bin/ps')
      ..writeAsStringSync('#!/bin/sh\necho bad flag >&2\nexit 1\n');
    Process.runSync('chmod', ['755', ps.path]);
    for (final asked in [false, true]) {
      expect(
        (await rig.probe(asked: asked)).status,
        EndpointStatus.unreachable,
      );
    }
    expect(server.seen, isEmpty);
    expect(rig.starts, 0);
  });

  test(
    'loopback dial falls back across validated loopback addresses',
    () async {
      final server = await serve();
      rig.register(server.registration());
      expect((await rig.probe(asked: false)).status, EndpointStatus.compatible);
      final target = await rig.service.verifiedConnection();
      expect(target, isNotNull);
      final options = LocalOpenCode.loopbackOptions(
        pid: target!.registration.pid,
        pidStart: target.pidStart,
        lookup: (_) async => [
          InternetAddress('127.0.0.99'),
          InternetAddress('127.0.0.1'),
        ],
      );
      final task = await options.connectionFactory!(
        Uri.parse('http://localhost:${server.port}/api/info'),
        null,
        null,
      );
      final socket = await task.socket;
      socket.destroy();
    },
  );

  test(
    'loopback dial fails closed when start token is null or changes',
    () async {
      final server = await serve();
      final nullOptions = LocalOpenCode.loopbackOptions(
        pid: server.pid,
        pidStart: null,
      );
      await expectLater(
        nullOptions.connectionFactory!(
          Uri.parse('http://127.0.0.1:${server.port}/api/info'),
          null,
          null,
        ),
        throwsA(isA<SocketException>()),
      );
      final changed = LocalOpenCode.loopbackOptions(
        pid: server.pid,
        pidStart: 't1',
        readStart: (_) async => 't2',
      );
      await expectLater(
        changed.connectionFactory!(
          Uri.parse('http://127.0.0.1:${server.port}/api/info'),
          null,
          null,
        ),
        throwsA(isA<SocketException>()),
      );
    },
  );

  test(
    'macOS ps start-token parser handles padding, zombies and fixed env',
    () {
      expect(LocalOpenCode.macPidStartEnv, {'LC_ALL': 'C', 'TZ': 'UTC'});
      expect(
        LocalOpenCode.parseMacPidStart('S    Mon Jan  5 12:34:56 2026\n'),
        'Mon Jan  5 12:34:56 2026',
      );
      expect(
        LocalOpenCode.parseMacPidStart('Z    Mon Jan  5 12:34:56 2026\n'),
        isNull,
      );
      expect(
        LocalOpenCode.parseMacPidStart('Z+   Mon Jan  5 12:34:56 2026\n'),
        isNull,
      );
      expect(LocalOpenCode.parseMacPidStart(''), isNull);
      expect(LocalOpenCode.parseMacPidStart('S'), isNull);
    },
  );
}
