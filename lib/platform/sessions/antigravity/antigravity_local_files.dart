import 'dart:typed_data';

import '../local_files.dart';
import 'antigravity_files.dart';
import 'antigravity_workspace_sftp.dart';

/// The project picker's reads on this computer.
final class LocalAntigravityFiles implements AntigravityRemoteFiles {
  const LocalAntigravityFiles(this._home);
  final String _home;

  static Future<T> _call<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on LocalFileException catch (error) {
      throw AntigravityFileException(
        AntigravityFileFailure.incompatible,
        '$error',
      );
    }
  }

  @override
  Future<String?> home() => canonical(_home);

  @override
  Future<String?> canonical(String path) =>
      _call(() => LocalFiles.canonical(path));

  @override
  Future<bool?> isDirectory(String path) =>
      _call(() => LocalFiles.isDirectory(path));

  @override
  Future<List<AntigravityFileEntry>?> list(String path) => _call(() async {
    try {
      return [
        await for (final entry in LocalFiles.entries(path))
          AntigravityFileEntry(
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
final class LocalAntigravityWorkspace implements AntigravityWorkspaceSftp {
  const LocalAntigravityWorkspace();

  static AntigravityWorkspaceStat _stat(LocalFileStat stat) => (
    kind: switch (stat.kind) {
      LocalFileKind.file => AntigravityWorkspaceFileKind.file,
      LocalFileKind.directory => AntigravityWorkspaceFileKind.directory,
      LocalFileKind.link => AntigravityWorkspaceFileKind.link,
      LocalFileKind.other => AntigravityWorkspaceFileKind.other,
    },
    size: stat.size,
    permissions: stat.permissions,
    modifiedAt: stat.modifiedAt,
  );

  static AntigravityWorkspaceSftpException _failure(LocalFileException error) =>
      AntigravityWorkspaceSftpException(switch (error.failure) {
        LocalFileFailure.missing => AntigravityWorkspaceSftpFailure.missing,
        LocalFileFailure.denied => AntigravityWorkspaceSftpFailure.denied,
        LocalFileFailure.unavailable =>
          AntigravityWorkspaceSftpFailure.unavailable,
      });

  static Future<T> _call<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on LocalFileException catch (error) {
      throw _failure(error);
    }
  }

  @override
  Future<String?> canonical(String path) =>
      _call(() => LocalFiles.canonical(path));

  @override
  Future<AntigravityWorkspaceStat?> lstat(String path) => _call(() async {
    final stat = await LocalFiles.lstat(path);
    return stat == null ? null : _stat(stat);
  });

  @override
  Stream<({String name, AntigravityWorkspaceStat stat})> entries(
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
