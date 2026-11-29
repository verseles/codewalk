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
