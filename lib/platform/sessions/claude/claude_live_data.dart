import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../storage/metadata_store.dart';
import 'claude_choices.dart';

/// Process-local knowledge of a server's runs beyond one slot lifetime.
final class ClaudeLiveData {
  ClaudeLiveData({this.catalogStore, this.catalogKey, this.choicesKey});

  final V2MetadataStore? catalogStore;
  final String? catalogKey;
  final String? choicesKey;
  (String, ClaudeInitialize)? _catalog;

  ClaudeInitialize? catalog(String version) =>
      _catalog?.$1 == version ? _catalog?.$2 : null;

  Future<ClaudeInitialize?> loadCatalog(String version) async {
    final cached = catalog(version);
    final key = catalogKey;
    if (cached != null || key == null || version == 'unreported') return cached;
    final previous = _catalog;
    try {
      final raw = await catalogStore?.read(key);
      if (previous != _catalog) return catalog(version);
      final saved = raw is String ? jsonDecode(raw) : null;
      if (saved is! Map || saved['version'] != version) return null;
      final decoded = ClaudeInitialize.fromCatalog(saved['catalog']);
      if (decoded != null) _catalog = (version, decoded);
    } on Object {
      // Unavailable storage and old or corrupt data are empty caches.
    }
    return catalog(version);
  }

  Future<void> saveCatalog(String version, ClaudeInitialize value) async {
    _catalog = (version, value);
    final key = catalogKey;
    if (key == null || version == 'unreported') return;
    try {
      await catalogStore?.write(
        key,
        jsonEncode({'version': version, 'catalog': value.toCatalog()}),
      );
    } on Object {
      // The current process can still use the catalog.
    }
  }

  /// What the runs followed here tell of the account's limits (#726).
  // It lives as long as the app does.
  // ignore: close_sinks
  final limits = StreamController<RateLimitEvent>.broadcast(sync: true);

  /// The prompts taken back and not replaced yet (#724), kept while the app
  /// runs. Claude Code itself knows nothing of them.
  final cuts = <SessionRef, ClaudeCut>{};

  late final choices = ClaudeChoices(store: catalogStore, key: choicesKey);

  /// The sub-agents read from the server, by id (#713).
  final subagents = <String, SessionSummary>{};

  final created = <String, SessionSummary>{};

  final _listed = <String, ({String title, String? directory})>{};

  /// What the session list last read for session [id] from its transcript.
  ({String title, String? directory})? listed(String id) => _listed[id];

  /// Keep recent listing hints across slot changes, not every search result.
  void observeListed(SessionSummary row) {
    final id = row.info.ref.nativeId;
    final directory = row.info.project?.canonicalDirectory;
    _listed.remove(id);
    _listed[id] = (title: row.info.title, directory: directory);
    if (_listed.length > 512) _listed.remove(_listed.keys.first);
    liveSessions?.observeListed(
      row.info.ref,
      title: row.info.title,
      directory: directory,
    );
  }

  /// Incremented whenever a session create, fork, rename or delete was
  /// accepted or left uncertain, so the catalog bypasses its cached snapshot.
  int revision = 0;

  /// The sessions of the live slot currently serving this server, when one
  /// was started; actions on a screen use it instead of their own watch.
  ClaudeSessions? liveSessions;

  void changed() => revision++;
}
