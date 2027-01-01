import 'dart:typed_data';

import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_claude/harness_claude.dart';

import 'claude_local_files.dart';
import 'claude_servers.dart';

enum ClaudeWorkspaceFileKind { file, directory, link, other }

typedef ClaudeWorkspaceStat = ({
  ClaudeWorkspaceFileKind kind,
  int? size,
  int? permissions,
  int? modifiedAt,
});

typedef ClaudeWorkspaceSftpOpener = Future<ClaudeWorkspaceSftp> Function();

/// One operation-owned SFTP channel, or the files of this computer. All paths
/// have `/` between their names, also those of Windows.
abstract interface class ClaudeWorkspaceSftp {
  /// Whether files keep the permissions they are created with. On Windows they
  /// take those of their folder instead.
  bool get keepsModes;
  Future<String?> canonical(String path);
  Future<ClaudeWorkspaceStat?> lstat(String path);
  Stream<({String name, ClaudeWorkspaceStat stat})> entries(String directory);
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

enum ClaudeWorkspaceSftpFailure { missing, denied, unavailable }

final class ClaudeWorkspaceSftpException implements Exception {
  const ClaudeWorkspaceSftpException(this.failure);
  final ClaudeWorkspaceSftpFailure failure;
}

Future<ClaudeWorkspaceSftp> openClaudeWorkspaceSftp(
  ClaudeServer server,
) async => claudeWorkspaceOver(await server.ready());

/// The files of the machine [connection] reaches.
Future<ClaudeWorkspaceSftp> claudeWorkspaceOver(
  HostConnection connection,
) async => connection is SshConnection
    ? SftpClaudeWorkspace(await connection.sftp())
    : const LocalClaudeWorkspace();

final class SftpClaudeWorkspace implements ClaudeWorkspaceSftp {
  SftpClaudeWorkspace(this._sftp);
  final SftpClient _sftp;

  @override
  bool get keepsModes => true;

  static ClaudeWorkspaceStat _stat(SftpFileAttrs attrs) {
    final mode = attrs.mode?.value;
    return (
      kind: switch ((mode ?? 0) & 0xF000) {
        0x8000 => ClaudeWorkspaceFileKind.file,
        0x4000 => ClaudeWorkspaceFileKind.directory,
        0xA000 => ClaudeWorkspaceFileKind.link,
        _ => ClaudeWorkspaceFileKind.other,
      },
      size: attrs.size,
      permissions: mode == null ? null : mode & 0xFFF,
      modifiedAt: attrs.modifyTime,
    );
  }

  static ClaudeWorkspaceSftpException _failure(SftpStatusError error) =>
      ClaudeWorkspaceSftpException(switch (error.code) {
        SftpStatusCode.noSuchFile => ClaudeWorkspaceSftpFailure.missing,
        SftpStatusCode.permissionDenied => ClaudeWorkspaceSftpFailure.denied,
        _ => ClaudeWorkspaceSftpFailure.unavailable,
      });

  Future<T> _call<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on SftpStatusError catch (error) {
      throw _failure(error);
    } on SftpAbortError {
      throw const ClaudeWorkspaceSftpException(
        ClaudeWorkspaceSftpFailure.unavailable,
      );
    }
  }

  Future<T?> _ifPresent<T>(Future<T> Function() call) async {
    try {
      return await _call(call);
    } on ClaudeWorkspaceSftpException catch (error) {
      if (error.failure == ClaudeWorkspaceSftpFailure.missing) return null;
      rethrow;
    }
  }

  @override
  Future<String?> canonical(String path) =>
      _ifPresent(() => _sftp.absolute(path));

  @override
  Future<ClaudeWorkspaceStat?> lstat(String path) =>
      _ifPresent(() async => _stat(await _sftp.stat(path, followLink: false)));

  @override
  Stream<({String name, ClaudeWorkspaceStat stat})> entries(
    String directory,
  ) async* {
    try {
      await for (final batch in _sftp.readdir(directory)) {
        for (final item in batch) {
          yield (name: item.filename, stat: _stat(item.attr));
        }
      }
    } on SftpStatusError catch (error) {
      throw _failure(error);
    } on SftpAbortError {
      throw const ClaudeWorkspaceSftpException(
        ClaudeWorkspaceSftpFailure.unavailable,
      );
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
      throw const ClaudeWorkspaceSftpException(
        ClaudeWorkspaceSftpFailure.unavailable,
      );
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

String claudeWorkspaceChild(String directory, String name) =>
    directory.endsWith('/') ? '$directory$name' : '$directory/$name';

/// The folder [path] is in; of `/` or `C:/`, itself.
String claudeWorkspaceParent(String path) {
  final slash = path.lastIndexOf('/');
  final root = claudeIsWindowsPath(path) ? 2 : 0;
  return path.substring(0, slash == root ? slash + 1 : slash);
}
