import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';

/// Why a read of a session's project files failed; never a path or a body.
enum ProjectFileFailure {
  /// The path, query or limit cannot be asked for.
  invalid,
  notFound,

  /// The file is larger than the caller allows.
  tooLarge,

  /// The server tells no file sizes, and the caller allows more than is
  /// asked for blindly.
  unknownSize,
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
  const ProjectFileException(this.failure, {this.size});
  final ProjectFileFailure failure;

  /// The size of a [ProjectFileFailure.tooLarge] file, when it is known.
  final int? size;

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
  /// One that fails as [ProjectFileFailure.stale]: nothing was there to read.
  factory ProjectFileRead.stale() = _StaleRead<T>;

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

/// A project file on its way out of the server (#692).
final class ProjectFileDownload {
  const ProjectFileDownload({required this.chunks, this.size});

  /// The bytes, for one listener; it fails with [ProjectFileException], also
  /// when they end before [size] or pass the size allowed.
  final Stream<List<int>> chunks;

  /// The file's size when the server tells it; the bytes may still be more.
  final int? size;
}

/// Copies files of a project out of the server. Kept separate from
/// [ProjectFiles], whose reads hold the whole file.
abstract interface class ProjectFileExporter {
  /// The most bytes a file copied here may have; null without a limit.
  int? get maxExportBytes;

  /// The file at [path]. Its result fails as [ProjectFileFailure.tooLarge]
  /// when the size is known to pass [maxBytes]; cancelling it also ends the
  /// bytes still on their way.
  ProjectFileRead<ProjectFileDownload> download(
    String path, {
    required int maxBytes,
  });
}

/// How the [files] of a lease are copied: in pieces where [handle] advertises
/// `files.export`, else read whole within what memory and one message bear.
ProjectFileExporter? projectFileExporterOf(
  Object? handle,
  ProjectFiles? files,
) {
  if (files == null) return null;
  final native =
      handle is SessionProjectFileWriteSource &&
      handle.fileCapabilities[FileCapabilities.export]?.isAvailable == true;
  return native && files is ProjectFileExporter
      ? files as ProjectFileExporter
      : _WholeFileExporter(files);
}

final class _WholeFileExporter implements ProjectFileExporter {
  _WholeFileExporter(this._files);
  final ProjectFiles _files;

  @override
  int get maxExportBytes => 32 * 1024 * 1024;

  @override
  ProjectFileRead<ProjectFileDownload> download(
    String path, {
    required int maxBytes,
  }) => _WholeDownload(
    _files.read(
      path,
      maxBytes: maxBytes < maxExportBytes ? maxBytes : maxExportBytes,
    ),
  );
}

final class _WholeDownload implements ProjectFileRead<ProjectFileDownload> {
  _WholeDownload(this._read);
  final ProjectFileRead<ProjectFileBytes> _read;

  @override
  late final Future<ProjectFileDownload> result = _read.result.then(
    (file) => ProjectFileDownload(
      chunks: Stream.value(file.bytes),
      size: file.bytes.length,
    ),
  );

  @override
  void cancel() => _read.cancel();
}

/// A live session that can read its project's files.
abstract interface class SessionProjectFilesSource {
  /// The files under [root], the session's project directory; null when the
  /// harness offers none or the lease is closed.
  ProjectFiles? projectFiles(String root);
}

/// A live session whose `@` suggestions list less than its project holds
/// (no binary files, no build folders); others suggest [projectFiles].
abstract interface class SessionMentionFilesSource {
  /// As [SessionProjectFilesSource.projectFiles], for the composer (#690).
  ProjectFiles? mentionFiles(String root);
}

/// The files of one project root across a session's leases: each call goes
/// to the port [resolve] gives at that moment, so a reconnect does not end a
/// browser; while none is given, a read fails as [ProjectFileFailure.stale].
final class ProjectFilesRelay implements ProjectFiles, ProjectFileExporter {
  ProjectFilesRelay(this.root, this._resolve, {this.exporter});

  @override
  final String root;
  final ProjectFiles? Function() _resolve;

  /// How the lease held at that moment copies files.
  final ProjectFileExporter? Function()? exporter;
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

  @override
  int? get maxExportBytes => exporter?.call()?.maxExportBytes;

  @override
  ProjectFileRead<ProjectFileDownload> download(
    String path, {
    required int maxBytes,
  }) => exporter?.call()?.download(path, maxBytes: maxBytes) ?? _StaleRead();
}

final class _StaleRead<T> implements ProjectFileRead<T> {
  @override
  late final Future<T> result = Future<T>.error(
    const ProjectFileException(ProjectFileFailure.stale),
  );

  @override
  void cancel() {}
}

/// Why a guarded overwrite of an existing project file failed (#290, ADR-067);
/// never exposes a path, URL, body, or credential.
enum ProjectFileWriteFailure {
  invalid,
  notFound,
  tooLarge,
  conflict,
  untrusted,
  unsupported,
  unauthorized,
  rateLimited,
  unavailable,
  timeout,
  cancelled,
  stale,
  incompatible,
}

final class ProjectFileWriteException implements Exception {
  const ProjectFileWriteException(this.failure);
  final ProjectFileWriteFailure failure;

  @override
  String toString() => 'ProjectFileWriteException(${failure.name})';
}

/// Confirmed result of a guarded project file write.
final class ProjectFileWriteReceipt {
  ProjectFileWriteReceipt({required this.reconciled, required Uint8List bytes})
    : bytes = Uint8List.fromList(bytes);

  /// True when the confined pre-check confirmed the server already held
  /// [bytes] verbatim, skipping a redundant write request.
  final bool reconciled;

  /// Exact bytes confirmed present on the server.
  final Uint8List bytes;
}

/// An in-flight file write that can be cancelled before settling.
abstract interface class ProjectFileWriteOperation {
  Future<ProjectFileWriteReceipt> get result;
  void cancel();
}

/// Guarded overwrite port for existing project text files (#290, ADR-067).
/// Kept separate from [ProjectFiles] so read-only consumers remain immutable.
abstract interface class ProjectFileWriter {
  /// The project directory as the session's server names it.
  String get root;

  /// Overwrites the existing project file at [path] relative to [root].
  ///
  /// When [expectedBaseline] is provided and [forceOverwrite] is false, the
  /// writer fails with [ProjectFileWriteFailure.conflict] if the remote bytes
  /// differ from both [expectedBaseline] and [bytes].
  ProjectFileWriteOperation write(
    String path, {
    required Uint8List bytes,
    Uint8List? expectedBaseline,
    bool forceOverwrite = false,
  });
}

/// A live session that advertises file capabilities and can provide a writer.
abstract interface class SessionProjectFileWriteSource {
  Map<String, Capability> get fileCapabilities;
  ProjectFileWriter? projectFileWriter(String root);
}

/// Relays writes for one project root across a session's leases; while the
/// lease is down or moved to another project, writes fail as
/// [ProjectFileWriteFailure.stale].
final class ProjectFileWriterRelay implements ProjectFileWriter {
  ProjectFileWriterRelay(this.root, this._resolve);

  @override
  final String root;
  final ProjectFileWriter? Function() _resolve;

  @override
  ProjectFileWriteOperation write(
    String path, {
    required Uint8List bytes,
    Uint8List? expectedBaseline,
    bool forceOverwrite = false,
  }) =>
      _resolve()?.write(
        path,
        bytes: bytes,
        expectedBaseline: expectedBaseline,
        forceOverwrite: forceOverwrite,
      ) ??
      _StaleWrite();
}

/// Keeps one [ProjectFileWriterRelay] per project root for a live session, so
/// an open editor survives reconnects: writes resolve through the current
/// lease only while it still serves [root] and advertises `files.write`.
final class ProjectFileWriterCache {
  ProjectFileWriterRelay? _relay;

  ProjectFileWriter? kept({
    required String? Function() project,
    required Object? Function() handle,
    required bool closed,
  }) {
    final root = project();
    if (root == null || closed) return null;
    ProjectFileWriter? lease() {
      final source = handle();
      if (project() != root || source is! SessionProjectFileWriteSource) {
        return null;
      }
      final write = source.fileCapabilities[FileCapabilities.write];
      return write?.isAvailable == true ? source.projectFileWriter(root) : null;
    }

    final known = _relay;
    if (known != null && known.root == root) return known;
    if (lease() == null) return null;
    return _relay = ProjectFileWriterRelay(root, lease);
  }
}

final class _StaleWrite implements ProjectFileWriteOperation {
  @override
  late final Future<ProjectFileWriteReceipt> result = Future.error(
    const ProjectFileWriteException(ProjectFileWriteFailure.stale),
  );

  @override
  void cancel() {}
}

/// [path], as an answer names it, relative to the project [root]: a relative
/// path as it is, an absolute one only when it lies under the root, compared
/// name by name (case-insensitively on a Windows root). Null for anything
/// else, including a `.`, `..` or `~` name, so such a link stays text.
///
/// With a [folder] (relative to the root, empty for the root itself) a
/// relative path starts there and its `.` and `..` names are followed, as the
/// links of a document do (#689); one that leaves the root is null.
String? projectRelativePath(String root, String path, {String? folder}) {
  final windows = !root.startsWith('/');
  List<String> names(String value) =>
      (windows ? value.replaceAll(r'\', '/') : value).split('/');
  // Windows drops the trailing dots and spaces of a name.
  String plain(String name) =>
      windows ? name.replaceFirst(RegExp(r'[. ]+$'), '') : name;
  const dots = {'.', '..'};
  final value = path.trim();
  if (value.isEmpty) return null;
  // A drive or UNC path names another machine's grammar on a POSIX root.
  if (!windows && RegExp(r'^([A-Za-z]:[\\/]|\\)').hasMatch(value)) {
    return null;
  }
  final absolute = windows
      ? RegExp(r'^([A-Za-z]:|[\\/])').hasMatch(value)
      : value.startsWith('/');
  // Windows ignores the spaces after a name: `.. ` goes up as `..` does.
  var parts = [
    for (final name in names(value))
      windows && dots.contains(name.trimRight()) ? name.trimRight() : name,
  ];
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
  } else if (folder != null) {
    // `...` is no `..` to follow and no name on Windows either.
    if (parts.any((name) => plain(name).isEmpty && !dots.contains(name))) {
      return null;
    }
    final joined = folder.isEmpty ? <String>[] : names(folder);
    for (final name in parts) {
      if (name == '.') continue;
      if (name != '..') {
        joined.add(name);
      } else if (joined.isEmpty) {
        return null;
      } else {
        joined.removeLast();
      }
    }
    if (joined.isEmpty) return null;
    parts = joined;
  } else {
    while (parts.length > 1 && parts.first == '.') {
      parts = parts.sublist(1);
    }
  }
  if (parts.any((name) {
    final bare = plain(name);
    return bare.isEmpty || name == '.' || name == '..' || bare == '~';
  })) {
    return null;
  }
  return parts.join('/');
}

/// [path], as running text names it: `./` and `../` start at [folder] when
/// there is one, anything else at the project [root], as agents write paths.
String? projectTextPath(String root, String path, {String? folder}) =>
    projectRelativePath(
      root,
      path,
      folder: RegExp(r'^\.{1,2}[/\\]').hasMatch(path) ? folder : null,
    );
