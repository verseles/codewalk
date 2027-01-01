import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../shared/sessions/session_composer_catalog.dart';
import 'codex_files.dart';
import 'codex_servers.dart';

/// What the message box can name on one Codex server: files and skills. It
/// has no commands of its own over this connection, and no agents.
final class CodexComposerCatalog implements SessionComposerCatalog {
  CodexComposerCatalog(this._server);
  final CodexServer _server;

  @override
  Map<String, Capability> composerCapabilities({String? connectedVersion}) => {
    for (final key in const [
      ComposerCapabilities.skills,
      ComposerCapabilities.mentionFiles,
      ComposerCapabilities.sideQuestion,
    ])
      key: Capability(
        support: const OpenValue.known(Support.native),
        verified: true,
      ),
  };

  @override
  Future<List<CatalogEntry>> readCommands(String directory) async => const [];
  @override
  Future<List<CatalogEntry>> readMentionAgents(String directory) async =>
      const [];

  /// A skill is known to Codex by its file, which is therefore its id here.
  @override
  Future<List<CatalogEntry>> readSkills(String directory) async {
    final answer = await _server.link.call('skills/list', {
      'cwds': [directory],
    });
    return [
      for (final entry in jsonObjects(answer['data']))
        for (final skill in jsonObjects(entry['skills']))
          if ((jsonText(skill['name']), jsonText(skill['path'])) case (
            final name?,
            final path?,
          ) when skill['enabled'] != false)
            CatalogEntry(
              id: path,
              kind: const OpenValue.known(CatalogKind.skill),
              label: safeText(name, 200),
              description: switch (jsonText(skill['shortDescription']) ??
                  jsonText(skill['description'])) {
                final text? => safeText(text, 1000),
                _ => null,
              },
            ),
    ];
  }

  @override
  Future<List<String>> findFiles(
    String directory,
    String query, {
    int limit = 20,
  }) async {
    if (query.isEmpty) {
      final answer = await _server.link.call('fs/readDirectory', {
        'path': directory,
      });
      return [
        for (final entry in jsonObjects(answer['entries']))
          if (jsonText(entry['fileName']) case final name?)
            entry['isDirectory'] == true ? '$name/' : name,
      ].take(limit).toList();
    }
    final answer = await _server.link.call('fuzzyFileSearch', {
      'query': query,
      'roots': [directory],
    });
    return [
      for (final found in jsonObjects(answer['files']))
        if (codexSlashed(directory, jsonText(found['path']) ?? '')
            case final path when path.isNotEmpty && !path.startsWith('.git/'))
          found['match_type'] == 'directory' && !path.endsWith('/')
              ? '$path/'
              : path,
    ].take(limit).toList();
  }
}
