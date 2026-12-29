import 'dart:async';

import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/local.dart';

import 'host_local_files.dart';
import 'host_servers.dart';

enum HostPickerFailure { missing, connection, incompatible }

final class HostPickerException implements Exception {
  const HostPickerException(this.kind, this.message);
  final HostPickerFailure kind;
  final String message;

  @override
  String toString() => 'HostPickerException(${kind.name}, $message)';
}

final class HostPickerEntry {
  const HostPickerEntry({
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
abstract interface class HostPickerFiles {
  /// The absolute path of the server user's home directory, or null when it
  /// cannot be resolved.
  Future<String?> home();

  /// The real path of [path], resolving symlinks, or null when it is missing.
  Future<String?> canonical(String path);

  /// Whether [path] is a directory; null when it is missing.
  Future<bool?> isDirectory(String path);

  /// The direct entries of [path], or null when it is missing or not a
  /// directory.
  Future<List<HostPickerEntry>?> list(String path);

  Future<void> close();
}

typedef HostPickerOpener = Future<HostPickerFiles> Function(HostServer server);

Future<HostPickerFiles> openHostPicker(HostServer server) async {
  final connection = await server.ready();
  return switch (connection) {
    final SshConnection ssh => SftpHostPicker.open(ssh),
    final LocalHostConnection local => LocalHostPicker(local.environment.home),
    _ => throw const HostPickerException(
      HostPickerFailure.incompatible,
      'no files on this connection',
    ),
  };
}

/// The SFTP implementation over `codewalk_ssh`.
final class SftpHostPicker implements HostPickerFiles {
  SftpHostPicker._(this._sftp);
  final SftpClient _sftp;

  static Future<HostPickerFiles> open(SshConnection connection) async {
    try {
      return SftpHostPicker._(await connection.sftp());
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

  static HostPickerException _sftpError(Object error) {
    final text = error.toString();
    if (text.contains('(code 6)') ||
        text.contains('(code 7)') ||
        text.contains('SFTP channel closed') ||
        text.contains('SFTP client closed') ||
        text.contains('connection lost')) {
      return HostPickerException(HostPickerFailure.connection, text);
    }
    return HostPickerException(HostPickerFailure.incompatible, text);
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
  Future<List<HostPickerEntry>?> list(String path) async {
    try {
      final raw = await _sftp.listdir(path);
      final entries = <HostPickerEntry>[];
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
          HostPickerEntry(
            name: name,
            isDirectory: type == _directoryType,
            isSymbolicLink: type == _linkType,
          ),
        );
      }
      return entries;
    } on SshException {
      rethrow;
    } on HostPickerException {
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
String? hostCleanAbsolute(String raw) {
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
String? hostCleanRelative(String raw) {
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
bool hostPathInside(String root, String path) {
  if (path == root) return true;
  if (root == '/') return path.startsWith('/');
  return path.startsWith('$root/');
}

/// The path prefix the entries of [at] carry relative to [base].
String hostEntryPrefix(String base, String at) {
  if (at == base) return '';
  if (base == '/') {
    return at.startsWith('/') ? '${at.substring(1)}/' : '$at/';
  }
  if (at.startsWith('$base/')) {
    return '${at.substring(base.length + 1)}/';
  }
  return at.endsWith('/') ? at : '$at/';
}
