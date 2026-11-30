import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/sessions/session_project_files.dart';

/// OpenCode's project file reads for one server binding (#289): listing and
/// name search through the location API, bytes through `api/fs/read`.
final class OpenCodeProjectFilesLane {
  OpenCodeProjectFilesLane(
    EndpointHttpTransport transport, {
    required HarnessRef harness,
    required bool Function() currentBinding,
  }) : _locations = OpenCodeLocationReader(transport, harness: harness),
       _files = OpenCodeProjectFileReader(transport),
       _current = currentBinding;

  final OpenCodeLocationReader _locations;
  final OpenCodeProjectFileReader _files;
  final bool Function() _current;
  bool _disposed = false;

  bool get _usable => !_disposed && _current();

  /// The files under [root] for one lease; [usable] says whether that lease
  /// still holds this session with this project, checked around every read.
  ProjectFiles? forRoot(String root, {required bool Function() usable}) =>
      root.isEmpty || _disposed
      ? null
      : _OpenCodeProjectFiles(this, root, usable);

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _locations.dispose();
    _files.dispose();
  }
}

final class _OpenCodeProjectFiles implements ProjectFiles {
  _OpenCodeProjectFiles(this._lane, this.root, this._usable)
    : _windows = openCodeWindowsRoot(root);
  final OpenCodeProjectFilesLane _lane;
  final bool Function() _usable;
  final bool _windows;
  @override
  final String root;

  bool _current() => _lane._usable && _usable();

  @override
  bool get canFind => true;

  @override
  ProjectFileRead<List<FileEntry>> list({String? path}) {
    final parent = path == null ? null : _relative(path);
    return _Read(_current, (cancellation) async {
      if (path != null && parent == null) {
        throw const ProjectFileException(ProjectFileFailure.invalid);
      }
      final entries = await _lane._locations.listDirectory(
        directory: root,
        path: parent,
        cancellation: cancellation,
      );
      // Only the folder's own children: a row elsewhere is not shown.
      if (!entries.every(
        (e) => openCodeChildOf(parent, e.ref.path, windows: _windows),
      )) {
        throw const ProjectFileException(ProjectFileFailure.incompatible);
      }
      return entries;
    });
  }

  @override
  ProjectFileRead<List<FileEntry>> find(String query) =>
      _Read(_current, (cancellation) async {
        final entries = await _lane._locations.findEntries(
          directory: root,
          query: query,
          cancellation: cancellation,
        );
        // Every result names a place inside the project, as a listing does.
        if (!entries.every(
          (e) =>
              openCodeRelativeSegments(e.ref.path, windows: _windows) != null,
        )) {
          throw const ProjectFileException(ProjectFileFailure.incompatible);
        }
        return entries;
      });

  @override
  ProjectFileRead<ProjectFileBytes> read(
    String path, {
    required int maxBytes,
  }) => _Read(_current, (cancellation) async {
    final file = await _lane._files.read(
      directory: root,
      path: path,
      maxBytes: maxBytes,
      cancellation: cancellation,
    );
    return ProjectFileBytes(bytes: file.bytes, mediaType: file.mediaType);
  });

  String? _relative(String path) =>
      openCodeRelativeSegments(path, windows: _windows)?.join('/');
}

/// Whether [path] is a direct child of [parent] (the root when null); a
/// trailing separator marks a folder, and on a Windows root either separator
/// counts.
bool openCodeChildOf(String? parent, String path, {bool windows = false}) {
  if (openCodeRelativeSegments(path, windows: windows) == null) return false;
  final separator = windows ? RegExp(r'[\\/]') : RegExp('/');
  String trim(String value) =>
      value.endsWith('/') || (windows && value.endsWith(r'\'))
      ? value.substring(0, value.length - 1)
      : value;
  final child = trim(path);
  if (child.isEmpty) return false;
  final parts = child.split(separator);
  if (parts.any((part) => part.isEmpty || part == '.' || part == '..')) {
    return false;
  }
  if (parent == null) return parts.length == 1;
  final parentParts = trim(parent).split(separator);
  if (parts.length != parentParts.length + 1) return false;
  for (var i = 0; i < parentParts.length; i++) {
    if (parts[i] != parentParts[i]) return false;
  }
  return true;
}

final class _Read<T> implements ProjectFileRead<T> {
  _Read(
    bool Function() current,
    Future<T> Function(RequestCancellation cancellation) run,
  ) {
    result = () async {
      if (!current()) {
        throw const ProjectFileException(ProjectFileFailure.stale);
      }
      late T value;
      ProjectFileFailure? failed;
      try {
        value = await run(_cancellation);
      } on OpenCodeSessionReadException catch (error) {
        failed = _failure(error.failure);
      } on ProjectFileException catch (error) {
        failed = error.failure;
      }
      // Dropped by the caller, or moved: an answer for a lease, binding or
      // project that changed meanwhile is not shown, success or failure.
      if (_cancellation.isCancelled) {
        throw const ProjectFileException(ProjectFileFailure.cancelled);
      }
      if (!current()) {
        throw const ProjectFileException(ProjectFileFailure.stale);
      }
      if (failed != null) throw ProjectFileException(failed);
      return value;
    }();
  }

  final _cancellation = RequestCancellation();
  @override
  late final Future<T> result;

  @override
  void cancel() => _cancellation.cancel();

  static ProjectFileFailure _failure(OpenCodeSessionReadFailure failure) =>
      switch (failure) {
        OpenCodeSessionReadFailure.cancelled => ProjectFileFailure.cancelled,
        OpenCodeSessionReadFailure.notFound => ProjectFileFailure.notFound,
        OpenCodeSessionReadFailure.bodyTooLarge => ProjectFileFailure.tooLarge,
        OpenCodeSessionReadFailure.authenticationRequired =>
          ProjectFileFailure.unauthorized,
        OpenCodeSessionReadFailure.rateLimited =>
          ProjectFileFailure.rateLimited,
        OpenCodeSessionReadFailure.timeout => ProjectFileFailure.timeout,
        OpenCodeSessionReadFailure.unsupportedQuery ||
        OpenCodeSessionReadFailure.invalidScope ||
        OpenCodeSessionReadFailure.invalidCursor ||
        OpenCodeSessionReadFailure.invalidRequest => ProjectFileFailure.invalid,
        OpenCodeSessionReadFailure.incompatibleResponse ||
        OpenCodeSessionReadFailure.projectionBudget =>
          ProjectFileFailure.incompatible,
        OpenCodeSessionReadFailure.closed ||
        OpenCodeSessionReadFailure.unavailable ||
        OpenCodeSessionReadFailure.connection => ProjectFileFailure.unavailable,
      };
}
