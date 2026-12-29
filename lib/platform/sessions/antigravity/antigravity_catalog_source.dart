import 'dart:async';
import 'dart:math' as math;

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

import '../../../shared/sessions/session_activity.dart';
import '../../../shared/sessions/session_catalog_source.dart';
import '../../../shared/sessions/session_composer_catalog.dart';
import '../host/host_directory_browser.dart';
import '../host/host_failures.dart';
import '../host/host_files.dart';
import '../host/host_mentions.dart';
import '../host/host_project_files.dart';
import '../host/host_servers.dart';
import '../host/host_workspace.dart';
import 'antigravity_composer_catalog.dart';
import 'antigravity_live_data.dart';
import 'antigravity_models.dart';
import 'antigravity_servers.dart';

/// The conversations, projects and directories of one Antigravity server.
///
/// `session/list` is always asked per project directory (ADR-074) and has no
/// paging; lists, searches and paging are assembled from the directories the
/// facade knows. Reads are cached for [refreshInterval] (30 s by default);
/// the source starts no timer, so it never reads while nobody shows the list.
final class AntigravityCatalogSource
    implements
        SessionCatalogSource,
        SessionListCapabilitySource,
        SessionComposerCatalogSource {
  AntigravityCatalogSource(
    EndpointProfile profile,
    EndpointCredential credential, {
    AntigravityServers? servers,
    DateTime Function()? now,
    this.refreshInterval = const Duration(seconds: 30),
    HostPickerOpener? files,
    HostServerWorkspaceOpener? workspace,
  }) : harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)),
       _now = now ?? DateTime.now,
       _picker = files,
       _workspace = workspace {
    if (refreshInterval.isNegative) {
      throw ArgumentError.value(
        refreshInterval,
        'refreshInterval',
        'Must not be negative',
      );
    }
    try {
      _lease = (servers ?? AntigravityServers.shared).acquire(
        profile,
        credential,
      );
    } on FormatException {
      _lease = null;
    }
  }

  static const _modelDiscoveryCooldown = Duration(seconds: 60);

  @override
  final HarnessRef harness;
  final DateTime Function() _now;
  final Duration refreshInterval;
  final HostPickerOpener? _picker;
  final HostServerWorkspaceOpener? _workspace;
  late final AntigravityLease? _lease;
  AntigravitySessions? _sessionsInstance;
  ({
    HostConnection connection,
    String version,
    Future<AntigravityModels?> result,
    DateTime? retryAt,
  })?
  _modelDiscovery;
  bool _closed = false;
  DateTime? _snapshotAt;
  int? _snapshotRevision;
  String? _snapshotDirectory;
  List<SessionSummary>? _snapshot;
  final _knownDirectories = <String>{};

  @override
  Map<String, Capability> get listCapabilities => {
    SessionListCapabilities.search: Capability(
      support: const OpenValue.known(Support.unavailable),
      verified: true,
      reason: 'noServerSearch',
      semantics:
          'Antigravity lists sessions only per project directory; '
          'titles are filtered locally',
      constraints: const {'localFilter': true, 'archive': false},
    ),
  };

  AntigravityServer _server() {
    final lease = _lease;
    if (lease == null) {
      throw const SessionCatalogException(
        SessionCatalogFailure.authenticationRequired,
      );
    }
    if (_closed) {
      throw const SessionCatalogException(SessionCatalogFailure.cancelled);
    }
    return lease.server;
  }

  void _ensureLive(AntigravityServer server) {
    switch (server.phase) {
      case HostServerPhase.live:
        if (server.connection == null) {
          throw hostServerUnavailable(server);
        }
      case HostServerPhase.connecting:
        break;
      case HostServerPhase.waiting:
      case HostServerPhase.refused:
        throw hostServerUnavailable(server);
      case HostServerPhase.closed:
        throw const SessionCatalogException(SessionCatalogFailure.cancelled);
    }
  }

  Future<void> _ensureReady(AntigravityServer server) async {
    if (server.phase == HostServerPhase.connecting) {
      try {
        await server.ready();
      } on Object catch (error) {
        throw hostCatalogException(error, server);
      }
    }
    _ensureLive(server);
  }

  late final _browser = HostDirectoryBrowser(
    harness: harness,
    open: () async {
      final server = _server();
      await _ensureReady(server);
      return (_picker ?? openHostPicker)(server);
    },
    guard: <T>(run) => _guard(_server(), run),
  );

  Future<T> _guard<T>(
    AntigravityServer server,
    Future<T> Function() run,
  ) async {
    try {
      final value = await run();
      if (_closed) {
        throw const SessionCatalogException(SessionCatalogFailure.cancelled);
      }
      return value;
    } on SessionCatalogException {
      rethrow;
    } on Object catch (error, stack) {
      Error.throwWithStackTrace(hostCatalogException(error, server), stack);
    }
  }

  AntigravitySessions _sessions(AntigravityServer server) {
    if (server.data.liveSessions case final live?) {
      if (!_closed) return live;
    }
    final existing = _sessionsInstance;
    if (existing != null && !_closed) return existing;
    final path = server.agyPath;
    if (path == null) {
      throw const FormatException('Missing Antigravity path');
    }
    return _sessionsInstance = AntigravitySessions(
      runs: server.runs,
      harness: server.harness,
      agyPath: path,
      version: server.version,
      // The catalog reads history and lists sessions; it never starts a run.
      resolveLaunchDirectory: (_) async => null,
      now: _now,
      startTimers: false,
    );
  }

  Future<List<SessionSummary>> _load(String? directory) async {
    final server = _server();
    final revision = server.data.revision;
    final cached = _snapshot;
    final at = _snapshotAt;
    if (cached != null &&
        _snapshotRevision == revision &&
        _snapshotDirectory == directory &&
        at != null &&
        refreshInterval > Duration.zero &&
        _now().difference(at) < refreshInterval) {
      return cached;
    }
    return _guard(server, () async {
      await _ensureReady(server);
      final rows = await _buildSnapshot(server, directory);
      if (_closed) {
        throw const SessionCatalogException(SessionCatalogFailure.cancelled);
      }
      _snapshot = rows;
      _snapshotAt = _now();
      _snapshotRevision = revision;
      _snapshotDirectory = directory;
      return rows;
    });
  }

  Future<List<SessionSummary>> _buildSnapshot(
    AntigravityServer server,
    String? directory,
  ) async {
    final facade = _sessions(server);
    if (directory != null) _knownDirectories.add(directory);
    final directories = directory != null
        ? <String>[directory]
        : {...(await server.runs.directories()).values, ..._knownDirectories};
    final listings = await facade.listSessions(directories: directories);
    final rows = <SessionSummary>[];
    final seen = <String>{};
    for (final listing in listings) {
      final summary = listing.summary;
      final project = summary.info.project?.canonicalDirectory;
      if (directory != null && project != directory) continue;
      rows.add(summary);
      seen.add(summary.info.ref.nativeId);
      server.data.observeListed(summary);
    }
    for (final created in server.data.created.values) {
      if (seen.contains(created.info.ref.nativeId)) continue;
      final project = created.info.project?.canonicalDirectory;
      if (project == null) continue;
      if (directory != null && project != directory) continue;
      rows.add(created);
      server.data.observeListed(created);
    }
    rows.sort(_byRecent);
    return List.unmodifiable(rows);
  }

  static int _byRecent(SessionSummary a, SessionSummary b) {
    final updated = _compareTime(a.updatedAt, b.updatedAt);
    if (updated != 0) return updated;
    final created = _compareTime(a.createdAt, b.createdAt);
    if (created != 0) return created;
    return a.info.ref.nativeId.compareTo(b.info.ref.nativeId);
  }

  static int _compareTime(DateTime? a, DateTime? b) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    return b.compareTo(a);
  }

  @override
  SessionCatalogTask list(SessionQuery query) => HostListTask(() async {
    final server = _server();
    return _guard(server, () async {
      final offset = query.cursor == null ? 0 : int.tryParse(query.cursor!);
      if (offset == null || offset < 0) {
        throw const SessionCatalogException(
          SessionCatalogFailure.invalidCursor,
        );
      }
      if (query.parent != null) return Page<SessionSummary>(items: const []);
      final directory = query.project?.canonicalDirectory;
      final term = query.search?.trim().toLowerCase();
      final rows = (await _load(directory))
          .where((row) {
            if (term == null || term.isEmpty) return true;
            return row.info.title.toLowerCase().contains(term);
          })
          .toList(growable: false);
      if (offset >= rows.length) {
        return Page<SessionSummary>(items: const <SessionSummary>[]);
      }
      final end = math.min(offset + query.limit, rows.length);
      return Page(
        items: rows.sublist(offset, end),
        nextCursor: end < rows.length ? '$end' : null,
      );
    });
  });

  @override
  SessionReadTask read(SessionRef ref) => HostReadTask(() async {
    final server = _server();
    return _guard(server, () async {
      if (ref.harnessRef != harness) {
        throw const SessionCatalogException(SessionCatalogFailure.notFound);
      }
      final directory =
          server.data.created[ref.nativeId]?.info.project?.canonicalDirectory ??
          server.data.listed(ref.nativeId)?.directory ??
          (await server.runs.directories())[ref.nativeId];
      final dirs = <String?>{?directory, null};
      for (final dir in dirs) {
        final rows = await _load(dir);
        for (final row in rows) {
          if (row.info.ref == ref) return row;
        }
      }
      throw const SessionCatalogException(SessionCatalogFailure.notFound);
    });
  });

  @override
  Future<SessionActivity> activity({
    Set<String> directories = const {},
    void Function(SessionActivity activity)? onShown,
  }) async {
    try {
      final server = _server();
      await _ensureReady(server);
      final states = await server.runs.listRuns();
      if (_closed) return const SessionActivity();
      final running = {
        for (final state in states)
          if (state.alive)
            SessionRef(harness.host, harness.harness, state.sessionId),
      };
      return SessionActivity(
        running: running,
        directories: directories,
        waiting: const <SessionRef>{},
      );
    } on Object {
      return const SessionActivity();
    }
  }

  @override
  SessionCatalogRead<List<ProjectInfo>> projects() => HostJob(() async {
    final server = _server();
    return _guard(server, () async {
      final rows = await _load(null);
      final updated = <String, DateTime?>{};
      for (final row in rows) {
        final directory = row.info.project?.canonicalDirectory;
        if (directory == null) continue;
        final previous = updated[directory];
        final next = row.updatedAt ?? row.createdAt;
        if (!updated.containsKey(directory) ||
            (next != null && (previous == null || next.isAfter(previous)))) {
          updated[directory] = next;
        }
      }
      final directories = updated.keys.toList()
        ..sort((a, b) {
          final byTime = _compareTime(updated[a], updated[b]);
          return byTime != 0 ? byTime : a.compareTo(b);
        });
      final icons = server.connection == null
          ? const <String, Uri>{}
          : await antigravityProjectIcons(server.runs.shell, directories);
      return [
        for (final directory in directories)
          ProjectInfo(
            ProjectRef(harness.host, directory),
            icon: icons[directory],
          ),
      ];
    });
  });

  @override
  SessionCatalogRead<ProjectRef> location({String? directory}) =>
      _browser.location(directory: directory);

  @override
  SessionCatalogRead<List<FileEntry>> listDirectory(
    String directory, {
    String? path,
  }) => _browser.listDirectory(directory, path: path);

  @override
  SessionCatalogRead<List<FileEntry>> findDirectories(
    String directory,
    String query,
  ) => _browser.findDirectories(directory, query);

  @override
  Future<DraftDefaults> draftDefaults({required String directory}) async {
    if (_closed) return const DraftDefaults(supportsAgents: false);
    final server = _lease?.server;
    if (server != null && server.phase == HostServerPhase.connecting) {
      final last = await server.data.lastCatalog();
      if (!_closed && last != null && last.models.isNotEmpty) {
        // A server that did not answer says nothing about its models.
        final newer = _currentDefaults(
          server,
        ).then((now) => now.models.isEmpty ? _draft(last) : now);
        return _draft(last, newer: newer);
      }
    }
    return _currentDefaults(server);
  }

  Future<DraftDefaults> _currentDefaults(AntigravityServer? server) async {
    AntigravityCatalog? catalog;
    if (server != null &&
        (server.phase == HostServerPhase.connecting ||
            server.phase == HostServerPhase.live)) {
      try {
        final connection = await server.ready();
        final version = server.version;
        catalog = await server.data.loadCatalog(version);
        final path = server.agyPath;
        if (!_closed &&
            identical(server.connection, connection) &&
            (catalog?.models.isEmpty ?? true) &&
            path != null) {
          final discovered = await _discoverModels(
            server,
            connection,
            version,
            path,
          );
          if (!_closed &&
              identical(server.connection, connection) &&
              version == server.version) {
            // A session may have reported its richer ACP catalog meanwhile.
            catalog = server.data.catalog(version);
            if (discovered != null && (catalog?.models.isEmpty ?? true)) {
              final snapshot = AntigravityCatalog.fromLive(
                version,
                discovered,
                catalog?.commandEntries ?? const [],
              );
              catalog = snapshot;
              await server.data.saveCatalog(version, snapshot);
            }
          }
        }
        if (version != server.version) catalog = null;
      } on Object {
        // A draft can still be shown without an available catalog.
      }
    }
    if (_closed) return const DraftDefaults(supportsAgents: false);
    return _draft(catalog);
  }

  DraftDefaults _draft(
    AntigravityCatalog? saved, {
    Future<DraftDefaults>? newer,
  }) {
    final native = saved?.selection ?? const Selection();
    final models = antigravityModels(saved?.models);
    return DraftDefaults(
      selection: antigravityAppSelection(native),
      models: models,
      lightModel: pickLightModel(models, antigravityLightModels),
      agents: const [],
      modes: antigravityModes(saved?.modes, native),
      modelModes: (selection) {
        final selected = selection == null
            ? native
            : antigravityLaunchSelection(selection);
        return (
          modes: antigravityModes(saved?.modes, selected),
          defaultId: selected.modeId ?? 'default',
        );
      },
      providers: antigravityProviders,
      supportsAgents: false,
      newer: newer,
    );
  }

  Future<AntigravityModels?> _discoverModels(
    AntigravityServer server,
    HostConnection connection,
    String version,
    String path,
  ) {
    final known = _modelDiscovery;
    final retryAt = known?.retryAt;
    if (known != null &&
        identical(known.connection, connection) &&
        known.version == version &&
        (retryAt == null || _now().isBefore(retryAt))) {
      return known.result;
    }
    // Share the in-flight read and cache completed answers, including an
    // empty catalog. Interrupted reads may retry after a short cooldown.
    late final Future<AntigravityModels?> result;
    result = AntigravityModels.discover(server.runs.shell, path)
        .onError<Object>((_, _) {
          if (identical(_modelDiscovery?.result, result)) {
            _modelDiscovery = (
              connection: connection,
              version: version,
              result: result,
              retryAt: _now().add(_modelDiscoveryCooldown),
            );
          }
          return null;
        });
    _modelDiscovery = (
      connection: connection,
      version: version,
      result: result,
      retryAt: null,
    );
    return result;
  }

  List<CatalogEntry> _commands() {
    final server = _lease?.server;
    if (_closed || server == null) return const [];
    return server.data.catalog(server.version)?.commandEntries ?? const [];
  }

  HostProjectFiles? _mentionFiles(String directory) {
    final lease = _lease;
    if (lease == null || _closed) return null;
    final clean = hostCleanAbsolute(directory);
    if (clean == null) return null;
    return hostProjectFilesFor(
      lease.server,
      ProjectRef(harness.host, clean),
      () => !_closed && lease.server.phase != HostServerPhase.closed,
      openSftp: _workspace,
    );
  }

  late final _mentions = HostFileMentions(_mentionFiles);
  late final _composerCatalog = AntigravityComposerCatalog(
    _commands,
    mentions: _mentions,
    mentionFilesAvailable: () => !_closed && _lease != null,
  );
  @override
  SessionComposerCatalog? get composerCatalog =>
      _closed ? null : _composerCatalog;

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _snapshot = null;
    final sessions = _sessionsInstance;
    _sessionsInstance = null;
    if (sessions != null) unawaited(sessions.close());
    _lease?.release();
  }
}
