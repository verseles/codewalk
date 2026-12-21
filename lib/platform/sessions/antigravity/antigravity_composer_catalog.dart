import 'package:codewalk_core/codewalk_core.dart';
import '../../../shared/sessions/session_composer_catalog.dart';
import 'antigravity_mentions.dart';
import 'antigravity_models.dart';

final class AntigravityComposerCatalog implements SessionComposerCatalog {
  const AntigravityComposerCatalog(
    this._read, {
    AntigravityFileMentions? mentions,
    bool Function()? mentionFilesAvailable,
  }) : _mentions = mentions,
       _mentionFilesAvailable = mentionFilesAvailable;

  final List<CatalogEntry> Function() _read;
  final AntigravityFileMentions? _mentions;
  final bool Function()? _mentionFilesAvailable;

  @override
  Map<String, Capability> composerCapabilities({String? connectedVersion}) {
    final commands = _read();
    return {
      if (commands.isNotEmpty)
        ComposerCapabilities.commands: antigravityNativeCapability,
      if (_mentions != null)
        ...AntigravityFileMentions.capabilities(
          available: _mentionFilesAvailable?.call() ?? true,
        ),
    };
  }

  @override
  Future<List<CatalogEntry>> readCommands(String directory) async =>
      antigravityCommandEntries(_read());

  @override
  Future<List<CatalogEntry>> readSkills(String directory) async => const [];

  @override
  Future<List<CatalogEntry>> readMentionAgents(String directory) async =>
      const [];

  @override
  Future<List<String>> findFiles(
    String directory,
    String query, {
    int limit = 20,
  }) async => _mentions?.findFiles(directory, query, limit: limit) ?? const [];
}

final antigravityNativeCapability = Capability(
  support: const OpenValue.known(Support.native),
  verified: true,
);
