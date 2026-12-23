import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:codewalk/platform/sessions/antigravity/antigravity_files.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_live_directory.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_servers.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_workspace.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_workspace_sftp.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/session_attachments.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

final antigravityProfile = EndpointProfile(
  id: 'profile_agy1',
  label: 'Desk',
  endpoint: Uri.parse('ssh://desk.local:22/'),
  harnessKind: 'antigravity',
);

final antigravityCredential = EndpointCredential(
  kind: EndpointAuthKind.sshLogin,
  secret: const SshAccess.password(
    user: 'me',
    password: 'x',
    identity: 'ssh-ed25519 QUJD',
  ).encode(),
);

final antigravityTestHarness = HarnessRef(
  HostId(antigravityProfile.id),
  HarnessInstanceId(antigravityProfile.id),
);

SessionRef antigravityTestRef(String nativeId) => SessionRef(
  antigravityTestHarness.host,
  antigravityTestHarness.harness,
  nativeId,
);

/// An isolated fake `agy` account on the local shell. Both login-shell lookups
/// are shims so the tests cannot discover the developer's installed `agy`.
final class AgyHarness {
  AgyHarness({bool systemd = false, Map<String, String> extra = const {}}) {
    Directory(project).createSync(recursive: true);
    void executable(String name, String source) {
      File('$home/$name').writeAsStringSync('#!/bin/sh\n$source\n');
      if (Process.runSync('chmod', ['700', '$home/$name']).exitCode != 0) {
        throw StateError('chmod failed');
      }
    }

    final fake = File('tool/antigravity/fake_agy.py').absolute.path;
    executable('agy', 'exec python3 ${shellQuote(fake)} "\$@"');
    executable('bash', r'echo "$HOME/agy"');
    executable('busctl', 'echo b $systemd');
    executable('loginctl', 'echo Linger=yes');
    executable('systemd-run', r'''
if [ "$1" = --help ]; then echo --expand-environment; exit; fi
while [ "${1#--}" != "$1" ]; do
  printf '%s\n' "$1" >> "$HOME/flags"
  shift
done
setsid "$@" </dev/null >/dev/null 2>&1 &
''');
    shell = LocalAntigravityShell(
      includeParentEnvironment: false,
      workingDirectory: home,
      environment: {
        'HOME': home,
        'PATH': '$home:/usr/bin:/bin',
        'SHELL': '$home/bash',
        'XDG_STATE_HOME': '$home/state',
        'SSH_CONNECTION': '127.0.0.1 20 127.0.0.1 22',
        'FAKE_AGY_STATE': '$home/agy-state',
        'CODEWALK_AGY_WATCHDOG_INTERVAL': '1',
        ...extra,
      },
    );
  }

  final home = Directory.systemTemp.createTempSync('cw-agy-app-').path;
  final project = Directory.systemTemp.createTempSync('cw-agy-proj-').path;
  late final LocalAntigravityShell shell;
  String get agy => '$home/agy';
  String get stateRoot => '$home/state/codewalk/antigravity';
  String get fakeState => '$home/agy-state';

  AntigravityTestConnection connect() => AntigravityTestConnection(shell);

  void writeSession({
    required String id,
    required String cwd,
    String? title = 'External One',
    List<Map<String, Object?>> messages = const [],
    Map<String, String> config = const {},
  }) {
    final dir = Directory('$fakeState/sessions')..createSync(recursive: true);
    File('${dir.path}/$id.json').writeAsStringSync(
      jsonEncode({
        'id': id,
        'cwd': cwd,
        'title': title,
        'updatedAt': '2026-12-21T00:00:00Z',
        'messages': messages,
        'config': config,
      }),
    );
  }

  /// A turn that `agy -p` adds to the conversation in a process of its own.
  Future<void> externalTurn(String id, String text) async {
    final result = await shell.run(r'exec "$1" -p "$2" --conversation "$3"', [
      agy,
      text,
      id,
    ]);
    if (result.exitCode != 0) throw StateError(result.stderrText);
  }

  /// What the user said in the conversation, as kept on disk.
  List<Object?> said(String id) {
    final saved =
        jsonDecode(File('$fakeState/sessions/$id.json').readAsStringSync())
            as Map<String, Object?>;
    return [
      for (final message in saved['messages']! as List)
        if ((message as Map)['role'] == 'user') message['text'],
    ];
  }

  /// Every call written to any run of the conversation, oldest run first.
  List<AcpRequest> written(String id) {
    final logs = [
      for (final entry in Directory('$stateRoot/$id').listSync())
        if (File('${entry.path}/in.jsonl') case final log when log.existsSync())
          log,
    ]..sort((a, b) => _started(a).compareTo(_started(b)));
    return [
      for (final log in logs)
        for (final line in log.readAsLinesSync())
          if (AcpMessage.parse(line) case final AcpRequest call) call,
    ];
  }

  String _started(File log) => File('${log.parent.path}/meta')
      .readAsLinesSync()
      .firstWhere((line) => line.startsWith('ticks='))
      .substring(6)
      .padLeft(20, '0');

  Directory transcripts(String id) => Directory(
    '$home/.gemini/antigravity-cli/brain/$id/.system_generated/logs',
  );

  void setUsage(String output, {int? exit}) {
    Directory(fakeState).createSync(recursive: true);
    File('$fakeState/usage.json').writeAsStringSync(output);
    if (exit != null) {
      File('$fakeState/usage.exit').writeAsStringSync('$exit');
    }
  }

  Future<void> dispose() async {
    final status = await shell.run(antigravityStatusScript, const []);
    for (final line in const LineSplitter().convert(status.stdoutText)) {
      final run = jsonDecode(line) as Map<String, Object?>;
      if (run['alive'] == true) {
        await shell.run(antigravityStopScript, [
          run['session'] as String,
          run['run'] as String,
        ]);
      }
    }
    try {
      await Future<void>.delayed(const Duration(milliseconds: 120));
    } on Object {
      // Best effort.
    }
    try {
      Directory(home).deleteSync(recursive: true);
    } on Object {
      // Best effort.
    }
    try {
      Directory(project).deleteSync(recursive: true);
    } on Object {
      // Best effort.
    }
  }
}

/// The fake SSH connection: runs every remote command locally through the
/// harness' isolated environment.
final class AntigravityTestConnection implements SshConnection {
  AntigravityTestConnection(this.agyShell);

  final AntigravityShell agyShell;
  final List<String> commands = [];
  final _done = Completer<void>();
  bool closed = false;
  bool dropped = false;
  Future<void> Function(String command, List<int>? stdin)? beforeRun;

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
    if (beforeRun case final before?) await before(command, stdin);
    final result = await agyShell.run(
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

AntigravityServers serversFor(
  AgyHarness harness, {
  DateTime Function()? now,
  AntigravityConnect? connect,
  AntigravityShell? shell,
  V2MetadataStore? catalogStore,
}) => AntigravityServers(
  linger: Duration.zero,
  backoff: const [3600],
  now: now,
  connect: connect ?? (_, _) async => harness.connect(),
  runShell: shell ?? harness.shell,
  catalogStore: catalogStore,
);

/// Counts the server trips, and can hold those [holds] picks until released.
final class GatedAgyShell implements AntigravityShell {
  GatedAgyShell(this.inner);
  final AntigravityShell inner;
  final scripts = <String>[];
  bool Function(String script, List<String> args)? holds;

  /// Runs right before a script does.
  Future<void> Function(String script)? before;

  /// The exit code to answer a script with instead of running it.
  int? Function(String script)? fails;

  /// The script whose answer is lost after it ran, as when a connection drops.
  bool Function(String script)? loses;
  var _gate = Completer<void>();

  /// Trips waiting now.
  int held = 0;

  void release() {
    holds = null;
    _gate.complete();
    _gate = Completer<void>();
  }

  @override
  Future<AntigravityShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    scripts.add(script);
    if (holds?.call(script, args) ?? false) {
      held++;
      await _gate.future;
      held--;
    }
    await before?.call(script);
    if (fails?.call(script) case final code?) {
      return AntigravityShellResult(
        exitCode: code,
        stdout: const [],
        stderr: const [],
      );
    }
    final result = await inner.run(
      script,
      args,
      stdin: stdin,
      timeout: timeout,
    );
    if (loses?.call(script) ?? false) {
      throw const SshException(SshFailure.disconnected);
    }
    return result;
  }

  @override
  Future<AntigravityProcess> start(String script, List<String> args) {
    scripts.add(script);
    return inner.start(script, args);
  }
}

final class AgyMemoryStore implements PayloadStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<bool> contains(String key) async => values.containsKey(key);
  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }

  @override
  Future<PayloadWriteResult> write(String key, String value) async {
    if (value.length > V2PayloadLimits.maxPayloadChars) {
      return PayloadWriteResult.refusedOversized;
    }
    final same = values[key] == value;
    values[key] = value;
    return same ? PayloadWriteResult.unchanged : PayloadWriteResult.written;
  }
}

final class AgyFixedMode extends PermissionModePolicy {
  AgyFixedMode(this._mode);
  PermissionMode _mode;
  set mode(PermissionMode mode) {
    _mode = mode;
    notifyListeners();
  }

  @override
  bool get loaded => true;
  @override
  SessionPermissionModeState effectiveFor(SessionRef session) =>
      SessionPermissionModeState(
        mode: _mode,
        source: PermissionModeSource.global,
      );
}

AntigravityLiveDirectory directoryOf({
  required AntigravityServers servers,
  required AgyFixedMode mode,
  required PayloadStore payloads,
  AttachmentBlobRepository? blobs,
  AntigravityWorkspaceHooks workspace = const AntigravityWorkspaceHooks(),
  AntigravityFilesOpener? files,
  DateTime Function()? now,
}) => AntigravityLiveDirectory(
  servers: servers,
  files: files ?? (_) async => LocalAgyFiles('/'),
  payloads: payloads,
  blobs: blobs,
  permissionModes: mode,
  workspace: workspace,
  now: now,
);

Future<void> until(bool Function() test, [String? what]) async {
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (!test()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for ${what ?? 'condition'}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// A local directory tree standing in for the SFTP server in catalog tests.
final class LocalAgyFiles implements AntigravityRemoteFiles {
  LocalAgyFiles(this.homePath);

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
    for (final entity in [
      if (Link(full).existsSync()) Link(full),
      if (Directory(full).existsSync()) Directory(full),
      if (File(full).existsSync()) File(full),
    ]) {
      try {
        return entity.resolveSymbolicLinksSync();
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
  Future<List<AntigravityFileEntry>?> list(String path) async {
    final full = _full(path);
    accessed.add(full);
    final directory = Directory(full);
    if (!directory.existsSync()) return null;
    return [
      for (final entity in directory.listSync(followLinks: false))
        AntigravityFileEntry(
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

/// Local filesystem behind the SFTP seam for attachments and project files.
final class LocalAgyWorkspaceSftp implements AntigravityWorkspaceSftp {
  int closes = 0;
  int reads = 0;
  int? lastReadLimit;
  final visited = <String>[];
  Future<void> Function(String path)? beforeRead;
  Future<void> Function(String path)? afterCreate;

  @override
  Future<String?> canonical(String path) async {
    try {
      return await File(path).resolveSymbolicLinks();
    } on FileSystemException catch (error) {
      if (error.osError?.errorCode != 2) rethrow;
      return null;
    }
  }

  @override
  Future<AntigravityWorkspaceStat?> lstat(String path) async {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type == FileSystemEntityType.link) {
      return (
        kind: AntigravityWorkspaceFileKind.link,
        size: null,
        permissions: null,
        modifiedAt: null,
      );
    }
    final stat = await FileStat.stat(path);
    return (
      kind: switch (type) {
        FileSystemEntityType.directory =>
          AntigravityWorkspaceFileKind.directory,
        FileSystemEntityType.file => AntigravityWorkspaceFileKind.file,
        _ => AntigravityWorkspaceFileKind.other,
      },
      size: stat.size,
      permissions: stat.mode & 0xFFF,
      modifiedAt: stat.modified.millisecondsSinceEpoch ~/ 1000,
    );
  }

  @override
  Stream<({String name, AntigravityWorkspaceStat stat})> entries(
    String directory,
  ) async* {
    visited.add(directory);
    await for (final entity in Directory(directory).list(followLinks: false)) {
      final stat = await lstat(entity.path);
      if (stat != null) {
        yield (name: entity.path.substring(directory.length + 1), stat: stat);
      }
    }
  }

  @override
  Future<Uint8List> read(String path, {required int limit}) async {
    reads++;
    lastReadLimit = limit;
    await beforeRead?.call(path);
    final file = await File(path).open();
    try {
      return await file.read(limit);
    } finally {
      await file.close();
    }
  }

  @override
  Stream<List<int>> openRead(String path, {required int limit}) =>
      File(path).openRead(0, limit);

  @override
  Future<void> checkWritable(String path) async {
    if (((await FileStat.stat(path)).mode & 0x80) == 0) {
      throw const AntigravityWorkspaceSftpException(
        AntigravityWorkspaceSftpFailure.denied,
      );
    }
  }

  static Future<void> mode(String path, int value) async {
    final result = await Process.run('chmod', [value.toRadixString(8), path]);
    if (result.exitCode != 0) throw StateError('${result.stderr}');
  }

  @override
  Future<void> mkdirPrivate(String path) async {
    if (await lstat(path) != null) {
      throw const AntigravityWorkspaceSftpException(
        AntigravityWorkspaceSftpFailure.denied,
      );
    }
    await Directory(path).create();
    await mode(path, 0x1C0);
  }

  @override
  Future<void> createFile(
    String path,
    Uint8List bytes, {
    required int mode,
  }) async {
    final file = File(path);
    await file.create(exclusive: true);
    try {
      await LocalAgyWorkspaceSftp.mode(path, 0x180);
      await file.writeAsBytes(bytes);
      await LocalAgyWorkspaceSftp.mode(path, mode);
      await afterCreate?.call(path);
    } on Object {
      await file.delete();
      rethrow;
    }
  }

  @override
  Future<void> rename(String source, String target) async {
    await File(source).rename(target);
  }

  @override
  Future<void> removeFile(String path) async {
    await File(path).delete();
  }

  @override
  Future<void> removeDirectory(String path) async {
    await Directory(path).delete();
  }

  @override
  Future<void> close() async {
    closes++;
  }
}
