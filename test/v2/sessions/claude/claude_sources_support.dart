import 'dart:async';
import 'dart:io';

import 'package:codewalk/platform/sessions/claude/claude_catalog_source.dart';
import 'package:codewalk/platform/sessions/claude/claude_files.dart';
import 'package:codewalk/platform/sessions/claude/claude_history_source.dart';
import 'package:codewalk/platform/sessions/claude/claude_servers.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../../../packages/harness_claude/test/support/claude_harness.dart';

final claudeTestProfile = EndpointProfile(
  id: 'profile_claude1',
  label: 'Desk',
  endpoint: Uri.parse('ssh://desk.local:22/'),
  harnessKind: 'claude',
);

final claudeTestCredential = EndpointCredential(
  kind: EndpointAuthKind.sshLogin,
  secret: const SshAccess.password(
    user: 'me',
    password: 'x',
    identity: 'ssh-ed25519 QUJD',
  ).encode(),
);

final claudeTestHarness = HarnessRef(
  HostId(claudeTestProfile.id),
  HarnessInstanceId(claudeTestProfile.id),
);

SessionRef claudeTestRef(String nativeId) =>
    SessionRef(claudeTestHarness.host, claudeTestHarness.harness, nativeId);

const taskSessionId = '0b099510-dc4b-4e81-865d-17741cd15af9';
const textSessionId = '0d552a1b-27b4-4db7-8bb2-e59e44fee865';
const writeEditSessionId = '617a465c-d9f7-423a-82d1-61776788bcd1';
const planSessionId = '95e48a32-aca3-486f-8459-776e8503cc5d';
const taskAgentId = 'ab4a047b39a28f2a6';

TestHarness makeClaudeHarness({Map<String, String> extraEnv = const {}}) =>
    TestHarness.create(availableShells().first, extraEnv: extraEnv);

/// The fake SSH connection: runs every remote script locally through
/// [LocalClaudeShell] with the harness's isolated environment.
final class LocalTestConnection implements SshConnection {
  LocalTestConnection(this._shell);

  final ClaudeShell _shell;
  final List<String> commands = [];
  final _done = Completer<void>();
  bool closed = false;
  bool dropped = false;

  void drop() {
    dropped = true;
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> close() async {
    closed = true;
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<SshRunResult> run(
    String command, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    if (closed || dropped) {
      throw const SshException(SshFailure.disconnected);
    }
    commands.add(command);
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

LocalTestConnection connectionFor(TestHarness harness) => LocalTestConnection(
  LocalClaudeShell(sh: harness.shellInfo.path, environment: harness.env),
);

ClaudeServers serversFor(
  LocalTestConnection connection, {
  DateTime Function()? now,
}) => ClaudeServers(
  linger: Duration.zero,
  backoff: const [3600],
  now: now,
  connect: (_, _) async => connection,
);

ClaudeTranscripts transcriptsFor(
  TestHarness harness, {
  int pageSize = claudeHistoryPageEntries,
}) => ClaudeTranscripts(
  shell: LocalClaudeShell(sh: harness.shellInfo.path, environment: harness.env),
  harness: claudeTestHarness,
  configRoot: harness.config.path,
  version: '2.1.350',
  now: () => DateTime.utc(2026, 12, 18),
  pageSize: pageSize,
);

ClaudeCatalogSource catalogFor(
  LocalTestConnection connection, {
  ClaudeServers? servers,
  DateTime Function()? now,
  Duration refreshInterval = const Duration(seconds: 30),
  ClaudeFilesOpener? files,
}) => ClaudeCatalogSource(
  claudeTestProfile,
  claudeTestCredential,
  servers: servers ?? serversFor(connection, now: now),
  now: now,
  refreshInterval: refreshInterval,
  files: files,
);

ClaudeHistorySource historyFor(
  LocalTestConnection connection,
  String nativeId, {
  ClaudeServers? servers,
  int pageSize = claudeHistoryPageEntries,
  DateTime Function()? now,
}) => ClaudeHistorySource(
  claudeTestProfile,
  claudeTestCredential,
  claudeTestRef(nativeId),
  servers: servers ?? serversFor(connection, now: now),
  pageSize: pageSize,
  now: now,
);

/// Copies one recorded scenario's project tree into the temp config root,
/// optionally changing its cwd and setting the transcript mtime.
void seedScenario(
  TestHarness harness,
  String scenario, {
  String version = '2.1.350',
  String slug = '-recording-project',
  String? replaceCwd,
  DateTime? modifiedAt,
}) {
  final source = Directory(
    '${repoRoot().path}/test/contract/fixtures/claude/$version/'
    'transcripts-linux/$scenario/projects/-recording-project',
  );
  final targetRoot = Directory('${harness.config.path}/projects/$slug')
    ..createSync(recursive: true);
  for (final entity in source.listSync(recursive: true)) {
    if (entity is! File) continue;
    final relative = entity.path.substring(source.path.length + 1);
    final target = File('${targetRoot.path}/$relative');
    target.parent.createSync(recursive: true);
    if (replaceCwd != null) {
      final text = entity.readAsStringSync();
      target.writeAsStringSync(
        text.replaceAll('/recording/project', replaceCwd),
      );
    } else {
      target.writeAsBytesSync(entity.readAsBytesSync());
    }
    if (modifiedAt != null) target.setLastModifiedSync(modifiedAt);
  }
}

Map<String, String> scriptNamesOf(String command) {
  const known = <String, String>{
    'probe': claudeProbeScript,
    'launch': claudeLaunchScript,
    'write': claudeWriteScript,
    'follow': claudeFollowScript,
    'state': claudeStateScript,
    'stop': claudeStopScript,
    'runs': claudeRunsScript,
    'work': claudeRunWorkScript,
    'prune': claudePruneScript,
    'agents': claudeAgentsScript,
    'sessions': claudeSessionsScript,
    'icons': projectIconsScript,
    'locate': claudeLocateScript,
    'read': claudeReadScript,
  };
  return {
    for (final entry in known.entries)
      if (command.contains(claudeShellQuote(entry.value))) entry.key: entry.key,
  };
}

String describeItem(TimelineItem item) {
  final base =
      '${item.runtimeType}|${item.id.value}|${item.meta.status.known}|'
      '${item.source.version}|${item.source.nativeType}|${item.source.nativeEventId}';
  return switch (item) {
    UserInput(:final text, :final delivery) => '$base|$text|${delivery.known}',
    AssistantText(:final text, :final complete) => '$base|$text|$complete',
    Reasoning(:final text, :final complete) => '$base|$text|$complete',
    ToolCall(:final rawName, :final kind, :final child, :final output) =>
      '$base|$rawName|${kind.known}|${child?.nativeId}|${output?.toJson()}',
    Notice(:final kind, :final text) => '$base|${kind.known}|$text',
    UnknownItem(:final rawType) => '$base|$rawType',
    _ => base,
  };
}

/// A local directory tree standing in for the SFTP server in catalog tests.
final class LocalTestFiles implements ClaudeRemoteFiles {
  LocalTestFiles(this.homePath);

  final String homePath;
  final List<String> accessed = [];

  String _full(String path) => path.startsWith('/') ? path : '$homePath/$path';

  @override
  Future<String?> home() async {
    accessed.add('.');
    return homePath;
  }

  @override
  Future<String?> canonical(String path) async {
    accessed.add(path);
    final full = _full(path);
    if (Link(full).existsSync()) {
      try {
        return Link(full).resolveSymbolicLinksSync();
      } on FileSystemException {
        return null;
      }
    }
    if (Directory(full).existsSync()) {
      try {
        return Directory(full).resolveSymbolicLinksSync();
      } on FileSystemException {
        return null;
      }
    }
    if (File(full).existsSync()) {
      try {
        return File(full).resolveSymbolicLinksSync();
      } on FileSystemException {
        return null;
      }
    }
    return null;
  }

  @override
  Future<bool?> isDirectory(String path) async {
    final full = _full(path);
    if (!Directory(full).existsSync() &&
        !File(full).existsSync() &&
        !Link(full).existsSync()) {
      return null;
    }
    return Directory(full).existsSync();
  }

  @override
  Future<List<ClaudeFileEntry>?> list(String path) async {
    final full = _full(path);
    accessed.add(full);
    final directory = Directory(full);
    if (!directory.existsSync()) return null;
    return [
      for (final entity in directory.listSync(followLinks: false))
        ClaudeFileEntry(
          name: entity.path.split('/').last,
          isDirectory: entity is Directory,
          isSymbolicLink: entity is Link,
        ),
    ];
  }

  @override
  Future<void> close() async {}

  void write(String path, String text) {
    final file = File(_full(path));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(text);
  }

  void dir(String path) => Directory(_full(path)).createSync(recursive: true);
}

/// Makes sure the source's server has released its connection and timers.
Future<void> settleSource(
  void Function() close,
  LocalTestConnection conn,
) async {
  close();
  await Future<void>.delayed(const Duration(milliseconds: 20));
}
