import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../shared/sessions/server_path.dart';
import '../../../shared/sessions/session_activity.dart';
import '../../../shared/sessions/session_catalog_source.dart';
import '../../../shared/sessions/session_composer_catalog.dart';
import 'codex_composer_catalog.dart';
import 'codex_files.dart';
import 'codex_models.dart';
import 'codex_servers.dart';

/// The conversations, projects and directories of one Codex server.
final class CodexCatalogSource
    implements
        SessionCatalogSource,
        SessionListCapabilitySource,
        SessionComposerCatalogSource {
  CodexCatalogSource(
    EndpointProfile profile,
    EndpointCredential credential, {
    CodexServers? servers,
    DateTime Function()? now,
  }) : harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)),
       _now = now ?? DateTime.now {
    try {
      _lease = (servers ?? CodexServers.shared).acquire(profile, credential);
    } on FormatException {
      _lease = null;
    }
  }

  @override
  final HarnessRef harness;
  final DateTime Function() _now;
  late final CodexLease? _lease;
  bool _closed = false;

  CodexServer _server() {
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

  Future<Json> _call(String method, Json params) async {
    final server = _server();
    try {
      return await server.link.call(method, params);
    } on CodexCallException catch (error) {
      throw SessionCatalogException(
        codexCatalogFailure(error, server.link.assessment?.status),
      );
    }
  }

  @override
  Map<String, Capability> get listCapabilities => {
    SessionListCapabilities.search: Capability(
      support: const OpenValue.known(Support.native),
      verified: true,
      semantics: 'thread/search, else thread/list searchTerm (titles)',
    ),
  };

  late final _composer = _lease == null
      ? null
      : CodexComposerCatalog(_lease.server);
  @override
  SessionComposerCatalog? get composerCatalog => _closed ? null : _composer;

  @override
  SessionCatalogTask list(SessionQuery query) => _Task(() => _list(query));

  /// The kinds of the conversations people started.
  static final _rootKinds = [
    for (final kind in codexSourceKinds)
      if (kind != 'subAgent') kind,
  ];

  Future<Page<SessionSummary>> _list(SessionQuery query) async {
    final term = query.search?.trim();
    final directory = query.project?.canonicalDirectory;
    final parent = query.parent?.nativeId;
    if (term != null && term.isNotEmpty) {
      return _search(term, query.limit, directory);
    }
    final answer = await _call('thread/list', {
      'limit': query.limit,
      'cursor': ?query.cursor,
      'cwd': ?directory,
      'parentThreadId': ?parent,
      'sourceKinds': parent == null ? _rootKinds : codexSourceKinds,
    });
    return Page(
      items: _rows(
        jsonObjects(answer['data']),
        jsonObject(answer['readStates']),
        parent: parent,
      ),
      nextCursor: jsonText(answer['nextCursor']),
    );
  }

  List<SessionSummary> _rows(
    Iterable<Json> threads,
    Json? readStates, {
    String? parent,
  }) => [
    for (final thread in threads)
      if (jsonText(thread['id']) case final id?
          when thread['ephemeral'] != true &&
              (parent == null || thread['parentThreadId'] == parent))
        codexSummary(
          harness,
          thread,
          version: _server().sessions.version,
          readAt: _now(),
          readState: jsonObject(readStates?[id]),
        ),
  ];

  /// Conversations that say [term], and the ones so named.
  Future<Page<SessionSummary>> _search(
    String term,
    int limit,
    String? directory,
  ) async {
    final named = _call('thread/list', {
      'searchTerm': term,
      'limit': limit,
      'cwd': ?directory,
      'sourceKinds': _rootKinds,
    })..ignore();
    final said =
        await _call('thread/search', {
          'searchTerm': term,
          'limit': limit,
          'sourceKinds': _rootKinds,
        }).then(
          (answer) => [
            for (final found in jsonObjects(answer['data']))
              ?jsonObject(found['thread']),
          ],
          onError: (Object _) => const <Json>[],
        );
    final rows = {
      for (final thread in [...jsonObjects((await named)['data']), ...said])
        if (directory == null || thread['cwd'] == directory)
          thread['id']: thread,
    };
    return Page(items: _rows(rows.values.take(limit), null));
  }

  @override
  SessionReadTask read(SessionRef ref) => _Read(() async {
    final Json answer;
    try {
      answer = await _call('thread/read', {'threadId': ref.nativeId});
    } on SessionCatalogException catch (error) {
      // Codex refuses a thread it does not have.
      throw error.failure == SessionCatalogFailure.unavailable
          ? const SessionCatalogException(SessionCatalogFailure.notFound)
          : error;
    }
    final thread = jsonObject(answer['thread']);
    if (thread == null) {
      throw const SessionCatalogException(
        SessionCatalogFailure.incompatibleResponse,
      );
    }
    return codexSummary(
      harness,
      thread,
      version: _server().sessions.version,
      readAt: _now(),
    );
  });

  /// The most pages of root threads [activity] reads, of 50 each.
  static const _activityPages = 3;

  /// The most threads one [activity] asks for the parent of.
  static const _parentReads = 20;

  /// The parent of each thread read for it, null for a root's: it never
  /// changes.
  final _parents = <String, String?>{};

  /// What the server told since it connected, over what it lists now: the root
  /// threads of [directories] updated last, and one page of sub-agents, which
  /// no other list shows, with their parents. A thread outside those pages is
  /// told only when the server said so since it connected, and its own row says
  /// what it is.
  @override
  Future<SessionActivity> activity({
    Set<String> directories = const {},
    void Function(SessionActivity activity)? onShown,
  }) async {
    try {
      final server = _server();
      final kinds = <String, ExecutionKind>{};
      final roots = <String>{};
      final asked = <String>{};
      final parents = <String, String>{};
      Future<Json> page(List<String> sourceKinds, [String? cursor]) =>
          _call('thread/list', {
            'limit': 50,
            'cursor': ?cursor,
            if (directories.isNotEmpty) 'cwd': directories.toList(),
            'sortKey': 'updated_at',
            'sourceKinds': sourceKinds,
            'useStateDbOnly': true,
          });
      void take(Json answer) {
        for (final thread in jsonObjects(answer['data'])) {
          final id = jsonText(thread['id']);
          if (id == null) continue;
          kinds[id] =
              codexExecution(jsonObject(thread['status']))?.kind.known ??
              ExecutionKind.idle;
          if (directories.contains(thread['cwd'])) asked.add(id);
          if (codexParentThread(thread) case final parent?) {
            parents[id] = parent;
          } else {
            roots.add(id);
          }
        }
      }

      final subAgents = page(const ['subAgent'])..ignore();
      String? cursor;
      for (var read = 0; read < _activityPages; read++) {
        final answer = await page(_rootKinds, cursor);
        take(answer);
        cursor = jsonText(answer['nextCursor']);
        if (cursor == null) break;
      }
      take(await subAgents);
      final listed = kinds.keys.toSet();
      kinds.addAll(server.sessions.activity);
      await _nameParents(parents, roots, [
        for (final MapEntry(key: id, value: kind) in kinds.entries)
          if (kind != ExecutionKind.idle) id,
      ]);
      final waiting = {
        for (final MapEntry(key: id, value: kind) in kinds.entries)
          if ((kind == ExecutionKind.waitingForApproval ||
                  kind == ExecutionKind.waitingForInput) &&
              (asked.contains(id) || !listed.contains(id)))
            server.ref(id): kind,
      };
      return SessionActivity(
        running: {
          for (final MapEntry(key: id, value: kind) in kinds.entries)
            if (kind != ExecutionKind.idle) server.ref(id),
        },
        directories: directories,
        waiting: waiting.keys.toSet(),
        // A thread's status says that it waits and for what, not the request.
        asks: {
          for (final MapEntry(key: ref, value: kind) in waiting.entries)
            ref: [
              SessionAsk(
                kind == ExecutionKind.waitingForInput
                    ? InteractionKind.question
                    : InteractionKind.permission,
              ),
            ],
        },
        parents: {
          for (final MapEntry(key: id, value: parent) in parents.entries)
            server.ref(id): server.ref(parent),
        },
      );
    } on SessionCatalogException {
      return const SessionActivity();
    }
  }

  /// Adds to [parents] those of the [active] threads and of the ones above
  /// them that no page told. No list returns a sub-agent started without its
  /// parent's history: it has no preview.
  Future<void> _nameParents(
    Map<String, String> parents,
    Set<String> roots,
    Iterable<String> active,
  ) async {
    var left = _parentReads;
    final seen = <String>{};
    var level = {...active};
    while (level.isNotEmpty) {
      level.removeWhere((id) => roots.contains(id) || !seen.add(id));
      final unknown = [
        for (final id in level)
          if (!parents.containsKey(id) && !_parents.containsKey(id)) id,
      ].take(left).toList();
      left -= unknown.length;
      await Future.wait(unknown.map(_readParent));
      final above = <String>{};
      for (final id in level) {
        if (parents[id] ?? _parents[id] case final parent?) {
          parents[id] = parent;
          above.add(parent);
        }
      }
      level = above;
    }
  }

  /// A read that fails is made again by the next [activity]: a thread just
  /// started may not be there yet.
  Future<void> _readParent(String id) async {
    try {
      final answer = await _call('thread/read', {'threadId': id});
      if (jsonObject(answer['thread']) case final thread?) {
        _parents[id] = codexParentThread(thread);
      }
    } on SessionCatalogException {
      return;
    }
  }

  /// Codex keeps no list of directories people worked in but its threads.
  @override
  SessionCatalogRead<List<ProjectInfo>> projects() => _Job(() async {
    final link = _server().link;
    final directories = <String>{};
    String? cursor;
    for (var page = 0; page < 10; page++) {
      final answer = await _call('thread/list', {
        'limit': 100,
        'cursor': ?cursor,
        'sourceKinds': codexSourceKinds,
      });
      for (final thread in jsonObjects(answer['data'])) {
        if (jsonText(thread['cwd']) case final directory?) {
          directories.add(directory);
        }
      }
      cursor = jsonText(answer['nextCursor']);
      if (cursor == null) break;
    }
    final icons = await link.projectIcons(directories);
    return [
      for (final directory in directories)
        ProjectInfo(
          ProjectRef(harness.host, directory),
          icon: icons[directory],
        ),
    ];
  });

  @override
  SessionCatalogRead<ProjectRef> location({String? directory}) => _Job(
    () async {
      if (directory != null) {
        final found = await _call('fs/getMetadata', {'path': directory});
        if (found['isDirectory'] == false) {
          throw const SessionCatalogException(SessionCatalogFailure.notFound);
        }
        return ProjectRef(harness.host, _trim(_told(directory)));
      }
      final answer = await _call('thread/list', {
        'limit': 1,
        'sourceKinds': codexSourceKinds,
      });
      final last = jsonObjects(answer['data']).firstOrNull;
      return ProjectRef(harness.host, jsonText(last?['cwd']) ?? await _home());
    },
  );

  FileEntry _entry(String root, String path, {required bool directory}) =>
      FileEntry(
        ref: FileRef(project: ProjectRef(harness.host, root), path: path),
        kind: OpenValue.known(directory ? FileKind.directory : FileKind.file),
      );

  /// A typed [folder] in the one form Codex tells it with, since it finds
  /// conversations by the exact folder: Windows takes either separator, and
  /// other systems any number of them at the start.
  String _told(String folder) {
    if (!(_server().link.client?.onWindows ?? false)) {
      return folder.replaceFirst(RegExp('^//+'), '/');
    }
    final told = folder.replaceAll('/', r'\');
    // `/p` is of whatever drive Codex is in: only it can tell which.
    return isAbsoluteServerPath(told) ? told : folder;
  }

  static String _trim(String path) {
    final windows = !path.startsWith('/') && isAbsoluteServerPath(path);
    // `C:\` is a root, and `C:` is none.
    final ends =
        path.length > (windows ? 3 : 1) &&
        (path.endsWith('/') || windows && path.endsWith(r'\'));
    return ends ? path.substring(0, path.length - 1) : path;
  }

  /// The directory Codex's own home is in.
  Future<String> _home() async {
    final server = _server();
    final client = await server.link.ready();
    final home = client.codexHome;
    if (home == null) return '/';
    // Elsewhere a `\` is part of a name.
    if (client.onWindows) return serverPathParent(home) ?? home;
    final cut = home.lastIndexOf('/');
    return cut > 0 ? home.substring(0, cut) : '/';
  }

  static String _join(String directory, String? path) =>
      path == null || path.isEmpty || path == '.'
      ? directory
      : path.startsWith('/')
      ? path
      : !directory.startsWith('/')
      ? resolveServerPath(directory, path)
      : '${directory.endsWith('/') ? directory : '$directory/'}$path';

  @override
  SessionCatalogRead<List<FileEntry>> listDirectory(
    String directory, {
    String? path,
  }) => _Job(() async {
    final absolute = _join(directory, path);
    final answer = await _call('fs/readDirectory', {'path': absolute});
    final prefix = codexFolderPrefix(directory, absolute);
    return [
      for (final entry in jsonObjects(answer['entries']))
        if (jsonText(entry['fileName']) case final name?)
          _entry(
            directory,
            '$prefix$name',
            directory: entry['isDirectory'] == true,
          ),
    ];
  });

  @override
  SessionCatalogRead<List<FileEntry>> findDirectories(
    String directory,
    String query,
  ) => _Job(() async {
    final answer = await _call('fuzzyFileSearch', {
      'query': query,
      'roots': [directory],
    });
    return [
      for (final found in jsonObjects(answer['files']))
        if (found['match_type'] == 'directory')
          if (jsonText(found['path']) case final path?)
            _entry(directory, codexSlashed(directory, path), directory: true),
    ];
  });

  @override
  Future<DraftDefaults> draftDefaults({required String directory}) async {
    try {
      final native = await _server().models();
      final models = codexModels(native);
      final modes = codexModes(await _server().modes());
      final config = await _server().config(directory);
      final selection = codexDefaultSelection(native, config);
      return DraftDefaults(
        model:
            models
                .where((model) => model.id == selection.modelId)
                .firstOrNull
                ?.label ??
            selection.modelId,
        selection: selection,
        models: models,
        lightModel: pickLightModel(models, codexLightModels),
        modes: modes,
        supportsAgents: false,
        providers: codexProviders,
      );
    } on Object {
      return const DraftDefaults(supportsAgents: false);
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _lease?.release();
  }
}

SessionCatalogFailure codexCatalogFailure(
  CodexCallException error,
  EndpointStatus? status,
) => switch (error.failure) {
  CodexCallFailure.refused => SessionCatalogFailure.unavailable,
  CodexCallFailure.unsupported => SessionCatalogFailure.incompatibleResponse,
  CodexCallFailure.unanswered => SessionCatalogFailure.timeout,
  CodexCallFailure.disconnected => switch (status) {
    EndpointStatus.authenticationRequired ||
    EndpointStatus.credentialUnusable ||
    EndpointStatus.identityUnconfirmed ||
    EndpointStatus.identityChanged =>
      SessionCatalogFailure.authenticationRequired,
    EndpointStatus.belowMinimum ||
    EndpointStatus.harnessMissing => SessionCatalogFailure.incompatibleResponse,
    EndpointStatus.sshUnsupported => SessionCatalogFailure.unsupportedPlatform,
    _ => SessionCatalogFailure.connection,
  },
};

/// A read whose result no longer matters once cancelled; Codex has nothing to
/// cancel it with.
final class _Job<T> implements SessionCatalogRead<T> {
  _Job(Future<T> Function() run) {
    unawaited(
      run().then(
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
