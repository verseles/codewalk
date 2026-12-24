import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';

import 'session_project_files.dart';

/// Where a file the agent's work left on the server is read (#695).
/// [inProject] tells one of the session's own project; reading any other makes
/// the server open its folder, so it is only done when the reader asks.
typedef OutputMediaFile = ({ProjectFiles files, String path, bool inProject});

/// A live session whose notices name files on the server.
abstract interface class SessionOutputMediaSource {
  /// The canonical [MediaCapabilities].
  Map<String, Capability> get mediaCapabilities;

  /// Where [ref], of a notice of this session, is read; null for any other
  /// reference, or once the lease is closed.
  OutputMediaFile? outputMediaFile(AttachmentRef ref);
}

/// Keeps where each file is read across a session's leases, since the image
/// cache knows a file by its port.
final class OutputMediaRelays {
  final _known = <String, OutputMediaFile>{};

  /// Whether files can be read, or could before a reconnect took the lease.
  bool ready(Object? handle) =>
      _known.isNotEmpty ||
      handle is SessionOutputMediaSource &&
          handle.mediaCapabilities[MediaCapabilities.output]?.isAvailable ==
              true;

  OutputMediaFile? of(
    AttachmentRef ref, {
    required Object? Function() handle,
    required ProjectFiles? project,
  }) {
    OutputMediaFile? resolve() => switch (handle()) {
      final SessionOutputMediaSource source => source.outputMediaFile(ref),
      _ => null,
    };
    final id = ref.content.id;
    final now = resolve();
    final known = _known[id];
    if (now == null) return known;
    if (now.inProject && project?.root == now.files.root) {
      return _known[id] = (files: project!, path: now.path, inProject: true);
    }
    if (known != null &&
        known.files.root == now.files.root &&
        known.path == now.path) {
      return known;
    }
    return _known[id] = (
      files: ProjectFilesRelay(
        now.files.root,
        () => resolve()?.files,
        exporter: () => projectFileExporterOf(handle(), resolve()?.files),
      ),
      path: now.path,
      inProject: now.inProject,
    );
  }
}

/// Bytes already on this device, as the one file of a project, so that they
/// are saved, shared and opened as its files are.
final class MemoryMediaFile implements ProjectFiles, ProjectFileExporter {
  const MemoryMediaFile(this.bytes);

  final Uint8List bytes;

  @override
  String get root => '/';

  @override
  bool get canFind => false;

  @override
  ProjectFileRead<List<FileEntry>> list({String? path}) =>
      ProjectFileRead.stale();

  @override
  ProjectFileRead<List<FileEntry>> find(String query) =>
      ProjectFileRead.stale();

  @override
  ProjectFileRead<ProjectFileBytes> read(
    String path, {
    required int maxBytes,
  }) => _Ready(ProjectFileBytes(bytes: bytes));

  @override
  int? get maxExportBytes => null;

  @override
  ProjectFileRead<ProjectFileDownload> download(
    String path, {
    required int maxBytes,
  }) => _Ready(
    ProjectFileDownload(chunks: Stream.value(bytes), size: bytes.length),
  );
}

final class _Ready<T> implements ProjectFileRead<T> {
  _Ready(T value) : result = Future.value(value);

  @override
  final Future<T> result;

  @override
  void cancel() {}
}
