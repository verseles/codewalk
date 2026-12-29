import 'dart:typed_data';

import 'package:codewalk_ssh/codewalk_ssh.dart';

import 'host_local_files.dart';
import 'host_servers.dart';

enum HostFileKind { file, directory, link, other }

typedef HostFileStat = ({
  HostFileKind kind,
  int? size,
  int? permissions,
  int? modifiedAt,
});

typedef HostWorkspaceOpener = Future<HostWorkspace> Function();

/// One operation-owned SFTP channel. All paths are remote POSIX paths.
abstract interface class HostWorkspace {
  Future<String?> canonical(String path);
  Future<HostFileStat?> lstat(String path);
  Stream<({String name, HostFileStat stat})> entries(String directory);
  Future<Uint8List> read(String path, {required int limit});

  /// The first [limit] bytes of [path] in pieces, as they arrive.
  Stream<List<int>> openRead(String path, {required int limit});
  Future<void> checkWritable(String path);
  Future<void> mkdirPrivate(String path);
  Future<void> createFile(String path, Uint8List bytes, {required int mode});
  Future<void> rename(String source, String target);
  Future<void> removeFile(String path);
  Future<void> removeDirectory(String path);
  Future<void> close();
}

enum HostWorkspaceFailure { missing, denied, unavailable }

final class HostWorkspaceException implements Exception {
  const HostWorkspaceException(this.failure);
  final HostWorkspaceFailure failure;
}

Future<HostWorkspace> openHostWorkspace(HostServer server) async {
  final HostConnection connection;
  try {
    connection = await server.ready();
  } on Object catch (error) {
    if (server.failureOf(error) == null) rethrow;
    throw const HostWorkspaceException(HostWorkspaceFailure.unavailable);
  }
  return hostWorkspaceOver(connection);
}

/// The files of the machine [connection] reaches.
Future<HostWorkspace> hostWorkspaceOver(HostConnection connection) async =>
    connection is SshConnection
    ? SftpHostWorkspace(await connection.sftp())
    : const LocalHostWorkspace();

final class SftpHostWorkspace implements HostWorkspace {
  SftpHostWorkspace(this._sftp);
  final SftpClient _sftp;

  static HostFileStat _stat(SftpFileAttrs attrs) {
    final mode = attrs.mode?.value;
    return (
      kind: switch ((mode ?? 0) & 0xF000) {
        0x8000 => HostFileKind.file,
        0x4000 => HostFileKind.directory,
        0xA000 => HostFileKind.link,
        _ => HostFileKind.other,
      },
      size: attrs.size,
      permissions: mode == null ? null : mode & 0xFFF,
      modifiedAt: attrs.modifyTime,
    );
  }

  static HostWorkspaceException _failure(SftpStatusError error) =>
      HostWorkspaceException(switch (error.code) {
        SftpStatusCode.noSuchFile => HostWorkspaceFailure.missing,
        SftpStatusCode.permissionDenied => HostWorkspaceFailure.denied,
        _ => HostWorkspaceFailure.unavailable,
      });

  Future<T> _call<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on SftpStatusError catch (error) {
      throw _failure(error);
    } on SftpAbortError {
      throw const HostWorkspaceException(HostWorkspaceFailure.unavailable);
    }
  }

  Future<T?> _ifPresent<T>(Future<T> Function() call) async {
    try {
      return await _call(call);
    } on HostWorkspaceException catch (error) {
      if (error.failure == HostWorkspaceFailure.missing) return null;
      rethrow;
    }
  }

  @override
  Future<String?> canonical(String path) =>
      _ifPresent(() => _sftp.absolute(path));

  @override
  Future<HostFileStat?> lstat(String path) =>
      _ifPresent(() async => _stat(await _sftp.stat(path, followLink: false)));

  @override
  Stream<({String name, HostFileStat stat})> entries(String directory) async* {
    try {
      await for (final batch in _sftp.readdir(directory)) {
        for (final item in batch) {
          yield (name: item.filename, stat: _stat(item.attr));
        }
      }
    } on SftpStatusError catch (error) {
      throw _failure(error);
    } on SftpAbortError {
      throw const HostWorkspaceException(HostWorkspaceFailure.unavailable);
    }
  }

  @override
  Future<Uint8List> read(String path, {required int limit}) => _call(() async {
    final file = await _sftp.open(path);
    try {
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in file.read(
        length: limit,
        maxPendingRequests: 16,
      )) {
        bytes.add(chunk);
      }
      return bytes.takeBytes();
    } finally {
      await file.close();
    }
  });

  @override
  Stream<List<int>> openRead(String path, {required int limit}) async* {
    try {
      final file = await _sftp.open(path);
      try {
        // Not `yield*`, whose errors go past the catches below.
        await for (final piece in file.read(
          length: limit,
          maxPendingRequests: 16,
        )) {
          yield piece;
        }
      } finally {
        await file.close();
      }
    } on SftpStatusError catch (error) {
      throw _failure(error);
    } on SftpAbortError {
      throw const HostWorkspaceException(HostWorkspaceFailure.unavailable);
    }
  }

  @override
  Future<void> checkWritable(String path) => _call(() async {
    final file = await _sftp.open(path, mode: SftpFileOpenMode.write);
    await file.close();
  });

  @override
  Future<void> mkdirPrivate(String path) => _call(
    () =>
        _sftp.mkdir(path, SftpFileAttrs(mode: const SftpFileMode.value(0x1C0))),
  );

  @override
  Future<void> createFile(String path, Uint8List bytes, {required int mode}) =>
      _call(() async {
        // OPEN cannot carry attributes in this client. Only create inside a
        // 0700 directory, and set 0600 before a single payload byte is sent.
        final file = await _sftp.open(
          path,
          mode:
              SftpFileOpenMode.write |
              SftpFileOpenMode.create |
              SftpFileOpenMode.exclusive,
        );
        try {
          try {
            await file.setStat(
              SftpFileAttrs(mode: const SftpFileMode.value(0x180)),
            );
            await file.writeBytes(bytes);
            if (mode != 0x180) {
              await file.setStat(SftpFileAttrs(mode: SftpFileMode.value(mode)));
            }
          } finally {
            await file.close();
          }
        } on Object {
          // Clean up only after an exclusive OPEN proved this file is ours.
          await _sftp.remove(path).onError((_, _) {});
          rethrow;
        }
      });

  @override
  Future<void> rename(String source, String target) =>
      _call(() => _sftp.rename(source, target));

  @override
  Future<void> removeFile(String path) => _call(() => _sftp.remove(path));

  @override
  Future<void> removeDirectory(String path) => _call(() => _sftp.rmdir(path));

  @override
  Future<void> close() async {
    try {
      await _sftp.close();
    } on Object {
      // An ended connection has already closed the channel.
    }
  }
}

String hostWorkspaceChild(String directory, String name) =>
    directory == '/' ? '/$name' : '$directory/$name';
