import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

import '../../storage/metadata_store.dart';
import 'antigravity_models.dart';

/// The model catalog and command names a server last reported for one `agy`
/// version. Descriptions never enter this cache (ADR-074); it is kept in
/// process and, when a metadata store is given, across restarts.
final class AntigravityCatalog {
  const AntigravityCatalog({
    required this.version,
    required this.models,
    required this.efforts,
    required this.modes,
    required this.selection,
    required this.commands,
  });

  factory AntigravityCatalog.fromLive(
    String version,
    AntigravityModels? catalog,
    Iterable<CatalogEntry> commands,
  ) => AntigravityCatalog(
    version: version,
    models: antigravityModels(catalog?.models),
    efforts: antigravityEffortEntries(catalog?.efforts),
    modes: antigravityModes(
      catalog?.modes,
      catalog?.selection ?? const Selection(),
    ),
    selection: antigravityAppSelection(catalog?.selection ?? const Selection()),
    commands: [
      for (final entry in antigravityCommandEntries(commands)) entry.id,
    ],
  );

  factory AntigravityCatalog.empty(String version) => AntigravityCatalog(
    version: version,
    models: const [],
    efforts: const [],
    modes: antigravityModes(null, const Selection()),
    selection: antigravityAppSelection(const Selection()),
    commands: const [],
  );

  static AntigravityCatalog? fromJson(String version, Object? raw) {
    if (raw is! Map) return null;
    if (raw['version'] != version) return null;
    final models = <ModelEntry>[];
    if (raw['models'] is List) {
      for (final item in raw['models'] as List) {
        if (item is! Map || item['id'] is! String) continue;
        final id = item['id'] as String;
        final label = item['label'] is String ? item['label'] as String : id;
        final variants = <String>[
          if (item['variants'] is List)
            for (final variant in item['variants'] as List)
              if (variant is String && variant.trim().isNotEmpty) variant,
        ];
        if (id.trim().isEmpty) continue;
        models.add(
          ModelEntry(
            id: id,
            providerId: antigravityProvider,
            label: antigravitySafeText(label, 200),
            variants: variants,
          ),
        );
      }
    }
    List<CatalogEntry> entries(Object? value, CatalogKind kind) => [
      if (value is List)
        for (final item in value)
          if (item is Map && item['id'] is String)
            if ((item['id'] as String).trim().isNotEmpty)
              CatalogEntry(
                id: item['id'] as String,
                kind: OpenValue.known(kind),
                label: antigravitySafeText(
                  item['label'] is String
                      ? item['label'] as String
                      : item['id'] as String,
                  200,
                ),
              ),
    ];
    final rawSelection = raw['selection'];
    final selection = rawSelection is Map
        ? Selection(
            modelId: rawSelection['modelId'] is String
                ? rawSelection['modelId'] as String
                : null,
            modelProviderId: rawSelection['modelId'] is String
                ? antigravityProvider
                : null,
            modelVariant: rawSelection['modelVariant'] is String
                ? rawSelection['modelVariant'] as String
                : null,
            effort: rawSelection['effort'] is String
                ? rawSelection['effort'] as String
                : null,
            permissionMode: rawSelection['permissionMode'] is String
                ? rawSelection['permissionMode'] as String
                : null,
            modeId: rawSelection['modeId'] is String
                ? rawSelection['modeId'] as String
                : null,
          )
        : const Selection();
    final modes = entries(raw['modes'], CatalogKind.mode);
    final commands = <String>[
      if (raw['commands'] is List)
        for (final name in raw['commands'] as List)
          if (name is String && name.trim().isNotEmpty) name,
    ];
    return AntigravityCatalog(
      version: version,
      models: models,
      efforts: entries(raw['efforts'], CatalogKind.effort),
      modes: modes.isEmpty ? antigravityModes(null, selection) : modes,
      selection: antigravityAppSelection(selection),
      commands: commands,
    );
  }

  final String version;
  final List<ModelEntry> models;
  final List<CatalogEntry> efforts;
  final List<CatalogEntry> modes;
  final Selection selection;
  final List<String> commands;

  List<CatalogEntry> get commandEntries => antigravityCommandEntries([
    for (final name in commands)
      CatalogEntry(
        id: name,
        kind: const OpenValue.known(CatalogKind.command),
        label: name,
      ),
  ]);

  AntigravityCatalog withCommands(Iterable<String> names) => AntigravityCatalog(
    version: version,
    models: models,
    efforts: efforts,
    modes: modes,
    selection: selection,
    commands: [
      for (final name in names)
        if (name.trim().isNotEmpty) name,
    ],
  );

  Map<String, Object?> toJson() => {
    'version': version,
    'models': [
      for (final model in models)
        {'id': model.id, 'label': model.label, 'variants': model.variants},
    ],
    'efforts': [
      for (final effort in efforts) {'id': effort.id, 'label': effort.label},
    ],
    'modes': [
      for (final mode in modes) {'id': mode.id, 'label': mode.label},
    ],
    'selection': {
      'modelId': selection.modelId,
      'modelVariant': selection.modelVariant,
      'effort': selection.effort,
      'permissionMode': selection.permissionMode,
      'modeId': selection.modeId,
    },
    'commands': commands,
  };
}

/// Process-local knowledge of a server's runs beyond one slot lifetime.
final class AntigravityLiveData {
  AntigravityLiveData({this.catalogStore, this.catalogKey});

  final V2MetadataStore? catalogStore;
  final String? catalogKey;
  (String, AntigravityCatalog)? _catalog;

  AntigravityCatalog? catalog(String version) =>
      _catalog?.$1 == version ? _catalog?.$2 : null;

  /// The catalog kept last, whatever version reported it: what a draft shows
  /// until the server tells its version.
  Future<AntigravityCatalog?> lastCatalog() async {
    if (_catalog case (_, final known)) return known;
    final key = catalogKey;
    if (key == null) return null;
    try {
      final raw = await catalogStore?.read(key);
      final saved = raw is String ? jsonDecode(raw) : null;
      if (saved is! Map || saved['version'] is! String) return null;
      return AntigravityCatalog.fromJson(
        saved['version'] as String,
        saved['catalog'],
      );
    } on Object {
      return null;
    }
  }

  Future<AntigravityCatalog?> loadCatalog(String version) async {
    final cached = catalog(version);
    final key = catalogKey;
    if (cached != null || key == null || version == 'unreported') {
      return cached;
    }
    final previous = _catalog;
    try {
      final raw = await catalogStore?.read(key);
      if (previous != _catalog) return catalog(version);
      final saved = raw is String ? jsonDecode(raw) : null;
      if (saved is! Map || saved['version'] != version) return null;
      final decoded = AntigravityCatalog.fromJson(version, saved['catalog']);
      if (decoded != null) _catalog = (version, decoded);
    } on Object {
      // Unavailable storage and old or corrupt data are empty caches.
    }
    return catalog(version);
  }

  Future<void> saveCatalog(String version, AntigravityCatalog value) async {
    _catalog = (version, value);
    final key = catalogKey;
    if (key == null || version == 'unreported') return;
    try {
      await catalogStore?.write(
        key,
        jsonEncode({'version': version, 'catalog': value.toJson()}),
      );
    } on Object {
      // The current process can still use the catalog.
    }
  }

  final created = <String, SessionSummary>{};

  final _listed = <String, ({String title, String? directory})>{};

  /// What the session list last read for session [id].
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

  /// Incremented whenever a session create or fork was accepted or left
  /// uncertain, so the catalog bypasses its cached snapshot.
  int revision = 0;

  /// The sessions instance currently serving this server, when one was
  /// started; actions on a screen use it instead of their own watch.
  AntigravitySessions? liveSessions;

  void changed() => revision++;
}
