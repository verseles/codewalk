import 'dart:async';

import 'package:codewalk_ssh/codewalk_ssh.dart';

import 'claude_servers.dart';

enum ClaudeFileFailure { missing, connection, incompatible }

final class ClaudeFileException implements Exception {
  const ClaudeFileException(this.kind, this.message);
  final ClaudeFileFailure kind;
  final String message;

  @override
  String toString() => 'ClaudeFileException(${kind.name}, $message)';
}

final class ClaudeFileEntry {
  const ClaudeFileEntry({
    required this.name,
    required this.isDirectory,
    required this.isSymbolicLink,
  });

  final String name;
  final bool isDirectory;
  final bool isSymbolicLink;
}

/// The remote file operations the project picker needs, over SFTP from
/// `codewalk_ssh`. The catalog only lists directories and resolves paths; it
/// never reads or writes file contents here.
abstract interface class ClaudeRemoteFiles {
  /// The absolute path of the server user's home directory, or null when it
  /// cannot be resolved.
  Future<String?> home();

  /// The real path of [path], resolving symlinks, or null when it is missing.
  Future<String?> canonical(String path);

  /// Whether [path] is a directory; null when it is missing.
  Future<bool?> isDirectory(String path);

  /// The direct entries of [path], or null when it is missing or not a
  /// directory.
  Future<List<ClaudeFileEntry>?> list(String path);

  Future<void> close();
}

typedef ClaudeFilesOpener =
    Future<ClaudeRemoteFiles> Function(ClaudeServer server);

Future<ClaudeRemoteFiles> openClaudeSftpFiles(ClaudeServer server) async {
  final connection = await server.ready();
  return SftpClaudeFiles.open(connection);
}

/// The SFTP implementation. `SftpClient` is not named here because the app
/// does not depend on the SSH package directly; the inferred member types
/// come from `codewalk_ssh`.
final class SftpClaudeFiles implements ClaudeRemoteFiles {
  SftpClaudeFiles._(this._sftp);
  final dynamic _sftp;

  static Future<ClaudeRemoteFiles> open(SshConnection connection) async {
    try {
      return SftpClaudeFiles._(await connection.sftp());
    } on SshException {
      rethrow;
    } on Object catch (error) {
      throw _sftpError(error);
    }
  }

  static bool _missing(Object error) {
    final text = error.toString();
    return text.contains('(code 2)') || text.contains('(code 3)');
  }

  static ClaudeFileException _sftpError(Object error) {
    final text = error.toString();
    if (text.contains('(code 6)') ||
        text.contains('(code 7)') ||
        text.contains('SFTP channel closed') ||
        text.contains('SFTP client closed') ||
        text.contains('connection lost')) {
      return ClaudeFileException(ClaudeFileFailure.connection, text);
    }
    return ClaudeFileException(ClaudeFileFailure.incompatible, text);
  }

  static const _typeMask = 0xF000;
  static const _directoryType = 0x4000;
  static const _linkType = 0xA000;

  @override
  Future<String?> home() => canonical('.');

  @override
  Future<String?> canonical(String path) async {
    try {
      final result = await _sftp.absolute(path);
      return result is String && result.isNotEmpty ? result : null;
    } on SshException {
      rethrow;
    } on Object catch (error) {
      if (_missing(error)) return null;
      throw _sftpError(error);
    }
  }

  @override
  Future<bool?> isDirectory(String path) async {
    try {
      final attrs = await _sftp.stat(path);
      final mode = attrs.mode;
      final value = mode?.value;
      if (value is int) return (value & _typeMask) == _directoryType;
      return false;
    } on SshException {
      rethrow;
    } on Object catch (error) {
      if (_missing(error)) return null;
      throw _sftpError(error);
    }
  }

  @override
  Future<List<ClaudeFileEntry>?> list(String path) async {
    try {
      final raw = await _sftp.listdir(path);
      if (raw is! List) {
        throw const ClaudeFileException(
          ClaudeFileFailure.incompatible,
          'SFTP listdir returned a non-list',
        );
      }
      final entries = <ClaudeFileEntry>[];
      for (final item in raw) {
        final name = item.filename;
        if (name is! String || name.isEmpty) continue;
        final longname = item.longname;
        final mode = item.attr?.mode;
        final value = mode?.value;
        final type = value is int
            ? value & _typeMask
            : longname is String && longname.isNotEmpty
            ? switch (longname[0]) {
                'd' => _directoryType,
                'l' => _linkType,
                _ => 0,
              }
            : 0;
        entries.add(
          ClaudeFileEntry(
            name: name,
            isDirectory: type == _directoryType,
            isSymbolicLink: type == _linkType,
          ),
        );
      }
      return entries;
    } on SshException {
      rethrow;
    } on ClaudeFileException {
      rethrow;
    } on Object catch (error) {
      if (_missing(error)) return null;
      throw _sftpError(error);
    }
  }

  @override
  Future<void> close() async {
    try {
      await _sftp.close();
    } on Object {
      // Closing a channel that already ended is not an error of the read.
    }
  }
}

/// [raw] when it is an absolute POSIX path without `.` or `..` segments and
/// without NUL, normalized with no trailing slash (but `/`). Null otherwise.
String? claudeCleanAbsolute(String raw) {
  if (raw.isEmpty || raw.startsWith('/') == false || raw.contains('\u0000')) {
    return null;
  }
  final parts = <String>[];
  for (final part in raw.split('/').skip(1)) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') return null;
    parts.add(part);
  }
  return parts.isEmpty ? '/' : '/${parts.join('/')}';
}

/// The relative path [raw] normalized to its non-empty segments, or null when
/// it is absolute or has `.`/`..` segments. An empty result means the base.
String? claudeCleanRelative(String raw) {
  if (raw.contains('\u0000') || raw.startsWith('/')) return null;
  final parts = <String>[];
  for (final part in raw.split('/')) {
    if (part.isEmpty) continue;
    if (part == '.') continue;
    if (part == '..') return null;
    parts.add(part);
  }
  return parts.join('/');
}

/// Whether the canonical [path] stays inside the canonical [root].
bool claudePathInside(String root, String path) {
  if (path == root) return true;
  if (root == '/') return path.startsWith('/');
  return path.startsWith('$root/');
}

/// The path prefix the entries of [at] carry relative to [base].
String claudeEntryPrefix(String base, String at) {
  if (at == base) return '';
  if (base == '/') {
    return at.startsWith('/') ? '${at.substring(1)}/' : '$at/';
  }
  if (at.startsWith('$base/')) {
    return '${at.substring(base.length + 1)}/';
  }
  return at.endsWith('/') ? at : '$at/';
}
