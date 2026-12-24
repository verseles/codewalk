import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/sessions/session_project_changes.dart';
import '../../shared/sessions/session_project_files.dart';

/// OpenCode's project file reads (#289), guarded experimental writes (#290,
/// ADR-067) and reads of what changed (#694) for one server binding.
final class OpenCodeProjectFilesLane {
  OpenCodeProjectFilesLane(
    EndpointHttpTransport transport, {
    required HarnessRef harness,
    required bool Function() currentBinding,
  }) : _locations = OpenCodeLocationReader(transport, harness: harness),
       _files = OpenCodeProjectFileReader(transport),
       _changes = OpenCodeProjectChangesReader(transport),
       _current = currentBinding {
    _writer = OpenCodeProjectFileWriter(transport, reader: _files);
  }

  final OpenCodeLocationReader _locations;
  final OpenCodeProjectFileReader _files;
  final OpenCodeProjectChangesReader _changes;
  late final OpenCodeProjectFileWriter _writer;
  final bool Function() _current;
  bool _disposed = false;

  bool get _usable => !_disposed && _current();

  /// The files under [root] for one lease; [usable] says whether that lease
  /// still holds this session with this project, checked around every read.
  ProjectFiles? forRoot(String root, {required bool Function() usable}) =>
      root.isEmpty || _disposed
      ? null
      : _OpenCodeProjectFiles(this, root, usable);

  /// Guarded writer under [root] for one lease; [supportsWrite] gates against
  /// verified server version capabilities.
  ProjectFileWriter? writerForRoot(
    String root, {
    required bool Function() usable,
    required bool Function() supportsWrite,
  }) => root.isEmpty || _disposed
      ? null
      : _OpenCodeProjectFileWriter(this, root, usable, supportsWrite);

  /// What changed under [root] for one lease; [usable] as in [forRoot].
  ProjectChanges? changesForRoot(
    String root, {
    required bool Function() usable,
  }) => root.isEmpty || _disposed
      ? null
      : _OpenCodeProjectChanges(this, root, usable);

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _changes.dispose();
    _writer.dispose();
    _locations.dispose();
    _files.dispose();
  }
}

final class _OpenCodeProjectFiles implements ProjectFiles, ProjectFileExporter {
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

  @override
  int? get maxExportBytes => null;

  @override
  ProjectFileRead<ProjectFileDownload> download(
    String path, {
    required int maxBytes,
  }) => _Read(_current, (cancellation) async {
    final file = await _lane._files.open(
      directory: root,
      path: path,
      maxBytes: maxBytes,
      cancellation: cancellation,
    );
    // Once it started, a copy outlives a reconnect of the conversation, whose
    // new lease reads the same server; it ends with the server's binding.
    return ProjectFileDownload(
      size: file.length,
      chunks: file.bytes
          .map((piece) {
            if (_lane._usable) return piece;
            cancellation.cancel();
            throw const ProjectFileException(ProjectFileFailure.stale);
          })
          .handleError((Object error) {
            if (!_lane._usable) {
              throw const ProjectFileException(ProjectFileFailure.stale);
            }
            throw error is OpenCodeSessionReadException
                ? ProjectFileException(_failure(error.failure))
                : error;
          }),
    );
  });

  String? _relative(String path) =>
      openCodeRelativeSegments(path, windows: _windows)?.join('/');
}

final class _OpenCodeProjectChanges implements ProjectChanges {
  _OpenCodeProjectChanges(this._lane, this.root, this._usable);
  final OpenCodeProjectFilesLane _lane;
  final bool Function() _usable;
  @override
  final String root;

  @override
  ProjectFileRead<ChangeSet> read(ChangeScope scope, {required bool patches}) =>
      _Read(
        () => _lane._usable && _usable(),
        (cancellation) => _lane._changes.read(
          directory: root,
          scope: scope,
          patches: patches,
          cancellation: cancellation,
        ),
      );
}

final class _OpenCodeProjectFileWriter implements ProjectFileWriter {
  _OpenCodeProjectFileWriter(
    this._lane,
    this.root,
    this._usable,
    this._supportsWrite,
  );

  final OpenCodeProjectFilesLane _lane;
  final bool Function() _usable;
  final bool Function() _supportsWrite;
  @override
  final String root;

  bool _current() => _lane._usable && _usable();

  @override
  ProjectFileWriteOperation write(
    String path, {
    required Uint8List bytes,
    Uint8List? expectedBaseline,
    bool forceOverwrite = false,
  }) => _Write(_current, (cancellation) async {
    if (!_supportsWrite()) {
      throw const ProjectFileWriteException(
        ProjectFileWriteFailure.unsupported,
      );
    }
    final written = await _lane._writer.write(
      directory: root,
      path: path,
      bytes: bytes,
      expectedBaseline: expectedBaseline,
      forceOverwrite: forceOverwrite,
      current: _current,
      cancellation: cancellation,
    );
    return ProjectFileWriteReceipt(
      reconciled: written.reconciled,
      bytes: written.writtenBytes,
    );
  });
}

final class _Write implements ProjectFileWriteOperation {
  _Write(
    bool Function() current,
    Future<ProjectFileWriteReceipt> Function(RequestCancellation cancellation)
    run,
  ) {
    result = () async {
      if (!current()) {
        throw const ProjectFileWriteException(ProjectFileWriteFailure.stale);
      }
      late ProjectFileWriteReceipt value;
      ProjectFileWriteFailure? failed;
      try {
        value = await run(_cancellation);
      } on OpenCodeProjectFileWriteException catch (error) {
        failed = _failure(error.failure);
      } on ProjectFileWriteException catch (error) {
        failed = error.failure;
      }
      if (_cancellation.isCancelled) {
        throw const ProjectFileWriteException(
          ProjectFileWriteFailure.cancelled,
        );
      }
      if (!current()) {
        throw const ProjectFileWriteException(ProjectFileWriteFailure.stale);
      }
      if (failed != null) throw ProjectFileWriteException(failed);
      return value;
    }();
  }

  final _cancellation = RequestCancellation();
  @override
  late final Future<ProjectFileWriteReceipt> result;

  @override
  void cancel() => _cancellation.cancel();

  static ProjectFileWriteFailure _failure(
    OpenCodeProjectFileWriteFailure failure,
  ) => switch (failure) {
    OpenCodeProjectFileWriteFailure.invalidRequest =>
      ProjectFileWriteFailure.invalid,
    OpenCodeProjectFileWriteFailure.notFound =>
      ProjectFileWriteFailure.notFound,
    OpenCodeProjectFileWriteFailure.tooLarge =>
      ProjectFileWriteFailure.tooLarge,
    OpenCodeProjectFileWriteFailure.conflict =>
      ProjectFileWriteFailure.conflict,
    OpenCodeProjectFileWriteFailure.untrusted =>
      ProjectFileWriteFailure.untrusted,
    OpenCodeProjectFileWriteFailure.unsupported =>
      ProjectFileWriteFailure.unsupported,
    OpenCodeProjectFileWriteFailure.unauthorized =>
      ProjectFileWriteFailure.unauthorized,
    OpenCodeProjectFileWriteFailure.rateLimited =>
      ProjectFileWriteFailure.rateLimited,
    OpenCodeProjectFileWriteFailure.timeout => ProjectFileWriteFailure.timeout,
    OpenCodeProjectFileWriteFailure.cancelled =>
      ProjectFileWriteFailure.cancelled,
    OpenCodeProjectFileWriteFailure.stale => ProjectFileWriteFailure.stale,
    OpenCodeProjectFileWriteFailure.incompatible =>
      ProjectFileWriteFailure.incompatible,
    OpenCodeProjectFileWriteFailure.closed ||
    OpenCodeProjectFileWriteFailure.unavailable =>
      ProjectFileWriteFailure.unavailable,
  };
}

/// The folder the file at the absolute [path], which the server saved, is read
/// from, and its path there (#695): the session's [project], else the server's
/// [temporary] folder, the same for every conversation, else the file's own.
/// Any but the first becomes a project the server lists, so there are as few
/// as can be; the root of a disk is never one.
({String root, String path, bool inProject})? openCodeOutputPlace(
  String path, {
  required String? project,
  required String? temporary,
}) {
  final folder = path.substring(0, path.lastIndexOf(RegExp(r'[\\/]')));
  for (final (root, inProject) in [
    (project, true),
    (temporary, false),
    (folder, false),
  ]) {
    if (root == null ||
        root.replaceAll(RegExp(r'^[A-Za-z]:|[\\/]'), '').isEmpty) {
      continue;
    }
    if (projectRelativePath(root, path) case final relative?) {
      return (root: root, path: relative, inProject: inProject);
    }
  }
  return null;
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
      int? size;
      try {
        value = await run(_cancellation);
      } on OpenCodeSessionReadException catch (error) {
        failed = _failure(error.failure);
        size = error.size;
      } on ProjectFileException catch (error) {
        failed = error.failure;
      }
      // Dropped by the caller, or moved: an answer for a lease, binding or
      // project that changed meanwhile is not shown, success or failure.
      if (_cancellation.isCancelled) {
        throw const ProjectFileException(ProjectFileFailure.cancelled);
      }
      if (!current()) {
        // Lets go of a body still on its way.
        _cancellation.cancel();
        throw const ProjectFileException(ProjectFileFailure.stale);
      }
      if (failed != null) throw ProjectFileException(failed, size: size);
      return value;
    }();
  }

  final _cancellation = RequestCancellation();
  @override
  late final Future<T> result;

  @override
  void cancel() => _cancellation.cancel();
}

ProjectFileFailure _failure(OpenCodeSessionReadFailure failure) =>
    switch (failure) {
      OpenCodeSessionReadFailure.cancelled => ProjectFileFailure.cancelled,
      OpenCodeSessionReadFailure.notFound => ProjectFileFailure.notFound,
      OpenCodeSessionReadFailure.bodyTooLarge => ProjectFileFailure.tooLarge,
      OpenCodeSessionReadFailure.authenticationRequired =>
        ProjectFileFailure.unauthorized,
      OpenCodeSessionReadFailure.rateLimited => ProjectFileFailure.rateLimited,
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
