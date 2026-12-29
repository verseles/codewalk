import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/detached.dart';
import 'package:harness_omp/harness_omp.dart';

import '../../storage/metadata_store.dart';
import '../../storage/preferences_backend.dart';
import '../host/host_failures.dart';
import '../host/host_servers.dart';
import 'omp_models.dart';

typedef OmpLease = HostLease<OmpServer>;

/// Cached model list observed for one `omp` version.
final class OmpCatalog {
  const OmpCatalog({required this.version, required this.models});

  factory OmpCatalog.fromModels(String version, OmpModels models) =>
      OmpCatalog(version: version, models: ompSafeModels(models.models));

  static OmpCatalog? fromJson(String version, Object? raw) {
    if (raw is! Map || raw['version'] != version) return null;
    final models = <ModelEntry>[];
    if (raw['models'] is List) {
      for (final item in raw['models'] as List) {
        if (item is! Map) continue;
        final id = item['id'];
        final provider = item['providerId'];
        if (id is! String || provider is! String) continue;
        if (id.trim().isEmpty || provider.trim().isEmpty) continue;
        final limit = item['contextLimit'];
        final rawVariants = item['variants'];
        final rawModalities = item['inputModalities'];
        models.add(
          ModelEntry(
            id: id,
            providerId: provider,
            label: ompSafeText(
              item['label'] is String ? item['label'] as String : id,
              200,
            ),
            contextLimit: limit is int && limit > 0 ? limit : null,
            variants: [
              if (rawVariants is List)
                for (final v in rawVariants)
                  if (v is String && v.trim().isNotEmpty) v,
            ],
            inputModalities: {
              if (rawModalities is Map)
                for (final entry in rawModalities.entries)
                  if (entry.key is String && entry.value is bool?)
                    entry.key as String: entry.value as bool?,
            },
          ),
        );
      }
    }
    return OmpCatalog(version: version, models: List.unmodifiable(models));
  }

  final String version;
  final List<ModelEntry> models;

  Map<String, Object?> toJson() => {
    'version': version,
    'models': [
      for (final m in models)
        {
          'id': m.id,
          'providerId': m.providerId,
          'label': m.label,
          if (m.contextLimit != null) 'contextLimit': m.contextLimit,
          if (m.variants.isNotEmpty) 'variants': m.variants,
          if (m.inputModalities.isNotEmpty)
            'inputModalities': m.inputModalities,
        },
    ],
  };
}

/// Process-local knowledge shared across catalog, actions and live slots.
final class OmpLiveData {
  OmpLiveData({this.catalogStore, this.catalogKey});

  final V2MetadataStore? catalogStore;
  final String? catalogKey;
  (String, OmpCatalog)? _catalog;
  final created = <String, SessionSummary>{};
  final _listed = <String, ({String title, String? directory})>{};
  int revision = 0;
  OmpSessions? liveSessions;

  OmpCatalog? catalog(String version) =>
      _catalog?.$1 == version ? _catalog?.$2 : null;

  Future<OmpCatalog?> lastCatalog() async {
    if (_catalog case (_, final known)) return known;
    final key = catalogKey;
    if (key == null) return null;
    try {
      final raw = await catalogStore?.read(key);
      final saved = raw is String ? jsonDecode(raw) : null;
      if (saved is! Map || saved['version'] is! String) return null;
      return OmpCatalog.fromJson(saved['version'] as String, saved['catalog']);
    } on Object {
      return null;
    }
  }

  Future<OmpCatalog?> loadCatalog(String version) async {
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
      final decoded = OmpCatalog.fromJson(version, saved['catalog']);
      if (decoded != null) _catalog = (version, decoded);
    } on Object {
      // Unreadable caches behave as empty.
    }
    return catalog(version);
  }

  Future<void> saveCatalog(String version, OmpCatalog value) async {
    _catalog = (version, value);
    final key = catalogKey;
    if (key == null || version == 'unreported') return;
    try {
      await catalogStore?.write(
        key,
        jsonEncode({'version': version, 'catalog': value.toJson()}),
      );
    } on Object {
      // Keep the in-memory copy for this session.
    }
  }

  ({String title, String? directory})? listed(String id) => _listed[id];

  void observeListed(SessionSummary row) {
    final id = row.info.ref.nativeId;
    final directory = row.info.project?.canonicalDirectory;
    _listed.remove(id);
    _listed[id] = (title: row.info.title, directory: directory);
    if (_listed.length > 512) _listed.remove(_listed.keys.first);
  }

  void changed() => revision++;
}

/// One saved Oh My Pi server in use.
final class OmpServer extends HostServer<OmpProbe> {
  OmpServer(super.profile, super.setup, {OmpLiveData? data})
    : data = data ?? OmpLiveData();

  final OmpLiveData data;
  late final OmpRuns runs = OmpRuns(shell: shell);

  String? get ompPath => probe?.ompPath;

  @override
  Future<HostFound<OmpProbe>?> examine(
    HostShell shell,
    bool Function() overtaken,
  ) async {
    final probe = await runOmpProbe(shell);
    if (overtaken()) return null;
    return (assessment: ompAssessment(probe), probe: probe);
  }

  @override
  EndpointAssessment unreachable(SshException error) => ompSshAssessment(error);

  @override
  Object get refusal => const OmpRunException('connect', null);

  @override
  String? get printedVersion => probe?.version;

  @override
  String get stateFolder => 'omp';

  @override
  Iterable<String> get hiddenRoots => [?probe?.stateRoot];

  @override
  HostFailureKind? failureOf(Object error) {
    if (error is OmpHeldExternallyException) return HostFailureKind.unavailable;
    if (error is OmpDaemonUnavailableException) {
      return HostFailureKind.unavailable;
    }
    if (error is! OmpRunException) return null;
    return switch (error.exitCode) {
      124 => HostFailureKind.timeout,
      64 => HostFailureKind.incompatibleResponse,
      _ when phase != HostServerPhase.live => hostAssessmentFailure(
        assessment?.status,
      ),
      _ => HostFailureKind.unavailable,
    };
  }
}

final class OmpServers extends HostServers<OmpServer, OmpProbe> {
  OmpServers({
    super.connect,
    super.pool,
    super.linger,
    super.now,
    super.backoff,
    super.runShell,
    this.catalogStore,
  });

  static final shared = OmpServers(
    catalogStore: V2MetadataStore(backend: PreferencesMetadataBackend()),
  );

  final V2MetadataStore? catalogStore;
  final _data = <String, OmpLiveData>{};

  @override
  OmpServer build(EndpointProfile profile, HostServerSetup setup) => OmpServer(
    profile,
    setup,
    data: _data.putIfAbsent(
      profile.id,
      () => OmpLiveData(
        catalogStore: catalogStore,
        catalogKey: 'cw2.omp.catalog.${profile.id}',
      ),
    ),
  );
}
