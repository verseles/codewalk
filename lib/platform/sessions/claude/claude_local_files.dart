import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:harness_claude/harness_claude.dart';

import '../local_files.dart';
import 'claude_files.dart';
import 'claude_workspace_sftp.dart';

/// The real path of [path] with `/` between its names. On Windows only one on
/// a drive of this computer, asked for and found.
Future<String?> _canonical(String path) async {
  if (!Platform.isWindows) return LocalFiles.canonical(path);
  if (!claudeIsWindowsPath(path)) return null;
  final real = await LocalFiles.canonical(path);
  return real != null && claudeIsWindowsPath(real)
      ? claudeScriptPath(real)
      : null;
}

/// The project picker's reads on this computer.
final class LocalClaudeFiles implements ClaudeRemoteFiles {
  const LocalClaudeFiles(this._home);
  final String _home;

  static Future<T> _call<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on LocalFileException catch (error) {
      throw ClaudeFileException(ClaudeFileFailure.incompatible, '$error');
    }
  }

  @override
  Future<String?> home() => canonical(_home);

  @override
  Future<String?> canonical(String path) => _call(() => _canonical(path));

  @override
  Future<bool?> isDirectory(String path) =>
      _call(() => LocalFiles.isDirectory(path));

  @override
  Future<List<ClaudeFileEntry>?> list(String path) => _call(() async {
    try {
      return [
        await for (final entry in LocalFiles.entries(path))
          ClaudeFileEntry(
            name: entry.name,
            isDirectory: entry.stat.kind == LocalFileKind.directory,
            isSymbolicLink: entry.stat.kind == LocalFileKind.link,
          ),
      ];
    } on LocalFileException catch (error) {
      if (error.failure == LocalFileFailure.missing) return null;
      rethrow;
    }
  });

  @override
  Future<void> close() async {}
}

/// The workspace's files on this computer.
final class LocalClaudeWorkspace implements ClaudeWorkspaceSftp {
  const LocalClaudeWorkspace();

  @override
  bool get keepsModes => LocalFiles.keepsModes;

  static ClaudeWorkspaceStat _stat(LocalFileStat stat) => (
    kind: switch (stat.kind) {
      LocalFileKind.file => ClaudeWorkspaceFileKind.file,
      LocalFileKind.directory => ClaudeWorkspaceFileKind.directory,
      LocalFileKind.link => ClaudeWorkspaceFileKind.link,
      LocalFileKind.other => ClaudeWorkspaceFileKind.other,
    },
    size: stat.size,
    permissions: stat.permissions,
    modifiedAt: stat.modifiedAt,
  );

  static ClaudeWorkspaceSftpException _failure(LocalFileException error) =>
      ClaudeWorkspaceSftpException(switch (error.failure) {
        LocalFileFailure.missing => ClaudeWorkspaceSftpFailure.missing,
        LocalFileFailure.denied => ClaudeWorkspaceSftpFailure.denied,
        LocalFileFailure.unavailable => ClaudeWorkspaceSftpFailure.unavailable,
      });

  static Future<T> _call<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on LocalFileException catch (error) {
      throw _failure(error);
    }
  }

  @override
  Future<String?> canonical(String path) => _call(() => _canonical(path));

  @override
  Future<ClaudeWorkspaceStat?> lstat(String path) => _call(() async {
    final stat = await LocalFiles.lstat(path);
    return stat == null ? null : _stat(stat);
  });

  @override
  Stream<({String name, ClaudeWorkspaceStat stat})> entries(
    String directory,
  ) async* {
    try {
      await for (final entry in LocalFiles.entries(directory)) {
        yield (name: entry.name, stat: _stat(entry.stat));
      }
    } on LocalFileException catch (error) {
      throw _failure(error);
    }
  }

  @override
  Future<Uint8List> read(String path, {required int limit}) =>
      _call(() => LocalFiles.read(path, limit: limit));

  @override
  Stream<List<int>> openRead(String path, {required int limit}) async* {
    try {
      await for (final piece in LocalFiles.openRead(path, limit: limit)) {
        yield piece;
      }
    } on LocalFileException catch (error) {
      throw _failure(error);
    }
  }

  @override
  Future<void> checkWritable(String path) =>
      _call(() => LocalFiles.checkWritable(path));

  @override
  Future<void> mkdirPrivate(String path) =>
      _call(() => LocalFiles.mkdirPrivate(path));

  @override
  Future<void> createFile(String path, Uint8List bytes, {required int mode}) =>
      _call(() => LocalFiles.createFile(path, bytes, mode: mode));

  @override
  Future<void> rename(String source, String target) =>
      _call(() => LocalFiles.rename(source, target));

  @override
  Future<void> removeFile(String path) =>
      _call(() => LocalFiles.removeFile(path));

  @override
  Future<void> removeDirectory(String path) =>
      _call(() => LocalFiles.removeDirectory(path));

  @override
  Future<void> close() async {}
}
