import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';

/// Why a read of a session's project files failed; never a path or a body.
enum ProjectFileFailure {
  /// The path, query or limit cannot be asked for.
  invalid,
  notFound,

  /// The file is larger than the caller allows.
  tooLarge,
  unauthorized,
  rateLimited,
  unavailable,
  timeout,
  cancelled,

  /// The session moved to another server address, credential or project.
  stale,
  incompatible,
}

final class ProjectFileException implements Exception {
  const ProjectFileException(this.failure);
  final ProjectFileFailure failure;

  @override
  String toString() => 'ProjectFileException(${failure.name})';
}

/// One project file as the server sent it; [mediaType] is only a hint.
final class ProjectFileBytes {
  ProjectFileBytes({required Uint8List bytes, this.mediaType})
    : bytes = Uint8List.fromList(bytes);
  final Uint8List bytes;
  final String? mediaType;
}

/// A read that can be dropped; a dropped read fails as cancelled.
abstract interface class ProjectFileRead<T> {
  Future<T> get result;
  void cancel();
}

/// The files of one session's project, read-only (#289). Every path is
/// relative to [root], as the server lists it; nothing outside is asked for.
abstract interface class ProjectFiles {
  /// The project directory as the session's server names it.
  String get root;

  /// Whether names can be searched (Quick Open).
  bool get canFind;

  /// The direct children of [path], or of the root when null.
  ProjectFileRead<List<FileEntry>> list({String? path});

  /// Files and folders whose names match [query], ranked by the server.
  ProjectFileRead<List<FileEntry>> find(String query);

  /// The bytes of the file at [path]; one larger than [maxBytes] fails as
  /// [ProjectFileFailure.tooLarge] instead of arriving cut.
  ProjectFileRead<ProjectFileBytes> read(String path, {required int maxBytes});
}

/// A live session that can read its project's files.
abstract interface class SessionProjectFilesSource {
  /// The files under [root], the session's project directory; null when the
  /// harness offers none or the lease is closed.
  ProjectFiles? projectFiles(String root);
}

/// The files of one project root across a session's leases: each call goes
/// to the port [resolve] gives at that moment, so a reconnect does not end a
/// browser; while none is given, a read fails as [ProjectFileFailure.stale].
final class ProjectFilesRelay implements ProjectFiles {
  ProjectFilesRelay(this.root, this._resolve);

  @override
  final String root;
  final ProjectFiles? Function() _resolve;
  bool _canFind = true;

  @override
  bool get canFind => _canFind = _resolve()?.canFind ?? _canFind;

  @override
  ProjectFileRead<List<FileEntry>> list({String? path}) =>
      _resolve()?.list(path: path) ?? _StaleRead();

  @override
  ProjectFileRead<List<FileEntry>> find(String query) =>
      _resolve()?.find(query) ?? _StaleRead();

  @override
  ProjectFileRead<ProjectFileBytes> read(
    String path, {
    required int maxBytes,
  }) => _resolve()?.read(path, maxBytes: maxBytes) ?? _StaleRead();
}

final class _StaleRead<T> implements ProjectFileRead<T> {
  @override
  late final Future<T> result = Future<T>.error(
    const ProjectFileException(ProjectFileFailure.stale),
  );

  @override
  void cancel() {}
}

/// [path], as an answer names it, relative to the project [root]: a relative
/// path as it is, an absolute one only when it lies under the root, compared
/// name by name (case-insensitively on a Windows root). Null for anything
/// else, including a `.`, `..` or `~` name, so such a link stays text.
String? projectRelativePath(String root, String path) {
  final windows = !root.startsWith('/');
  List<String> names(String value) =>
      (windows ? value.replaceAll(r'\', '/') : value).split('/');
  final value = path.trim();
  if (value.isEmpty) return null;
  // A drive or UNC path names another machine's grammar on a POSIX root.
  if (!windows && RegExp(r'^([A-Za-z]:[\\/]|\\)').hasMatch(value)) {
    return null;
  }
  final absolute = windows
      ? RegExp(r'^([A-Za-z]:|[\\/])').hasMatch(value)
      : value.startsWith('/');
  var parts = names(value);
  if (absolute) {
    final rootParts = names(root).where((name) => name.isNotEmpty).toList();
    parts = parts.where((name) => name.isNotEmpty).toList();
    if (parts.length <= rootParts.length) return null;
    for (var i = 0; i < rootParts.length; i++) {
      final a = windows ? rootParts[i].toLowerCase() : rootParts[i];
      final b = windows ? parts[i].toLowerCase() : parts[i];
      if (a != b) return null;
    }
    parts = parts.sublist(rootParts.length);
  } else {
    while (parts.length > 1 && parts.first == '.') {
      parts = parts.sublist(1);
    }
  }
  // Windows drops trailing dots and spaces, so `.. ` is `..` there.
  String plain(String name) =>
      windows ? name.replaceFirst(RegExp(r'[. ]+$'), '') : name;
  if (parts.any((name) {
    final bare = plain(name);
    return bare.isEmpty || name == '.' || name == '..' || bare == '~';
  })) {
    return null;
  }
  return parts.join('/');
}
