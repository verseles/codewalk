import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:harness_codex/harness_codex.dart';

/// The installed Codex with the scripted model of `tool/codex`, in a home,
/// project and socket of its own: no login, no quota, no session of the user.
/// Only with `CODEX_LIVE=1`.
final class RealCodex {
  RealCodex._(this.root, this._model, this._server);

  static bool get enabled => Platform.environment['CODEX_LIVE'] == '1';

  final Directory root;
  final Process _model;
  final Process _server;
  String get project => '${root.path}/project';
  String get _socket => '${root.path}/s.sock';

  static Future<RealCodex> start() async {
    var repo = Directory.current;
    while (!File('${repo.path}/tool/codex/scripted_model.py').existsSync()) {
      repo = repo.parent;
    }
    final root = Directory.systemTemp.createTempSync('cdx-');
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();
    Directory('${root.path}/project').createSync();
    Directory('${root.path}/home').createSync();
    File('${root.path}/project/a.txt').writeAsStringSync('hello\n');
    Process.runSync('git', ['init', '-q', '${root.path}/project']);
    File('${root.path}/home/config.toml').writeAsStringSync('''
model = "gpt-6-luna"
model_provider = "scripted"
model_reasoning_effort = "low"
approval_policy = "on-request"
sandbox_mode = "workspace-write"
[model_providers.scripted]
name = "Scripted"
base_url = "http://127.0.0.1:$port/v1"
wire_api = "responses"
requires_openai_auth = false
[projects."${root.path}/project"]
trust_level = "trusted"
''');
    final model = await Process.start('python3', [
      '${repo.path}/tool/codex/scripted_model.py',
      '$port',
    ]);
    final server = await Process.start(
      'codex',
      ['app-server', '--listen', 'unix://${root.path}/s.sock'],
      workingDirectory: '${root.path}/project',
      environment: {
        'CODEX_HOME': '${root.path}/home',
        // Nor any shell settings of the user.
        'HOME': '${root.path}/home',
        'SHELL': '/bin/bash',
      },
    );
    for (final process in [model, server]) {
      unawaited(process.stdout.drain<void>());
      unawaited(process.stderr.drain<void>());
    }
    final codex = RealCodex._(root, model, server);
    for (var i = 0; i < 80; i++) {
      if (FileSystemEntity.typeSync(codex._socket) !=
          FileSystemEntityType.notFound) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return codex;
  }

  final lines = <Socket>[];

  Future<CodexLine> dial() async {
    final socket = await Socket.connect(
      InternetAddress(_socket, type: InternetAddressType.unix),
      0,
    );
    lines.add(socket);
    return (
      channel: _SocketChannel(socket) as ByteChannel,
      runIcons: null,
      close: () async => socket.destroy(),
    );
  }

  Future<void> stop() async {
    _server.kill();
    _model.kill();
    await _server.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _server.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    root.deleteSync(recursive: true);
  }

  /// A prompt whose command leaves the sandbox, which Codex asks about.
  static String escalated(String command) {
    final code =
        'const r = await tools.exec_command(${jsonEncode({'cmd': command, 'yield_time_ms': 10000, 'sandbox_permissions': 'require_escalated', 'justification': 'test'})}); text(r);';
    return 'SCRIPT:raw ${jsonEncode([
      [
        ['custom', 'exec', code, 'functions'],
      ],
      [
        ['msg', 'end'],
      ],
    ])}';
  }
}

final class _SocketChannel implements ByteChannel {
  _SocketChannel(this._socket);
  final Socket _socket;
  @override
  Stream<List<int>> get input => _socket;
  @override
  void add(List<int> bytes) => _socket.add(bytes);
  @override
  Future<void> close() async => _socket.destroy();
}
