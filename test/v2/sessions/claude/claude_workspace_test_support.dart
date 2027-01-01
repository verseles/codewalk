import 'dart:io';
import 'dart:typed_data';

import 'package:codewalk/platform/sessions/claude/claude_workspace_sftp.dart';

/// Local filesystem behind the SFTP seam: symlinks and permission bits are
/// real, without an SSH daemon or the CLI.
final class LocalWorkspaceSftp implements ClaudeWorkspaceSftp {
  @override
  bool keepsModes = true;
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
  Future<ClaudeWorkspaceStat?> lstat(String path) async {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type == FileSystemEntityType.link) {
      return (
        kind: ClaudeWorkspaceFileKind.link,
        size: null,
        permissions: null,
        modifiedAt: null,
      );
    }
    final stat = await FileStat.stat(path);
    return (
      kind: switch (type) {
        FileSystemEntityType.directory => ClaudeWorkspaceFileKind.directory,
        FileSystemEntityType.file => ClaudeWorkspaceFileKind.file,
        _ => ClaudeWorkspaceFileKind.other,
      },
      size: stat.size,
      permissions: stat.mode & 0xFFF,
      modifiedAt: stat.modified.millisecondsSinceEpoch ~/ 1000,
    );
  }

  @override
  Stream<({String name, ClaudeWorkspaceStat stat})> entries(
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
      throw const ClaudeWorkspaceSftpException(
        ClaudeWorkspaceSftpFailure.denied,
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
      throw const ClaudeWorkspaceSftpException(
        ClaudeWorkspaceSftpFailure.denied,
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
      await LocalWorkspaceSftp.mode(path, 0x180);
      await file.writeAsBytes(bytes);
      await LocalWorkspaceSftp.mode(path, mode);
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
