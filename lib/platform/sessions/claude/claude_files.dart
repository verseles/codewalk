import 'dart:async';

import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/local.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../../shared/sessions/server_path.dart';
import 'claude_local_files.dart';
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
  return switch (connection) {
    final SshConnection ssh => SftpClaudeFiles.open(ssh),
    final LocalHostConnection local => LocalClaudeFiles(local.environment.home),
    _ => throw const ClaudeFileException(
      ClaudeFileFailure.incompatible,
      'no files on this connection',
    ),
  };
}

/// The SFTP implementation over `codewalk_ssh`.
final class SftpClaudeFiles implements ClaudeRemoteFiles {
  SftpClaudeFiles._(this._sftp);
  final SftpClient _sftp;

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
      return result.isNotEmpty ? result : null;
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
      final value = (await _sftp.stat(path)).mode?.value;
      return value != null && (value & _typeMask) == _directoryType;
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
      final entries = <ClaudeFileEntry>[];
      for (final item in raw) {
        final name = item.filename;
        if (name.isEmpty) continue;
        final longname = item.longname;
        final value = item.attr.mode?.value;
        final type = value != null
            ? value & _typeMask
            : longname.isNotEmpty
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

/// [raw] when it is an absolute path without `.` or `..` segments and without
/// NUL, normalized with no trailing slash (but `/`). Null otherwise. With
/// [followUp] its `..` segments are resolved instead. One of Windows comes as
/// `C:/folder`, and only with names that stay in their folder.
String? claudeCleanAbsolute(String raw, {bool followUp = false}) {
  if (!claudeIsAbsolute(raw) || raw.contains('\u0000')) return null;
  final windows = claudeIsWindowsPath(raw);
  final root = windows ? claudeScriptPath(raw).substring(0, 3) : '/';
  final parts = <String>[];
  for (final part in claudeScriptPath(raw).substring(root.length).split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (!followUp) return null;
      if (parts.isNotEmpty) parts.removeLast();
      continue;
    }
    if (windows && leadsElsewhereOnWindows(part)) return null;
    parts.add(part);
  }
  return '$root${parts.join('/')}';
}

/// The relative path [raw] normalized to its non-empty segments, or null when
/// it is absolute or has `.`/`..` segments. An empty result means the base,
/// which [windows] tells to be a folder of Windows.
String? claudeCleanRelative(String raw, {bool windows = false}) {
  if (windows) raw = raw.replaceAll(r'\', '/');
  if (raw.contains('\u0000') || raw.startsWith('/')) return null;
  final parts = <String>[];
  for (final part in raw.split('/')) {
    if (part.isEmpty) continue;
    if (part == '.') continue;
    if (part == '..') return null;
    if (windows && leadsElsewhereOnWindows(part)) return null;
    parts.add(part);
  }
  return parts.join('/');
}

/// Whether the canonical [path] stays inside the canonical [root].
bool claudePathInside(String root, String path) =>
    path == root || path.startsWith(root.endsWith('/') ? root : '$root/');

/// The path prefix the entries of [at] carry relative to [base].
String claudeEntryPrefix(String base, String at) {
  if (at == base) return '';
  final root = base.endsWith('/') ? base : '$base/';
  if (at.startsWith(root)) return '${at.substring(root.length)}/';
  return at.endsWith('/') ? at : '$at/';
}
