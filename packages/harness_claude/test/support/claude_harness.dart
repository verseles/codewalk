import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:harness_claude/harness_claude.dart';

/// Locates the repository root (where test/contract sits).
Directory repoRoot() {
  var root = Directory.current;
  while (!Directory(
    '${root.path}/test/contract/fixtures/claude',
  ).existsSync()) {
    if (root.path == root.parent.path) {
      throw StateError('Could not locate repository root');
    }
    root = root.parent;
  }
  return root;
}

/// A fresh temporary directory under `/tmp/opencode`, which a clean CI runner
/// does not have until some test creates it.
Directory claudeTestTemp(String prefix) => (Directory(
  '/tmp/opencode',
)..createSync(recursive: true)).createTempSync(prefix);

String fakeClaudePath() => '${repoRoot().path}/tool/claude/fake_claude.py';

const _safePath =
    '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin';

/// Shells the script tests run under: dash and bash when present, overridden
/// by CLAUDE_TEST_SH for a single explicit shell.
List<({String name, String path})> availableShells() {
  final forced = Platform.environment['CLAUDE_TEST_SH'];
  if (forced != null && forced.isNotEmpty) {
    return [(name: forced.split('/').last, path: forced)];
  }
  final found = <({String name, String path})>[];
  for (final (name, candidates) in [
    ('dash', ['/usr/bin/dash', '/bin/dash', '/usr/local/bin/dash']),
    ('bash', ['/usr/bin/bash', '/bin/bash', '/usr/local/bin/bash']),
  ]) {
    for (final path in candidates) {
      if (File(path).existsSync()) {
        found.add((name: name, path: path));
        break;
      }
    }
  }
  if (found.isEmpty) return [(name: 'sh', path: '/bin/sh')];
  return found;
}

/// A temporary HOME/state/config/project tree with a safe PATH that never
/// contains the host's real `claude`.
final class TestHarness {
  TestHarness._(
    this.temp,
    this.home,
    this.state,
    this.config,
    this.project,
    this.shellInfo,
    this.env,
  );

  static TestHarness create(
    ({String name, String path}) shellInfo, {
    Map<String, String> extraEnv = const {},
    bool installClaude = true,
    String? projectName,
  }) {
    final temp = claudeTestTemp('cc-harness-');
    final home = Directory('${temp.path}/home')..createSync(recursive: true);
    final state = Directory('${temp.path}/state')..createSync(recursive: true);
    final config = Directory('${temp.path}/config')
      ..createSync(recursive: true);
    final project = Directory(
      projectName == null
          ? '${temp.path}/project'
          : '${temp.path}/$projectName',
    )..createSync(recursive: true);
    final env = <String, String>{
      'HOME': home.path,
      'XDG_STATE_HOME': state.path,
      'CLAUDE_CONFIG_DIR': config.path,
      'PATH': _safePath,
      'SHELL': '/bin/sh',
      'LANG': 'C.UTF-8',
      'CODEWALK_CLAUDE_WATCHDOG_INTERVAL': '0.1',
      'FAKE_CLAUDE_VERSION': '2.1.350',
      'FAKE_CLAUDE_LOGGED_IN': '1',
      ...extraEnv,
    };
    if (installClaude) {
      final bin = Directory('${home.path}/.local/bin')
        ..createSync(recursive: true);
      Link('${bin.path}/claude').createSync(fakeClaudePath());
    }
    return TestHarness._(temp, home, state, config, project, shellInfo, env);
  }

  final Directory temp;
  final Directory home;
  final Directory state;
  final Directory config;
  final Directory project;
  final ({String name, String path}) shellInfo;
  final Map<String, String> env;

  String get stateRoot => '${state.path}/codewalk/claude';
  String get claudePath => '${home.path}/.local/bin/claude';

  ClaudeRuns runs({Map<String, String>? environment, String? stateRoot}) {
    final merged = {...env, ...?environment};
    return ClaudeRuns(
      shell: LocalClaudeShell(sh: shellInfo.path, environment: merged),
      stateRoot: stateRoot ?? this.stateRoot,
    );
  }

  final List<ClaudeRun> _launched = [];
  final List<ClaudeAttachment> _attachments = [];

  Future<ClaudeRun> launch({
    ClaudeRuns? manager,
    String? sessionId,
    String? runId,
    String? projectDir,
    String? claudePathOverride,
    Map<String, String>? environment,
    bool resume = false,
    String permissionMode = 'default',
    String? model,
    String? effort,
    String? agent,
  }) async {
    final active = manager ?? runs(environment: environment);
    final run = await active.launch(
      claudePath: claudePathOverride ?? claudePath,
      sessionId: sessionId ?? claudeUuid(),
      runId: runId ?? claudeUuid(),
      resume: resume,
      permissionMode: permissionMode,
      model: model,
      effort: effort,
      agent: agent,
      projectDir: projectDir ?? project.path,
    );
    _launched.add(run);
    return run;
  }

  void track(ClaudeAttachment attachment) {
    _attachments.add(attachment);
  }

  Future<void> dispose() async {
    for (final attachment in _attachments) {
      try {
        await attachment.close();
      } on Object {
        // Best effort.
      }
    }
    for (final run in _launched) {
      final pid = run.pid;
      if (pid != null) {
        try {
          Process.killPid(pid, ProcessSignal.sigkill);
        } on Object {
          // Already gone.
        }
      }
    }
    if (_launched.isNotEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    try {
      temp.deleteSync(recursive: true);
    } on Object {
      // Best effort; a process may still hold a FIFO briefly.
    }
  }
}

String claudeUuid() => claudeNewId();

Future<void> waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 15),
  String reason = 'condition',
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('Timed out waiting for $reason');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// Collects attachment events and lets a test wait for a predicate.
final class AttachmentProbe {
  AttachmentProbe(ClaudeAttachment attachment) {
    subscription = attachment.events.listen(events.add, onError: (Object _) {});
  }

  final List<ClaudeAttachmentEvent> events = [];
  late final StreamSubscription<ClaudeAttachmentEvent> subscription;

  List<ClaudeFrame> get frames => [
    for (final event in events)
      if (event is ClaudeLogLineEvent) event.frame,
  ];

  Future<void> waitFor(
    bool Function() condition, {
    Duration timeout = const Duration(seconds: 15),
    String reason = 'attachment event',
  }) => waitForTimeout(condition, timeout: timeout, reason: reason);

  Future<void> waitForTimeout(
    bool Function() condition, {
    Duration timeout = const Duration(seconds: 15),
    String reason = 'attachment event',
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!condition()) {
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException(
          'Timed out waiting for $reason; kinds: ${frames.map((f) => f.type).toList()}',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<void> cancel() => subscription.cancel();
}

String frameKind(ClaudeFrame frame) {
  final raw = frame.raw;
  if (raw is Map) {
    final subtype = raw['subtype'];
    if (subtype is String && subtype.isNotEmpty) return subtype;
  }
  return frame.type;
}

/// Parses the JSON frames of a fixture recording for one connection.
List<ClaudeJson> fixtureFrames(
  String scenario, {
  String connection = 'a',
  bool sent = false,
  String version = '2.1.350',
}) {
  final file = File(
    '${repoRoot().path}/test/contract/fixtures/claude/$version/'
    'scenarios-linux/$scenario.jsonl',
  );
  final result = <ClaudeJson>[];
  for (final line in file.readAsLinesSync()) {
    final row = jsonDecode(line) as ClaudeJson;
    if (row['c'] != connection) continue;
    if ((row['d'] == '>') != sent) continue;
    result.add(Map<String, Object?>.from(row['m'] as Map));
  }
  return result;
}

List<String> fixtureKinds(String scenario, {String? connection}) {
  final file = File(
    '${repoRoot().path}/test/contract/fixtures/claude/2.1.350/'
    'scenarios-linux/$scenario.jsonl',
  );
  final kinds = <String>[];
  for (final line in file.readAsLinesSync()) {
    final row = jsonDecode(line) as ClaudeJson;
    if (row['d'] != '<') continue;
    if (connection != null && row['c'] != connection) continue;
    final frame = Map<String, Object?>.from(row['m'] as Map);
    final subtype = frame['subtype'];
    kinds.add(
      subtype is String && subtype.isNotEmpty
          ? subtype
          : frame['type']! as String,
    );
  }
  return kinds;
}
