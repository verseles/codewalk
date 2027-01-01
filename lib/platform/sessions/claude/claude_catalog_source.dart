import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../../shared/sessions/session_activity.dart';
import '../../../shared/sessions/session_catalog_source.dart';
import '../../../shared/sessions/session_composer_catalog.dart';
import 'claude_composer_catalog.dart';
import 'claude_files.dart';
import 'claude_mentions.dart';
import 'claude_models.dart';
import 'claude_project_files.dart';
import 'claude_servers.dart';
import 'claude_support.dart';
import 'claude_workspace.dart';
import 'claude_workspace_sftp.dart';

/// The conversations, projects and directories of one Claude Code server.
///
/// The list is derived from the transcripts under the config root, with the
/// canonical summaries of the transcript parser. Running state and external
/// owners come from CodeWalk's run directories and `claude agents --json`.
/// Reads are on demand and cached for [refreshInterval] (30 s by default);
/// the source starts no timer, so it never reads while nobody shows the list.
final class ClaudeCatalogSource
    implements
        SessionCatalogSource,
        SessionListCapabilitySource,
        SessionComposerCatalogSource {
  ClaudeCatalogSource(
    EndpointProfile profile,
    EndpointCredential credential, {
    ClaudeServers? servers,
    DateTime Function()? now,
    this.refreshInterval = const Duration(seconds: 30),
    ClaudeFilesOpener? files,
    ClaudeServerWorkspaceOpener? workspace,
  }) : harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)),
       _now = now ?? DateTime.now,
       _files = files ?? openClaudeSftpFiles,
       _workspace = workspace {
    if (refreshInterval.isNegative) {
      throw ArgumentError.value(
        refreshInterval,
        'refreshInterval',
        'Must not be negative',
      );
    }
    try {
      _lease = (servers ?? ClaudeServers.shared).acquire(profile, credential);
    } on FormatException {
      _lease = null;
    }
  }

  @override
  final HarnessRef harness;
  final DateTime Function() _now;
  final Duration refreshInterval;
  final ClaudeFilesOpener _files;
  final ClaudeServerWorkspaceOpener? _workspace;
  late final ClaudeLease? _lease;
  bool _closed = false;
  DateTime? _snapshotAt;
  _ClaudeSnapshot? _snapshot;

  /// Claude Code has no server-side session search and no archive; titles
  /// are filtered locally from the transcript list.
  @override
  Map<String, Capability> get listCapabilities => {
    SessionListCapabilities.search: Capability(
      support: const OpenValue.known(Support.unavailable),
      verified: true,
      reason: 'noServerSearch',
      semantics:
          'Claude Code has no server-side session search or archive; '
          'titles are filtered locally',
      constraints: const {'localFilter': true, 'archive': false},
    ),
  };

  ClaudeServer _server() {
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

  void _ensureLive(ClaudeServer server) {
    switch (server.phase) {
      case ClaudeServerPhase.live:
        if (server.connection == null) {
          throw claudeServerUnavailable(server);
        }
      case ClaudeServerPhase.connecting:
        break;
      case ClaudeServerPhase.waiting:
      case ClaudeServerPhase.refused:
        throw claudeServerUnavailable(server);
      case ClaudeServerPhase.closed:
        throw const SessionCatalogException(SessionCatalogFailure.cancelled);
    }
  }

  Future<void> _ensureReady(ClaudeServer server) async {
    if (server.phase == ClaudeServerPhase.connecting) {
      try {
        await server.ready();
      } on Object catch (error) {
        throw claudeCatalogException(error, server);
      }
    }
    _ensureLive(server);
  }

  Future<T> _guard<T>(ClaudeServer server, Future<T> Function() run) async {
    try {
      final value = await run();
      if (_closed) {
        throw const SessionCatalogException(SessionCatalogFailure.cancelled);
      }
      return value;
    } on SessionCatalogException {
      rethrow;
    } on Object catch (error, stack) {
      Error.throwWithStackTrace(claudeCatalogException(error, server), stack);
    }
  }

  Future<_ClaudeSnapshot> _load() async {
    final server = _server();
    final cached = _snapshot;
    final at = _snapshotAt;
    if (cached != null &&
        cached.revision == server.data.revision &&
        at != null &&
        refreshInterval > Duration.zero &&
        _now().difference(at) < refreshInterval) {
      return cached;
    }
    return _guard(server, () async {
      final revision = server.data.revision;
      await _ensureReady(server);
      final fresh = await _buildSnapshot(server, revision);
      if (_closed) {
        throw const SessionCatalogException(SessionCatalogFailure.cancelled);
      }
      _snapshot = fresh;
      _snapshotAt = _now();
      return fresh;
    });
  }

  Future<_ClaudeSnapshot> _buildSnapshot(
    ClaudeServer server,
    int revision,
  ) async {
    final configRoot = claudeConfigRoot(server);
    final version = claudeVersion(server);
    final readAt = _now();
    final transcripts = ClaudeTranscripts(
      shell: server.runs.shell,
      harness: harness,
      configRoot: configRoot,
      version: version,
      now: _now,
    );
    var runsKnown = true;
    var infos = const <ClaudeRunInfo>[];
    Future<void> loadRuns() async {
      try {
        infos = await server.runs.listRuns();
      } on Object catch (error) {
        if (claudeFailureKind(error, server) == ClaudeFailureKind.connection) {
          rethrow;
        }
        runsKnown = false;
      }
    }

    var agentsKnown = true;
    var agents = const <ClaudeAgent>[];
    Future<void> loadAgents() async {
      final claudePath = server.claudePath;
      if (claudePath == null) {
        agentsKnown = false;
        return;
      }
      try {
        agents = claudeParseAgents(await server.runs.agents(claudePath));
      } on Object catch (error) {
        if (claudeFailureKind(error, server) == ClaudeFailureKind.connection) {
          rethrow;
        }
        agentsKnown = false;
      }
    }

    await Future.wait([loadRuns(), loadAgents()]);

    final created = server.data.created;
    if (runsKnown && revision == server.data.revision) {
      final alive = {
        for (final run in infos)
          if (run.alive) run.sessionId,
      };
      created.removeWhere((id, _) => !alive.contains(id));
    }
    final ownership = <String, OwnershipInfo>{};
    final running = <SessionRef>{};
    final own = <SessionRef>{};
    final ids = {
      for (final run in infos) run.sessionId,
      for (final agent in agents)
        if (agent.sessionId case final id? when id.isNotEmpty) id,
    };
    for (final id in ids) {
      final ref = SessionRef(harness.host, harness.harness, id);
      final ownPids = claudeOwnPids(ref, infos);
      final external = claudeExternalOwner(ref, agents, ownPids);
      final live = claudeFindLiveRunInfo(ref, infos);
      if (live != null) {
        running.add(ref);
        if (external == null) own.add(ref);
      }
      if (external != null || live != null) {
        ownership[ref.nativeId] = claudeOwnership(
          now: readAt,
          external: external,
          ownLive: live != null,
          runId: live?.runId,
        );
      }
    }
    for (final agent in agents) {
      final id = agent.sessionId;
      if (id == null || id.isEmpty) continue;
      if (agent.status?.toLowerCase() == 'idle') continue;
      running.add(SessionRef(harness.host, harness.harness, id));
    }
    return _ClaudeSnapshot(
      transcripts: transcripts,
      created: Map.of(created),
      transcriptFound: (row, keepCreated) {
        if (revision != server.data.revision) return;
        final id = row.info.ref.nativeId;
        if (keepCreated) {
          created[id] = row;
        } else {
          created.remove(id);
        }
        server.data.observeListed(row);
      },
      ownership: ownership,
      running: running,
      own: own,
      runningKnown: runsKnown && agentsKnown,
      revision: revision,
    );
  }

  SessionSummary _withOwnership(SessionSummary row, _ClaudeSnapshot snapshot) =>
      _withProject(
        row,
        row.info.project,
        snapshot.ownership[row.info.ref.nativeId],
      );

  static SessionSummary _withProject(
    SessionSummary row,
    ProjectRef? project, [
    OwnershipInfo? ownership,
  ]) {
    if (ownership == null && project == row.info.project) return row;
    return SessionSummary(
      info: SessionInfo(
        ref: row.info.ref,
        title: row.info.title,
        ownership: ownership ?? row.info.ownership,
        project: project,
        lineage: row.info.lineage,
        metadata: row.info.metadata,
      ),
      execution: row.execution,
      updatedAt: row.updatedAt,
      createdAt: row.createdAt,
      outcome: row.outcome,
      view: row.view,
      archivedAt: row.archivedAt,
    );
  }

  Future<List<SessionSummary>> _rows(
    _ClaudeSnapshot snapshot, {
    SessionQuery? query,
    int? needed,
  }) async {
    final directory = query?.project?.canonicalDirectory;
    final term = query?.search?.trim().toLowerCase();
    var limit = needed == null ? 64 : math.min(needed, 64);
    final created = Map.of(snapshot.created);
    final matches = <SessionSummary>[];
    bool includes(SessionSummary row) =>
        (directory == null ||
            row.info.project?.canonicalDirectory == directory) &&
        (term == null ||
            term.isEmpty ||
            row.info.title.toLowerCase().contains(term));
    DateTime? before;
    while (true) {
      final page = await snapshot.page(before, limit);
      before = page.oldest;
      for (final row in page.rows) {
        created.remove(row.info.ref.nativeId);
        if (includes(row)) matches.add(_withOwnership(row, snapshot));
      }
      final rows = [
        ...matches,
        for (final row in created.values)
          if (includes(row)) _withOwnership(row, snapshot),
      ]..sort(_byRecent);
      if (page.done ||
          (needed != null &&
              rows.length >= needed &&
              _compareTime(rows[needed - 1].updatedAt, page.oldest) <= 0)) {
        return rows;
      }
      // A sparse project or title search may need to scan many older files.
      // Start with the visible page and grow only when it wasn't enough.
      limit = math.min(limit * 2, 64);
    }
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
      if (query.parent case final parent?) {
        final subagents = await _subagents(server);
        final session = isClaudeSubagentId(parent.nativeId)
            ? (await subagents.read(parent.nativeId))?.session
            : parent.nativeId;
        final children = session == null
            ? const <ClaudeSubagent>[]
            : await subagents.of(session);
        final rows = [
          for (final child in children)
            if ((child.startedBy ?? child.session) == parent.nativeId)
              _child(child, server),
        ];
        final end = math.min(offset + query.limit, rows.length);
        return Page(
          items: offset < end ? rows.sublist(offset, end) : const [],
          nextCursor: end < rows.length ? '$end' : null,
        );
      }
      final snapshot = await _load();
      final rows = await _rows(
        snapshot,
        query: query,
        needed: offset + query.limit + 1,
      );
      if (offset >= rows.length) {
        return Page(items: const <SessionSummary>[]);
      }
      final end = math.min(offset + query.limit, rows.length);
      return Page(
        items: rows.sublist(offset, end),
        nextCursor: end < rows.length ? '$end' : null,
      );
    });
  });

  Future<ClaudeSubagents> _subagents(ClaudeServer server) async {
    await _ensureReady(server);
    return ClaudeSubagents(
      shell: server.runs.shell,
      configRoot: claudeConfigRoot(server),
    );
  }

  SessionSummary _child(ClaudeSubagent child, ClaudeServer server) {
    final row = child.summary(
      harness,
      version: claudeVersion(server),
      readAt: DateTime.now(),
    );
    server.data.subagents[child.id] = row;
    return row;
  }

  @override
  SessionReadTask read(SessionRef ref) => _Read(() async {
    final server = _server();
    return _guard(server, () async {
      if (isClaudeSubagentId(ref.nativeId)) {
        final child = await (await _subagents(server)).read(ref.nativeId);
        if (child == null) {
          throw const SessionCatalogException(SessionCatalogFailure.notFound);
        }
        return _child(child, server);
      }
      final snapshot = await _load();
      final created =
          server.data.created[ref.nativeId] ?? snapshot.created[ref.nativeId];
      if (created?.info.ref == ref) return _withOwnership(created!, snapshot);
      DateTime? before;
      while (true) {
        final page = await snapshot.page(before, 64);
        for (final row in page.rows) {
          if (row.info.ref == ref) return _withOwnership(row, snapshot);
        }
        if (page.done) break;
        before = page.oldest;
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
      final snapshot = await _load();
      if (_closed) return const SessionActivity();
      final server = _server();
      final work = await server.data.readWork(server.runs, _now);
      if (_closed) return const SessionActivity();
      SessionRef ref(String id) =>
          SessionRef(harness.host, harness.harness, id);
      final asking = {
        for (final run in work?.values ?? const <ClaudeRunWork>[])
          if (run.asks.isNotEmpty) ref(run.sessionId): run.asks.values,
      };
      return SessionActivity(
        // The process of a run stays up long after its turn: only its log
        // tells that it works. Other processes tell it themselves.
        running: !snapshot.runningKnown
            ? null
            : work == null
            ? snapshot.running
            : {
                for (final session in snapshot.running)
                  if (!snapshot.own.contains(session) ||
                      (work[session.nativeId]?.busy ?? false))
                    session,
                for (final run in work.values)
                  if (run.busy) ref(run.sessionId),
              },
        directories: directories,
        waiting: work == null ? null : asking.keys.toSet(),
        asks: work == null
            ? null
            : {
                for (final MapEntry(:key, :value) in asking.entries)
                  key: [for (final kind in value) SessionAsk(kind)],
              },
        ends: {
          for (final id in work?.keys ?? const <String>[])
            ref(id): ?server.data.endOf(id),
        },
      );
    } on Object {
      return const SessionActivity();
    }
  }

  @override
  SessionCatalogRead<List<ProjectInfo>> projects() => _Job(() async {
    final server = _server();
    return _guard(server, () async {
      final snapshot = await _load();
      final created = Map.of(snapshot.created);
      final rows =
          <
            ({
              String id,
              String? directory,
              DateTime? updatedAt,
              DateTime? createdAt,
            })
          >[];
      final complete = await snapshot.completeProjects();
      final entries = complete ?? await snapshot.transcripts.projects();
      for (final entry in entries) {
        created.remove(entry.sessionId);
        rows.add((
          id: entry.sessionId,
          directory: entry.directory,
          updatedAt: entry.modifiedAt,
          createdAt: entry.createdAt,
        ));
      }
      for (final row in created.values) {
        rows.add((
          id: row.info.ref.nativeId,
          directory: row.info.project?.canonicalDirectory,
          updatedAt: row.updatedAt,
          createdAt: row.createdAt,
        ));
      }
      rows.sort((a, b) {
        final updated = _compareTime(a.updatedAt, b.updatedAt);
        if (updated != 0) return updated;
        final made = _compareTime(a.createdAt, b.createdAt);
        if (made != 0) return made;
        return a.id.compareTo(b.id);
      });
      final seen = <String>{};
      for (final row in rows) {
        final directory = row.directory;
        if (directory != null) seen.add(directory);
      }
      final icons = server.connection == null
          ? const <String, Uri>{}
          : await claudeProjectIcons(server.runs.shell, seen);
      return [
        for (final directory in seen)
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
          final clean = claudeCleanAbsolute(directory);
          if (clean == null) {
            throw const SessionCatalogException(SessionCatalogFailure.notFound);
          }
          final real = await files.canonical(clean);
          if (real == null || await files.isDirectory(real) != true) {
            throw const SessionCatalogException(SessionCatalogFailure.notFound);
          }
          // Typed for a server of the other kind.
          if (claudeIsWindowsPath(real) != claudeIsWindowsPath(clean)) {
            throw const SessionCatalogException(SessionCatalogFailure.notFound);
          }
          // Windows takes any letter case, and conversations are told by it.
          final told =
              claudeIsWindowsPath(real) &&
                  real.toLowerCase() == clean.toLowerCase()
              ? real
              : clean;
          return ProjectRef(harness.host, claudeShownPath(told));
        }
        final home = await files.home();
        final clean = home == null ? null : claudeCleanAbsolute(home);
        if (clean == null) {
          throw const SessionCatalogException(SessionCatalogFailure.notFound);
        }
        return ProjectRef(harness.host, claudeShownPath(clean));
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
      final base = claudeCleanAbsolute(directory);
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
    ClaudeRemoteFiles files,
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
        (!target.absolute && !claudePathInside(realBase, realAt)) ||
        await files.isDirectory(realAt) != true) {
      throw const SessionCatalogException(SessionCatalogFailure.notFound);
    }
    final entries = await files.list(realAt);
    if (entries == null) {
      throw const SessionCatalogException(SessionCatalogFailure.notFound);
    }
    final prefix = claudeEntryPrefix(base, target.at);
    final project = ProjectRef(harness.host, claudeShownPath(base));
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
    final windows = claudeIsWindowsPath(base);
    if (windows ? claudeIsWindowsPath(path) : path.startsWith('/')) {
      final clean = claudeCleanAbsolute(path);
      return clean == null ? null : (at: clean, absolute: true);
    }
    final relative = claudeCleanRelative(path, windows: windows);
    if (relative == null) return null;
    if (relative.isEmpty) return (at: base, absolute: false);
    return (at: claudeWorkspaceChild(base, relative), absolute: false);
  }

  @override
  SessionCatalogRead<List<FileEntry>> findDirectories(
    String directory,
    String query,
  ) => _Job.cancellable((cancelled) async {
    final server = _server();
    return _guard(server, () async {
      await _ensureReady(server);
      final base = claudeCleanAbsolute(directory);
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
    ClaudeRemoteFiles files,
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
        final absolute = claudeWorkspaceChild(current.absolute, name);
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
    final project = ProjectRef(harness.host, claudeShownPath(base));
    return [
      for (final entry in matching.take(50))
        FileEntry(
          ref: FileRef(project: project, path: entry.path),
          kind: const OpenValue.known(FileKind.directory),
        ),
    ];
  }

  /// The model the server's own settings name, null inside when they name
  /// none; null when they cannot be read in time.
  static Future<({String? model})?> _savedModel(
    HostConnection connection,
    String directory,
  ) async {
    try {
      final result = await SshClaudeShell(connection).run(
        claudeDefaultModelScript,
        [directory],
        timeout: const Duration(seconds: 6),
      );
      return result.exitCode == 0
          ? (
              model: claudeSavedModel(
                utf8.decode(result.stdout, allowMalformed: true),
              ),
            )
          : null;
    } on Object {
      return null;
    }
  }

  @override
  Future<DraftDefaults> draftDefaults({required String directory}) async {
    if (_closed) return const DraftDefaults(supportsAgents: false);
    final server = _lease?.server;
    ClaudeInitialize? catalog;
    ({String? model})? read;
    Future<({String? model})?>? late;
    if (server != null &&
        (server.phase == ClaudeServerPhase.connecting ||
            server.phase == ClaudeServerPhase.live)) {
      try {
        final connection = await server.ready();
        final reading = _savedModel(connection, directory);
        final version = claudeVersion(server);
        final kept = await server.data.loadCatalog(version);
        if (version == claudeVersion(server)) catalog = kept;
        // A slow server does not hold the draft: its answer comes after.
        read = await reading.timeout(
          const Duration(milliseconds: 800),
          onTimeout: () {
            late = reading;
            return null;
          },
        );
      } on Object {
        // A draft can still be shown without an available catalog.
      }
    }
    if (_closed) return const DraftDefaults(supportsAgents: false);
    return _draftDefaults(
      catalog,
      read,
      newer: late?.then(
        (read) => _closed
            ? const DraftDefaults(supportsAgents: false)
            : _draftDefaults(catalog, read),
      ),
    );
  }

  DraftDefaults _draftDefaults(
    ClaudeInitialize? catalog,
    ({String? model})? read, {
    Future<DraftDefaults>? newer,
  }) {
    // Named, never sent: the first message still leaves the choice to Claude
    // Code, so a project's own settings are not passed over (#709).
    final saved = read?.model;
    final model = Selection(modelId: saved);
    // Settings that could not be read may name a model without Auto.
    String modeOf(Selection selected) =>
        read == null && selected.modelId == null
        ? 'default'
        : claudeDefaultPermissionMode(selected, catalog);
    final defaultMode = modeOf(model);
    final native = Selection(permissionMode: defaultMode);
    Selection effective(Selection? selection) =>
        selection?.modelId == null ? model : selection!;
    final models = claudeModels(catalog);
    return DraftDefaults(
      // Settings that could not be read may name another one.
      model: read == null ? null : claudeDefaultModelName(catalog, saved),
      selection: claudeAppSelection(native),
      models: models,
      lightModel: pickLightModel(models, claudeLightModels),
      agents: claudeEntries(catalog?.agents, CatalogKind.agent),
      modes: claudeModes(catalog, model),
      modelModes: (selection) {
        final selected = effective(selection);
        return (
          modes: claudeModes(catalog, selected),
          defaultId: modeOf(selected),
        );
      },
      providers: claudeProviders,
      supportsAgents: catalog?.agents.isNotEmpty == true,
      newer: newer,
    );
  }

  ClaudeInitialize? get _initialize {
    final server = _lease?.server;
    return _closed || server == null
        ? null
        : server.data.catalog(claudeVersion(server));
  }

  ClaudeProjectFiles? _mentionFiles(String directory) {
    final lease = _lease;
    if (lease == null || _closed) return null;
    final clean = claudeCleanAbsolute(directory);
    if (clean == null) return null;
    return claudeProjectFilesFor(
      lease.server,
      ProjectRef(harness.host, claudeShownPath(clean)),
      () => !_closed && lease.server.phase != ClaudeServerPhase.closed,
      openSftp: _workspace,
    );
  }

  late final _mentions = ClaudeFileMentions(_mentionFiles);
  late final _composerCatalog = ClaudeComposerCatalog(
    () => _initialize,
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
    _lease?.release();
  }
}

final class _ClaudeSnapshot {
  _ClaudeSnapshot({
    required this.transcripts,
    required this.created,
    required this.transcriptFound,
    required this.ownership,
    required this.running,
    required this.own,
    required this.runningKnown,
    required this.revision,
  });

  final ClaudeTranscripts transcripts;
  final Map<String, SessionSummary> created;
  final void Function(SessionSummary row, bool keepCreated) transcriptFound;
  final Map<String, OwnershipInfo> ownership;
  final Set<SessionRef> running;

  /// Those of [running] whose process CodeWalk started.
  final Set<SessionRef> own;
  final bool runningKnown;
  final int revision;

  final _pages = <DateTime?, Future<_TranscriptPage>>{};

  /// The already-loaded transcript projects when a previous full page covered
  /// every transcript, so projects need not read again.
  Future<List<ClaudeTranscriptProject>?> completeProjects() async {
    final cached = _pages[null];
    if (cached == null) return null;
    try {
      final page = await cached;
      return page.done ? page.projects : null;
    } on Object {
      return null;
    }
  }

  Future<_TranscriptPage> page(
    DateTime? before,
    int limit,
  ) => _pages.putIfAbsent(before, () async {
    try {
      final page = await transcripts.summaryPage(before: before, limit: limit);
      final rows = <SessionSummary>[];
      for (final raw in page.rows) {
        final id = raw.info.ref.nativeId;
        final row = ClaudeCatalogSource._withProject(
          raw,
          raw.info.project ?? created[id]?.info.project,
        );
        final keepCreated = raw.info.project == null && created.containsKey(id);
        if (keepCreated) {
          created[id] = row;
        } else {
          created.remove(id);
        }
        rows.add(row);
        transcriptFound(row, keepCreated);
      }
      return (
        rows: rows,
        projects: page.projects,
        oldest: page.oldest,
        done: page.count < limit,
      );
    } on Object {
      _pages.removeWhere((key, _) => key == before);
      rethrow;
    }
  });
}

typedef _TranscriptPage = ({
  List<SessionSummary> rows,
  List<ClaudeTranscriptProject> projects,
  DateTime? oldest,
  bool done,
});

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
