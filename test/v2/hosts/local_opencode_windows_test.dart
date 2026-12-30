@TestOn('windows')
library;

import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/endpoints/local_opencode_host.dart';
import 'package:codewalk/platform/endpoints/local_opencode_io.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/local.dart';
import 'package:flutter_test/flutter_test.dart';

/// OpenCode of a Windows computer, with a stand-in for its program (#763).
void main() {
  late Directory home;
  late LocalOpenCode service;
  late File registration;
  Process? running;
  final seen = <String>[];

  setUp(() {
    home = Directory.systemTemp.createTempSync('cw oc ');
    seen.clear();
    final host = WindowsOpenCodeHost(
      WindowsHost(
        environment: {
          'SystemRoot': Platform.environment['SystemRoot']!,
          'USERPROFILE': home.path,
          'XDG_STATE_HOME': '',
        },
        searchPath: [
          '${home.path}\\bin',
          '${Platform.environment['SystemRoot']}\\System32',
        ],
      ),
    );
    registration = host.registration;
    registration.parent.createSync(recursive: true);
    Directory('${home.path}\\bin').createSync();
    service = LocalOpenCode(
      settle: const Duration(milliseconds: 20),
      host: ({bool refresh = false}) async => host,
    );
  });
  tearDown(() async {
    running?.kill();
    await running?.exitCode;
    running = null;
    home.deleteSync(recursive: true);
  });

  void program() => File('${home.path}\\bin\\opencode.cmd').writeAsStringSync(
    '@echo off\r\n'
    'echo %*>> "%USERPROFILE%\\calls"\r\n'
    'if "%1"=="--version" echo opencode v2.7.0\r\n'
    'if "%2"=="get" echo false\r\n'
    'if "%2"=="start" copy /y "%USERPROFILE%\\next" '
    '"%USERPROFILE%\\.local\\state\\opencode\\service.json" >nul\r\n',
  );

  /// A service of the program [name], and what it registers. [elsewhere] it is
  /// this test that listens, not the registered process.
  Future<String> serve(String name, {bool elsewhere = false}) async {
    final source = File('${home.path}\\serve.dart')
      ..writeAsStringSync(r"""
import 'dart:convert';
import 'dart:io';
Future<void> main() async {
  final server = await HttpServer.bind('127.0.0.1', 0);
  print(server.port);
  await for (final request in server) {
    print('auth ${request.headers.value('authorization')}');
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode({'version': '2.7.0', 'pid': pid,
        'urls': <String>[], 'paths': {'tmp': 'C:/tmp'}}));
    await request.response.close();
  }
}
""");
    final dart =
        '${Platform.environment['FLUTTER_ROOT']}'
        '\\bin\\cache\\dart-sdk\\bin\\dart.exe';
    final built = await Process.run(dart, [
      'compile',
      'exe',
      source.path,
      '-o',
      '${home.path}\\$name',
    ]);
    expect(built.exitCode, 0, reason: '${built.stdout}${built.stderr}');
    final process = running = await Process.start(
      '${home.path}\\$name',
      const [],
    );
    final lines = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .asBroadcastStream();
    var port = int.parse(await lines.first);
    lines.listen(seen.add);
    if (elsewhere) {
      final server = await HttpServer.bind('127.0.0.1', 0);
      addTearDown(() => server.close(force: true));
      port = server.port;
      server.listen((request) async {
        seen.add('auth ${request.headers.value('authorization')}');
        request.response.write(
          jsonEncode({'version': '2.7.0', 'pid': process.pid}),
        );
        await request.response.close();
      });
    }
    return jsonEncode({
      'id': 'one',
      'version': '2.7.0',
      'url': 'http://127.0.0.1:$port',
      'pid': process.pid,
      'password': 'pw',
    });
  }

  test('without its program it is missing', () async {
    expect((await service.discover()).status, EndpointStatus.harnessMissing);
  });

  test('it is started once, found and lost with its process', () async {
    program();
    expect((await service.discover()).detail, EndpointDetail.notStarted);
    File('${home.path}\\next').writeAsStringSync(await serve('opencode.exe'));
    final found = await Future.wait([service.ensure(), service.ensure()]);
    expect(found.map((one) => one.status).toSet(), {EndpointStatus.compatible});
    expect(
      File(
        '${home.path}\\calls',
      ).readAsLinesSync().where((line) => line.contains('service start')),
      hasLength(1),
    );
    expect(await service.connection(), isNotNull);
    expect(
      seen,
      contains('auth Basic ${base64Encode(utf8.encode('opencode:pw'))}'),
    );
    running!.kill();
    await running!.exitCode;
    expect(await service.connection(), isNull);
  });

  test('another program with its number never gets the password', () async {
    program();
    registration.writeAsStringSync(await serve('other.exe'));
    expect((await service.discover()).detail, EndpointDetail.notStarted);
    expect(seen, isEmpty);
  });

  test('another program behind the address never gets it either', () async {
    program();
    registration.writeAsStringSync(
      await serve('opencode.exe', elsewhere: true),
    );
    expect((await service.discover()).status, EndpointStatus.unreachable);
    expect(seen, isEmpty);
  });
}
