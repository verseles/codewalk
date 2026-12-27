import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';
import '../../shared/sessions/session_activity.dart';
import '../../shared/sessions/session_catalog_source.dart';
import '../../shared/sessions/session_composer_catalog.dart';
import '../../shared/sessions/session_worktrees.dart';
import '../endpoints/endpoint_transport.dart';
import 'opencode_command_lane.dart';
import 'session_snapshot_store.dart';

SessionCatalogSource createSessionCatalogSource(
  EndpointProfile profile,
  EndpointCredential credential, {
  SessionSnapshotStore? snapshots,
}) => _NativeSource(profile, credential, snapshots);

final class _NativeSource
    implements
        SessionCatalogSource,
        SessionComposerCatalogSource,
        SessionListCapabilitySource,
        SessionCatalogSnapshotSource,
        SessionWorktreeSource {
  _NativeSource(
    EndpointProfile profile,
    EndpointCredential credential,
    this._snapshots,
  ) : _profile = profile,
      harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)) {
    _headers = basicEndpointHeaders(
      endpoint: profile.endpoint,
      username: 'opencode',
      secret: () => credential.secret,
    );
    _transport = createEndpointTransport(
      endpoint: profile.endpoint,
      headers: _headers,
    );
    _reader = OpenCodeSessionReader(_transport, harness: harness);
    _locations = OpenCodeLocationReader(_transport, harness: harness);
    _composerCatalog = OpenCodeComposerCatalog(
      reader: _reader,
      locations: _locations,
      connectedVersion: () => null,
    );
  }
  final EndpointProfile _profile;
  final SessionSnapshotStore? _snapshots;
  @override
  final HarnessRef harness;

  /// The pinned OpenCode v2 contract filters root sessions by `search` and
  /// `parentID=null`; the adapter also rechecks title/project, root and archive.
  @override
  Map<String, Capability> get listCapabilities => {
    SessionListCapabilities.search: Capability(
      support: const OpenValue.known(Support.native),
      verified: true,
      semantics:
          'GET /api/session search + parentID=null; one bounded page with '
          'client title/project, root and archive revalidation',
    ),
  };

  late final EndpointHeaders _headers;
  late final EndpointHttpTransport _transport;
  late final _worktrees = OpenCodeWorktreeClient(_transport);

  /// For what the server answers only when done; the client bounds each.
  OpenCodeWorktreeClient get _slowWorktrees => OpenCodeWorktreeClient(
    _slowTransport ??= createEndpointTransport(
      endpoint: _profile.endpoint,
      headers: _headers,
      headerTimeout: const Duration(minutes: 20, seconds: 5),
    ),
  );

  EndpointHttpTransport? _slowTransport;
  late final OpenCodeSessionReader _reader;
  late final OpenCodeLocationReader _locations;
  late final OpenCodeComposerCatalog _composerCatalog;
  bool _closed = false;

  @override
  SessionComposerCatalog? get composerCatalog =>
      _closed ? null : _composerCatalog;
  @override
  SessionCatalogTask list(SessionQuery query) => _NativeTask(
    _reader,
    query,
    onPage: switch (_snapshots) {
      final snapshots? when _keeps(query) => (page) => unawaited(
        snapshots.save(
          _profile,
          'list',
          query.project?.canonicalDirectory ?? '',
          version: '',
          answer: page,
        ),
      ),
      _ => null,
    },
  );

  /// Only the head of a list the app shows: the server's or a project's.
  static bool _keeps(SessionQuery query) =>
      query.cursor == null && query.search == null && query.parent == null;

  @override
  Future<List<SessionSummary>?> keptHead(SessionQuery query) async {
    if (!_keeps(query)) return null;
    final kept = await _snapshots?.load(
      _profile,
      'list',
      query.project?.canonicalDirectory ?? '',
    );
    if (kept == null || _closed) return null;
    try {
      return _reader.keptSessions(query, kept.answer).items;
    } on Object {
      // Written by a version that read it otherwise.
      return null;
    }
  }

  @override
  SessionReadTask read(SessionRef ref) => _NativeRead(_reader, ref);

  /// How many locations read their pending lists at once, and how long one
  /// that is not shown may take before it is left unknown.
  static const _pendingReads = 4;
  static const _pendingDeadline = Duration(seconds: 5);

  /// The waiting sessions last read of each location that answered, with
  /// what each one asks.
  final _waiting = <String, Map<SessionRef, List<SessionAsk>>>{};

  Set<SessionRef> _refs(Set<String> ids) => {
    for (final id in ids) SessionRef(harness.host, harness.harness, id),
  };

  /// A location that fails or misses its deadline is unknown until its next
  /// read.
  Future<void> _readWaiting(String directory, {Duration? deadline}) async {
    final cancellation = RequestCancellation();
    final timer = deadline == null
        ? null
        : Timer(deadline, cancellation.cancel);
    try {
      final pending = await _reader.readPendingSessions(
        directory,
        cancellation: cancellation,
      );
      _waiting[directory] = pending.map(
        (ref, asks) => MapEntry(ref, [
          for (final (:kind, :request) in asks)
            SessionAsk(kind, request: request, directory: directory),
        ]),
      );
    } on Object {
      _waiting.remove(directory);
    } finally {
      timer?.cancel();
    }
  }

  /// The active map, and the pending lists of each of [directories], started
  /// in their order. A part or a location whose read fails is left unknown;
  /// the others still count, and the first one waits for none of them.
  @override
  Future<SessionActivity> activity({
    Set<String> directories = const {},
    void Function(SessionActivity activity)? onShown,
  }) async {
    _waiting.removeWhere((directory, _) => !directories.contains(directory));
    Set<SessionRef>? running;
    Future<void> readRunning() async {
      if (_closed) return;
      try {
        running = _refs(await _reader.readActiveSessions());
      } on Object {
        running = null;
      }
    }

    SessionActivity known() {
      final asks = <SessionRef, List<SessionAsk>>{};
      for (final location in _waiting.values) {
        location.forEach((ref, list) => (asks[ref] ??= []).addAll(list));
      }
      return SessionActivity(
        running: running,
        directories: {..._waiting.keys},
        waiting: _waiting.isEmpty ? null : {...asks.keys},
        asks: _waiting.isEmpty ? null : asks,
      );
    }

    final others = directories.skip(1).iterator;
    Future<void> readOthers() async {
      while (!_closed && others.moveNext()) {
        await _readWaiting(others.current, deadline: _pendingDeadline);
      }
    }

    Future<void> readShown() async {
      final active = readRunning();
      if (_closed || directories.isEmpty) return active;
      await _readWaiting(directories.first);
      await active;
      if (directories.length > 1) onShown?.call(known());
      await readOthers();
    }

    await Future.wait([
      readShown(),
      for (var i = 1; i < _pendingReads; i++) readOthers(),
    ]);
    return known();
  }

  /// Each part is read on its own: a failed read leaves that part null.
  @override
  Future<DraftDefaults> draftDefaults({required String directory}) async {
    if (_closed) return const DraftDefaults();
    Future<T?> part<T>(Future<T?> Function() read) async {
      try {
        return await read();
      } on Object {
        return null;
      }
    }

    final details = await part(
      () => _locations.readAgentDetails(directory: directory),
    );
    final agent = details?.defaultAgent;
    final models = await part(() => _reader.readModels(directory));
    final global = await part(
      () => _locations.readDefaultModelDetails(directory: directory),
    );
    final providers = await part(
      () => _locations.readProviderNames(directory: directory),
    );
    ModelEntry? offered(String? provider, String? id) => models
        ?.where((model) => model.providerId == provider && model.id == id)
        .firstOrNull;
    final fallback = offered(global?.providerId, global?.id);

    /// What [agent] runs with: its own offered model, with its variant when
    /// that model lists it, else the location's default model.
    Selection runsWith(OpenCodeAgentDetails agent) {
      final own = offered(agent.providerId, agent.modelId);
      final model = own ?? fallback;
      return Selection(
        agentId: agent.id,
        modelId: model?.id,
        modelProviderId: model?.providerId,
        modelVariant:
            own != null &&
                agent.variant != null &&
                own.variants.contains(agent.variant)
            ? agent.variant
            : null,
      );
    }

    final selection = agent == null ? null : runsWith(agent);
    final model = offered(selection?.modelProviderId, selection?.modelId);
    return DraftDefaults(
      agent: agent?.name,
      model: model?.label.isNotEmpty == true ? model!.label : model?.id,
      selection: selection ?? const Selection(),
      agents: [
        for (final entry in details?.agents ?? const <OpenCodeAgentDetails>[])
          CatalogEntry(
            id: entry.id,
            kind: const OpenValue.known(CatalogKind.agent),
            label: entry.name,
            description: entry.description,
            color: entry.color,
          ),
      ],
      models: models ?? const [],
      lightModel: pickLightModel(models ?? const [], openCodeLightModels),
      providers: providers ?? const {},
      agentModels: {
        for (final entry in details?.agents ?? const <OpenCodeAgentDetails>[])
          entry.id: runsWith(entry),
      },
    );
  }

  static final _worktreeCapabilities = {
    for (final key in WorktreeCapabilities.keys)
      key: Capability(
        support: const OpenValue.known(Support.native),
        verified: true,
      ),
  };

  @override
  Map<String, Capability> get worktreeCapabilities => _worktreeCapabilities;

  @override
  Future<CheckoutInfo> checkout(String directory) =>
      _worktreeRead(() => _worktrees.checkout(directory));

  @override
  Future<({String projectId, String origin})?> worktreeOrigin(
    String directory,
  ) => _worktreeRead(() async {
    final at = await _worktrees.place(directory);
    return at.root == directory && at.origin != directory
        ? (projectId: at.id, origin: at.origin)
        : null;
  });

  @override
  Future<List<Worktree>> worktrees(String projectId) =>
      _worktreeRead(() => _worktrees.list(projectId));

  @override
  Future<BranchChoices> branches(String directory, {String search = ''}) =>
      _worktreeRead(() => _worktrees.branches(directory, search: search));

  @override
  Future<bool> refreshWorktrees(String projectId) async =>
      !_closed && await _slowWorktrees.refresh(projectId);

  @override
  Future<WorktreeCreation> createWorktree({
    required String projectId,
    required String from,
    required String name,
    String? branch,
  }) async {
    if (_closed) return const WorktreeCreation(WorktreeOutcome.unavailable);
    return _slowWorktrees.create(
      projectId: projectId,
      from: from,
      name: name,
      branch: branch,
    );
  }

  @override
  Future<WorktreeUse> worktreeUse(String directory) =>
      _worktreeRead(() => _worktrees.use(directory));

  @override
  Future<WorktreeRemoval> removeWorktree({
    required String projectId,
    required String directory,
    required bool force,
  }) async => _closed
      ? const WorktreeRemoval(WorktreeOutcome.unavailable)
      : _slowWorktrees.remove(
          projectId: projectId,
          directory: directory,
          force: force,
        );

  Future<T> _worktreeRead<T>(Future<T> Function() read) =>
      _NativeRequest<T>((_) => read()).result;

  @override
  SessionCatalogRead<List<ProjectInfo>> projects() => _NativeRequest(
    (cancellation) => _locations.listProjects(cancellation: cancellation),
  );
  @override
  SessionCatalogRead<ProjectRef> location({String? directory}) =>
      _NativeRequest(
        (cancellation) => _locations.readLocation(
          directory: directory,
          cancellation: cancellation,
        ),
      );
  @override
  SessionCatalogRead<List<FileEntry>> listDirectory(
    String directory, {
    String? path,
  }) => _NativeRequest(
    (cancellation) => _locations.listDirectory(
      directory: directory,
      path: path,
      cancellation: cancellation,
    ),
  );
  @override
  SessionCatalogRead<List<FileEntry>> findDirectories(
    String directory,
    String query,
  ) => _NativeRequest(
    (cancellation) => _locations.findDirectories(
      directory: directory,
      query: query,
      cancellation: cancellation,
    ),
  );

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _reader.dispose();
    _locations.dispose();
    _worktrees.dispose();
    _transport.close();
    _slowTransport?.close();
  }
}

/// A location or directory read; a missing directory is not found.
final class _NativeRequest<T> implements SessionCatalogRead<T> {
  _NativeRequest(Future<T> Function(RequestCancellation) read) {
    result = _read(read);
  }
  final _cancellation = RequestCancellation();
  @override
  late final Future<T> result;
  Future<T> _read(Future<T> Function(RequestCancellation) read) async {
    try {
      return await read(_cancellation);
    } on OpenCodeSessionReadException catch (error) {
      throw SessionCatalogException(_failure(error.failure, read: true));
    } on Object {
      throw const SessionCatalogException(SessionCatalogFailure.connection);
    }
  }

  @override
  void cancel() => _cancellation.cancel();
}

final class _NativeTask implements SessionCatalogTask {
  _NativeTask(
    OpenCodeSessionReader reader,
    SessionQuery query, {
    void Function(Object? page)? onPage,
  }) {
    result = _read(reader, query, onPage);
  }
  final _cancellation = RequestCancellation();
  @override
  late final Future<Page<SessionSummary>> result;
  Future<Page<SessionSummary>> _read(
    OpenCodeSessionReader reader,
    SessionQuery query,
    void Function(Object? page)? onPage,
  ) async {
    try {
      return await reader.listSessions(
        query,
        cancellation: _cancellation,
        onPage: onPage,
      );
    } on OpenCodeSessionReadException catch (error) {
      throw SessionCatalogException(_failure(error.failure));
    } on Object {
      throw const SessionCatalogException(SessionCatalogFailure.connection);
    }
  }

  @override
  void cancel() => _cancellation.cancel();
}

final class _NativeRead implements SessionReadTask {
  _NativeRead(OpenCodeSessionReader reader, SessionRef ref) {
    result = _read(reader, ref);
  }
  final _cancellation = RequestCancellation();
  @override
  late final Future<SessionSummary> result;
  Future<SessionSummary> _read(
    OpenCodeSessionReader reader,
    SessionRef ref,
  ) async {
    try {
      return await reader.readSession(ref, cancellation: _cancellation);
    } on OpenCodeSessionReadException catch (error) {
      throw SessionCatalogException(_failure(error.failure, read: true));
    } on Object {
      throw const SessionCatalogException(SessionCatalogFailure.connection);
    }
  }

  @override
  void cancel() => _cancellation.cancel();
}

SessionCatalogFailure _failure(
  OpenCodeSessionReadFailure failure, {
  bool read = false,
}) => switch (failure) {
  OpenCodeSessionReadFailure.authenticationRequired =>
    SessionCatalogFailure.authenticationRequired,
  OpenCodeSessionReadFailure.rateLimited => SessionCatalogFailure.rateLimited,
  OpenCodeSessionReadFailure.timeout => SessionCatalogFailure.timeout,
  OpenCodeSessionReadFailure.invalidCursor =>
    SessionCatalogFailure.invalidCursor,
  OpenCodeSessionReadFailure.cancelled ||
  OpenCodeSessionReadFailure.closed => SessionCatalogFailure.cancelled,
  // A list has no single session to miss; a read names one.
  OpenCodeSessionReadFailure.notFound =>
    read ? SessionCatalogFailure.notFound : SessionCatalogFailure.unavailable,
  OpenCodeSessionReadFailure.unavailable => SessionCatalogFailure.unavailable,
  OpenCodeSessionReadFailure.unsupportedQuery ||
  OpenCodeSessionReadFailure.invalidScope ||
  OpenCodeSessionReadFailure.invalidRequest ||
  OpenCodeSessionReadFailure.incompatibleResponse ||
  OpenCodeSessionReadFailure.bodyTooLarge ||
  OpenCodeSessionReadFailure.projectionBudget =>
    SessionCatalogFailure.incompatibleResponse,
  OpenCodeSessionReadFailure.connection => SessionCatalogFailure.connection,
};
