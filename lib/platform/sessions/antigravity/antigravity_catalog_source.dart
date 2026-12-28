import 'dart:async';
import 'dart:math' as math;

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

import '../../../shared/sessions/session_activity.dart';
import '../../../shared/sessions/session_catalog_source.dart';
import '../../../shared/sessions/session_composer_catalog.dart';
import 'antigravity_composer_catalog.dart';
import 'antigravity_files.dart';
import 'antigravity_live_data.dart';
import 'antigravity_mentions.dart';
import 'antigravity_models.dart';
import 'antigravity_project_files.dart';
import 'antigravity_servers.dart';
import 'antigravity_support.dart';
import 'antigravity_workspace.dart';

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
    AntigravityFilesOpener? files,
    AntigravityServerWorkspaceOpener? workspace,
  }) : harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)),
       _now = now ?? DateTime.now,
       _files = files ?? openAntigravitySftpFiles,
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
  final AntigravityFilesOpener _files;
  final AntigravityServerWorkspaceOpener? _workspace;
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
      case AntigravityServerPhase.live:
        if (server.connection == null) {
          throw antigravityServerUnavailable(server);
        }
      case AntigravityServerPhase.connecting:
        break;
      case AntigravityServerPhase.waiting:
      case AntigravityServerPhase.refused:
        throw antigravityServerUnavailable(server);
      case AntigravityServerPhase.closed:
        throw const SessionCatalogException(SessionCatalogFailure.cancelled);
    }
  }

  Future<void> _ensureReady(AntigravityServer server) async {
    if (server.phase == AntigravityServerPhase.connecting) {
      try {
        await server.ready();
      } on Object catch (error) {
        throw antigravityCatalogException(error, server);
      }
    }
    _ensureLive(server);
  }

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
      Error.throwWithStackTrace(
        antigravityCatalogException(error, server),
        stack,
      );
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
      version: antigravityVersion(server),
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
  SessionCatalogTask list(SessionQuery query) => _Task(() async {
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
  SessionReadTask read(SessionRef ref) => _Read(() async {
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
  SessionCatalogRead<List<ProjectInfo>> projects() => _Job(() async {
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
  SessionCatalogRead<ProjectRef> location({
    String? directory,
  }) => _Job(() async {
    final server = _server();
    return _guard(server, () async {
      await _ensureReady(server);
      final files = await _files(server);
      try {
        if (directory != null) {
          final clean = antigravityCleanAbsolute(directory);
          if (clean == null) {
            throw const SessionCatalogException(SessionCatalogFailure.notFound);
          }
          final real = await files.canonical(clean);
          if (real == null || await files.isDirectory(real) != true) {
            throw const SessionCatalogException(SessionCatalogFailure.notFound);
          }
          return ProjectRef(harness.host, clean);
        }
        final home = await files.home();
        final clean = home == null ? null : antigravityCleanAbsolute(home);
        if (clean == null) {
          throw const SessionCatalogException(SessionCatalogFailure.notFound);
        }
        return ProjectRef(harness.host, clean);
      } finally {
        await files.close();
      }
    });
  });

  @override
  SessionCatalogRead<List<FileEntry>> listDirectory(
    String directory, {
    String? path,
  }) => _Job(() async {
    final server = _server();
    return _guard(server, () async {
      await _ensureReady(server);
      final base = antigravityCleanAbsolute(directory);
      if (base == null) {
        throw const SessionCatalogException(SessionCatalogFailure.notFound);
      }
      final files = await _files(server);
      try {
        return await _listDirectory(files, base, path);
      } finally {
        await files.close();
      }
    });
  });

  Future<List<FileEntry>> _listDirectory(
    AntigravityRemoteFiles files,
    String base,
    String? path,
  ) async {
    final realBase = await files.canonical(base);
    if (realBase == null) {
      throw const SessionCatalogException(SessionCatalogFailure.notFound);
    }
    final target = _resolveBrowse(base, path);
    if (target == null) {
      throw const SessionCatalogException(SessionCatalogFailure.notFound);
    }
    final realAt = await files.canonical(target.at);
    if (realAt == null ||
        (!target.absolute && !antigravityPathInside(realBase, realAt)) ||
        await files.isDirectory(realAt) != true) {
      throw const SessionCatalogException(SessionCatalogFailure.notFound);
    }
    final entries = await files.list(realAt);
    if (entries == null) {
      throw const SessionCatalogException(SessionCatalogFailure.notFound);
    }
    final prefix = antigravityEntryPrefix(base, target.at);
    final project = ProjectRef(harness.host, base);
    final rows = <FileEntry>[];
    for (final entry in entries) {
      final name = entry.name;
      if (name.isEmpty ||
          name.contains('/') ||
          name.startsWith('.') ||
          entry.isSymbolicLink) {
        continue;
      }
      rows.add(
        FileEntry(
          ref: FileRef(project: project, path: '$prefix$name'),
          kind: OpenValue.known(
            entry.isDirectory ? FileKind.directory : FileKind.file,
          ),
        ),
      );
    }
    rows.sort(
      (a, b) => a.ref.path.toLowerCase().compareTo(b.ref.path.toLowerCase()),
    );
    return rows;
  }

  ({String at, bool absolute})? _resolveBrowse(String base, String? path) {
    if (path == null || path.isEmpty) {
      return (at: base, absolute: false);
    }
    if (path.startsWith('/')) {
      final clean = antigravityCleanAbsolute(path);
      return clean == null ? null : (at: clean, absolute: true);
    }
    final relative = antigravityCleanRelative(path);
    if (relative == null) return null;
    if (relative.isEmpty) return (at: base, absolute: false);
    return (
      at: base == '/' ? '/$relative' : '$base/$relative',
      absolute: false,
    );
  }

  @override
  SessionCatalogRead<List<FileEntry>> findDirectories(
    String directory,
    String query,
  ) => _Job.cancellable((cancelled) async {
    final server = _server();
    return _guard(server, () async {
      await _ensureReady(server);
      final base = antigravityCleanAbsolute(directory);
      if (base == null) {
        throw const SessionCatalogException(SessionCatalogFailure.notFound);
      }
      final needle = query.trim().toLowerCase();
      if (needle.isEmpty) return const <FileEntry>[];
      final files = await _files(server);
      try {
        return await _findDirectories(files, base, needle, cancelled);
      } finally {
        await files.close();
      }
    });
  });

  Future<List<FileEntry>> _findDirectories(
    AntigravityRemoteFiles files,
    String base,
    String needle,
    bool Function() cancelled,
  ) async {
    final realBase = await files.canonical(base);
    if (realBase == null || await files.isDirectory(realBase) != true) {
      throw const SessionCatalogException(SessionCatalogFailure.notFound);
    }
    final queue = <({String absolute, String relative, int depth})>[
      (absolute: realBase, relative: '', depth: 0),
    ];
    final found = <({String path, String name})>[];
    var scanned = 0;
    const maxDepth = 8;
    const maxScanned = 4000;
    const maxFound = 200;
    while (queue.isNotEmpty &&
        found.length < maxFound &&
        scanned < maxScanned &&
        !cancelled()) {
      final current = queue.removeAt(0);
      final entries = await files.list(current.absolute);
      if (entries == null) continue;
      if (cancelled()) break;
      final sorted = [...entries]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      for (final entry in sorted) {
        if (scanned >= maxScanned || found.length >= maxFound || cancelled()) {
          break;
        }
        final name = entry.name;
        if (name.isEmpty ||
            name.contains('/') ||
            name.startsWith('.') ||
            entry.isSymbolicLink ||
            !entry.isDirectory) {
          continue;
        }
        scanned++;
        final relative = current.relative.isEmpty
            ? name
            : '${current.relative}/$name';
        final absolute = current.absolute == '/'
            ? '/$name'
            : '${current.absolute}/$name';
        if (name.toLowerCase().contains(needle) ||
            relative.toLowerCase().contains(needle)) {
          found.add((path: relative, name: name));
        }
        if (current.depth < maxDepth) {
          queue.add((
            absolute: absolute,
            relative: relative,
            depth: current.depth + 1,
          ));
        }
      }
    }
    int rank(String name, String path) {
      final lowerName = name.toLowerCase();
      final lowerPath = path.toLowerCase();
      if (lowerName == needle) return 0;
      if (lowerName.startsWith(needle)) return 1;
      if (lowerPath.startsWith(needle)) return 2;
      if (lowerName.contains(needle)) return 3;
      return 4;
    }

    final matching = [...found]
      ..sort((a, b) {
        final byRank = rank(a.name, a.path).compareTo(rank(b.name, b.path));
        return byRank != 0 ? byRank : a.path.compareTo(b.path);
      });
    final project = ProjectRef(harness.host, base);
    return [
      for (final entry in matching.take(50))
        FileEntry(
          ref: FileRef(project: project, path: entry.path),
          kind: const OpenValue.known(FileKind.directory),
        ),
    ];
  }

  @override
  Future<DraftDefaults> draftDefaults({required String directory}) async {
    if (_closed) return const DraftDefaults(supportsAgents: false);
    final server = _lease?.server;
    if (server != null && server.phase == AntigravityServerPhase.connecting) {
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
        (server.phase == AntigravityServerPhase.connecting ||
            server.phase == AntigravityServerPhase.live)) {
      try {
        final connection = await server.ready();
        final version = antigravityVersion(server);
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
              version == antigravityVersion(server)) {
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
        if (version != antigravityVersion(server)) catalog = null;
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
    return server.data.catalog(antigravityVersion(server))?.commandEntries ??
        const [];
  }

  AntigravityProjectFiles? _mentionFiles(String directory) {
    final lease = _lease;
    if (lease == null || _closed) return null;
    final clean = antigravityCleanAbsolute(directory);
    if (clean == null) return null;
    return antigravityProjectFilesFor(
      lease.server,
      ProjectRef(harness.host, clean),
      () => !_closed && lease.server.phase != AntigravityServerPhase.closed,
      openSftp: _workspace,
    );
  }

  late final _mentions = AntigravityFileMentions(_mentionFiles);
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

/// A read whose result no longer matters once cancelled; the scripts finish
/// their one shot on the server.
final class _Job<T> implements SessionCatalogRead<T> {
  _Job(Future<T> Function() run) : this._((_) => run());

  _Job.cancellable(Future<T> Function(bool Function() cancelled) run)
    : this._(run);

  _Job._(Future<T> Function(bool Function() cancelled) run) {
    unawaited(
      run(() => _done.isCompleted).then(
        (value) {
          if (!_done.isCompleted) _done.complete(value);
        },
        onError: (Object error, StackTrace stack) {
          if (_done.isCompleted) return;
          _done.completeError(
            error is SessionCatalogException
                ? error
                : const SessionCatalogException(
                    SessionCatalogFailure.incompatibleResponse,
                  ),
            stack,
          );
        },
      ),
    );
  }
  final _done = Completer<T>();
  @override
  Future<T> get result => _done.future;
  @override
  void cancel() {
    if (_done.isCompleted) return;
    _done.completeError(
      const SessionCatalogException(SessionCatalogFailure.cancelled),
    );
  }
}

final class _Task extends _Job<Page<SessionSummary>>
    implements SessionCatalogTask {
  _Task(super.run);
}

final class _Read extends _Job<SessionSummary> implements SessionReadTask {
  _Read(super.run);
}
