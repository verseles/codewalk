import 'package:codewalk_core/codewalk_core.dart';

import 'antigravity_project_files.dart';

/// The file portion of the composer catalog. The common composer inserts
/// the returned relative path as literal `@path` text.
final class AntigravityFileMentions {
  AntigravityFileMentions(this._filesFor);

  final AntigravityProjectFiles? Function(String directory) _filesFor;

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
