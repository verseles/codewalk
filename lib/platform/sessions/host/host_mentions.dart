import 'package:codewalk_core/codewalk_core.dart';

import '../../../shared/sessions/session_project_files.dart';
import 'host_project_files.dart';

/// The file portion of the composer catalog. The common composer inserts
/// the returned relative path as literal `@path` text.
final class HostFileMentions {
  HostFileMentions(this._filesFor);

  final HostProjectFiles? Function(String directory) _filesFor;

  static Map<String, Capability> capabilities({required bool available}) => {
    if (available)
      ComposerCapabilities.mentionFiles: Capability(
        support: const OpenValue.known(Support.native),
        verified: true,
      ),
  };

  Future<List<String>> findFiles(
    String directory,
    String query, {
    int limit = 20,
  }) async {
    final files = _filesFor(directory);
    if (files == null) return const [];
    return [
      for (final entry in await files.findMentions(query, limit: limit).result)
        entry.kind.known == FileKind.directory
            ? '${entry.ref.path}/'
            : entry.ref.path,
    ];
  }
}

/// The live composer's view of the project: mention-filtered search with
/// directory paths ending in `/`, matching the composer catalog.
final class HostMentionProjectFiles implements ProjectFiles {
  HostMentionProjectFiles(this.inner);

  final HostProjectFiles inner;

  @override
  String get root => inner.root;

  @override
  bool get canFind => inner.canFind;

  @override
  ProjectFileRead<List<FileEntry>> list({String? path}) => path == null
      ? _MentionFindRead(inner.findMentions('', limit: 200))
      : inner.list(path: path);

  @override
  ProjectFileRead<List<FileEntry>> find(String query) =>
      _MentionFindRead(inner.findMentions(query, limit: 200));

  @override
  ProjectFileRead<ProjectFileBytes> read(
    String path, {
    required int maxBytes,
  }) => inner.read(path, maxBytes: maxBytes);
}

final class _MentionFindRead implements ProjectFileRead<List<FileEntry>> {
  _MentionFindRead(this._inner);

  final ProjectFileRead<List<FileEntry>> _inner;

  @override
  Future<List<FileEntry>> get result => _inner.result.then(
    (entries) => [
      for (final entry in entries)
        if (entry.kind.known == FileKind.directory &&
            !entry.ref.path.endsWith('/'))
          FileEntry(
            ref: FileRef(
              project: entry.ref.project,
              path: '${entry.ref.path}/',
            ),
            kind: entry.kind,
          )
        else
          entry,
    ],
  );

  @override
  void cancel() => _inner.cancel();
}
