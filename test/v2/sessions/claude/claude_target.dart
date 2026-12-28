import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../../../packages/harness_claude/test/support/claude_harness.dart';

/// What the app's live scenarios need from a Claude Code CLI, fake or real.
abstract interface class ClaudeUnderTest {
  bool get isFake;
  String get project;
  String get configRoot;
  Map<String, String> get environment;
  ClaudeShell get shell;

  /// Opens a transport to the same machine.
  Future<SshConnection> connect(Uri endpoint, SshAccess? access);

  /// Commands the scripts asked the transport to run.
  List<String> get commands;

  /// Live run processes recorded in the isolated state directory.
  List<int> get runPids;

  /// Replaces the output of `claude agents --json --all` (fake only).
  void setAgents(List<Map<String, Object?>> agents);

  /// Marks the isolated config as signed in or out (fake only).
  void setSignedIn(bool signedIn);

  /// The Messages mock's request log when this is the live rig; empty for the
  /// fake, which has no Messages mock.
  String get mockRequestLog;

  Future<void> stop();
}

/// The `claude` used by the live rig; the fake is its stand-in.
final class FakeClaudeTarget implements ClaudeUnderTest {
  FakeClaudeTarget._(this._harness, this._agentsFile) {
    _agentsFile.parent.createSync(recursive: true);
    _agentsFile.writeAsStringSync('[]');
    _harness.env['FAKE_CLAUDE_AGENTS_FILE'] = _agentsFile.path;
  }

  static Future<FakeClaudeTarget> start() async {
    final harness = TestHarness.create(availableShells().first);
    _plantCredentials(harness.config.path);
    final target = FakeClaudeTarget._(
      harness,
      File('${harness.temp.path}/agents.json'),
    );
    return target;
  }

  final TestHarness _harness;
  final File _agentsFile;
  final _commands = <String>[];

  @override
  bool get isFake => true;
  @override
  String get project => _harness.project.path;
  @override
  String get configRoot => _harness.config.path;
  @override
  Map<String, String> get environment => _harness.env;
  @override
  ClaudeShell get shell => _RecordingClaudeShell(
    LocalClaudeShell(sh: _harness.shellInfo.path, environment: _harness.env),
    _commands,
  );
  @override
  List<String> get commands => _commands;
  @override
  List<int> get runPids => _pidsAt('${_harness.state.path}/codewalk/claude');

  @override
  Future<SshConnection> connect(Uri endpoint, SshAccess? access) async =>
      _RecordingConnection(shell, _commands);

  @override
  void setAgents(List<Map<String, Object?>> agents) =>
      _agentsFile.writeAsStringSync(jsonEncode(agents));

  @override
  void setSignedIn(bool signedIn) =>
      _harness.env['FAKE_CLAUDE_LOGGED_IN'] = signedIn ? '1' : '0';

  @override
  String get mockRequestLog => '';

  @override
  Future<void> stop() async {
    _killRuns('${_harness.state.path}/codewalk/claude');
    await _harness.dispose();
    try {
      _harness.temp.deleteSync(recursive: true);
    } on Object {
      // Best effort.
    }
  }
}

/// A fake credential placeholder in the isolated config, never readable.
void _plantCredentials(String configRoot) {
  final file = File('$configRoot/.credentials.json');
  file.parent.createSync(recursive: true);
  file.writeAsStringSync('{"sentinel":"not-a-real-credential"}');
  Process.runSync('chmod', ['000', file.path]);
}

/// Records every script CodeWalk sends to the CLI so tests can inspect them.
final class _RecordingClaudeShell implements ClaudeShell {
  _RecordingClaudeShell(this._inner, this._commands);
  final ClaudeShell _inner;
  final List<String> _commands;

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) {
    _commands.add(script);
    return _inner.run(script, args, stdin: stdin, timeout: timeout);
  }

  @override
  Future<ClaudeProcess> start(String script, List<String> args) {
    _commands.add(script);
    return _inner.start(script, args);
  }
}

/// The recorded processes of the runs at `root/<session>/<run>/meta`. Only the
/// folders on the way are listed: a writer that is still leaving removes its
/// lock below them, and a listing that meets it halfway fails.
List<int> _recordedPids(String root) {
  final pids = <int>[];
  for (final session in _foldersIn(Directory(root))) {
    for (final run in _foldersIn(session)) {
      try {
        final line = File('${run.path}/meta').readAsLinesSync().firstWhere(
          (line) => line.startsWith('pid='),
          orElse: () => '',
        );
        final pid = int.tryParse(line.substring(4).trim());
        if (pid != null && pid > 1) pids.add(pid);
      } on Object {
        // No record, or already gone.
      }
    }
  }
  return pids;
}

List<Directory> _foldersIn(Directory folder) {
  try {
    return folder.listSync().whereType<Directory>().toList();
  } on FileSystemException {
    return const [];
  }
}

List<int> _pidsAt(String root) => [
  for (final pid in _recordedPids(root))
    if (Directory('/proc/$pid').existsSync()) pid,
];

void _killRuns(String root) {
  for (final pid in _recordedPids(root)) {
    Process.killPid(pid, ProcessSignal.sigkill);
  }
}

/// A loopback connection for tests: scripts run locally, commands remembered.
final class _RecordingConnection implements SshConnection {
  _RecordingConnection(this._shell, this._commands);

  final ClaudeShell _shell;
  final List<String> _commands;
  final _done = Completer<void>();

  @override
  Future<void> get done => _done.future;
  @override
  Future<void> close() async {
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<SshRunResult> run(
    String command, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    _commands.add(command);
    final result = await _shell.run(
      command,
      const [],
      stdin: stdin,
      timeout: timeout,
    );
    return SshRunResult(
      stdout: result.stdout,
      stderr: result.stderr,
      exitCode: result.exitCode,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The installed Claude Code CLI behind an isolated config and mock API.
final class LiveClaudeTarget implements ClaudeUnderTest {
  LiveClaudeTarget._(this._root, this._env, this._mock);

  static Future<LiveClaudeTarget> start({String? claudeBin}) async {
    final root = Directory('/tmp/opencode')..createSync(recursive: true);
    final temp = root.createTempSync('claude-live-');
    final user = Directory('${temp.path}/user')..createSync(recursive: true);
    final config = Directory('${temp.path}/config')
      ..createSync(recursive: true);
    _plantCredentials(config.path);
    final state = Directory('${temp.path}/state')..createSync(recursive: true);
    final work = Directory('${temp.path}/tmp')..createSync(recursive: true);
    final project = Directory('${temp.path}/project')
      ..createSync(recursive: true);
    final real =
        claudeBin ??
        _findClaude() ??
        (throw StateError('No claude executable found for CLAUDE_LIVE'));
    final bin = Directory('${user.path}/.local/bin')
      ..createSync(recursive: true);
    Link('${bin.path}/claude').createSync(real);
    final port = await _freePort();
    final log = File('${temp.path}/requests.log');
    final mock = await Process.start('python3', [
      '${repoRoot().path}/tool/claude/mock_messages.py',
      '$port',
      log.path,
      '--project',
      project.path,
    ], workingDirectory: repoRoot().path);
    unawaited(mock.stderr.drain<void>());
    unawaited(mock.stdout.drain<void>());
    await _waitPort(port);
    final env = <String, String>{
      'HOME': user.path,
      'XDG_CONFIG_HOME': '${user.path}/config',
      'XDG_CACHE_HOME': '${user.path}/cache',
      'XDG_STATE_HOME': state.path,
      'CLAUDE_CONFIG_DIR': config.path,
      'TMPDIR': work.path,
      'PATH': '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
      'LANG': 'C.UTF-8',
      'SHELL': '/bin/sh',
      'ANTHROPIC_BASE_URL': 'http://127.0.0.1:$port',
      'ANTHROPIC_API_KEY': 'sk-ant-fake',
      'CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC': '1',
      'DISABLE_AUTOUPDATER': '1',
      'CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING': 'true',
    };
    return LiveClaudeTarget._(temp, env, mock);
  }

  final Directory _root;
  final Map<String, String> _env;
  final Process _mock;
  final _commands = <String>[];

  static String? _findClaude() {
    final result = Process.runSync(
      '/bin/sh',
      ['-c', 'command -v claude'],
      environment: {
        'PATH':
            '/usr/local/bin:/usr/bin:/bin:'
            '${Platform.environment['HOME']}/.local/bin',
      },
    );
    final path = (result.stdout as String).trim();
    return result.exitCode == 0 && path.isNotEmpty && File(path).existsSync()
        ? path
        : null;
  }

  static Future<int> _freePort() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  }

  static Future<void> _waitPort(int port) async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (DateTime.now().isBefore(deadline)) {
      try {
        final socket = await Socket.connect(
          InternetAddress.loopbackIPv4,
          port,
          timeout: const Duration(milliseconds: 200),
        );
        await socket.close();
        return;
      } on Object {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
    throw StateError('mock Messages API did not open on $port');
  }

  @override
  bool get isFake => false;
  @override
  String get project => '${_root.path}/project';
  @override
  String get configRoot => '${_root.path}/config';
  @override
  Map<String, String> get environment => _env;
  @override
  ClaudeShell get shell => _RecordingClaudeShell(
    LocalClaudeShell(sh: '/bin/sh', environment: _env),
    _commands,
  );
  @override
  List<String> get commands => _commands;
  @override
  List<int> get runPids => _pidsAt('${_root.path}/state/codewalk/claude');
  @override
  Future<SshConnection> connect(Uri endpoint, SshAccess? access) async =>
      _RecordingConnection(shell, _commands);
  @override
  void setAgents(List<Map<String, Object?>> agents) =>
      throw UnsupportedError('live target');
  @override
  void setSignedIn(bool signedIn) => throw UnsupportedError('live target');

  @override
  String get mockRequestLog {
    final file = File('${_root.path}/requests.log');
    return file.existsSync() ? file.readAsStringSync() : '';
  }

  @override
  Future<void> stop() async {
    _killRuns('${_root.path}/state/codewalk/claude');
    _mock.kill(ProcessSignal.sigterm);
    await _mock.exitCode.timeout(
      const Duration(seconds: 3),
      onTimeout: () {
        _mock.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    try {
      _root.deleteSync(recursive: true);
    } on Object {
      // Best effort.
    }
  }
}

/// True when `CLAUDE_LIVE=1`, as the app's live rig checks.
bool get claudeLive => Platform.environment['CLAUDE_LIVE'] == '1';
