import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../../shared/sessions/session_composer_catalog.dart';
import 'claude_models.dart';

final class ClaudeComposerCatalog implements SessionComposerCatalog {
  const ClaudeComposerCatalog(this._read);

  final ClaudeInitialize? Function() _read;

  @override
  Map<String, Capability> composerCapabilities({String? connectedVersion}) {
    final catalog = _read();
    return {
      if (catalog?.commands.isNotEmpty == true)
        ComposerCapabilities.commands: claudeNativeCapability,
      if (catalog?.skills.isNotEmpty == true)
        ComposerCapabilities.skills: claudeNativeCapability,
      if (catalog?.agents.isNotEmpty == true)
        ComposerCapabilities.mentionAgents: claudeNativeCapability,
    };
  }

  @override
  Future<List<CatalogEntry>> readCommands(String directory) async =>
      claudeEntries(_read()?.commands, CatalogKind.command);

  @override
  Future<List<CatalogEntry>> readSkills(String directory) async =>
      claudeEntries(_read()?.skills, CatalogKind.skill);

  @override
  Future<List<CatalogEntry>> readMentionAgents(String directory) async =>
      claudeEntries(_read()?.agents, CatalogKind.agent);

  @override
  Future<List<String>> findFiles(
    String directory,
    String query, {
    int limit = 20,
  }) async => const [];
}

final claudeNativeCapability = Capability(
  support: const OpenValue.known(Support.native),
  verified: true,
);
