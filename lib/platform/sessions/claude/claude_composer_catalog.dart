import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../../shared/sessions/session_composer_catalog.dart';
import 'claude_mentions.dart';
import 'claude_models.dart';

final class ClaudeComposerCatalog implements SessionComposerCatalog {
  const ClaudeComposerCatalog(
    this._read, {
    ClaudeFileMentions? mentions,
    bool Function()? mentionFilesAvailable,
  }) : _mentions = mentions,
       _mentionFilesAvailable = mentionFilesAvailable;

  final ClaudeInitialize? Function() _read;
  final ClaudeFileMentions? _mentions;
  final bool Function()? _mentionFilesAvailable;

  @override
  Map<String, Capability> composerCapabilities({String? connectedVersion}) {
    final catalog = _read();
    return {
      ComposerCapabilities.sideQuestion: claudeNativeCapability,
      if (catalog?.commands.isNotEmpty == true)
        ComposerCapabilities.commands: claudeNativeCapability,
      if (catalog?.skills.isNotEmpty == true)
        ComposerCapabilities.skills: claudeNativeCapability,
      if (catalog?.agents.isNotEmpty == true)
        ComposerCapabilities.mentionAgents: claudeNativeCapability,
      if (_mentions != null)
        ...ClaudeFileMentions.capabilities(
          available: _mentionFilesAvailable?.call() ?? true,
        ),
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
  }) async => _mentions?.findFiles(directory, query, limit: limit) ?? const [];
}

final claudeNativeCapability = Capability(
  support: const OpenValue.known(Support.native),
  verified: true,
);
