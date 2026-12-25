import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../../shared/sessions/session_activity.dart';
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

  /// What the live runs did when last read, by session (#729), and when.
  Map<String, ClaudeRunWork> work = const {};
  DateTime? workAt;

  /// A conversation was closed since, or the last read failed: the next look is
  /// not left for later, and what it sees is told.
  bool workOwed = false;

  /// The conversations closed with no turn under way since the last read: their
  /// end was on the screen, so it is no news.
  final seenEnded = <String>{};
  final _ends = <String, (String, SessionTurnEnd?)>{};

  /// The last turn of session [id] seen to end while its run lives, with the
  /// time of the first read that saw it. What had ended before the first read
  /// of all is no news.
  SessionTurnEnd? endOf(String id) =>
      work.containsKey(id) ? _ends[id]?.$2 : null;

  Future<Map<String, ClaudeRunWork>?>? _reading;

  /// Reads what the live runs do; null when the server did not tell. A read
  /// under way may predate what the caller heard, so another follows it.
  Future<Map<String, ClaudeRunWork>?> readWork(
    ClaudeRuns runs,
    DateTime Function() now,
  ) async {
    while (_reading != null) {
      await _reading;
    }
    final reading = _reading = _readWork(runs, now);
    try {
      return await reading;
    } finally {
      _reading = null;
    }
  }

  Future<Map<String, ClaudeRunWork>?> _readWork(
    ClaudeRuns runs,
    DateTime Function() now,
  ) async {
    final at = workAt;
    workOwed = false;
    final seen = Set.of(seenEnded);
    final List<ClaudeRunWork> read;
    try {
      read = await readClaudeRunWork(runs);
    } on Object {
      workOwed = true;
      return null;
    }
    for (final run in read) {
      if (run.end case final end? when _ends[run.sessionId]?.$1 != end.id) {
        _ends[run.sessionId] = (
          end.id,
          at == null || seen.contains(run.sessionId)
              ? null
              : (at: _after(run), outcome: end.outcome),
        );
      }
    }
    seenEnded.removeAll(seen);
    workAt = now();
    return work = {for (final run in read) run.sessionId: run};
  }

  /// Two ends within a second of the server's clock are still two.
  DateTime _after(ClaudeRunWork run) {
    final last = _ends[run.sessionId]?.$2?.at;
    return last == null || run.grewAt.isAfter(last)
        ? run.grewAt
        : last.add(const Duration(milliseconds: 1));
  }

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
