import 'dart:io';
import 'dart:typed_data';

enum LocalFileFailure { missing, denied, unavailable }

final class LocalFileException implements Exception {
  const LocalFileException(this.failure);
  final LocalFileFailure failure;
  @override
  String toString() => 'LocalFileException(${failure.name})';
}

enum LocalFileKind { file, directory, link, other }

typedef LocalFileStat = ({
  LocalFileKind kind,
  int? size,
  int? permissions,
  int? modifiedAt,
});

/// The files of this computer with what SFTP offers for a server's, shared by
/// the harnesses that read them for the app. It answers like OpenSSH does.
abstract final class LocalFiles {
  /// Whether a file keeps the permissions it is created with. On Windows it
  /// takes those of its folder.
  static bool get keepsModes => !Platform.isWindows;

  /// What the system's error [code] means, which Windows numbers its own way.
  static LocalFileFailure failureOf(int? code, {required bool windows}) =>
      windows
      ? switch (code) {
          // No file, no folder on the way, no folder itself, and a link that
          // leads nowhere.
          2 || 3 || 267 || 1921 => LocalFileFailure.missing,
          5 => LocalFileFailure.denied,
          // 32 among them: another program holds the file.
          _ => LocalFileFailure.unavailable,
        }
      : switch (code) {
          // ENOENT, ENOTDIR and ELOOP, the last one of Linux and of macOS.
          2 || 20 || 40 || 62 => LocalFileFailure.missing,
          1 || 13 => LocalFileFailure.denied,
          _ => LocalFileFailure.unavailable,
        };

  static LocalFileException _failure(FileSystemException error) =>
      LocalFileException(
        failureOf(error.osError?.errorCode, windows: Platform.isWindows),
      );

  static Future<T> _call<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on FileSystemException catch (error) {
      throw _failure(error);
    }
  }

  /// The real path, or null when it is missing.
  static Future<String?> canonical(String path) async {
    try {
      return await _call(() => File(path).resolveSymbolicLinks());
    } on LocalFileException catch (error) {
      if (error.failure == LocalFileFailure.missing) return null;
      rethrow;
    }
  }

  /// What is at [path] itself: of a link, only that it is one.
  static Future<LocalFileStat?> lstat(String path) => _call(() async {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type == FileSystemEntityType.link) {
      return (
        kind: LocalFileKind.link,
        size: null,
        permissions: null,
        modifiedAt: null,
      );
    }
    final stat = FileStat.statSync(path);
    if (stat.type == FileSystemEntityType.notFound) return null;
    return (
      kind: switch (type) {
        FileSystemEntityType.file => LocalFileKind.file,
        FileSystemEntityType.directory => LocalFileKind.directory,
        _ => LocalFileKind.other,
      },
      size: stat.size,
      permissions: stat.mode & 0xFFF,
      modifiedAt: stat.modified.millisecondsSinceEpoch ~/ 1000,
    );
  });

  /// Whether [path] is a directory, through links; null when it is missing.
  static Future<bool?> isDirectory(String path) => _call(() async {
    final type = FileSystemEntity.typeSync(path);
    return type == FileSystemEntityType.notFound
        ? null
        : type == FileSystemEntityType.directory;
  });

  static final _separator = Platform.isWindows ? RegExp(r'[\\/]') : '/';

  static Stream<({String name, LocalFileStat stat})> entries(
    String directory,
  ) async* {
    try {
      await for (final entry in Directory(directory).list(followLinks: false)) {
        final stat = await lstat(entry.path);
        // Gone since it was listed.
        if (stat == null) continue;
        yield (
          name: entry.path.substring(entry.path.lastIndexOf(_separator) + 1),
          stat: stat,
        );
      }
    } on FileSystemException catch (error) {
      throw _failure(error);
    }
  }

  static Stream<List<int>> openRead(String path, {required int limit}) async* {
    try {
      // Not `yield*`, whose errors go past the catch below.
      await for (final piece in File(path).openRead(0, limit)) {
        yield piece;
      }
    } on FileSystemException catch (error) {
      throw _failure(error);
    }
  }

  static Future<Uint8List> read(String path, {required int limit}) async {
    final bytes = BytesBuilder(copy: false);
    await openRead(path, limit: limit).forEach(bytes.add);
    return bytes.takeBytes();
  }

  static Future<void> checkWritable(String path) => _call(() async {
    // Opening to append creates a missing file.
    if (!File(path).existsSync()) {
      throw const LocalFileException(LocalFileFailure.missing);
    }
    await (await File(path).open(mode: FileMode.writeOnlyAppend)).close();
  });

  /// Dart sets no permissions, and a file must never be readable by others,
  /// not even for a moment.
  static Future<void> _shell(String script, List<String> arguments) async {
    final ProcessResult result;
    try {
      result = await Process.run(
        '/bin/sh',
        ['-c', script, 'sh', ...arguments],
        environment: const {'PATH': '/usr/bin:/bin'},
        includeParentEnvironment: false,
      );
    } on ProcessException {
      throw const LocalFileException(LocalFileFailure.unavailable);
    }
    if (result.exitCode != 0) {
      throw const LocalFileException(LocalFileFailure.unavailable);
    }
  }

  static Future<void> mkdirPrivate(String path) => keepsModes
      ? _shell(r'umask 077; exec mkdir -m 700 -- "$1"', [path])
      : _call(() async {
          // `create` takes one that is already there for its own.
          if (FileSystemEntity.typeSync(path, followLinks: false) !=
              FileSystemEntityType.notFound) {
            throw const LocalFileException(LocalFileFailure.unavailable);
          }
          await Directory(path).create();
        });

  /// Creates [path], which must not exist, with [bytes] and then [mode], where
  /// files keep one.
  static Future<void> createFile(
    String path,
    Uint8List bytes, {
    required int mode,
  }) async {
    if (keepsModes) {
      // Without clobbering, the shell creates it exclusively.
      await _shell(r'umask 077; set -C; : > "$1"', [path]);
    } else {
      await _call(() => File(path).create(exclusive: true));
    }
    try {
      await _call(() async {
        final file = await File(path).open(mode: FileMode.writeOnlyAppend);
        try {
          await file.writeFrom(bytes);
          await file.flush();
        } finally {
          await file.close();
        }
      });
      if (keepsModes && mode != 0x180) {
        await _shell(r'exec chmod "$1" -- "$2"', [
          mode.toRadixString(8).padLeft(4, '0'),
          path,
        ]);
      }
    } on Object {
      // Only a file created here is removed.
      try {
        await File(path).delete();
      } on Object {
        // Left as a private file.
      }
      rethrow;
    }
  }

  /// On Windows an antivirus or an editor may hold either file for a moment.
  static Future<void> rename(String source, String target) => _call(() async {
    for (var wait = 50; ; wait *= 2) {
      try {
        await File(source).rename(target);
        return;
      } on FileSystemException catch (error) {
        if (!Platform.isWindows ||
            !const {5, 32}.contains(error.osError?.errorCode) ||
            wait > 400) {
          rethrow;
        }
        await Future<void>.delayed(Duration(milliseconds: wait));
      }
    }
  });

  static Future<void> removeFile(String path) => _call(() async {
    // `File.delete` refuses a link to a directory.
    if (FileSystemEntity.isLinkSync(path)) {
      await Link(path).delete();
    } else {
      await File(path).delete();
    }
  });

  static Future<void> removeDirectory(String path) =>
      _call(() => Directory(path).delete());
}
