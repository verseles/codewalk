import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/sessions/session_composer_catalog.dart';

/// Harness-neutral one-shot `/` slash command runner backed by OpenCode v2
/// `POST /api/session/:id/command` (#292).
final class OpenCodeSessionCommandPort implements SessionCommandPort {
  OpenCodeSessionCommandPort({
    required OpenCodeSessionCommandClient client,
    required SessionRef session,
    required bool Function() usable,
    required bool Function() currentBinding,
    required String? Function() projectDirectory,
  }) : _client = client,
       _session = session,
       _usable = usable,
       _currentBinding = currentBinding,
       _projectDirectory = projectDirectory;

  final OpenCodeSessionCommandClient _client;
  final SessionRef _session;
  final bool Function() _usable;
  final bool Function() _currentBinding;
  final String? Function() _projectDirectory;

  @override
  bool get canRun => _currentBinding() && _usable();

  @override
  Future<SessionCommandOutcome> run({
    required String name,
    String arguments = '',
    Delivery? delivery,
    List<MentionRef> mentions = const [],
  }) async {
    if (!canRun) return SessionCommandOutcome.unavailable;
    final outcome = await _client.run(
      session: _session,
      name: name,
      arguments: arguments,
      delivery: delivery,
      mentions: mentions,
      projectDirectory: _projectDirectory(),
    );
    return switch (outcome) {
      OpenCodeSessionCommandOutcome.accepted => SessionCommandOutcome.accepted,
      OpenCodeSessionCommandOutcome.notFound => SessionCommandOutcome.notFound,
      OpenCodeSessionCommandOutcome.rejected => SessionCommandOutcome.rejected,
      OpenCodeSessionCommandOutcome.unavailable =>
        SessionCommandOutcome.unavailable,
      OpenCodeSessionCommandOutcome.uncertain =>
        SessionCommandOutcome.uncertain,
      OpenCodeSessionCommandOutcome.authRequired =>
        SessionCommandOutcome.authRequired,
      OpenCodeSessionCommandOutcome.cancelled =>
        SessionCommandOutcome.cancelled,
    };
  }
}

/// Directory-scoped OpenCode composer catalog reader for commands, skills, and
/// mentionable subagents (#292).
final class OpenCodeComposerCatalog implements SessionComposerCatalog {
  OpenCodeComposerCatalog({
    required OpenCodeSessionReader reader,
    OpenCodeLocationReader? locations,
    required String? Function() connectedVersion,
  }) : _reader = reader,
       _locations = locations,
       _connectedVersion = connectedVersion;

  final OpenCodeSessionReader _reader;
  final OpenCodeLocationReader? _locations;
  final String? Function() _connectedVersion;

  @override
  Map<String, Capability> composerCapabilities({String? connectedVersion}) =>
      openCodeComposerCapabilities(connectedVersion ?? _connectedVersion());

  @override
  Future<List<CatalogEntry>> readCommands(String directory) =>
      _reader.readCommands(directory);

  @override
  Future<List<CatalogEntry>> readSkills(String directory) =>
      _reader.readSkills(directory);

  @override
  Future<List<CatalogEntry>> readMentionAgents(String directory) =>
      _reader.readMentionAgents(directory);

  @override
  Future<List<String>> findFiles(
    String directory,
    String query, {
    int limit = 20,
  }) async {
    final locations = _locations;
    if (locations == null) return const [];
    final entries = query.isEmpty
        ? await locations.listDirectory(directory: directory)
        : await locations.findEntries(
            directory: directory,
            query: query,
            limit: limit,
          );
    final windows = openCodeWindowsRoot(directory);
    return [
      for (final entry in entries)
        if (openCodeRelativeSegments(entry.ref.path, windows: windows) != null)
          entry.ref.path,
    ].take(limit).toList(growable: false);
  }
}
